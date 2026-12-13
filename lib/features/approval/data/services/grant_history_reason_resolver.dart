import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../../../core/crypto/signature/signature_suite.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../grants/data/models/grant_model.dart';
import '../../../grants/data/services/grant_reason_resolver.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
import '../../../vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import '../../../vault/data/services/vault_rotation_crypto_service.dart';
import '../../domain/entities/encrypted_reason.dart';
import '../models/encrypted_reason_model.dart';
import 'encrypted_reason_crypto_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

/// Zero-knowledge implementation backed by the authenticated Vault protocol.
final class LocalGrantReasonResolver extends GrantReasonResolver {
  LocalGrantReasonResolver({
    required VaultRemoteDatasource vaults,
    required this._keys,
    EncryptedReasonCrypto? reasonCrypto,
    Future<String> Function(
      core.SecretKeyHandle privateKey,
      WrapperSuite suite,
    )?
    messageKeyFingerprint,
  }) : _readVault = vaults.getEncryptedVault,
       _reasonCrypto = reasonCrypto ?? EncryptedReasonCryptoService(),
       _messageKeyFingerprint =
           messageKeyFingerprint ?? _deriveMessageKeyFingerprint;

  final Future<Map<String, dynamic>> Function(String) _readVault;
  final VaultRotationCryptoService _keys;
  final EncryptedReasonCrypto _reasonCrypto;
  final Future<String> Function(
    core.SecretKeyHandle privateKey,
    WrapperSuite suite,
  )
  _messageKeyFingerprint;

  LocalGrantReasonResolver._withReads(
    this._keys,
    this._reasonCrypto,
    this._messageKeyFingerprint,
    this._readVault,
  );

  @override
  Future<T> withSharedReads<T>(
    Future<T> Function(GrantReasonResolver) operation,
  ) async {
    final vaults = <String, Future<Map<String, dynamic>>>{};
    var active = true;
    try {
      return await operation(
        LocalGrantReasonResolver._withReads(
          _keys,
          _reasonCrypto,
          _messageKeyFingerprint,
          (id) {
            if (!active) {
              throw StateError('Grant presentation read scope closed');
            }
            return vaults[id] ??= _readVault(id);
          },
        ),
      );
    } finally {
      active = false;
      vaults.clear();
    }
  }

  @override
  Future<Map<String, String>> resolve({
    required List<GrantModel> grants,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final contexts = <String, _VaultReasonContext>{};
    final output = <String, String>{};
    try {
      for (final grant in grants) {
        final encryptedReasonJson = grant.encryptedReason;
        if (encryptedReasonJson == null ||
            grant.reason?.trim().isNotEmpty == true) {
          continue;
        }
        try {
          final encryptedReason = EncryptedReasonModel.fromJson(
            encryptedReasonJson,
          );
          _validateParent(grant, encryptedReason);
          final context = contexts[grant.vaultId] ??= await _openVaultContext(
            grant.vaultId,
            memberPrivateKey,
          );
          if (context.organizationId != encryptedReason.organizationId) {
            throw const FormatException(
              'Encrypted reason organization mismatch',
            );
          }
          output[grant.id] = await _openReason(
            encryptedReason,
            _reasonSigningKey(grant, encryptedReason),
            context,
          );
        } catch (error) {
          // Exception messages and request identifiers are intentionally not
          // logged: parser/crypto failures can retain attacker-controlled data.
          AppLogger.w(
            'Grants',
            'Encrypted reason resolution failed (${error.runtimeType})',
          );
        }
      }
      return output;
    } finally {
      for (final context in contexts.values) {
        context.dispose();
      }
    }
  }

  Future<_VaultReasonContext> _openVaultContext(
    String vaultId,
    core.SecretKeyHandle memberPrivateKey,
  ) async {
    core.SecretKeyHandle? vaultKey;
    try {
      final vault = await _readVault(vaultId);
      final memberVaultKey = vault['memberVaultKey'];
      if (memberVaultKey is! Map || vault['organizationId'] is! String) {
        throw const FormatException('Malformed encrypted Vault');
      }
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        Map<String, dynamic>.from(memberVaultKey),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: vaultId,
      );
      final context = _VaultReasonContext(
        organizationId: member.organizationId,
        vault: vault,
        vaultKey: vaultKey,
      );
      vaultKey = null;
      return context;
    } finally {
      vaultKey?.dispose();
    }
  }

  /// The grant's current publication verifies every hybrid reason and, while
  /// it is still Ed25519, every frozen one. Absent publication refuses.
  SigningKeyPublication _reasonSigningKey(
    GrantModel grant,
    EncryptedReason reason,
  ) {
    final current = grant.agentSigningKey;
    if (current == null) {
      throw const FormatException('Agent signing key unavailable');
    }
    if (reason.signatureSuiteId != null ||
        current.signatureSuiteId == SignatureSuiteIds.ed25519) {
      return current;
    }
    // Read-only display: a frozen reason accepted before the Agent's hybrid
    // rotation stays readable with its Ed25519 key. Approval never does this.
    final legacyKey = grant.agentSigningPublicKey;
    if (legacyKey == null || grant.agentSigningKeyVersion != 1) {
      throw const FormatException('Agent Ed25519 signing key unavailable');
    }
    return SigningKeyPublication(
      signatureSuiteId: SignatureSuiteIds.ed25519,
      keyKind: SigningKeyKinds.agentSigning,
      keyVersion: 1,
      publicKey: VaultProtocolBytes.base64UrlEncode(
        VaultProtocolBytes.base64Decode(legacyKey, maximumBytes: 32),
      ),
    );
  }

