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

/// Plaintext payload for a passkey Entry. Lives only in memory.
class PasskeyPayload {
  const PasskeyPayload({
    required this.rpId,
    required this.username,
    required this.signature,
    required this.privateKey,
    this.notes,
  });

  /// WebAuthn relying party; immutable after registration.
  final String rpId;
  final String username;
  final PasskeySignature? signature;
  final String privateKey;
  final String? notes;

  Map<String, dynamic> toJson() => {
    'v': 2,
    'type': 'PASSKEY',
    'rpId': rpId,
    'username': username,
    'algorithm': signature?.cose,
    'privateKey': privateKey,
    if (notes != null) 'notes': notes,
  };

  factory PasskeyPayload.fromJson(Map<String, dynamic> json) => PasskeyPayload(
    rpId: (json['rpId'] as String?) ?? '',
    username: (json['username'] as String?) ?? '',
    signature: PasskeySignature.fromCose(json['algorithm']),
    privateKey: (json['privateKey'] as String?) ?? '',
    notes: json['notes'] as String?,
  );

  /// Only the notes of a passkey are editable; everything else is kept as is.
  static Map<String, dynamic> withNotes(
    Map<String, dynamic> payload,
    String notes,
  ) {
    final next = Map<String, dynamic>.from(payload)..remove('notes');
    final trimmed = notes.trim();
    if (trimmed.isNotEmpty) next['notes'] = trimmed;
    return next;
  }
}
