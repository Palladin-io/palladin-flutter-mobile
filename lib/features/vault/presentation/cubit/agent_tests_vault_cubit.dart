import 'dart:typed_data';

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
    required Uint8List privateKey,
    String? existingVaultId,
  }) async {
    if (state is AgentTestsVaultCreating) return;
    emit(const AgentTestsVaultCreating());
    final keyCopy = Uint8List.fromList(privateKey);
    try {
      final vaultId = await seeder.ensure(
        memberPrivateKey: keyCopy,
        existingVaultId: existingVaultId,
      );
      if (!isClosed) emit(AgentTestsVaultReady(vaultId));
    } catch (error) {
      AppLogger.w(
        'AgentTests',
        'Agent Tests Vault creation failed: ${error.runtimeType}',
      );
      if (!isClosed) emit(const AgentTestsVaultFailed());
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }
}
