import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../../domain/repositories/mcp_repository.dart';

sealed class McpAccessReviewState {
  const McpAccessReviewState();
}

final class McpAccessReviewLoading extends McpAccessReviewState {
  const McpAccessReviewLoading();
}

final class McpAccessReviewFailed extends McpAccessReviewState {
  const McpAccessReviewFailed(this.kind);

  final McpErrorKind kind;
}

final class McpAccessReviewLoaded extends McpAccessReviewState {
  const McpAccessReviewLoaded(this.request, {this.busy = false, this.error});

  final McpAccessRequest request;
  final bool busy;
  final McpErrorKind? error;
}

final class McpAccessReviewApproved extends McpAccessReviewState {
  const McpAccessReviewApproved();
}

/// One pending MCP access request, opened and approved on this device.
class McpAccessReviewCubit extends Cubit<McpAccessReviewState> {
  McpAccessReviewCubit({
    required this.repository,
    required this.vaultId,
    required this.entryId,
    required this.grantId,
  }) : super(const McpAccessReviewLoading());

  final McpRepository repository;
  final String vaultId;
  final String entryId;
  final String grantId;

  Future<void> load() async {
    emit(const McpAccessReviewLoading());
    try {
      final request = await repository.accessRequest(vaultId, entryId, grantId);
      if (!isClosed) emit(McpAccessReviewLoaded(request));
    } on McpException catch (error) {
      if (!isClosed) emit(McpAccessReviewFailed(error.kind));
    }
  }

  Future<void> approve(
    McpGrantScope scope, {
    DateTime? expiresAt,
    int? queryLimit,
  }) async {
    final current = state;
    if (current is! McpAccessReviewLoaded || current.busy) return;
    emit(McpAccessReviewLoaded(current.request, busy: true));
    try {
      await repository.approveAccess(
        current.request,
        scope,
        expiresAt: expiresAt,
        queryLimit: queryLimit,
      );
      if (!isClosed) emit(const McpAccessReviewApproved());
    } on McpException catch (error) {
      if (isClosed) return;
      emit(McpAccessReviewLoaded(current.request, error: error.kind));
    }
  }
}
