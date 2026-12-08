// Frozen pre-Rust Entry sharing v1 service, differential reference.
import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'package:mobile_palladin/features/vault/domain/entities/entry_share.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'dart_entry_share_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_sharing/entry_share_secrets.dart';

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
    Uint8List? plaintext;
    Uint8List? key;
    Uint8List? bearer;
    try {
      final aad = entryShareAad(scope);
      plaintext = utf8.encode(jsonEncode(snapshot.toJson()));
      if (plaintext.length + 16 > maximumCiphertextBytes) {
        throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
      }
      key = core.randomBytes(length: 32);
      bearer = core.randomBytes(length: 32);
      final nonce = core.randomBytes(length: 24);
      final ciphertext = core.xchachaSeal(
        plaintext: plaintext,
        aad: aad,
        nonce: nonce,
        key: key,
      );
      return PreparedEntryShare(
        packet: EntryShareCiphertext(
          nonce: base64Encode(nonce),
          ciphertext: base64Encode(ciphertext),
        ),
        secrets: EntryShareSecrets(key: key, accessToken: bearer),
      );
    } catch (_) {
      key?.fillRange(0, key.length, 0);
      bearer?.fillRange(0, bearer.length, 0);
      throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
    } finally {
      plaintext?.fillRange(0, plaintext.length, 0);
    }
  }

  Future<EntryShareSnapshot> open({
    required EntryShareCiphertext packet,
    required EntryShareScope authority,
    required String requestedShareId,
    required Uint8List key,
  }) async {
    // Borrowed caller keys can be wiped while this call is awaiting.
    // Copy now, then the caller's generation guard decides whether to publish.
    final keyCopy = Uint8List.fromList(key);
    Uint8List? plaintext;
    try {
      if (authority.shareId != requestedShareId || keyCopy.length != 32) {
        throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
      }
      final aad = entryShareAad(authority);
      final nonce = VaultProtocolBytes.base64Decode(
        packet.nonce,
        maximumBytes: 24,
      );
      final ciphertext = VaultProtocolBytes.base64Decode(
        packet.ciphertext,
        maximumBytes: maximumCiphertextBytes,
      );
      if (nonce.length != 24 || ciphertext.length < 16) {
        throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
      }
      plaintext = core.xchachaOpen(
        ciphertext: ciphertext,
        aad: aad,
        nonce: nonce,
        key: keyCopy,
      );
      return EntryShareSnapshot.fromJson(jsonDecode(utf8.decode(plaintext)));
    } catch (_) {
      throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
      plaintext?.fillRange(0, plaintext.length, 0);
    }
  }
}