  Future<String> _openReason(
    EncryptedReason reason,
    SigningKeyPublication agentSigningKey,
    _VaultReasonContext context,
  ) async {
    core.SecretKeyHandle? reasonKey;
    Uint8List? plaintext;
    try {
      final messageKey = await _messageKey(reason, context);
      reasonKey = await _reasonCrypto.verifyAndOpenKey(
        reason: reason,
        messageKeySuite: messageKey.suite,
        agentSigningKey: agentSigningKey,
        recipientPrivateKey: messageKey.privateKey,
      );
      plaintext = await _reasonCrypto.decrypt(
        reason: reason,
        messageKeySuite: messageKey.suite,
        reasonKey: reasonKey,
      );
      final decoded = jsonDecode(utf8.decode(plaintext, allowMalformed: false));
      if (decoded is! Map ||
          decoded.length != 1 ||
          decoded['reason'] is! String) {
        throw const FormatException('Malformed encrypted reason');
      }
      final text = (decoded['reason'] as String).trim();
      if (text.isEmpty || utf8.encode(text).length > 4096) {
        throw const FormatException('Invalid encrypted reason');
      }
      return text;
    } finally {
      reasonKey?.dispose();
      plaintext?.fillRange(0, plaintext.length, 0);
    }
  }

  Future<_MessageKey> _messageKey(
    EncryptedReason reason,
    _VaultReasonContext context,
  ) async {
    final cached = context.messageKeys[reason.agentMessageKeyVersion];
    if (cached != null) {
      if (cached.fingerprint != reason.recipientAgentMessageKeyFingerprint) {
        throw const FormatException('Encrypted reason recipient mismatch');
      }
      return cached;
    }
    core.SecretKeyHandle? privateKey;
    try {
      final envelope = VaultRotationCryptoService.requirePrivateKeyEnvelope(
        envelopes: context.vault['vaultPrivateKeys'],
        purpose: 'vaultAgentMessagePrivateKey',
        keyVersion: reason.agentMessageKeyVersion,
      );
      final opened = privateKey = await _keys
          .openCanonicalAgentMessagePrivateKey(
            envelope,
            context.vaultKey,
            organizationId: context.organizationId,
            vaultId: reason.vaultId,
            expectedKeyVersion: reason.agentMessageKeyVersion,
          );
      const suite = WrapperSuite.active;
      if (await _messageKeyFingerprint(opened, suite) !=
          reason.recipientAgentMessageKeyFingerprint) {
        throw const FormatException('Encrypted reason recipient mismatch');
      }
      final fingerprint = reason.recipientAgentMessageKeyFingerprint;
      final result = _MessageKey(
        privateKey: opened,
        fingerprint: fingerprint,
        suite: suite,
      );
      context.messageKeys[reason.agentMessageKeyVersion] = result;
      privateKey = null;
      return result;
    } finally {
      privateKey?.dispose();
    }
  }

  static Future<String> _deriveMessageKeyFingerprint(
    core.SecretKeyHandle privateKey,
    WrapperSuite suite,
  ) async {
    final publicKey = VaultRotationCryptoService.agentMessagePublicKey(
      privateKey,
    );
    try {
      return VaultProtocolBytes.base64UrlEncode(
        recipientFingerprint(
          suite,
          RecipientKeyKind.vaultAgentMessage.id,
          publicKey,
        ),
      );
    } finally {
      publicKey.fillRange(0, publicKey.length, 0);
    }
  }

  void _validateParent(GrantModel grant, EncryptedReason reason) {
    if (grant.agentId == null ||
        grant.entryId == null ||
        reason.vaultId != grant.vaultId ||
        reason.entryId != grant.entryId ||
        reason.grantRequestId != grant.id ||
        reason.agentId != grant.agentId ||
        reason.descriptor['protocolVersion'] != 2 ||
        !const {'encryptedReason', 9}.contains(reason.descriptor['purpose']) ||
        reason.requestedMethods != _methodMask(grant.methods)) {
      throw const FormatException('Encrypted reason scope mismatch');
    }
  }

  int _methodMask(String? value) {
    var result = 0;
    for (final method in parseGrantMethods(value)) {
      result |= switch (method) {
        GrantMethod.get => 1,
        GrantMethod.exec => 2,
        GrantMethod.inject => 4,
      };
    }
    return result;
  }
}

final class _VaultReasonContext {
  _VaultReasonContext({
    required this.organizationId,
    required this.vault,
    required this.vaultKey,
  });

  final String organizationId;
  final Map<String, dynamic> vault;
  final core.SecretKeyHandle vaultKey;
  final Map<int, _MessageKey> messageKeys = {};

  void dispose() {
    vaultKey.dispose();
    for (final key in messageKeys.values) {
      key.dispose();
    }
    messageKeys.clear();
  }
}

final class _MessageKey {
  const _MessageKey({
    required this.privateKey,
    required this.fingerprint,
    required this.suite,
  });

  final core.SecretKeyHandle privateKey;
  final String fingerprint;
  final WrapperSuite suite;

  void dispose() => privateKey.dispose();
}
