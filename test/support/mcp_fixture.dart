import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_edit_sign_in.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_session_revoker.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_editing.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_crypto_service.dart';
import 'package:mobile_palladin/features/mcp/data/datasources/mcp_remote_datasource.dart';
import 'package:mobile_palladin/features/mcp/data/models/mcp_server_model.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_entry_reader.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_grant_service.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_state_key_rotation.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_revision_floors.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'vector_helpers.dart';

/// The vendored mcp-access/v1 vectors.
final mcpVectors = readJsonFixture('test/fixtures/mcp-access-v1/fixture.json');
final mcpIds = (mcpVectors['ids'] as Map).cast<String, String>();
final mcpVaultId = mcpIds['vaultId']!;
final mcpEntryId = mcpIds['entryId']!;
final mcpKeyEntryId = mcpIds['keyEntryId']!;
final mcpScope = {
  for (final field in ['organizationId', 'vaultId', 'entryId'])
    field: mcpIds[field]!,
};

Map<String, dynamic> mcpObject(String name) =>
    ((mcpVectors['objects'] as Map)['positive'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((vector) => vector['name'] == name);

Map<String, dynamic> mcpEnvelope(String name) =>
    mcpObject(name)['envelope'] as Map<String, dynamic>;

/// `oauth`, `header` (API key) or `key` (the Key Entry itself).
Uint8List mcpSecretBytes(String name) => canonicalVaultJson(
  ((mcpVectors['entry'] as Map)['memberSecrets'] as Map)[name]
      as Map<String, dynamic>,
);

McpServerMaterial mcpMaterial([String name = 'oauth']) =>
    McpServerMaterial.open(mcpSecretBytes(name), scope: mcpScope);

/// An index whose rows a test replaces, with the update stream of a sync.
class FakeMemberIndex implements MemberIndexReader {
  final rows = <MemberIndexEntry>[];
  final updates = StreamController<String>.broadcast(sync: true);

  void put(String entryId, EntryType type, String revision) {
    rows
      ..removeWhere((row) => row.entryId == entryId)
      ..add(
        MemberIndexEntry(
          entryId: entryId,
          entryType: type.toWire(),
          memberLabel: type == EntryType.mcp ? 'PostHog' : 'Metrics key',
          searchFields: const [],
          revision: revision,
          state: MemberEntryState.active,
          autofillDomains: type == EntryType.mcp
              ? const ['mcp.example.com']
              : const [],
        ),
      );
    updates.add(mcpVaultId);
  }

  @override
  List<MemberIndexEntry> entries(String vaultId) =>
      vaultId == mcpVaultId ? List.of(rows) : const [];

  @override
  Future<void> waitForCurrent(String vaultId) async {}
}

class MockLocalEntries extends Mock implements LocalCurrentEntryService {}

/// A real [McpEntryReader] over a fake index and fixture MemberSecrets.
class McpReaderHarness {
  McpReaderHarness({String server = 'oauth', MemoryRevisionFloors? floors})
    : floors = floors ?? MemoryRevisionFloors() {
    registerFallbackValue(entry(EntryType.mcp, '1'));
    unlock();
    when(
      () => entries.openSecretBytes(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
      ),
    ).thenAnswer((invocation) async {
      final expected = invocation.namedArguments[#expected] as EntryEntity;
      final bytes = mcpSecretBytes(expected.id == mcpEntryId ? server : 'key');
      opened.add(bytes);
      return bytes;
    });
    reader = McpEntryReader(
      index: index,
      entries: entries,
      sessions: sessions,
      floors: this.floors,
      indexUpdates: index.updates.stream,
    );
    index
      ..put(mcpEntryId, EntryType.mcp, '3')
      ..put(mcpKeyEntryId, EntryType.key, '5');
  }

  /// Shared by harnesses that stand for one device across restarts.
  final MemoryRevisionFloors floors;
  final index = FakeMemberIndex();
  final entries = MockLocalEntries();
  final sessions = VaultSessionStore();

  /// Every plaintext buffer handed out, to check that it was wiped.
  final opened = <Uint8List>[];
  late final McpEntryReader reader;

  void unlock() => sessions.setMemberPrivateKey(
    testSessionMemberKey(organizationId: mcpIds['organizationId']!),
  );

  static EntryEntity entry(EntryType type, String revision) => EntryEntity(
    id: type == EntryType.mcp ? mcpEntryId : mcpKeyEntryId,
    vaultId: mcpVaultId,
    label: '',
    type: type,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    currentRevision: revision,
  );
}

/// Serves one server built from the vectors and records every write.
class FakeMcpRemote extends Fake implements McpRemoteDatasource {
  /// Pages of `GET api/mcp-servers`, served in order.
  final serverPages = <List<Map<String, dynamic>>>[];
  final serverCursors = <({String vaultId, String entryId})?>[];

  @override
  Future<({List<Map<String, dynamic>> items, bool hasMore})> servers({
    ({String vaultId, String entryId})? after,
  }) async {
    serverCursors.add(after);
    final page = serverPages.removeAt(0);
    return (items: page, hasMore: serverPages.isNotEmpty);
  }

  /// `mcpEntryIds` of `GET …/mcp-dependents`; an error is thrown instead.
  Object dependentServerIds = <String>[];

  @override
  Future<List<String>> dependentServers(String vaultId, String entryId) async =>
      switch (dependentServerIds) {
        final List<String> ids => ids,
        final error => throw error,
      };

  /// The fields of `GET …/mcp-servers/{entryId}`; a test overrides them.
  Map<String, dynamic> body = {
    'connectionState': 'connected',
    'lastRefreshedAt': '2026-12-16T11:00:00Z',
    'autoApproveToolChanges': true,
    'agentsCanReconnect': true,
    'policyRevision': '1',
    'policy': mcpEnvelope('policy-automatic'),
    'catalogRevision': '4',
    'catalog': mcpEnvelope('catalog'),
    'proposal': null,
    'stateRevision': '7',
    'tokenState': mcpEnvelope('token-state'),
  };
  final policies = <Map<String, Object?>>[];

  /// State key rotations sent; [rotationFailures] are thrown first, in order.
  final rotations = <Map<String, dynamic>>[];
  final rotationFailures = <Object>[];

  /// `POST …/mcp-servers` bodies.
  var created = <Map<String, Object?>>[];
  String? clientMetadataUrl;

  @override
  Future<String?> oauthClientMetadataUrl() async => clientMetadataUrl;

  @override
  Future<void> createServer(String vaultId, Map<String, Object?> body) async {
    created.add(_wire(body));
  }

  /// Leases taken, true for a reconnect lease; [leaseFailure] refuses them.
  final leases = <bool>[];
  Object? leaseFailure;

  /// Server edits sent, in order with [events]; [updateFailure] is thrown.
  final updates = <Map<String, dynamic>>[];
  Object? updateFailure;
  final events = <String>[];

  @override
  Future<void> updateServer(
    String vaultId,
    String entryId,
    Map<String, Object?> update,
  ) async {
    if (updateFailure case final failure?) throw failure;
    updates.add(_wire(update));
    events.add('update');
  }

  @override
  Future<Map<String, dynamic>> takeLease(
    String vaultId,
    String entryId, {
    bool reconnect = false,
  }) async {
    leases.add(reconnect);
    if (leaseFailure case final failure?) throw failure;
    return _lease();
  }

  /// Token states stored with `PUT …/reconnection`; [reconnectionFailure]
  /// is thrown instead.
  final reconnections = <Map<String, dynamic>>[];
  Object? reconnectionFailure;

  @override
  Future<void> storeReconnection(
    String vaultId,
    String entryId, {
    required String leaseToken,
    required String? expectedStateRevision,
    required Map<String, Object?> tokenState,
  }) async {
    if (reconnectionFailure case final failure?) throw failure;
    reconnections.add(
      _wire({
        'leaseToken': leaseToken,
        'expectedStateRevision': expectedStateRevision,
        'tokenState': tokenState,
      }),
    );
    events.add('reconnection');
  }

  Map<String, dynamic> _lease() => _wire({
    'leaseToken': 'lease',
    'expiresAt': '2026-12-18T12:01:00Z',
    'stateRevision': body['stateRevision'],
    'stateKeyVersion': 1,
    'tokenState': body['tokenState'],
  });

  @override
  Future<void> rotateStateKey(
    String vaultId,
    String entryId,
    Map<String, Object?> rotation,
  ) async {
    if (rotationFailures.isNotEmpty) throw rotationFailures.removeAt(0);
    rotations.add(_wire(rotation));
  }

  /// Raw grants by id, as `GET …/grants/{grantId}` returns them.
  final grants = <String, Map<String, dynamic>>{};
  final approvals = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> grant(String vaultId, String grantId) async =>
      _wire(grants[grantId]!);

  @override
  Future<void> approveGrant(
    String vaultId,
    String entryId,
    String grantId,
    Map<String, Object?> approval,
  ) async {
    approvals.add((grantId, _wire(approval)));
    _write();
  }

  /// Catalog decisions by change id; null means rejected.
  final decisions = <(String, Map<String, dynamic>?)>[];

  @override
  Future<void> approveCatalogChange(
    String vaultId,
    String entryId,
    String changeId,
    Map<String, Object?> decision,
  ) async {
    decisions.add((changeId, _wire(decision)));
    _write();
  }

  @override
  Future<void> rejectCatalogChange(
    String vaultId,
    String entryId,
    String changeId,
  ) async {
    decisions.add((changeId, null));
    _write();
  }

  /// A change an Agent proposed for the approved catalog of [requireApproval].
  void proposeChange({String baseCatalogRevision = '5'}) => body['proposal'] = {
    'changeId': mcpIds['otherId'],
    'baseCatalogRevision': baseCatalogRevision,
    'proposal': jsonDecode(
      core.mcpSealObject(
        kind: 'mcpCatalogProposal',
        key: mcpMaterial().catalogKey,
        contextJson: jsonEncode({
          ...mcpScope,
          'baseCatalogRevision': baseCatalogRevision,
        }),
        documentJson: jsonEncode(mcpObject('proposal')['document']),
      ),
    ),
  };
  final catalogs = <Map<String, Object?>>[];

  /// Scope changes by grant id, in order.
  final scopes = <(String, Map<String, dynamic>)>[];
  List<Map<String, dynamic>> dependents = [];

  /// Failures of scope changes by grant id.
  final scopeFailures = <String, Object>{};
  Object? failure;

  /// Runs before a write is answered.
  void Function()? onWrite;

  /// Switches to the approval mode of the vectors.
  void requireApproval() => body = {
    ...body,
    'autoApproveToolChanges': false,
    'policyRevision': '2',
    'policy': mcpEnvelope('policy'),
    'catalogRevision': '5',
    'catalog': mcpEnvelope('approved-catalog'),
  };

  @override
  Future<McpServerModel> server(String vaultId, String entryId) async =>
      McpServerModel.fromJson(_wire(body));

  void _write() {
    onWrite?.call();
    if (failure case final error?) throw error;
  }

  @override
  Future<void> updatePolicy(
    String vaultId,
    String entryId,
    Map<String, Object?> update,
  ) async {
    policies.add(_wire(update));
    _write();
  }

  @override
  Future<void> publishCatalog(
    String vaultId,
    String entryId,
    Map<String, Object?> publication,
  ) async {
    catalogs.add(_wire(publication));
    _write();
  }

  @override
  Future<void> changeGrantScope(
    String vaultId,
    String entryId,
    String grantId,
    Map<String, Object?> change,
  ) async {
    if (scopeFailures[grantId] case final error?) throw error;
    scopes.add((grantId, _wire(change)));
    _write();
  }

  @override
  Future<List<McpDependentGrantModel>> dependentGrants(
    String vaultId,
    String entryId,
  ) async => [
    for (final grant in dependents) McpDependentGrantModel.fromJson(grant),
  ];

  static Map<String, dynamic> _wire(Map<String, Object?> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
}

/// Opens a sealed document of the vectors' server as an Agent would.
Map<String, dynamic> openMcpDocument(
  String kind,
  Object? envelope,
  Map<String, Object?> context, {
  String server = 'oauth',
}) {
  final material = mcpMaterial(server);
  return jsonDecode(
        core.mcpOpenObject(
          kind: kind,
          key: switch (kind) {
            'mcpTokenState' => material.stateKey,
            'mcpToolPolicy' => material.policyKey,
            'mcpGrantScope' => mcpVaultKey(),
            _ => material.catalogKey,
          },
          contextJson: jsonEncode({
            ...mcpScope,
            if (kind == 'mcpGrantScope') ...{
              'vaultKeyVersion': mcpVaultKeyVersion,
              'stateKeyVersion': material.stateKeyVersion,
            },
            ...context,
          }),
          envelopeJson: jsonEncode(envelope),
        ),
      )
      as Map<String, dynamic>;
}

class MockGrantsRemote extends Mock implements GrantsRemoteDatasource {}

class MockVaultsRemote extends Mock implements VaultRemoteDatasource {}

class MockVaultKeys extends Mock implements VaultRotationCryptoService {}

/// The Vault signing key and the Agent of the vectors.
final mcpSigningPublication = SigningKeyPublication.fromJson(
  ((mcpVectors['keys'] as Map)['vaultSigning'] as Map)['current']['publication']
      as Map<String, dynamic>,
);
final _agentKey =
    (mcpVectors['keys'] as Map)['agentEncryption'] as Map<String, dynamic>;

/// The Vault key of the vectors, which seals the Member copies of scopes.
core.SecretKeyHandle mcpVaultKey() => testKeyFrom(
  'vault-key',
  hexBytes((mcpVectors['keys'] as Map)['vaultKeyHex'] as String),
);
final mcpVaultKeyVersion =
    (mcpVectors['keys'] as Map)['vaultKeyVersion'] as int;

/// The approved recipient of the vectors' grants.
Map<String, Object?> mcpRecipient({int keyVersion = 2}) => {
  'agentId': mcpIds['agentId'],
  'agentAccessEpoch': 2,
  'agentKeyVersion': keyVersion,
  'keySuiteId': 'palladin-xwing-v1',
  'publicKey': _agentKey['publicKey'],
};

/// A grant service that seals with the keys of the vectors.
McpGrantService mcpGrantService(
  McpReaderHarness harness,
  FakeMcpRemote remote, {
  GrantsRemoteDatasource? grants,
  String? currentAgentId,
  MemoryRevisionFloors? revoked,
}) {
  registerFallbackValue(testVaultKey());
  registerFallbackValue(<String, dynamic>{});
  final vaults = MockVaultsRemote();
  when(() => vaults.getEncryptedVault(mcpVaultId)).thenAnswer(
    (_) async => {
      'id': mcpVaultId,
      'organizationId': mcpIds['organizationId'],
      'vaultAgentMessageKeySuiteId': 'palladin-xwing-v1',
      'vaultPrivateKeys': [mcpMessageKey.privateEnvelope],
      'memberVaultKey': <String, dynamic>{
        'wrappedVaultKey': {
          'descriptor': {'wrappedKeyVersion': mcpVaultKeyVersion},
        },
      },
    },
  );
  final keys = MockVaultKeys();
  when(
    () => keys.openMemberVaultKey(
      any(),
      any(),
      memberKeyVersion: any(named: 'memberKeyVersion'),
      expectedOrganizationId: any(named: 'expectedOrganizationId'),
      expectedVaultId: any(named: 'expectedVaultId'),
    ),
  ).thenAnswer((_) async => mcpVaultKey());
  when(
    () => keys.openVaultSigner(
      vault: any(named: 'vault'),
      vaultKey: any(named: 'vaultKey'),
    ),
  ).thenAnswer(
    (_) async => testVaultSigner(
      mcpSigningPublication,
      hexBytes(
        ((mcpVectors['keys'] as Map)['vaultSigning']
                as Map)['current']['privateKeyHex']
            as String,
      ),
    ),
  );
  final discovery = MockDiscovery();
  when(() => discovery.list(mcpVaultId)).thenAnswer(
    (_) async => [
      AgentDiscoveryProvisioning(
        agentId: currentAgentId ?? mcpIds['agentId']!,
        recipientKeyVersion: 2,
        status: 'current',
        keySuiteId: 'palladin-xwing-v1',
        publicKey: _agentKey['publicKey'] as String,
        ed25519PublicKey: _agentKey['publicKey'] as String,
      ),
    ],
  );
  return McpGrantService(
    discovery: discovery,
    revoked: revoked ?? MemoryRevisionFloors(),
    remote: remote,
    grants: grants ?? MockGrantsRemote(),
    vaults: vaults,
    keys: keys,
    reader: harness.reader,
  );
}

/// The Member copy of a scope at [packageRevision], for the server `oauth` or
/// `header`.
Map<String, dynamic> sealMcpScope(
  Map<String, Object?> scope, {
  required String grantId,
  required String packageRevision,
  String server = 'oauth',
  Map<String, Object?>? recipient,
  String? expiresAt,
}) =>
    jsonDecode(
          core.mcpSealObject(
            kind: 'mcpGrantScope',
            key: mcpVaultKey(),
            contextJson: jsonEncode({
              ...mcpScope,
              'grantId': grantId,
              'packageRevision': packageRevision,
              'vaultKeyVersion': mcpVaultKeyVersion,
            }),
            documentJson: jsonEncode({
              'scope': scope,
              'recipient': recipient ?? mcpRecipient(),
              'expiresAt': expiresAt,
              'stateKeyVersion': mcpMaterial(server).stateKeyVersion,
            }),
          ),
        )
        as Map<String, dynamic>;

/// One `mcpAccess` row of a grant list.
Map<String, dynamic> mcpGrantJson({
  String? id,
  Map<String, Object?> scope = const {'kind': 'readOnly'},
  String packageRevision = '1',
  String server = 'oauth',
  Map<String, Object?>? approvedRecipient,
  String? expiresAt,
}) {
  final grantId = id ?? mcpIds['grantId']!;
  return {
    'id': grantId,
    'vaultId': mcpVaultId,
    'agentId': mcpIds['agentId'],
    'agentName': 'Wise Owl',
    'agentPublicKey': base64Encode(
      b64urlBytes(_agentKey['publicKey'] as String),
    ),
    'agentKeySuiteId': 'palladin-xwing-v1',
    'recipientAgentKeyVersion': 2,
    'agentAccessEpoch': 2,
    'type': 'mcpAccess',
    'status': 'active',
    'methods': 'call',
    'entryId': mcpEntryId,
    'createdAt': '2026-12-16T11:00:00Z',
    'canRevoke': true,
    'mcpEntryId': mcpEntryId,
    'mcpScopeKind': scope['kind'],
    'packageRevision': packageRevision,
    'memberScope': sealMcpScope(
      scope,
      grantId: grantId,
      packageRevision: packageRevision,
      server: server,
      recipient: approvedRecipient,
      expiresAt: expiresAt,
    ),
  };
}

/// [mcpGrantJson] as a row of `mcp-dependents`.
Map<String, dynamic> mcpDependentJson(
  Map<String, dynamic> grant, {
  bool needsRefresh = true,
}) => {
  'grantId': grant['id'],
  'agentId': grant['agentId'],
  'agentAccessEpoch': grant['agentAccessEpoch'],
  'recipientKeyVersion': grant['recipientAgentKeyVersion'],
  'recipientPublicKey': grant['agentPublicKey'],
  'recipientKeySuiteId': grant['agentKeySuiteId'],
  'mcpEntryId': mcpEntryId,
  'packageRevision': grant['packageRevision'],
  'needsRefresh': needsRefresh,
  'memberScope': grant['memberScope'],
};

/// The automatic policy of the vectors, sealed with the keys of [server].
Map<String, dynamic> sealMcpPolicyFor(String server) =>
    jsonDecode(
          core.mcpSealObject(
            kind: 'mcpToolPolicy',
            key: mcpMaterial(server).policyKey,
            contextJson: jsonEncode({
              ...mcpScope,
              'policyRevision': '1',
              'stateKeyVersion': 1,
            }),
            documentJson: jsonEncode(mcpObject('policy-automatic')['document']),
          ),
        )
        as Map<String, dynamic>;

/// [EntryRevisionFloors] in memory; one instance is one device's storage.
class MemoryRevisionFloors implements EntryRevisionFloors, RevokedMcpGrants {
  final revoked = <String>{};

  @override
  Future<Set<String>> revokedOn(String vaultId, String entryId) async {
    _requireAccount();
    return {
      for (final key in revoked)
        if (key.startsWith('$vaultId:$entryId:')) key.split(':').last,
    };
  }

  @override
  Future<List<(String, String)>> pendingServers() async {
    _requireAccount();
    return {
      for (final key in revoked) (key.split(':')[0], key.split(':')[1]),
    }.toList();
  }

  @override
  Future<void> addRevoked(
    String vaultId,
    String entryId,
    String grantId,
  ) async {
    _requireAccount();
    revoked.add('$vaultId:$entryId:$grantId');
  }

  @override
  Future<void> removeRevoked(
    String vaultId,
    String entryId,
    String grantId,
  ) async {
    _requireAccount();
    revoked.remove('$vaultId:$entryId:$grantId');
  }

  final floors = <String, BigInt>{};

  /// Stands for a session without a stored account id.
  bool accountUnknown = false;

  void _requireAccount() {
    if (accountUnknown) throw StateError('No account');
  }

  @override
  Future<BigInt?> floorOf(String vaultId, String entryId) async {
    _requireAccount();
    return floors['$vaultId:$entryId'];
  }

  /// [raise] to this revision fails.
  String? failRaiseTo;

  @override
  Future<void> raise(String vaultId, Map<String, String> revisions) async {
    _requireAccount();
    if (revisions.values.contains(failRaiseTo)) throw StateError('storage');
    for (final MapEntry(key: entryId, value: revision) in revisions.entries) {
      final key = '$vaultId:$entryId';
      final value = BigInt.parse(revision);
      if ((floors[key] ?? BigInt.zero) < value) floors[key] = value;
    }
  }
}

/// The core in a worker isolate loads the host build, as the test runner does.
class MockCanonical extends Mock implements CanonicalEntryDetailService {}

class MockRevoker extends Mock implements McpSessionRevoker {}

class MockEditSignIn extends Mock implements McpEditSignIn {}

/// Server editing with the keys of the vectors.
McpServerEditing mcpEditing(
  McpReaderHarness harness,
  FakeMcpRemote remote, {
  CanonicalEntryDetailService? canonical,
  McpSessionRevoker? revoker,
  MemoryRevisionFloors? revoked,
  McpEditSignIn? signIn,
}) {
  final floors = revoked ?? MemoryRevisionFloors();
  return McpServerEditing(
    remote: remote,
    reader: harness.reader,
    grants: mcpGrantService(harness, remote, revoked: floors),
    canonical: canonical ?? MockCanonical(),
    floors: harness.floors,
    revoked: floors,
    revoker: revoker ?? MockRevoker(),
    signIn: signIn ?? MockEditSignIn(),
    crypto: hostMcpCrypto,
  );
}

const hostMcpCrypto = McpCryptoService(
  workerInit: core.PalladinCrypto.initForHostTests,
);

class MockDiscovery extends Mock implements AgentDiscoveryRemote {}

/// The Vault Agent message key pair, its private key sealed under the Vault
/// key of the vectors as the API returns it.
final mcpMessageKey = () {
  final key = core
      .generateAgentMessageKeyPair(suiteId: 'palladin-xwing-v1')
      .takePrivateKey();
  final envelope = VaultCryptoService.sealUnderVaultKey(
    organizationId: mcpIds['organizationId']!,
    vaultId: mcpVaultId,
    purpose: EnvelopePurpose.agentMessagePrivateByVk,
    resourceRevision: 1,
    keyVersion: 1,
    memberKeyGeneration: 1,
    vaultKeyVersion: mcpVaultKeyVersion,
    vaultKey: mcpVaultKey(),
    key: key,
  ).cast<String, dynamic>();
  (envelope['descriptor'] as Map)['purpose'] = 'vaultAgentMessagePrivateKey';
  return (
    privateEnvelope: envelope,
    publicKey: VaultRotationCryptoService.agentMessagePublicKey(key),
  );
}();

/// A pending `McpAccess` request as the API returns it: the reason sealed by
/// a fresh Agent key for [grantId], with purposes named, not numbered.
Map<String, dynamic> mcpAccessRequestJson({
  String? grantId,
  Map<String, Object?> scope = const {'kind': 'readWrite'},
  String reason = 'Weekly report',
  String? sealedForGrant,
}) {
  final id = grantId ?? mcpIds['otherId']!;
  final sealed =
      jsonDecode(
            vectors.mcpSealAccessReason(
              reason: reason,
              scopeJson: jsonEncode(scope),
              contextJson: jsonEncode({
                ...mcpScope,
                'grantId': sealedForGrant ?? id,
                'agentId': mcpIds['agentId'],
                'agentMessageKeyVersion': 1,
                'memberKeyGeneration': 1,
              }),
              vaultMessagePublicKey: mcpMessageKey.publicKey,
            ),
          )
          as Map<String, dynamic>;
  final envelope = sealed['envelope'] as Map<String, dynamic>;
  (envelope['descriptor'] as Map)['purpose'] = 'encryptedReason';
  final wrapper = (envelope['wrappedReasonDek'] as Map)['descriptor'] as Map;
  wrapper['purpose'] = 'reasonDek';
  wrapper['recipientKeyKind'] = 'vaultAgentMessage';
  return {
    'id': id,
    'vaultId': mcpVaultId,
    'type': 'mcpAccess',
    'status': 'pending',
    'mcpEntryId': mcpEntryId,
    'agentId': mcpIds['agentId'],
    'agentName': 'Codex',
    'agentAccessEpoch': 2,
    'agentPublicKey': base64Encode(
      b64urlBytes(_agentKey['publicKey'] as String),
    ),
    'agentKeySuiteId': 'palladin-xwing-v1',
    'recipientAgentKeyVersion': 2,
    'encryptedReason': envelope,
    'agentSigningKey': sealed['agentSigningKey'],
  };
}

class MockRotation extends Mock implements McpStateKeyRotation {}
