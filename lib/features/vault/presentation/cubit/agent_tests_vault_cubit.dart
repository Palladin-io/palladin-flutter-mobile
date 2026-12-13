import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../data/services/agent_tests_vault_seeder.dart';

sealed class AgentTestsVaultState {
  const AgentTestsVaultState();
}

final class AgentTestsVaultIdle extends AgentTestsVaultState {
  const AgentTestsVaultIdle();
}

final class AgentTestsVaultCreating extends AgentTestsVaultState {
  const AgentTestsVaultCreating();
}

final class AgentTestsVaultReady extends AgentTestsVaultState {
  const AgentTestsVaultReady(this.vaultId);
  final String vaultId;
}

final class AgentTestsVaultFailed extends AgentTestsVaultState {
  const AgentTestsVaultFailed();
}

/// Drives the manual "Create Agent Tests Vault" action: an idempotent ensure.
class AgentTestsVaultCubit extends Cubit<AgentTestsVaultState> {
  AgentTestsVaultCubit({required this.seeder})
    : super(const AgentTestsVaultIdle());

  final AgentTestsVaultSeeder seeder;

  Future<void> ensure({
    required core.SecretKeyHandle privateKey,
    String? existingVaultId,
  }) async {
    if (state is AgentTestsVaultCreating) return;
    emit(const AgentTestsVaultCreating());
    try {
      final vaultId = await seeder.ensure(
        memberPrivateKey: privateKey,
        existingVaultId: existingVaultId,
      );
      if (!isClosed) emit(AgentTestsVaultReady(vaultId));
    } catch (error) {
      AppLogger.w(
        'AgentTests',
        'Agent Tests Vault creation failed: ${error.runtimeType}',
      );
      if (!isClosed) emit(const AgentTestsVaultFailed());
    }
  }
}
