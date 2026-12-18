import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../../domain/repositories/mcp_repository.dart';

sealed class McpServerEditState {
  const McpServerEditState();
}

final class McpServerEditLoading extends McpServerEditState {
  const McpServerEditLoading();
}

final class McpServerEditFailed extends McpServerEditState {
  const McpServerEditFailed(this.kind);
  final McpErrorKind kind;
}

/// The saved connection; [error] is the last refused save. The form keeps
/// what the member entered.
final class McpServerEditReady extends McpServerEditState {
  const McpServerEditReady({
    required this.connection,
    this.busy = false,
    this.error,
  });

  final McpServerConnection connection;
  final bool busy;
  final McpErrorKind? error;
}

final class McpServerEditSaved extends McpServerEditState {
  const McpServerEditSaved(this.previousSession);
  final McpPreviousSession previousSession;
}

/// Edits one saved MCP server.
class McpServerEditCubit extends Cubit<McpServerEditState> {
  McpServerEditCubit({required this.repository, required this.server})
    : super(const McpServerEditLoading());

  final McpRepository repository;
  final McpServer server;

  Future<void> load() async {
    try {
      final connection = await repository.connection(server.entry);
      if (!isClosed) emit(McpServerEditReady(connection: connection));
    } on McpException catch (error) {
      if (!isClosed) emit(McpServerEditFailed(error.kind));
    }
  }

  Future<void> save(McpServerEdit edit) async {
    final current = state;
    if (current is! McpServerEditReady || current.busy) return;
    emit(McpServerEditReady(connection: current.connection, busy: true));
    try {
      final previous = await repository.updateServer(server, edit);
      if (!isClosed) emit(McpServerEditSaved(previous));
    } on McpException catch (error) {
      if (isClosed) return;
      emit(
        McpServerEditReady(connection: current.connection, error: error.kind),
      );
    }
  }
}
