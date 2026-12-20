import 'dart:async';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../../mcp/domain/exceptions/mcp_exceptions.dart';
import '../../../mcp/domain/repositories/mcp_repository.dart';

import '../../data/services/canonical_entry_detail_service.dart';
import '../../data/services/member_entry_list_service.dart';
import '../../data/services/member_sync_service.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/member_index_entry.dart';
import 'entry_archive_state.dart';

export 'entry_archive_state.dart';

/// Owns the runtime-only Archive projection for one unlocked Vault.
class EntryArchiveCubit extends Cubit<EntryArchiveState> {
  EntryArchiveCubit({
    required this.vaultId,
    required this._index,
    required this._sync,
    required this._restorer,
    this._mcp,
    this.maximumEntries = 20000,
  }) : super(const EntryArchiveInitial());

  final String vaultId;
  final MemberIndexReader _index;
  final MemberEntryListLoader _sync;
  final EntryArchiveRestorer _restorer;
  final McpRepository? _mcp;
  final int maximumEntries;

  void loadLocal() => _emitAuthoritative(_index.entries(vaultId));

  void search(String value) {
    final current = state;
    if (current is! EntryArchiveLoaded) return;
    emit(current.copyWith(query: String.fromCharCodes(value.runes.take(200))));
  }

  void filterType(int? value) {
    final current = state;
    if (current is EntryArchiveLoaded) {
      emit(current.copyWith(typeFilter: value));
    }
  }

  void sortBy(EntryArchiveSort value) {
    final current = state;
    if (current is EntryArchiveLoaded) emit(current.copyWith(sort: value));
  }

  Future<void> restore({
    required String entryId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final current = state;
    if (current is! EntryArchiveLoaded ||
        current.restoringIds.contains(entryId)) {
      return;
    }
    final matches = current.entries.where((entry) => entry.entryId == entryId);
    if (matches.length != 1 ||
        matches.single.corrupt ||
        matches.single.type == EntryType.unsupported) {
      _emitTransient(CanonicalEntryDetailError.corrupt);
      return;
    }
    final pending = {...current.restoringIds, entryId};
    emit(current.copyWith(restoringIds: pending, transientError: null));
    try {
      await _restorer.restoreArchived(
        vaultId: vaultId,
        archived: matches.single,
        memberPrivateKey: memberPrivateKey,
      );
      final authoritative = await _sync.load(
        vaultId: vaultId,
        memberPrivateKey: memberPrivateKey,
      );
      _emitAuthoritative(authoritative);
      if (matches.single.type == EntryType.mcp) {
        unawaited(_renewMcpAccess(entryId));
      }
    } on CanonicalEntryDetailException catch (error) {
      _emitTransient(error.kind);
    } on FormatException {
      _emitTransient(CanonicalEntryDetailError.corrupt);
    } catch (_) {
      _emitTransient(CanonicalEntryDetailError.network);
    }
  }

  /// Agents kept their access to an archived server, but the restored revision
  /// needs new packages. When this fails, opening the server does it.
  Future<void> _renewMcpAccess(String entryId) async {
    final mcp = _mcp;
    if (mcp == null) return;
    try {
      await mcp.repairGrants(await mcp.server(vaultId, entryId));
    } on McpException catch (error) {
      AppLogger.w('Mcp', 'Access was not renewed: ${error.kind.name}');
    }
  }

  void lock() => emit(const EntryArchiveLocked());

  void _emitAuthoritative(List<MemberIndexEntry> source) {
    if (source.length > maximumEntries) {
      emit(const EntryArchiveError(CanonicalEntryDetailError.corrupt));
      return;
    }
    final archived = source
        .where((entry) => entry.state == MemberEntryState.archived)
        .toList(growable: false);
    emit(EntryArchiveLoaded(entries: archived));
  }

  void _emitTransient(CanonicalEntryDetailError kind) {
    final current = state;
    if (current is! EntryArchiveLoaded) {
      emit(EntryArchiveError(kind));
      return;
    }
    emit(
      current.copyWith(
        restoringIds: const {},
        transientError: kind,
        transientErrorTick: current.transientErrorTick + 1,
      ),
    );
  }
}
