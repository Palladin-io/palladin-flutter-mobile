import 'package:flutter/services.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'autofill_source_access_service.dart';
import 'passkey_credential_source.dart';

/// iOS: offers current passkeys in the system suggestions. Identities are
/// hints only; every use still unlocks the provider and resolves the current
/// Member index. Revocation clears them with the rest of the provider state.
final class PasskeyIdentityPublisher {
  PasskeyIdentityPublisher({required this._source, MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('io.palladin.mobile/autofill');

  final PasskeyCredentialSource _source;
  final MethodChannel _channel;
  String? _published;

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
