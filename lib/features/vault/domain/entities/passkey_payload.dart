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
