import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../../vault/data/services/vault_protocol/vault_signing_key.dart';
import '../../../vault/domain/entities/entry_entity.dart';

/// One referenced Entry: its exact opened MemberSecret bytes. The caller
/// owns and wipes [encodedMemberSecret].
final class ScriptExecutionPackageEntryInput {
  const ScriptExecutionPackageEntryInput({
    required this.entryId,
    required this.entryRevision,
    required this.encodedMemberSecret,
  });

  final String entryId;
  final String entryRevision;
  final Uint8List encodedMemberSecret;
}

/// Seals script-execution v1 packages through the shared core: the core
/// projects each referenced field, binds, encrypts, wraps and signs.
class ScriptExecutionPackageService {
  const ScriptExecutionPackageService({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  static const int contractVersion = 1;

  Future<Map<String, dynamic>> seal({
    required String grantId,
    required int packageRevision,
    required String agentId,
    required int agentAccessEpoch,
    required Uint8List agentPublicKey,
    required WrapperSuite agentKeySuite,
    required int recipientAgentKeyVersion,
    required VaultSigner signer,
    required Map<String, dynamic> scriptEntry,
    required Map<String, dynamic> scriptPayload,
    required List<ScriptExecutionPackageEntryInput> referencedEntries,
  }) async {
    if (packageRevision <= 0 ||
        agentAccessEpoch <= 0 ||
        recipientAgentKeyVersion <= 0 ||
        agentPublicKey.length != agentKeySuite.publicKeyBytes ||
        referencedEntries.length > 64) {
      throw const FormatException('Invalid Script package context');
    }
    final organizationId = scriptEntry['organizationId'] as String;
    final vaultId = scriptEntry['vaultId'] as String;
    final scriptEntryId = scriptEntry['id'] as String;
    final scriptRevision = scriptEntry['currentRevision'] as String;
    final executionRaw = scriptPayload['execution'];
    if (executionRaw is! Map) {
      throw const FormatException('Missing Script execution metadata');
    }
    final execution = ScriptExecutionMetadata.fromJson(
      Map<String, dynamic>.from(executionRaw),
    );
    final rawRefs = scriptPayload['refs'];
    if (scriptPayload.containsKey('refs') && rawRefs is! List) {
      throw const FormatException('Malformed Script references');
    }
    final refs = <ScriptRef>[];
    for (final rawRef in rawRefs as List? ?? const <Object?>[]) {
      if (rawRef is! Map) {
        throw const FormatException('Malformed Script reference');
      }
      refs.add(ScriptRef.fromJson(Map<String, dynamic>.from(rawRef)));
    }
    _validateReferences(refs, vaultId, scriptEntryId);

    final snapshotsById = <String, ScriptExecutionPackageEntryInput>{
      for (final entry in referencedEntries) entry.entryId: entry,
    };
    if (snapshotsById.length != referencedEntries.length ||
        refs.any((ref) => !snapshotsById.containsKey(ref.entryId)) ||
        snapshotsById.keys.any(
          (id) => refs.every((reference) => reference.entryId != id),
        )) {
      throw const FormatException('Incomplete Script package references');
    }

    final manifestReferences =
        refs.map((ref) {
          final target = snapshotsById[ref.entryId]!;
          return <String, Object?>{
            'env': ref.env,
            'vaultId': vaultId,
            'entryId': ref.entryId,
            'fieldId': ref.field,
            'entryRevision': target.entryRevision,
          };
        }).toList()..sort(
          (left, right) => _referenceKey(left).compareTo(_referenceKey(right)),
        );
    final parameters =
        execution.parameters
            .map((value) => <String, Object?>{...value.toJson()})
            .toList()
          ..sort(
            (left, right) =>
                (left['name'] as String).compareTo(right['name'] as String),
          );
    final manifest = <String, Object?>{
      'schema': 'palladin.script-execution-manifest.v1',
      'contractVersion': contractVersion,
      'organizationId': organizationId,
      'agentId': agentId,
      'agentAccessEpoch': agentAccessEpoch,
      'vaultId': vaultId,
      'scriptEntryId': scriptEntryId,
      'scriptRevision': scriptRevision,
      'description': execution.description.trim(),
      'parameters': parameters,
      'returnResultToAgent': execution.returnResultToAgent,
      'interpreter': scriptPayload['interpreter'] as String,
      'scriptSource': scriptPayload['script'] as String,
      'references': manifestReferences,
    };

    if (!agentKeySuite.canSeal) throw const KeyMigrationPendingException();
    final publication = signer.publication;
    final signingKey = signer.privateKeyCopy();
    try {
      final package = core.scriptSealPackage(
        manifestJson: jsonEncode(manifest),
        context: core.ScriptPackageContext(
          grantId: grantId,
          packageRevision: '$packageRevision',
          recipientAgentKeyVersion: recipientAgentKeyVersion,
          recipientKeySuiteId: agentKeySuite.wireValue,
          vaultSigningKeyVersion: signer.keyVersion,
          vaultSigningPublicationJson: jsonEncode({
            'signatureSuiteId': publication.signatureSuiteId,
            'keyKind': publication.keyKind,
            'keyVersion': publication.keyVersion,
            'publicKey': publication.publicKey,
          }),
          nowMs: _now().millisecondsSinceEpoch.toDouble(),
          canonicalReferences: true,
        ),
        recipientPublicKey: agentPublicKey,
        vaultSigningPrivateKey: signingKey,
        referenced: [
          for (final entry in referencedEntries)
            core.ScriptReferenceSecret(
              entryId: entry.entryId,
              entryRevision: entry.entryRevision,
              encodedMemberSecret: entry.encodedMemberSecret,
            ),
        ],
      );
      return Map<String, dynamic>.from(jsonDecode(package) as Map);
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    } finally {
      signingKey.fillRange(0, signingKey.length, 0);
    }
  }

  void _validateReferences(
    List<ScriptRef> refs,
    String vaultId,
    String scriptEntryId,
  ) {
    if (refs.length > 64) {
      throw const FormatException('Too many Script references');
    }
    final names = <String>{};
    for (final ref in refs) {
      if (ref.vaultId != vaultId ||
          ref.entryId == scriptEntryId ||
          !isScriptReferenceFieldId(ref.field) ||
          !isAllowedScriptReferenceEnvironment(ref.env) ||
          !names.add(ref.env.toUpperCase())) {
        throw const FormatException('Invalid Script reference');
      }
    }
  }

  String _referenceKey(Map<String, Object?> value) =>
      '${value['env']}\u0000${value['entryId']}\u0000${value['fieldId']}';
}
