import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/exceptions/entry_exceptions.dart';
import '../../data/services/key_entry_creation_service.dart';
import 'create_entry_state.dart';

export 'create_entry_state.dart';

/// Drives the Add Entry page for every Entry type.
///
/// The cubit owns only loading / success / error state; form values live
/// in the page widget. Canonical creation is delegated to
/// [CanonicalEntryCreator].
class CreateEntryCubit extends Cubit<CreateEntryState> {
  CreateEntryCubit({required this.keyCreationService})
    : super(const CreateEntryInitial());

  final CanonicalEntryCreator keyCreationService;

  /// Runs the full create-entry pipeline.
  ///
  /// [privateKey] must come from the unlocked auth state — passing an
  /// empty list is a programming error and surfaces as
  /// [EntryErrorKind.unknown].
  Future<void> createEntry({
    required String vaultId,
    required String label,
    String? description,
    String? icon,
    required EntryType type,
    required Map<String, dynamic> payload,
    required core.SecretKeyHandle privateKey,
    bool exposeUsername = true,
    bool exposeDomain = true,
    bool discoverDescription = false,
    Map<String, bool> signInDiscovery = const {},
  }) async {
    if (label.trim().isEmpty || privateKey.isDisposed) {
      AppLogger.w('Entry', 'createEntry called with invalid input');
      emit(const CreateEntryError(EntryErrorKind.unknown));
      return;
    }

    AppLogger.d('Entry', 'Creating entry "${type.name}" in vault $vaultId');
    emit(const CreateEntryLoading());
    try {
      final entry = switch (type) {
        EntryType.key => await keyCreationService.create(
          vaultId: vaultId,
          label: label.trim(),
          description: _trimToNull(description) ?? '',
          icon: _trimToNull(icon) ?? '',
          content: payload,
          memberPrivateKey: privateKey,
          discoverDescription: discoverDescription,
        ),
        EntryType.credential => await keyCreationService.createCredential(
          vaultId: vaultId,
          label: label.trim(),
          description: _trimToNull(description) ?? '',
          icon: _trimToNull(icon) ?? '',
          content: payload,
          memberPrivateKey: privateKey,
          signInDiscovery: signInDiscovery,
          exposeUsername: exposeUsername,
          exposeDomain: exposeDomain,
          discoverDescription: discoverDescription,
        ),
        EntryType.script => await keyCreationService.createScript(
          vaultId: vaultId,
          label: label.trim(),
          description: _trimToNull(description) ?? '',
          icon: _trimToNull(icon) ?? '',
          content: payload,
          memberPrivateKey: privateKey,
          discoverDescription: discoverDescription,
        ),
        EntryType.creditCard => await keyCreationService.createCreditCard(
          vaultId: vaultId,
          label: label.trim(),
          description: _trimToNull(description) ?? '',
          icon: _trimToNull(icon) ?? '',
          content: payload,
          memberPrivateKey: privateKey,
          discoverDescription: discoverDescription,
        ),
        EntryType.bankAccount => await keyCreationService.createBankAccount(
          vaultId: vaultId,
          label: label.trim(),
          description: _trimToNull(description) ?? '',
          icon: _trimToNull(icon) ?? '',
          content: payload,
          memberPrivateKey: privateKey,
        ),
        EntryType.passkey || EntryType.unsupported =>
          throw const EntryException(EntryErrorKind.validation),
      };
      AppLogger.i('Entry', 'Entry created: id=${entry.id}');
      emit(CreateEntrySuccess(entry));
    } on EntryException catch (e) {
      AppLogger.w('Entry', 'Entry creation failed: ${e.kind.name}');
      emit(CreateEntryError(e.kind));
    } catch (e, s) {
      AppLogger.e(
        'Entry',
        'Entry creation failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(const CreateEntryError(EntryErrorKind.unknown));
    }
  }

  /// Drops any error / success state back to [CreateEntryInitial].
  void reset() {
    if (state is CreateEntryInitial) return;
    emit(const CreateEntryInitial());
  }

  String? _trimToNull(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
