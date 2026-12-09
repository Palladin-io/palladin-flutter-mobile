import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/approval/data/services/script_execution_package_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'grant_projection_reference.dart';
import 'script_package_reference.dart';

const _cases = 1000;
const _organizationId = '11111111-1111-4111-8111-111111111111';
const _vaultId = '22222222-2222-4222-8222-222222222222';
const _envs = ['DB_HOST', 'DB_USER', 'API_KEY', 'TOKEN', 'PORT'];
const _text = ['a', 'Z', '0', ' ', 'ł', '漢', '😀', '"', r'\', '\n'];

String _string(Random random, {int min = 1, int max = 12}) => List.generate(
  min + random.nextInt(max - min + 1),
  (_) => _text[random.nextInt(_text.length)],
).join();

String _uuid(Random random) {
  final hex = List.generate(32, (_) => random.nextInt(16).toRadixString(16));
  return '${hex.sublist(0, 8).join()}-${hex.sublist(8, 12).join()}-4'
      '${hex.sublist(13, 16).join()}-a${hex.sublist(17, 20).join()}-'
      '${hex.sublist(20).join()}';
}

/// One referenced Entry with every field in its policy and [granted] on grant.
({Uint8List bytes, String field}) _reference(Random random) {
  final isKey = random.nextBool();
  final fields = isKey
      ? ['key.value', 'notes']
      : [
          'credential.username',
          'credential.password',
          'credential.url',
          'notes',
        ];
  final granted = fields[random.nextInt(fields.length)];
  final access = <String, String>{
    'memberLabel': 'never',
    'agentLabel': 'never',
    'description': 'never',
    'icon': 'never',
    'color': 'never',
    'entryType': 'never',
    if (isKey) 'key.value': 'never',
    if (!isKey) ...{
      'credential.username': 'never',
      'credential.password': 'never',
      'credential.url': 'never',
      'credential.urlDomain': 'never',
      'credential.totp': 'never',
    },
    'notes': 'never',
  }..[granted] = 'onGrantValue';
  final bytes = VaultPlaintextCodec.encode(VaultPlaintextKind.memberSecret, {
    'schema': 'palladin.member-secret.v1',
    'entryType': isKey ? 'key' : 'credential',
    'memberLabel': _string(random),
    'agentLabel': null,
    'description': null,
    'icon': null,
    'color': null,
    'discoverable': false,
    'content': isKey
        ? {
            'value': _string(random),
            'notes': _string(random),
            'customFields': const [],
          }
        : {
            'username': _string(random),
            'password': _string(random),
            'url': 'https://${_string(random, max: 3).hashCode.abs()}.example',
            'urlDomain': null,
            'totp': null,
            'notes': _string(random),
            'customFields': const [],
          },
    'agentFieldAccess': access,
  });
  return (bytes: bytes, field: granted);
}

void main() {
  late VaultSigner signer;
  late Uint8List agentSeed;
  late Uint8List agentPublicKey;

  setUpAll(() {
    signer = VaultSigner.generate(
      suites: SignatureSuiteService(),
      keyVersion: 2,
    );
    agentSeed = const XWing().generateSeed();
    agentPublicKey = const XWing().publicKeyFromSeed(agentSeed);
  });

  Map<String, Object?> expected(Map<String, dynamic> package) => {
    for (final field in const [
      'organizationId',
      'vaultId',
      'grantId',
      'agentId',
      'agentAccessEpoch',
      'scriptEntryId',
      'scriptRevision',
      'packageRevision',
      'recipientAgentKeyVersion',
      'vaultSigningKeyVersion',
      'vaultSigningKeyFingerprint',
    ])
      field: package[field],
    'vaultSigningPublication': {
      'signatureSuiteId': signer.publication.signatureSuiteId,
      'keyKind': signer.publication.keyKind,
      'keyVersion': signer.publication.keyVersion,
      'publicKey': signer.publication.publicKey,
    },
  };

  core.OpenedScriptPackage open(Map<String, dynamic> package) =>
      core.scriptOpenPackage(
        packageJson: jsonEncode(package),
        recipientKeySuiteId: WrapperSuite.xwingV1.wireValue,
        recipientPrivateKey: agentSeed,
        expectedJson: jsonEncode(expected(package)),
      );

  test('core packages open identically to the frozen Dart producer', () async {
    final random = Random(6911);
    for (var index = 0; index < _cases; index++) {
      final scriptId = _uuid(random);
      final grantId = _uuid(random);
      final agentId = _uuid(random);
      final count = 1 + random.nextInt(4);
      final refs = <Map<String, Object?>>[];
      final current = <ScriptExecutionPackageEntryInput>[];
      final frozen = <ReferencePackageEntryInput>[];
      final envs = [..._envs]..shuffle(random);
      for (var item = 0; item < count; item++) {
        final entryId = _uuid(random);
        final revision = '${1 + random.nextInt(9)}';
        final reference = _reference(random);
        refs.add(
          ScriptRef(
            env: envs[item],
            vaultId: _vaultId,
            entryId: entryId,
            field: reference.field,
          ).toJson(),
        );
        current.add(
          ScriptExecutionPackageEntryInput(
            entryId: entryId,
            entryRevision: revision,
            encodedMemberSecret: reference.bytes,
          ),
        );
        frozen.add(
          ReferencePackageEntryInput(
            entryId: entryId,
            entryRevision: revision,
            fieldIds: [reference.field],
            encodedGrantPayload: referenceProjectGrantPayload(reference.bytes, {
              reference.field,
            }),
          ),
        );
      }
      final scriptEntry = {
        'organizationId': _organizationId,
        'vaultId': _vaultId,
        'id': scriptId,
        'currentRevision': '${1 + random.nextInt(99)}',
      };
      final scriptPayload = {
        'script': _string(random, max: 40),
        'interpreter': ['bash', 'sh', 'node', 'python'][random.nextInt(4)],
        'refs': refs,
        'execution': ScriptExecutionMetadata(
          description: 'Run ${random.nextInt(1 << 20)} ż漢',
          parameters: [
            if (random.nextBool())
              ScriptParameterDefinition(
                name: 'team_${random.nextInt(9)}',
                description: 'Team',
                type: ScriptParameterType.string,
                required: random.nextBool(),
              ),
          ],
          returnResultToAgent: random.nextBool(),
        ).toJson(),
      };
      final revision = 1 + random.nextInt(50);
      final epoch = 1 + random.nextInt(9);
      final next = await const ScriptExecutionPackageService().seal(
        grantId: grantId,
        packageRevision: revision,
        agentId: agentId,
        agentAccessEpoch: epoch,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientAgentKeyVersion: 3,
        signer: signer,
        scriptEntry: scriptEntry,
        scriptPayload: scriptPayload,
        referencedEntries: current,
      );
      final previous = await const ReferencePackageService().seal(
        grantId: grantId,
        packageRevision: revision,
        agentId: agentId,
        agentAccessEpoch: epoch,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientAgentKeyVersion: 3,
        signer: signer,
        scriptEntry: scriptEntry,
        scriptPayload: scriptPayload,
        referencedEntries: frozen,
      );
      Map<String, dynamic> transport(Map<String, dynamic> package) => {
        for (final item in package.entries)
          if (item.key != 'encodedPackageCiphertext' &&
              item.key != 'producerSignature')
            item.key: item.value,
      };
      expect(transport(next), transport(previous), reason: 'case $index');
      final openedNext = open(next);
      final openedPrevious = open(previous);
      expect(
        jsonDecode(openedNext.bindingAndManifestJson),
        jsonDecode(openedPrevious.bindingAndManifestJson),
        reason: 'case $index',
      );
      expect(
        [
          for (final e in openedNext.entries)
            [e.entryId, e.entryRevision, e.encodedMemberSecret],
        ],
        [
          for (final e in openedPrevious.entries)
            [e.entryId, e.entryRevision, e.encodedMemberSecret],
        ],
        reason: 'case $index',
      );
    }
  });

  test('a field outside the grant policy is never packaged', () async {
    final random = Random(6912);
    for (var index = 0; index < 200; index++) {
      final reference = _reference(random);
      final secret = jsonDecode(utf8.decode(reference.bytes)) as Map;
      final notGranted =
          (secret['agentFieldAccess'] as Map).entries
                  .firstWhere(
                    (item) =>
                        item.value == 'never' &&
                        ('${item.key}'.contains('.') || item.key == 'notes'),
                  )
                  .key
              as String;
      final entryId = _uuid(random);
      Future<Object?> seal() => const ScriptExecutionPackageService().seal(
        grantId: _uuid(random),
        packageRevision: 1,
        agentId: _uuid(random),
        agentAccessEpoch: 1,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientAgentKeyVersion: 3,
        signer: signer,
        scriptEntry: {
          'organizationId': _organizationId,
          'vaultId': _vaultId,
          'id': _uuid(random),
          'currentRevision': '1',
        },
        scriptPayload: {
          'script': 'echo',
          'interpreter': 'bash',
          'refs': [
            ScriptRef(
              env: 'API_KEY',
              vaultId: _vaultId,
              entryId: entryId,
              field: notGranted,
            ).toJson(),
          ],
          'execution': const ScriptExecutionMetadata(
            description: 'Run',
            returnResultToAgent: false,
          ).toJson(),
        },
        referencedEntries: [
          ScriptExecutionPackageEntryInput(
            entryId: entryId,
            entryRevision: '1',
            encodedMemberSecret: reference.bytes,
          ),
        ],
      );
      await expectLater(seal(), throwsFormatException, reason: notGranted);
      expect(
        () => referenceProjectGrantPayload(reference.bytes, {notGranted}),
        throwsFormatException,
      );
    }
  });
}
