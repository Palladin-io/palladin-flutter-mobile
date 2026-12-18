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
    this.signedIn,
  });

  final McpServerConnection connection;
  final bool busy;
  final McpErrorKind? error;

  /// The new sign-in waiting for the save, with the address it is for.
  final ({String url, McpSignInAccount account})? signedIn;

  McpServerEditReady copy({bool busy = false, McpErrorKind? error}) =>
      McpServerEditReady(
        connection: connection,
        busy: busy,
        error: error,
        signedIn: signedIn,
      );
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

  /// Signs in in the system browser for the server at [url].
  Future<void> signIn(String url) async {
    final current = state;
    if (current is! McpServerEditReady || current.busy) return;
    emit(McpServerEditReady(connection: current.connection, busy: true));
    try {
      final account = await repository.signInForEdit(server, url);
      if (isClosed) return;
      emit(
        McpServerEditReady(
          connection: current.connection,
          signedIn: (url: url, account: account),
        ),
      );
    } on McpException catch (error) {
      if (isClosed) return;
      emit(
        McpServerEditReady(connection: current.connection, error: error.kind),
      );
    }
  }

  Future<void> save(McpServerEdit edit) async {
    final current = state;
    if (current is! McpServerEditReady || current.busy) return;
    emit(current.copy(busy: true));
    try {
      final previous = await repository.updateServer(server, edit);
      if (!isClosed) emit(McpServerEditSaved(previous));
    } on McpException catch (error) {
      if (isClosed) return;
      // A refused save has ended the new sign-in.
      emit(
        edit.oauthUrl == null
            ? current.copy(error: error.kind)
            : McpServerEditReady(
                connection: current.connection,
                error: error.kind,
              ),
      );
    }
  }

  @override
  Future<void> close() {
    // A sign-in that was not saved ends with the page.
    if (state is! McpServerEditSaved) repository.cancelEditSignIn();
    return super.close();
  }
}
