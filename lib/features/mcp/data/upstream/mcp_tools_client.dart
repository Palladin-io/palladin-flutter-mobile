import 'dart:convert';

import 'mcp_upstream.dart';

const _modernVersion = '2026-07-28';
const _legacyVersion = '2025-11-25';
const _legacyVersions = [
  _legacyVersion,
  '2025-06-18',
  '2025-03-26',
  '2024-11-05',
];
const _headerMismatch = -32020;
const _missingClientCapability = -32021;
const _unsupportedProtocolVersion = -32022;
const _maxCatalogBytes = 8388608;
const _maxCatalogPages = 100;
const _maxRejectionBytes = 65536;
const _requestTimeout = Duration(seconds: 120);
const _streamSilence = Duration(seconds: 60);
final _sessionId = RegExp(r'^[\x21-\x7e]{1,1024}$');
const _clientInfo = {'name': 'palladin', 'version': '1'};

/// The raw text of every `tools/list` answer: only the core reads the tools,
/// because parsing here would lose repeated keys.
typedef McpToolPages = ({List<String> messages, String protocolVersion});

/// What a server answers without any credential.
typedef McpProbe = ({int status, String? challenge});

/// `tools/list` of one MCP server over Streamable HTTP, in both protocol eras.
class McpToolsClient {
  McpToolsClient(this._upstream);

  final McpUpstream _upstream;

  /// [headers] are the credential and the member's extra headers; they go to
  /// [url] alone.
  Future<McpToolPages> list(Uri url, Map<String, String> headers) =>
      _Session(_upstream, url, headers).list();

  /// Without any credential and without the extra headers, which may be
  /// secret: a missing sign-in is all this has to show.
  Future<McpProbe> probe(Uri url) async {
    final session = _Session(_upstream, url, const {});
    final modern = await session.probe('tools/list');
    // An older server may refuse the request before it sees the sign-in.
    return const [400, 404, 405, 406].contains(modern.status)
        ? session.probe('initialize')
        : modern;
  }
}

typedef _Answer = ({String text, Map<String, dynamic> message});

class _Session {
  _Session(this._upstream, this._url, this._credential);

  final McpUpstream _upstream;
  final Uri _url;
  final Map<String, String> _credential;
  final _allowance = McpByteAllowance(_maxCatalogBytes);
  var _version = _modernVersion;
  String? _session;
  var _modern = true;
  var _lastId = 0;

  Future<McpProbe> probe(String method) async {
    if (method == 'initialize') _legacy();
    final (:id, :response) = await _send(
      method,
      method == 'initialize' ? _initializeParams() : const {},
    );
    response.close();
    return (
      status: response.status,
      challenge: response.header('www-authenticate'),
    );
  }

  Future<McpToolPages> list() async {
    final messages = <String>[];
    var answer = await _firstPage();
    while (true) {
      messages.add(answer.text);
      final cursor = (answer.message['result'] as Map?)?['nextCursor'];
      // An empty string is a cursor; anything else the core refuses.
      if (cursor is! String) {
        return (messages: messages, protocolVersion: _version);
      }
      if (messages.length == _maxCatalogPages) {
        throw const McpUpstreamException(McpUpstreamCode.tooLarge);
      }
      answer = await _request('tools/list', {'cursor': cursor});
    }
  }

  /// Listing has no side effect, so asking an older server again is safe.
  Future<_Answer> _firstPage() async {
    final (:id, :response) = await _send('tools/list', const {});
    if (!const [400, 404, 405].contains(response.status)) {
      return _read(response, id);
    }
    String text;
    try {
      text = await response.text(McpByteAllowance(_maxRejectionBytes));
    } on McpUpstreamException {
      text = '';
    }
    final rejection = mcpParseObject(text)?['error'];
    if (rejection is Map &&
        (rejection['code'] == _headerMismatch ||
            rejection['code'] == _missingClientCapability ||
            (rejection['code'] == _unsupportedProtocolVersion &&
                !_offersLegacyVersion(rejection['data'])))) {
      throw const McpUpstreamException(McpUpstreamCode.rejected);
    }
    await _initialize();
    return _request('tools/list', const {});
  }

