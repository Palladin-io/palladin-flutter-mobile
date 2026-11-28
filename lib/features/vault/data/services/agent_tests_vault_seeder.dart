import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../../domain/entities/custom_field.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/member_index_entry.dart';
import '../../domain/entities/totp_config.dart';
import '../../domain/entities/vault_entity.dart';
import 'agent_test_derivations.dart';
import 'key_entry_creation_service.dart';
import 'member_entry_list_service.dart';
import 'vault_creation_service.dart';

/// Ensures the system "Agent Tests" Vault and its two synthetic Entries exist.
///
/// Everything is generated and encrypted on-device through the canonical
/// Vault and Entry creation services; the server never receives plaintext.
final class AgentTestsVaultSeeder {
  AgentTestsVaultSeeder({
    required VaultCreator vaults,
    required KeyEntryCreationService entries,
    required OnlineMemberEntryListLoader index,
    Random? random,
  }) : _vaults = vaults,
       _entries = entries,
       _index = index,
       _random = random ?? Random.secure();

  /// System Vault name, English in every locale (product decision).
  static const vaultName = 'Agent Tests';
  static const credentialLabel = 'Test login';
  static const keyLabel = 'Test API key';
  static const credentialNotes =
      'Synthetic credential for testing agent Inject. Ask your agent to sign '
      'in at ${AgentTestDerivations.loginUrl} and report the phrase it sees.';
  static const keyNotes =
      'Synthetic key for testing agent Exec. Ask your agent to run palladin '
      'exec with this Entry and the command sh -c \'printf %s "\$CLAW_SECRET" '
      '| shasum -a 256\', then report the first 12 characters.';

  final VaultCreator _vaults;
  final KeyEntryCreationService _entries;
  final OnlineMemberEntryListLoader _index;
  final Random _random;
  final _requests = StreamController<void>.broadcast(sync: true);
  bool _pending = false;
  Future<String>? _inFlight;

  /// Fires when a freshly created default Vault requests seeding.
  Stream<void> get requests => _requests.stream;

  static String? findVaultId(Iterable<VaultEntity> vaults) {
    for (final vault in vaults) {
      if (vault.name.trim() == vaultName) return vault.id;
    }
    return null;
  }

  /// Called only after the default Vault was actually created (not on 409).
  void requestAfterDefaultVault() {
    _pending = true;
    _requests.add(null);
  }

  /// Consumes the one-shot request so a failure is never retried silently.
  bool takeRequest() {
    final pending = _pending;
    _pending = false;
    return pending;
  }

  /// Idempotent and single-flight: creates the Vault when [existingVaultId]
  /// is null, otherwise only the synthetic Entries missing from its decrypted
  /// index. The automatic seed and the manual action share one run.
  /// Returns the Agent Tests Vault id.
  Future<String> ensure({
    required Uint8List memberPrivateKey,
    String? existingVaultId,
  }) => _inFlight ??= _run(memberPrivateKey, existingVaultId);

  Future<String> _run(
    Uint8List memberPrivateKey,
    String? existingVaultId,
  ) async {
    try {
      return await _ensure(memberPrivateKey, existingVaultId);
    } finally {
      _inFlight = null;
    }
  }

  Future<String> _ensure(
    Uint8List memberPrivateKey,
    String? existingVaultId,
  ) async {
    final vaultId =
        existingVaultId ??
        (await _vaults.create(
          name: vaultName,
          memberPrivateKey: memberPrivateKey,
        )).id;
    final present = existingVaultId == null
        ? const <(int, String)>{}
        : {
            // A cached index could be stale and cause duplicates, so a
            // failed online sync aborts the repair before any create.
            for (final entry in await _index.loadOnline(
              vaultId: vaultId,
              memberPrivateKey: memberPrivateKey,
            ))
              if (entry.state == MemberEntryState.active && !entry.corrupt)
                (entry.entryType, entry.memberLabel),
          };
    if (!present.contains((EntryType.credential.index, credentialLabel))) {
      await _createCredential(vaultId, memberPrivateKey);
    }
    if (!present.contains((EntryType.key.index, keyLabel))) {
      await _createKey(vaultId, memberPrivateKey);
    }
    return vaultId;
  }

  Future<void> _createCredential(
    String vaultId,
    Uint8List memberPrivateKey,
  ) async {
    final password = AgentTestDerivations.generatePassword(_random);
    await _entries.createCredential(
      vaultId: vaultId,
      label: credentialLabel,
      description: '',
      icon: '',
      content: CredentialPayload(
        username: AgentTestDerivations.username,
        password: password,
        url: AgentTestDerivations.loginUrl,
        notes: credentialNotes,
        fields: [
          CustomField.totpField(
            id: CustomField.newId(),
            label: AgentTestDerivations.totpLabel,
            config: TotpConfig(
              secret: AgentTestDerivations.totpSecret(password),
              issuer: AgentTestDerivations.totpIssuer,
              account: AgentTestDerivations.username,
            ),
          ),
        ],
      ).toJson(),
      memberPrivateKey: memberPrivateKey,
      exposeUsername: true,
      exposeDomain: true,
    );
  }

  Future<void> _createKey(String vaultId, Uint8List memberPrivateKey) async {
    await _entries.create(
      vaultId: vaultId,
      label: keyLabel,
      description: '',
      icon: '',
      content: KeyPayload(
        value: AgentTestDerivations.generateExecKey(_random),
        notes: keyNotes,
      ).toJson(),
      memberPrivateKey: memberPrivateKey,
    );
  }
}
