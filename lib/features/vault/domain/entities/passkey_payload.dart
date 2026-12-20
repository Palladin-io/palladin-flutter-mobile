import 'vault_plaintext.dart';

/// Signature algorithm of a stored passkey, by COSE identifier.
enum PasskeySignature {
  mlDsa65(-49, 'ML-DSA-65', postQuantum: true),
  es256(-7, 'ES256', postQuantum: false);

  const PasskeySignature(this.cose, this.label, {required this.postQuantum});

  final int cose;
  final String label;
  final bool postQuantum;

  static PasskeySignature? fromCose(Object? value) =>
      values.where((signature) => signature.cose == value).firstOrNull;
}

/// The fields of a decrypted passkey the app shows. Lives only in memory.
class PasskeyPayload {
  PasskeyPayload.fromJson(Map<String, dynamic> json)
    : rpId = (json['rpId'] as String?) ?? '',
      username = (json['username'] as String?) ?? '',
      signature = PasskeySignature.fromCose(json['algorithm']),
      privateKey = (json['privateKey'] as String?) ?? '',
      createdAt = DateTime.tryParse((json['createdAt'] as String?) ?? '');

  /// WebAuthn relying party; immutable after registration.
  final String rpId;
  final String username;
  final PasskeySignature? signature;

  /// Base64url PKCS#8 encoding, as stored.
  final String privateKey;

  /// Null for a passkey imported without its registration time.
  final DateTime? createdAt;

  /// Only the notes of a passkey are editable; everything else is kept as is.
  static Map<String, dynamic> withNotes(
    Map<String, dynamic> payload,
    String notes,
  ) {
    final trimmed = notes.trim();
    return {...payload, 'notes': trimmed.isEmpty ? null : trimmed};
  }
}

/// The MemberSecret of a passkey a registration or an import stores. The
/// Agent policy is the vector policy of the crypto contract: the runtime uses
/// a passkey, an agent never reads its key.
MemberSecret passkeyMemberSecret({
  required String label,
  required Map<String, Object?> content,
}) {
  final values = Map<String, Object?>.of(content)..remove('customFields');
  values.putIfAbsent('notes', () => null);
  return MemberSecret(
    entryType: VaultEntryType.passkey,
    memberLabel: label,
    agentLabel: label,
    description: null,
    icon: null,
    color: null,
    discoverable: true,
    content: PasskeySecretContent(values: values, customFields: const []),
    agentFieldAccess: {
      'memberLabel': AgentFieldAccess.never,
      'agentLabel': AgentFieldAccess.discovery,
      'description': AgentFieldAccess.never,
      'icon': AgentFieldAccess.never,
      'color': AgentFieldAccess.never,
      'entryType': AgentFieldAccess.discovery,
      'passkey.credentialId': AgentFieldAccess.onGrantRuntime,
      'passkey.rpId': AgentFieldAccess.discovery,
      'passkey.rpName': AgentFieldAccess.onGrantRuntime,
      'passkey.userHandle': AgentFieldAccess.onGrantRuntime,
      'passkey.username': AgentFieldAccess.discovery,
      'passkey.userDisplayName': AgentFieldAccess.onGrantRuntime,
      'passkey.algorithm': AgentFieldAccess.onGrantRuntime,
      'passkey.privateKey': AgentFieldAccess.onGrantRuntime,
      'passkey.createdAt': AgentFieldAccess.onGrantRuntime,
      'notes': AgentFieldAccess.never,
      if (values.containsKey('fido2Extensions'))
        'passkey.fido2Extensions': AgentFieldAccess.never,
    },
  );
}

/// Drops the copied passkey content, including its private key, from a
/// MemberSecret built by [passkeyMemberSecret] once it has been sealed.
void clearPasskeySecret(MemberSecret? secret) {
  final content = secret?.content;
  if (content is PasskeySecretContent) content.values.clear();
}
