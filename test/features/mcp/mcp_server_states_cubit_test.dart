import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/cubit/mcp_server_states_cubit.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements McpRepository {}

void main() {
  late _Repository repository;
  late DateTime now;
  late McpServerStatesCubit states;

  setUp(() {
    repository = _Repository();
    now = DateTime(2026, 12, 18, 12);
    states = McpServerStatesCubit(repository: repository, now: () => now);
  });
  tearDown(() => states.close());

  test('every row shares one request while it is fresh', () async {
    when(
      () => repository.attention(),
    ).thenAnswer((_) async => {'entry': McpServerAttention.catalogChange});

    await Future.wait([states.refresh(), states.refresh()]);
    await states.refresh();
    expect(states.state, {'entry': McpServerAttention.catalogChange});
    verify(() => repository.attention()).called(1);

    now = now.add(const Duration(seconds: 31));
    await states.refresh();
    verify(() => repository.attention()).called(1);
  });

  test('a refused request leaves the rows quiet', () async {
    when(
      () => repository.attention(),
    ).thenThrow(const McpException(McpErrorKind.forbidden));

    await states.refresh();
    expect(states.state, isEmpty);
  });

  test('a result that arrives after a lock is dropped', () async {
    final late = Completer<Map<String, McpServerAttention>>();
    when(() => repository.attention()).thenAnswer((_) => late.future);

    final refresh = states.refresh();
    states.lock();
    late.complete({'entry': McpServerAttention.reconnectRequired});
    await refresh;

    expect(states.state, isEmpty);
  });
}
