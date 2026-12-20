import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_upstream.dart';

const fakeMcpUrl = 'https://mcp.example.com/mcp';

/// One scripted answer: status, headers and the body in chunks.
class FakeAnswer {
  FakeAnswer(
    this.status, {
    this.headers = const {},
    List<String> chunks = const [],
    this.stream,
  }) : chunks = [for (final chunk in chunks) utf8.encode(chunk)];

  FakeAnswer.json(Object body, {int status = 200})
    : this(
        status,
        headers: const {'content-type': 'application/json'},
        chunks: [jsonEncode(body)],
      );

  final int status;
  final Map<String, String> headers;
  final List<List<int>> chunks;

  /// A body that never ends on its own.
  final Stream<List<int>>? stream;
}

typedef FakeRequest = ({
  String method,
  Uri uri,
  Map<String, dynamic> headers,
  String body,
});

/// An MCP server with an API key, in the modern or the older protocol era,
/// and any public documents a test adds; answers in [once] come first.
class FakeMcpProvider implements HttpClientAdapter {
  ({String name, String value})? apiKey = (
    name: 'X-Api-Key',
    value: 'synthetic-api-key',
  );
  var legacy = false;
  var tools = <Map<String, Object?>>[];
  var pageSize = 2;
  final documents = <String, FakeAnswer>{};
  final once = <String, List<FakeAnswer>>{};
  final requests = <FakeRequest>[];

  McpUpstream upstream() => McpUpstream(
    dio: Dio(
      BaseOptions(
        followRedirects: false,
        validateStatus: (_) => true,
        responseType: ResponseType.stream,
      ),
    )..httpClientAdapter = this,
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = requestStream == null
        ? ''
        : utf8.decode(
            await requestStream.fold<List<int>>(
              [],
              (all, part) => all..addAll(part),
            ),
          );
    final request = (
      method: options.method,
      uri: options.uri,
      headers: options.headers,
      body: body,
    );
    requests.add(request);
    final key = '${options.method} ${options.uri.path}';
    final scripted = once[key];
    final answer = scripted != null && scripted.isNotEmpty
        ? scripted.removeAt(0)
        : options.method == 'POST' && options.uri.toString() == fakeMcpUrl
        ? _rpc(request)
        : documents[options.uri.toString()] ?? FakeAnswer(404);
    return ResponseBody(
      (answer.stream ?? Stream.fromIterable(answer.chunks)).map(
        Uint8List.fromList,
      ),
      answer.status,
      headers: {
        for (final MapEntry(:key, :value) in answer.headers.entries)
          key: [value],
      },
    );
  }

  FakeAnswer _rpc(FakeRequest request) {
    final key = apiKey;
    if (key != null &&
        request.headers[key.name] != key.value &&
        request.headers[key.name.toLowerCase()] != key.value) {
      return FakeAnswer(
        401,
        headers: {
          'www-authenticate':
              'Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource/mcp"',
        },
      );
    }
    final message = jsonDecode(request.body) as Map<String, dynamic>;
    final id = message['id'];
    final method = message['method'];
    if (legacy &&
        method == 'tools/list' &&
        request.headers['Mcp-Session-Id'] == null) {
      return FakeAnswer.json({
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32600},
      }, status: 400);
    }
    if (method == 'initialize') {
      return FakeAnswer(
        200,
        headers: {
          'content-type': 'application/json',
          'mcp-session-id': 'synthetic-session',
        },
        chunks: [
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'result': {'protocolVersion': '2025-06-18'},
          }),
        ],
      );
    }
    if (method == 'notifications/initialized') return FakeAnswer(202);
    final cursor = int.tryParse(
      ((message['params'] as Map?)?['cursor'] as String?) ?? '0',
    )!;
    final next = cursor + pageSize;
    return FakeAnswer.json({
      'jsonrpc': '2.0',
      'id': id,
      'result': {
        'tools': tools.sublist(cursor, next.clamp(0, tools.length)),
        if (next < tools.length) 'nextCursor': '$next',
      },
    });
  }

  @override
  void close({bool force = false}) {}
}
