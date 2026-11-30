/// Key-protection tier the Agent runtime declared at pairing. Informational:
/// the owner decides what to grant; the client never restricts by it.
enum AgentKeyProtection {
  hardened,
  convenience;

  /// Unknown or absent values stay `null` so additive backend states never
  /// break a list.
  static AgentKeyProtection? fromWire(Object? value) => switch (value) {
    'hardened' => AgentKeyProtection.hardened,
    'convenience' => AgentKeyProtection.convenience,
    _ => null,
  };
}
