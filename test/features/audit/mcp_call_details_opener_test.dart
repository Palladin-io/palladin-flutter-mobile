import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/audit/data/models/audit_log_model.dart';
import 'package:mobile_palladin/features/audit/data/services/mcp_call_details_opener.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/domain/entities/mcp_call_details.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../support/vector_helpers.dart';

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

const _suite = 'palladin-xwing-v1';
const _org = '0194b2c8-0000-7000-8000-000000000001';
const _vault = '0194b2c8-0000-7000-8000-000000000002';
const _entry = '0194b2c8-0000-7000-8000-000000000003';
const _grant = '0194b2c8-0000-7000-8000-000000000004';
const _agent = '0194b2c8-0000-7000-8000-000000000005';
const _event = '0194b2c8-0000-7000-8000-000000000006';
const _other = '0194b2c8-0000-7000-8000-0000000000ff';
const _toolRef = 'AAECAwQFBgcICQoLDA0ODw';

void main() {
  late _Vaults vaults;
  late _Grants grants;
  late _Keys keys;
  late VaultSessionStore session;
  late core.SecretKeyHandle vaultKey;
  late Map<String, dynamic> sealed;

  setUpAll(() => registerFallbackValue(<String, dynamic>{}));

  void grantFor({required String agentId}) =>
      when(() => grants.getGrant(_vault, _grant)).thenAnswer(
        (_) async => GrantModel(
          id: _grant,
          vaultId: _vault,
          agentId: agentId,
          status: 'active',
          type: GrantScope.granular,
          createdAt: '2026-12-29T10:00:00Z',
          entryId: _entry,
          agentSigningKey: SigningKeyPublication.fromJson(
            Map<String, Object?>.from(sealed['agentSigningKey'] as Map),
          ),
        ),
      );

  setUp(() {
    vaultKey = testVaultKey();
    final message = core.generateAgentMessageKeyPair(suiteId: _suite);
    final privateEnvelope = jsonDecode(
      core.sealVaultDerivedKey(
        vaultKey: vaultKey,
        descriptorJson: jsonEncode({
          'protocolVersion': 2,
          'cryptoSuiteId': 'palladin-vault-xchacha-v1',
          'purpose': 3,
          'scope': {'organizationId': _org, 'vaultId': _vault},
          'resourceRevision': '1',
          'keyVersion': 4,
          'memberKeyGeneration': 1,
          'binding': {'wrappingVaultKeyVersion': 1},
        }),
        key: message.takePrivateKey(),
      ),
    );
    sealed = jsonDecode(
      vectors.mcpSealCallDetails(
        tool: 'exec',
        argumentsJson: jsonEncode({'command': 'posthog query run'}),
        contextJson: jsonEncode({
          'organizationId': _org,
          'vaultId': _vault,
          'entryId': _entry,
          'grantId': _grant,
          'agentId': _agent,
          'eventId': _event,
          'toolRef': _toolRef,
          'memberKeyGeneration': 1,
          'agentMessageKeyVersion': 4,
        }),
        vaultMessagePublicKey: message.publicKey,
      ),
    );

    vaults = _Vaults();
    grants = _Grants();
    keys = _Keys();
    session = VaultSessionStore()
      ..setMemberPrivateKey(testSessionMemberKey(organizationId: _org));
    when(() => vaults.getEncryptedVault(_vault)).thenAnswer(
      (_) async => {
        'organizationId': _org,
        'memberVaultKey': <String, dynamic>{},
        'vaultPrivateKeys': [privateEnvelope],
        'vaultAgentMessageKeySuiteId': _suite,
      },
    );
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        memberKeyVersion: 1,
        expectedOrganizationId: _org,
        expectedVaultId: _vault,
      ),
    ).thenAnswer((_) async => vaultKey);
    grantFor(agentId: _agent);
  });

  AuditLogEntry row({
    String id = 'log-1',
    String eventType = 'mcp.tool-called',
    String entryId = _entry,
    String eventId = _event,
    String toolRef = _toolRef,
    bool withEnvelope = true,
  }) => AuditLogModel.fromJson({
    'id': id,
    'eventType': eventType,
    'actorType': 2,
    'result': 1,
    'agentId': _agent,
    'vaultId': _vault,
    'entryId': entryId,
    'metadata': {'grantId': _grant, 'eventId': eventId, 'toolRef': toolRef},
    'occurredAt': '2026-12-29T10:00:00Z',
    'createdAt': '2026-12-29T10:00:01Z',
    'encryptedDetails': withEnvelope
        ? jsonDecode(jsonEncode(sealed['envelope']))
        : null,
  }).toEntity();

  McpCallDetailsOpener opener() => McpCallDetailsOpener(
    vaults: vaults,
    grants: grants,
    keys: keys,
    session: session,
  );

  test('opens the tool and arguments bound to their audit row', () async {
    final details = await opener().open([
      row(),
      row(id: 'failed', eventType: 'mcp.tool-failed'),
      row(id: 'plain', withEnvelope: false),
    ]);

    expect(details.keys, unorderedEquals(['log-1', 'failed']));
    final opened = details['log-1']! as OpenedMcpCallDetails;
    expect(opened.tool, 'exec');
    expect(opened.arguments, '{\n  "command": "posthog query run"\n}');
    expect(opened.truncated, isFalse);
    expect(vaultKey.isDisposed, isTrue);
  });

  test('an envelope moved to another row is unavailable', () async {
    final details = await opener().open([
      row(id: 'entry', entryId: _other),
      row(id: 'event', eventId: _other),
      row(id: 'tool', toolRef: 'DwAAAAAAAAAAAAAAAAAAAA'),
    ]);

    expect(details.values, everyElement(isA<UnavailableMcpCallDetails>()));
    expect(details, hasLength(3));
  });

  test('a grant of another Agent never supplies the signing key', () async {
    grantFor(agentId: _other);

    final details = await opener().open([row()]);

    expect(details['log-1'], isA<UnavailableMcpCallDetails>());
  });

  test('a row outside the scoped Vault is not opened', () async {
    final details = await opener().open([row()], scopedVaultId: _other);

    expect(details['log-1'], isA<UnavailableMcpCallDetails>());
    verifyNever(() => vaults.getEncryptedVault(any()));
  });

  test('a lock during opening discards the projection', () async {
    when(() => grants.getGrant(_vault, _grant)).thenAnswer((_) async {
      session.setMemberPrivateKey(testSessionMemberKey(organizationId: _org));
      throw StateError('locked');
    });

    expect(await opener().open([row()]), isEmpty);
  });
}
