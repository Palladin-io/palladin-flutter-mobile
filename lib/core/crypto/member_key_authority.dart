import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// Authenticated organization and Member key version of an unlocked Member
/// private key. Wrapper descriptors are validated against these values; they
/// are never taken from the wrapper being opened.
final class MemberKeyAuthority {
  const MemberKeyAuthority._({
    required this.organizationId,
    required this.keyVersion,
  });

  final String organizationId;
  final int keyVersion;

  static final Expando<MemberKeyAuthority> _bound = Expando(
    'MemberKeyAuthority',
  );

  /// Binds the session authority to [privateKey] when the session installs
  /// it. A handle cannot be rebound to a different authority.
  static void bind(
    core.SecretKeyHandle privateKey, {
    required String organizationId,
    required int keyVersion,
  }) {
    if (privateKey.kind != 'member-private-key' ||
        organizationId.isEmpty ||
        keyVersion < 1) {
      throw ArgumentError('Invalid Member key authority.');
    }
    final existing = _bound[privateKey];
    if (existing != null) {
      if (existing.organizationId != organizationId ||
          existing.keyVersion != keyVersion) {
        throw StateError('Member key authority changed.');
      }
      return;
    }
    _bound[privateKey] = MemberKeyAuthority._(
      organizationId: organizationId,
      keyVersion: keyVersion,
    );
  }

  /// The authority bound to [privateKey]; throws when the session that
  /// installed it had no authenticated Member key version.
  static MemberKeyAuthority of(core.SecretKeyHandle privateKey) {
    final value = _bound[privateKey];
    if (value == null) throw StateError('Member key authority is unknown.');
    return value;
  }
}
