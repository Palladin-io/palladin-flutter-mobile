import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../domain/autofill_domain.dart';
import 'autofill_request_controller.dart';
import 'passkey_credential_source.dart';

/// One OS passkey assertion as native reports it. The rpId and client data
/// hash come from the OS, which already verified the caller.
final class PasskeyProviderRequest {
  PasskeyProviderRequest._(
    this.id,
    this.rpId,
    this.clientDataHash,
    this.allowCredentials,
    this._remaining,
  ) : _elapsed = Stopwatch()..start();

  final String id;
  final String rpId;
  final Uint8List clientDataHash;
  final Set<String> allowCredentials;
  final Duration _remaining;
  final Stopwatch _elapsed;
  bool get expired => _elapsed.elapsed >= _remaining;

  static PasskeyProviderRequest parse(Map<dynamic, dynamic> raw) {
    final id = raw['id'];
    final remaining = raw['remainingMs'];
    final passkey = raw['passkey'];
    if (raw['mode'] != 'PASSKEY' ||
        id is! String ||
        id.isEmpty ||
        remaining is! int ||
        remaining <= 0 ||
        passkey is! Map) {
      throw const AutoFillRequestInvalidated();
    }
    final rpId = passkey['rpId'];
    final hash = passkey['clientDataHash'];
    final allow = passkey['allowCredentials'];
    if (rpId is! String ||
        normalizeAutoFillDomain(rpId) != rpId ||
        hash is! String ||
        allow is! List ||
        allow.any((id) => id is! String || id.isEmpty)) {
      throw const AutoFillRequestInvalidated();
    }
    final Uint8List digest;
    try {
      digest = base64Url.decode(base64Url.normalize(hash));
    } on FormatException {
      throw const AutoFillRequestInvalidated();
    }
    if (digest.length != 32) throw const AutoFillRequestInvalidated();
    return PasskeyProviderRequest._(
      id,
      rpId,
      digest,
      Set.unmodifiable(allow.cast<String>()),
      Duration(milliseconds: remaining),
    );
  }
}

/// One freshly authenticated passkey request in the iOS extension. Rows carry
/// metadata only; the selected passkey is opened once to sign.
final class PasskeyExtensionSession {
  PasskeyExtensionSession({
    required this.request,
    required this._source,
    required Iterable<String> vaultIds,
    required this._privateKey,
    required this._validateNative,
    required this._completeNative,
    required this._clearRuntime,
  }) : _vaultIds = List.unmodifiable(vaultIds) {
    if (_privateKey.isDisposed) {
      close();
      throw const AutoFillRequestInvalidated();
    }
    _expiry = Timer.periodic(const Duration(seconds: 1), (_) {
      if (request.expired) close();
    });
  }

  final PasskeyProviderRequest request;
  final PasskeyCredentialSource _source;
  final List<String> _vaultIds;
  final core.SecretKeyHandle _privateKey;
  final Future<bool> Function() _validateNative;
  final Future<void> Function(Map<String, Object?>) _completeNative;
  final void Function() _clearRuntime;
  final Map<String, PasskeyCandidate> _selections = {};
  Timer? _expiry;
  bool _closed = false;
  bool _busy = false;

  void _validate() {
    if (_closed || request.expired) throw const AutoFillRequestInvalidated();
  }

  Future<void> _validateSource() async {
    _validate();
    if (!await _validateNative()) throw const AutoFillRequestInvalidated();
    _validate();
  }

  Future<List<Map<String, Object?>>> candidates() async {
    try {
      _validate();
      if (_busy || _selections.isNotEmpty) {
        throw const AutoFillRequestInvalidated();
      }
      _busy = true;
      await _validateSource();
      final candidates = await _source.candidates(
        vaultIds: _vaultIds,
        rpId: request.rpId,
        validateRequest: _validate,
      );
      await _validateSource();
      final rows = <Map<String, Object?>>[];
      for (var index = 0; index < candidates.length; index++) {
        final id = '${request.id}/$index';
        _selections[id] = candidates[index];
        rows.add({
          'selectionId': id,
          'label': candidates[index].label,
          'username': candidates[index].username ?? '',
          'domains': [request.rpId],
        });
      }
      return rows;
    } catch (_) {
      close();
      rethrow;
    } finally {
      _busy = false;
    }
  }

  /// Unlocking the provider plus this choice is the user verification.
  Future<void> select({required String selectionId}) async {
    try {
      _validate();
      final candidate = _selections[selectionId];
      if (_busy || candidate == null) throw const AutoFillRequestInvalidated();
      _busy = true;
      await _validateSource();
      final assertion = await _source.sign(
        candidate: candidate,
        rpId: request.rpId,
        clientDataHash: request.clientDataHash,
        allowCredentials: request.allowCredentials,
        memberPrivateKey: _privateKey,
        validateRequest: _validate,
      );
      await _validateSource();
      await _completeNative({
        'requestId': request.id,
        'selectionId': selectionId,
        ...assertion.toJson(),
      });
    } finally {
      close();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _expiry?.cancel();
    _selections.clear();
    _clearRuntime();
  }
}
