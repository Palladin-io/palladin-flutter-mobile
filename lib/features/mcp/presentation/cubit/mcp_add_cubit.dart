import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_add.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/repositories/mcp_add_repository.dart';

sealed class McpAddState {
  const McpAddState();
}

/// Entering the address; [error] is why the last one was not taken.
final class McpAddInput extends McpAddState {
  const McpAddInput({this.error});
  final McpAddErrorKind? error;
}

final class McpAddDetecting extends McpAddState {
  const McpAddDetecting();
}

/// Choosing the key. [detection] shows how the server signs in.
final class McpAddKey extends McpAddState {
  const McpAddKey({
    required this.source,
    required this.detection,
    this.busy = false,
    this.error,
  });

  final McpAddSource source;
  final McpAddDetection detection;
  final bool busy;
  final McpAddErrorKind? error;
}

/// Connected: the tools, before the server is saved.
final class McpAddConnected extends McpAddState {
  const McpAddConnected({
    required this.source,
    required this.tools,
    this.busy = false,
    this.error,
  });

  final McpAddSource source;
  final McpAddTools tools;
  final bool busy;
  final McpAddErrorKind? error;
}

final class McpAddSaved extends McpAddState {
  const McpAddSaved(this.entryId);
  final String entryId;
}

/// Adds one MCP server. Everything entered stays in the repository's memory
/// and is dropped when this cubit closes.
class McpAddCubit extends Cubit<McpAddState> {
  McpAddCubit({required this.repository}) : super(const McpAddInput());

  final McpAddRepository repository;

  Future<void> start(String input) async {
    final McpAddSource source;
    try {
      source = repository.read(input);
    } on McpAddException catch (error) {
      emit(McpAddInput(error: error.kind));
      return;
    }
    emit(const McpAddDetecting());
    try {
      final detection = await repository.detect();
      if (!isClosed) emit(McpAddKey(source: source, detection: detection));
    } on McpAddException catch (error) {
      if (!isClosed) emit(McpAddInput(error: error.kind));
    }
  }

  Future<void> connectWithKey({
    required String headerName,
    String? value,
    EntryEntity? keyEntry,
  }) async {
    final current = state;
    if (current is! McpAddKey || current.busy) return;
    emit(
      McpAddKey(
        source: current.source,
        detection: current.detection,
        busy: true,
      ),
    );
    try {
      final tools = await repository.connectWithKey(
        headerName: headerName,
        value: value,
        keyEntry: keyEntry,
      );
      if (!isClosed) {
        emit(McpAddConnected(source: current.source, tools: tools));
      }
    } on McpAddException catch (error) {
      if (isClosed) return;
      emit(
        McpAddKey(
          source: current.source,
          detection: current.detection,
          error: error.kind,
        ),
      );
    }
  }

  /// Signs in in the system browser; the screen waits meanwhile.
  Future<void> signIn() async {
    final current = state;
    if (current is! McpAddKey || current.busy) return;
    emit(
      McpAddKey(
        source: current.source,
        detection: current.detection,
        busy: true,
      ),
    );
    try {
      final tools = await repository.signIn();
      if (!isClosed) {
        emit(McpAddConnected(source: current.source, tools: tools));
      }
    } on McpAddException catch (error) {
      if (isClosed) return;
      emit(
        McpAddKey(
          source: current.source,
          detection: current.detection,
          error: error.kind,
        ),
      );
    }
  }

  /// The member prefers an API key to the offered sign-in.
  void useApiKey() {
    final current = state;
    if (current is! McpAddKey || current.busy) return;
    emit(
      McpAddKey(
        source: current.source,
        detection: McpAddDetection(
          authKind: McpAuthKind.apiKey,
          signInHost: current.detection.signInHost,
        ),
      ),
    );
  }

  Future<void> save({
    required String vaultId,
    required String name,
    required String keyLabel,
    String? iconReference,
  }) async {
    final current = state;
    if (current is! McpAddConnected || current.busy) return;
    emit(
      McpAddConnected(source: current.source, tools: current.tools, busy: true),
    );
    try {
      final entryId = await repository.save(
        vaultId: vaultId,
        name: name,
        keyLabel: keyLabel,
        iconReference: iconReference,
      );
      if (!isClosed) emit(McpAddSaved(entryId));
    } on McpAddException catch (error) {
      if (isClosed) return;
      emit(
        McpAddConnected(
          source: current.source,
          tools: current.tools,
          error: error.kind,
        ),
      );
    }
  }

  /// Back to the address, dropping what the server answered.
  void restart() {
    repository.clear();
    emit(const McpAddInput());
  }

  @override
  Future<void> close() {
    repository.clear();
    return super.close();
  }
}
