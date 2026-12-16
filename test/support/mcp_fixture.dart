import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/mcp/data/datasources/mcp_remote_datasource.dart';
import 'package:mobile_palladin/features/mcp/data/models/mcp_server_model.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_entry_reader.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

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
  McpReaderHarness({String server = 'oauth'}) {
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
      indexUpdates: index.updates.stream,
    );
    index
      ..put(mcpEntryId, EntryType.mcp, '3')
      ..put(mcpKeyEntryId, EntryType.key, '5');
  }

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
  final catalogs = <Map<String, Object?>>[];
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
            'mcpToolPolicy' || 'mcpGrantScope' => material.policyKey,
            _ => material.catalogKey,
          },
          contextJson: jsonEncode({...mcpScope, ...context}),
          envelopeJson: jsonEncode(envelope),
        ),
      )
      as Map<String, dynamic>;
}
