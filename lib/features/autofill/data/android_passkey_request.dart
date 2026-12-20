import 'dart:convert';
import 'dart:typed_data';

import '../domain/autofill_domain.dart';
import 'passkey_credential_source.dart';
import 'passkey_registration_service.dart';
import 'webauthn_client_data.dart';

/// A Credential Manager passkey request after the native owner authorized its
/// rpId for the caller: a privileged browser's origin, or a native app whose
/// Digital Asset Links delegate the rpId to its package and signer.
final class AndroidPasskeyRequest {
  const AndroidPasskeyRequest._({
    required this.create,
    required this.rpId,
    required this.origin,
    required this.androidPackageName,
    required this.challenge,
    required this._clientDataHash,
    required this.allowCredentials,
    required this.registration,
    required this.selected,
  });

  final bool create;
  final String rpId;

  /// Platform-reported: an HTTPS origin or `android:apk-key-hash:…`.
  final String origin;
  final String? androidPackageName;
  final String challenge;

  /// Supplied by a browser that serializes its own client data.
  final Uint8List? _clientDataHash;
  final Set<String> allowCredentials;
  final PasskeyRegistrationRequest? registration;

  /// The account row chosen in the system sheet: a hint resolved against the
  /// current index, never trusted on its own.
  final ({String vaultId, String entryId})? selected;

  static AndroidPasskeyRequest? parse(Object? raw, Set<String> verifiedHosts) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final rpId = raw['rpId'];
    final origin = raw['origin'];
    final package = raw['androidPackageName'];
    final challenge = raw['challenge'];
    final hash = raw['clientDataHash'];
    if ((kind != 'get' && kind != 'create') ||
        rpId is! String ||
        normalizeAutoFillDomain(rpId) != rpId ||
        verifiedHosts.length != 1 ||
        verifiedHosts.single != rpId ||
        origin is! String ||
        origin.isEmpty ||
        (package != null && package is! String) ||
        challenge is! String ||
        (hash != null && hash is! String)) {
      return null;
    }
    final digest = hash == null ? null : _decode(hash as String);
    if (hash != null && digest?.length != 32) return null;
    final create = kind == 'create';
    PasskeyRegistrationRequest? registration;
    if (create) {
      final algorithms = raw['algorithms'];
      final userHandle = raw['userHandle'];
      if (algorithms is! List ||
          algorithms.any((value) => value is! int) ||
          userHandle is! String ||
          _decode(userHandle) == null) {
        return null;
      }
      registration = PasskeyRegistrationRequest(
        rpId: rpId,
        rpName: _text(raw['rpName']),
        userHandle: userHandle,
        username: _text(raw['username']),
        userDisplayName: _text(raw['userDisplayName']),
        algorithms: List.unmodifiable(algorithms.cast<int>()),
        excludeCredentials: _ids(raw['excludeCredentials']),
      );
    }
    return AndroidPasskeyRequest._(
      create: create,
      rpId: rpId,
      origin: origin,
      androidPackageName: package as String?,
      challenge: challenge,
      clientDataHash: digest,
      allowCredentials: create ? const {} : _ids(raw['allowCredentials']),
      registration: registration,
      selected:
          !create &&
              raw['selectedVaultId'] is String &&
              raw['selectedEntryId'] is String
          ? (
              vaultId: raw['selectedVaultId'] as String,
              entryId: raw['selectedEntryId'] as String,
            )
          : null,
    );
  }

  /// The client data this provider serializes. A browser that supplied its
  /// own hash replaces `clientDataJSON` with the data it hashed.
  WebAuthnClientData clientData() => WebAuthnClientData.build(
    create: create,
    challenge: challenge,
    origin: origin,
    androidPackageName: androidPackageName,
  );

  Uint8List clientDataHash(WebAuthnClientData data) =>
      _clientDataHash ?? data.hash;

  /// `PublicKeyCredential` JSON for `navigator.credentials.get`.
  String assertionResponse(
    PasskeyAssertion assertion,
    WebAuthnClientData data,
  ) => jsonEncode({
    'id': assertion.credentialId,
    'rawId': assertion.credentialId,
    'type': 'public-key',
    'authenticatorAttachment': 'platform',
    'response': {
      'clientDataJSON': data.encoded,
      'authenticatorData': assertion.authenticatorData,
      'signature': assertion.signature,
      'userHandle': ?assertion.userHandle,
    },
    'clientExtensionResults': const <String, Object>{},
  });

  /// `PublicKeyCredential` JSON for `navigator.credentials.create`.
  String registrationResponse(
    PasskeyRegistration registration,
    WebAuthnClientData data,
  ) => jsonEncode({
    'id': registration.credentialId,
    'rawId': registration.credentialId,
    'type': 'public-key',
    'authenticatorAttachment': 'platform',
    'response': {
      'clientDataJSON': data.encoded,
      'attestationObject': registration.attestationObject,
      'authenticatorData': registration.authenticatorData,
      'publicKey': registration.publicKey,
      'publicKeyAlgorithm': registration.publicKeyAlgorithm,
      'transports': const ['internal', 'hybrid'],
    },
    'clientExtensionResults': const {
      'credProps': {'rk': true},
    },
  });

  static String _text(Object? value) => value is String ? value : '';

  static Set<String> _ids(Object? raw) => raw is List
      ? Set.unmodifiable(
          raw.whereType<String>().where((id) => _decode(id) != null),
        )
      : const {};

  static Uint8List? _decode(String value) {
    try {
      final bytes = base64Url.decode(base64Url.normalize(value));
      return bytes.isEmpty ? null : bytes;
    } on FormatException {
      return null;
    }
  }
}
