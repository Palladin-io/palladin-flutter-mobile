import 'dart:typed_data';

import '../../../core/utils/app_logger.dart';
import '../../auth/presentation/bloc/auth_bloc.dart';
import '../data/services/agent_tests_vault_seeder.dart';
import 'cubit/vault_list_cubit.dart';

/// Runs the one-shot automatic seed once the session that created the
/// default Vault is unlocked. Failure is non-fatal and never blocks setup.
final class AgentTestsAutoSeed {
  AgentTestsAutoSeed({
    required AgentTestsVaultSeeder seeder,
    required AuthBloc auth,
    required VaultListCubit vaults,
  }) : _seeder = seeder,
       _auth = auth,
       _vaults = vaults;

  final AgentTestsVaultSeeder _seeder;
  final AuthBloc _auth;
  final VaultListCubit _vaults;

  Future<void> run() async {
    final state = _auth.state;
    if (state is! AuthAuthenticated ||
        state.isVaultLocked ||
        state.privateKey == null ||
        !_seeder.takeRequest()) {
      return;
    }
    final keyCopy = Uint8List.fromList(state.privateKey!);
    try {
      await _seeder.ensure(memberPrivateKey: keyCopy);
    } catch (error) {
      AppLogger.w(
        'AgentTests',
        'Agent Tests Vault seeding failed: ${error.runtimeType}',
      );
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
    // Refresh on every outcome: a Vault created before an Entry failed must
    // be listed, or the manual repair would create a second one.
    final current = _auth.state;
    if (current is AuthAuthenticated &&
        !current.isVaultLocked &&
        current.userId == state.userId) {
      await _vaults.loadVaults(current.privateKey);
    }
  }
}
