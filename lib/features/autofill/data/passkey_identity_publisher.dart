import 'package:flutter/services.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'autofill_source_access_service.dart';
import 'passkey_credential_source.dart';

/// Publishes system suggestions for current passkeys after the source is
/// prepared. Suggestions name accounts only; every use still authenticates.
abstract interface class PasskeySuggestionPublisher {
  Future<void> publish({
    required core.SecretKeyHandle privateKey,
    required Iterable<String> vaultIds,
    required AutoFillSourceTicket ticket,
    required void Function() validate,
  });
}

/// iOS: offers current passkeys in the system suggestions. Identities are
/// hints only; every use still unlocks the provider and resolves the current
/// Member index. Revocation clears them with the rest of the provider state.
final class PasskeyIdentityPublisher implements PasskeySuggestionPublisher {
  PasskeyIdentityPublisher({required this._source, MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('io.palladin.mobile/autofill');

  final PasskeyCredentialSource _source;
  final MethodChannel _channel;
  String? _published;

  @override
  Future<void> publish({
    required core.SecretKeyHandle privateKey,
    required Iterable<String> vaultIds,
    required AutoFillSourceTicket ticket,
    required void Function() validate,
  }) async {
    final revision =
        '${ticket.sessionId}\n${await _source.identityRevision(vaultIds: vaultIds, validateRequest: validate)}';
    if (revision == _published) return;
    final identities = await _source.identities(
      vaultIds: vaultIds,
      memberPrivateKey: privateKey,
      validateRequest: validate,
    );
    validate();
    _published = null;
    await _channel.invokeMethod<void>('replacePasskeyIdentities', {
      ...ticket.toPlatformMap(),
      'identities': [for (final identity in identities) identity.toJson()],
    });
    _published = revision;
  }
}

/// Android: names the accounts of current passkeys in the native process, in
/// RAM, for the unlocked source session. Native clears them on lock, logout
/// and account change; the Credential Manager sheet shows them only for an
/// rpId the caller is authorized for.
final class PasskeyAccountHintPublisher implements PasskeySuggestionPublisher {
  PasskeyAccountHintPublisher({required this._source, MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('io.palladin.mobile/autofill-request');

  final PasskeyCredentialSource _source;
  final MethodChannel _channel;

  @override
  Future<void> publish({
    required core.SecretKeyHandle privateKey,
    required Iterable<String> vaultIds,
    required AutoFillSourceTicket ticket,
    required void Function() validate,
  }) async {
    final passkeys = await _source.metadata(
      vaultIds: vaultIds,
      validateRequest: validate,
    );
    validate();
    await _channel.invokeMethod<void>('setPasskeyHints', {
      'sessionId': ticket.sessionId,
      'hints': [
        for (final passkey in passkeys)
          {
            'vaultId': passkey.vaultId,
            'entryId': passkey.entryId,
            'rpId': passkey.rpId,
            'username': passkey.username ?? '',
            'label': passkey.label,
          },
      ],
    });
  }
}
