import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/entities/mcp_server.dart';
import '../../domain/repositories/mcp_repository.dart';

/// The attention badges of MCP servers in Entry lists. Every row shares one
/// request; a failed or refused request leaves the rows quiet.
class McpServerStatesCubit extends Cubit<Map<String, McpServerAttention>> {
  McpServerStatesCubit({required this.repository, this.now = DateTime.now})
    : super(const {});

  static const _fresh = Duration(seconds: 30);

  final McpRepository repository;
  final DateTime Function() now;
  DateTime? _loadedAt;
  Future<void>? _loading;
  var _generation = 0;

  Future<void> refresh() {
    final loadedAt = _loadedAt;
    if (loadedAt != null && now().difference(loadedAt) < _fresh) {
      return Future.value();
    }
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final generation = _generation;
    try {
      final attention = await repository.attention();
      if (generation != _generation || isClosed) return;
      _loadedAt = now();
      emit(attention);
    } catch (_) {
      if (generation == _generation && !isClosed) _loadedAt = now();
    }
  }

  /// A decision on a server may have changed its row.
  void invalidate() => _loadedAt = null;

  /// Lock or another account: nothing loaded before applies.
  void lock() {
    _generation++;
    _loadedAt = null;
    _loading = null;
    if (!isClosed) emit(const {});
  }
}