  void _legacy() {
    _version = _legacyVersion;
    _session = null;
    _modern = false;
  }

  Future<void> _initialize() async {
    _legacy();
    final (:id, :response) = await _send('initialize', _initializeParams());
    final session = response.header('mcp-session-id');
    final answer = await _read(response, id);
    final version = (answer.message['result'] as Map?)?['protocolVersion'];
    if (!_legacyVersions.contains(version) ||
        (session != null && !_sessionId.hasMatch(session))) {
      throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
    }
    _version = version as String;
    _session = session;
    final accepted = await _post('notifications/initialized', {
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });
    accepted.close();
    if (accepted.status < 200 || accepted.status >= 300) {
      throw _statusError(accepted.status);
    }
  }

  Future<_Answer> _request(String method, Map<String, Object?> params) async {
    final (:id, :response) = await _send(method, params);
    return _read(response, id);
  }

  Future<({int id, McpUpstreamResponse response})> _send(
    String method,
    Map<String, Object?> params,
  ) async {
    final id = ++_lastId;
    final meta = _modern
        ? {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': _modernVersion,
              'io.modelcontextprotocol/clientInfo': _clientInfo,
              'io.modelcontextprotocol/clientCapabilities': const {},
            },
          }
        : const <String, Object?>{};
    return (
      id: id,
      response: await _post(method, {
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': {...params, ...meta},
      }),
    );
  }

  Future<McpUpstreamResponse> _post(
    String method,
    Map<String, Object?> message,
  ) => _upstream.send(
    _url,
    method: 'POST',
    timeout: _requestTimeout,
    silence: _streamSilence,
    headers: {
      ..._credential,
      'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream',
      'MCP-Protocol-Version': _version,
      if (_modern) 'Mcp-Method': method,
      'Mcp-Session-Id': ?_session,
    },
    body: jsonEncode(message),
  );

  Future<_Answer> _read(McpUpstreamResponse response, int id) async {
    if (response.status < 200 || response.status >= 300) {
      response.close();
      throw _statusError(response.status);
    }
    final type = response
        .header('content-type')
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (type == 'application/json') {
      return _accepted(_answerTo(await response.text(_allowance), id));
    }
    if (type != 'text/event-stream') {
      response.close();
      throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
    }
    final events = McpEventParser();
    await for (final chunk in response.chunks(_allowance)) {
      // Notifications before the answer are ignored: no capability offered.
      for (final event in events.push(chunk)) {
        final answer = _answerTo(event, id);
        if (answer != null) {
          response.close();
          return _accepted(answer);
        }
      }
    }
    throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
  }
}

Map<String, Object?> _initializeParams() => {
  'protocolVersion': _legacyVersion,
  'capabilities': const {},
  'clientInfo': _clientInfo,
};

McpUpstreamException _statusError(int status) => McpUpstreamException(
  status == 401 || status == 403
      ? McpUpstreamCode.unauthorized
      : status == 404
      ? McpUpstreamCode.notFound
      : McpUpstreamCode.invalidResponse,
);

_Answer? _answerTo(String text, int id) {
  final message = mcpParseObject(text);
  return message?['id'] == id ? (text: text, message: message!) : null;
}

_Answer _accepted(_Answer? answer) {
  if (answer == null) {
    throw const McpUpstreamException(McpUpstreamCode.invalidResponse);
  }
  if (answer.message['error'] != null) {
    throw const McpUpstreamException(McpUpstreamCode.rejected);
  }
  return answer;
}

bool _offersLegacyVersion(Object? data) {
  final supported = data is Map ? data['supported'] : null;
  return supported is List && supported.any(_legacyVersions.contains);
}
