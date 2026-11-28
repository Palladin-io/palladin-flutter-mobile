import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../data/services/agent_tests_vault_seeder.dart';
import '../../domain/entities/vault_entity.dart';

sealed class AgentTestsVaultState {
  const AgentTestsVaultState();
}

final class AgentTestsVaultIdle extends AgentTestsVaultState {
  const AgentTestsVaultIdle();
}

final class AgentTestsVaultCreating extends AgentTestsVaultState {
  const AgentTestsVaultCreating();
}

final class AgentTestsVaultCreated extends AgentTestsVaultState {
  const AgentTestsVaultCreated(this.vault);
  final VaultEntity vault;
}

final class AgentTestsVaultFailed extends AgentTestsVaultState {
  const AgentTestsVaultFailed();
}

/// Drives the manual "Create Agent Tests Vault" action for existing accounts.
class AgentTestsVaultCubit extends Cubit<AgentTestsVaultState> {
  AgentTestsVaultCubit({required this.seeder})
    : super(const AgentTestsVaultIdle());

  final AgentTestsVaultSeeder seeder;

  Future<void> create({
    required String vaultName,
    required Uint8List privateKey,
  }) async {
    if (state is AgentTestsVaultCreating) return;
    emit(const AgentTestsVaultCreating());
    final keyCopy = Uint8List.fromList(privateKey);
    try {
      final vault = await seeder.create(
        vaultName: vaultName,
        memberPrivateKey: keyCopy,
      );
      if (!isClosed) emit(AgentTestsVaultCreated(vault));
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
