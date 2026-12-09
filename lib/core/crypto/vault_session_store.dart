import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'dart:collection';

/// Structural Vault key epoch associated with an unlocked Vault key.
final class VaultKeyEpoch {
  const VaultKeyEpoch({
    required this.vaultKeyVersion,
    required this.vdkVersion,
    required this.agentMessageKeyVersion,
    required this.manifestSigningKeyVersion,
  });
  final int vaultKeyVersion;
  final int vdkVersion;
  final int agentMessageKeyVersion;
  final int manifestSigningKeyVersion;
  bool get isValid =>
      vaultKeyVersion > 0 &&
      vdkVersion > 0 &&
      agentMessageKeyVersion > 0 &&
      manifestSigningKeyVersion > 0;
}

/// Non-secret metadata binding a wrapped VK to its recipient key.
final class MemberVaultKeyWrapperMetadata {
  const MemberVaultKeyWrapperMetadata({
    required this.wrapperSuiteId,
    required this.wrappedKeyVersion,
    required this.memberKeyGeneration,
    required this.recipientKeyVersion,
    required this.recipientFingerprint,
  });
  final String wrapperSuiteId;
  final int wrappedKeyVersion;
  final int memberKeyGeneration;
  final int recipientKeyVersion;
  final String recipientFingerprint;
  bool get isValid =>
      wrapperSuiteId.isNotEmpty &&
      wrappedKeyVersion > 0 &&
      memberKeyGeneration > 0 &&
      recipientKeyVersion > 0 &&
      recipientFingerprint.isNotEmpty;
}

/// Vault key handles owned for the lifetime of an unlocked session.
final class UnlockedVaultSession {
  /// Takes ownership of [vaultKey] and [vaultDiscoveryKey], also when the
  /// material is rejected.
  UnlockedVaultSession({
    required this.organizationId,
    required this.vaultId,
    required core.SecretKeyHandle vaultKey,
    core.SecretKeyHandle? vaultDiscoveryKey,
    required this.epoch,
    required this.memberKeyGeneration,
    required this.wrapper,
  }) : _vaultKey = vaultKey,
       _vaultDiscoveryKey = vaultDiscoveryKey {
    if (organizationId.isEmpty ||
        vaultId.isEmpty ||
        vaultKey.isDisposed ||
        vaultKey.kind != 'vault-key' ||
        (vaultDiscoveryKey != null &&
            (vaultDiscoveryKey.isDisposed ||
                vaultDiscoveryKey.kind != 'vault-discovery-key')) ||
        !epoch.isValid ||
        memberKeyGeneration <= 0 ||
        !wrapper.isValid ||
        wrapper.wrappedKeyVersion != epoch.vaultKeyVersion ||
        wrapper.memberKeyGeneration != memberKeyGeneration) {
      dispose();
      throw ArgumentError('Invalid unlocked Vault session material.');
    }
  }
  final String organizationId;
  final String vaultId;
  final VaultKeyEpoch epoch;
  final int memberKeyGeneration;
  final MemberVaultKeyWrapperMetadata wrapper;
  final core.SecretKeyHandle _vaultKey;
  final core.SecretKeyHandle? _vaultDiscoveryKey;
  bool _disposed = false;

  /// Borrowed: valid until the session is replaced or disposed; never
  /// dispose it.
  core.SecretKeyHandle vaultKey() {
    if (_disposed) throw StateError('Vault session has been disposed.');
    return _vaultKey;
  }

  /// Borrowed like [vaultKey].
  core.SecretKeyHandle vaultDiscoveryKey() {
    if (_disposed) throw StateError('Vault session has been disposed.');
    final value = _vaultDiscoveryKey;
    if (value == null) {
      throw StateError('Vault discovery key is not unlocked.');
    }
    return value;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _vaultKey.dispose();
    _vaultDiscoveryKey?.dispose();
  }
}

/// Process-memory-only registry for unlocked Vault sessions.
final class VaultSessionStore {
  final Map<String, UnlockedVaultSession> _sessions = {};
  // Borrowed from AuthBloc, which owns and disposes the session Member key.
  core.SecretKeyHandle? _memberPrivateKey;
  int _memberKeySessionGeneration = 0;

  /// Monotonic guard for async work derived from the in-memory Member key.
  int get memberKeySessionGeneration => _memberKeySessionGeneration;

  void setMemberPrivateKey(core.SecretKeyHandle value) {
    if (value.kind != 'account-private-key' &&
        value.kind != 'member-private-key') {
      throw ArgumentError('Invalid member private key.');
    }
    _memberPrivateKey = value;
    _memberKeySessionGeneration++;
  }

  core.SecretKeyHandle memberPrivateKey() {
    final value = _memberPrivateKey;
    if (value == null) throw StateError('Member key is not unlocked.');
    return value;
  }

  UnmodifiableListView<String> get unlockedVaultIds =>
      UnmodifiableListView(_sessions.keys);
  bool contains(String vaultId) => _sessions.containsKey(vaultId);

  /// The borrowed Vault key of an unlocked Vault; never dispose it.
  core.SecretKeyHandle vaultKey({
    required String organizationId,
    required String vaultId,
  }) => _scoped(organizationId, vaultId).vaultKey();

  /// The borrowed Vault Discovery key of an unlocked Vault; never dispose it.
  core.SecretKeyHandle vaultDiscoveryKey({
    required String organizationId,
    required String vaultId,
  }) => _scoped(organizationId, vaultId).vaultDiscoveryKey();

  UnlockedVaultSession _scoped(String organizationId, String vaultId) {
    final session = _sessions[vaultId];
    if (session == null || session.organizationId != organizationId) {
      throw StateError('Vault is not unlocked for this organization.');
    }
    return session;
  }

  UnlockedVaultSession session(String vaultId) {
    final value = _sessions[vaultId];
    if (value == null) throw StateError('Vault is not unlocked.');
    return value;
  }

  /// Takes ownership of the key handles and disposes the session it replaces.
  void install({
    required String organizationId,
    required String vaultId,
    required core.SecretKeyHandle vaultKey,
    core.SecretKeyHandle? vaultDiscoveryKey,
    required VaultKeyEpoch epoch,
    required int memberKeyGeneration,
    required MemberVaultKeyWrapperMetadata wrapper,
  }) {
    final candidate = UnlockedVaultSession(
      organizationId: organizationId,
      vaultId: vaultId,
      vaultKey: vaultKey,
      vaultDiscoveryKey: vaultDiscoveryKey,
      epoch: epoch,
      memberKeyGeneration: memberKeyGeneration,
      wrapper: wrapper,
    );
    final previous = _sessions[vaultId];
    _sessions[vaultId] = candidate;
    previous?.dispose();
  }

  void remove(String vaultId) => _sessions.remove(vaultId)?.dispose();
  void clear() {
    _memberKeySessionGeneration++;
    final sessions = _sessions.values.toList(growable: false);
    _sessions.clear();
    for (final session in sessions) {
      session.dispose();
    }
    _memberPrivateKey = null;
  }
}
