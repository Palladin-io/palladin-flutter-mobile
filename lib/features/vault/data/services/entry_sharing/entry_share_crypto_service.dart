import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../domain/entities/entry_share.dart';
import 'entry_share_aad.dart';
import 'entry_share_secrets.dart';

final class PreparedEntryShare {
  const PreparedEntryShare({required this.packet, required this.secrets});
  final EntryShareCiphertext packet;
  final EntryShareSecrets secrets;
  void dispose() => secrets.dispose();
}

/// Only this service seals/opens sharing snapshots. Neither MK/VK nor EntryDEK
/// is an input. The caller owns the returned in-memory capability until disposal.
base class EntryShareCryptoService {
  const EntryShareCryptoService();
  static const maximumCiphertextBytes = 262144;

  Future<PreparedEntryShare> prepare({
    required EntryShareScope scope,
    required EntryShareSnapshot snapshot,
  }) async {
    try {
      final prepared = core.entrySharePrepare(
        scopeJson: entryShareScopeJson(scope),
        snapshotJson: jsonEncode(snapshot.toJson()),
      );
      return PreparedEntryShare(
        packet: EntryShareCiphertext(
          nonce: base64Encode(prepared.nonce),
          ciphertext: base64Encode(prepared.ciphertext),
        ),
        secrets: EntryShareSecrets(
          key: prepared.key,
          accessToken: prepared.accessToken,
        ),
      );
    } on core.PalladinCryptoException {
      throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
    }
  }

  Future<EntryShareSnapshot> open({
    required EntryShareCiphertext packet,
    required EntryShareScope authority,
    required String requestedShareId,
    required Uint8List key,
  }) async {
    try {
      final snapshot = core.entryShareOpen(
        packetJson: jsonEncode({
          'nonce': packet.nonce,
          'ciphertext': packet.ciphertext,
        }),
        authorityJson: entryShareScopeJson(authority),
        requestedShareId: requestedShareId,
        key: key,
      );
      return EntryShareSnapshot.fromJson(jsonDecode(snapshot));
    } catch (_) {
      throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
    }
  }
}
