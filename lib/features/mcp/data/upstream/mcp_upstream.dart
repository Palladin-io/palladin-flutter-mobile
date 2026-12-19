import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'mcp_config_input.dart';

/// Why a request to an MCP server or its authorization server failed. Holds
/// no URL, header or server text: any of them may carry a secret.
enum McpUpstreamCode {
  invalidUrl,
  unreachable,
  timeout,
  tooLarge,
  invalidResponse,
  unauthorized,
  notFound,
  rejected,
}

class McpUpstreamException implements Exception {
  const McpUpstreamException(this.code);
  final McpUpstreamCode code;

  @override
  String toString() => 'McpUpstreamException(${code.name})';
}

/// A public `https:` address the core accepts, or null.
Uri? mcpPublicHttpsUrl(Object? text) =>
    text is String && mcpPublicHost(text) != null ? Uri.parse(text) : null;

/// What one operation may still read over all its answers.
class McpByteAllowance {
  McpByteAllowance(this._left);
  int _left;

  void take(int bytes) {
    _left -= bytes;
    if (_left < 0) throw const McpUpstreamException(McpUpstreamCode.tooLarge);
  }
}

/// One answer, read in chunks; nothing is buffered beyond the allowance.
class McpUpstreamResponse {
  McpUpstreamResponse(
    this._response,
    this._cancel,
    this._timer, {
    this.redirected = false,
  });

  final Response<ResponseBody> _response;
  final CancelToken _cancel;
  final Timer _timer;
  final bool redirected;

  int get status => _response.statusCode ?? 0;
  String? header(String name) => _response.headers.value(name);

  /// The body; stops as soon as the allowance is used up.
  Stream<List<int>> chunks(McpByteAllowance allowance) async* {
    final body = _response.data;
    if (body == null) return;
    try {
      await for (final chunk in body.stream) {
        allowance.take(chunk.length);
        yield chunk;
      }
    } on McpUpstreamException {
      rethrow;
    } on DioException catch (error) {
      throw McpUpstreamException(_codeOf(error));
    } catch (_) {
      throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
    } finally {
      close();
    }
  }

  Future<String> text(McpByteAllowance allowance) async {
    final bytes = <int>[];
    await for (final chunk in chunks(allowance)) {
      bytes.addAll(chunk);
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
    }
  }

  void close() {
    _timer.cancel();
    if (!_cancel.isCancelled) _cancel.cancel();
  }
}

/// Requests to addresses nobody has vouched for: no cookies, no Palladin
/// credential, no redirect except for public metadata, and only to another
/// public `https:` address.
class McpUpstream {
  McpUpstream({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              followRedirects: false,
              validateStatus: (_) => true,
              responseType: ResponseType.stream,
            ),
          );

  final Dio _dio;

  static const _maxRedirects = 3;
  static const _redirectStatuses = {301, 302, 303, 307, 308};

  /// [followRedirects] is for public metadata only: each hop is followed
  /// here, at most [_maxRedirects], and only to a public `https:` address.
  Future<McpUpstreamResponse> send(
    Uri url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    bool followRedirects = false,
    required Duration timeout,
    Duration? silence,
  }) async {
    var target = url;
    for (var hop = 0; ; hop++) {
      final response = await _send(
        target,
        method: method,
        headers: headers,
        body: body,
        timeout: timeout,
        silence: silence,
        redirected: hop > 0,
      );
      final location = response.header('location');
      if (!followRedirects ||
          method != 'GET' ||
          !_redirectStatuses.contains(response.status) ||
          location == null) {
        return response;
      }
      response.close();
      if (hop == _maxRedirects) {
        throw const McpUpstreamException(McpUpstreamCode.invalidUrl);
      }
      target = target.resolve(location);
    }
  }

  Future<McpUpstreamResponse> _send(
    Uri url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    required Duration timeout,
    Duration? silence,
    required bool redirected,
  }) async {
    // Every address, the first and each redirect, must be public `https:`.
    if (mcpPublicHttpsUrl(url.toString()) == null) {
      throw const McpUpstreamException(McpUpstreamCode.invalidUrl);
    }
    final cancel = CancelToken();
    final timer = Timer(timeout, () => cancel.cancel('timeout'));
    final Response<ResponseBody> response;
    try {
      response = await _dio.requestUri<ResponseBody>(
        url,
        data: body,
        cancelToken: cancel,
        options: Options(
          method: method,
          headers: headers,
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (_) => true,
          responseType: ResponseType.stream,
          receiveTimeout: silence ?? timeout,
          sendTimeout: timeout,
        ),
      );
    } on DioException catch (error) {
      timer.cancel();
      throw McpUpstreamException(
        cancel.isCancelled ? McpUpstreamCode.timeout : _codeOf(error),
      );
    }
    // The timer keeps running while the body is read.
    return McpUpstreamResponse(response, cancel, timer, redirected: redirected);
  }
}

McpUpstreamCode _codeOf(DioException error) => switch (error.type) {
  DioExceptionType.connectionTimeout ||
  DioExceptionType.sendTimeout ||
  DioExceptionType.receiveTimeout => McpUpstreamCode.timeout,
  DioExceptionType.cancel => McpUpstreamCode.timeout,
  _ => McpUpstreamCode.unreachable,
};

/// A JSON object, or null.
Map<String, dynamic>? mcpParseObject(String text) {
  try {
    final value = jsonDecode(text);
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}

/// The `data` of Server-Sent Events, however the stream is cut into chunks.
class McpEventParser {
  final _text = StringBuffer();
  late final _bytes = const Utf8Decoder().startChunkedConversion(
    StringConversionSink.fromStringSink(_text),
  );
  var _line = StringBuffer();
  final _data = <String>[];
  var _afterCarriageReturn = false;

  List<String> push(List<int> chunk) {
    try {
      // A character split between chunks waits in the decoder.
      _bytes.add(chunk);
    } on FormatException {
      throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
    }
    final text = _text.toString();
    _text.clear();
    final events = <String>[];
    for (final char in text.split('')) {
      if (char == '\n' && _afterCarriageReturn) {
        _afterCarriageReturn = false;
        continue;
      }
      _afterCarriageReturn = char == '\r';
      if (char != '\r' && char != '\n') {
        _line.write(char);
        continue;
      }
      final line = _line.toString();
      _line = StringBuffer();
      if (line.isEmpty) {
        if (_data.isNotEmpty) events.add(_data.join('\n'));
        _data.clear();
      } else if (line.startsWith('data:')) {
        _data.add(line.substring(line.startsWith('data: ') ? 6 : 5));
      }
    }
    return events;
  }
}
