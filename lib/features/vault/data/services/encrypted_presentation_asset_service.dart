import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../datasources/entry_remote_datasource.dart';
import '../datasources/vault_remote_datasource.dart';
import 'entry_v2_crypto_service.dart';
import 'vault_protocol/vault_protocol_bytes.dart';
import 'vault_rotation_crypto_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

enum PresentationAssetTarget {
  vault(1),
  entry(2);

  const PresentationAssetTarget(this.id);
  final int id;
}

enum PresentationAssetMediaType {
  jpeg('image/jpeg', 1),
  png('image/png', 2),
  webp('image/webp', 3);

  const PresentationAssetMediaType(this.wire, this.id);
  final String wire;
  final int id;
}

enum PresentationAssetErrorKind {
  unsupportedFormat,
  tooLarge,
  dimensions,
  corrupt,
  scope,
  network,
}

final class PresentationAssetException implements Exception {
  const PresentationAssetException(this.kind);
  final PresentationAssetErrorKind kind;
}

final class PresentationAssetValue {
  const PresentationAssetValue(this.bytes, this.mediaType);
  final Uint8List bytes;
  final PresentationAssetMediaType mediaType;
  void clear() => bytes.fillRange(0, bytes.length, 0);
}

/// One zero-knowledge pipeline for Vault and Entry presentation assets.
class EncryptedPresentationAssetService {
  EncryptedPresentationAssetService({
    required this._remote,
    required this._entries,
    required this._keys,
    required this._entryCrypto,
  });

  static const maximumPlaintextBytes = 2 * 1024 * 1024;
  static const maximumCiphertextBytes = maximumPlaintextBytes + 100;
  static const maximumDimension = 2048;
  static const maximumPixels = 4 * 1024 * 1024;
  final VaultRemoteDatasource _remote;
  final EntryRemoteDatasource _entries;
  final VaultRotationCryptoService _keys;
  final EntryV2CryptoService _entryCrypto;
  final Set<PresentationAssetValue> _liveValues = {};

  /// Releases an owned decoded byte buffer as soon as its widget is disposed.
  void release(PresentationAssetValue value) {
    _liveValues.remove(value);
    value.clear();
  }

  /// Clears every currently owned decoded buffer when the app locks.
  void lock() {
    for (final value in _liveValues) {
      value.clear();
    }
    _liveValues.clear();
  }

  Future<String> uploadFile({
    required PresentationAssetTarget target,
    required String vaultId,
    String? entryId,
    required File file,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final length = await file.length();
    if (length < 1 || length > maximumPlaintextBytes) {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.tooLarge,
      );
    }
    final bytes = await file.readAsBytes();
    try {
      return await encryptAndUpload(
        target: target,
        vaultId: vaultId,
        entryId: entryId,
        plaintext: bytes,
        memberPrivateKey: memberPrivateKey,
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<String> encryptAndUpload({
    required PresentationAssetTarget target,
    required String vaultId,
    String? entryId,
    required Uint8List plaintext,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final mediaType = _inspect(plaintext);
    final context = await _context(target, vaultId, entryId, memberPrivateKey);
    Uint8List? container, digest;
    try {
      final assetId = _uuidV4();
      final sealed = _call(
        () => core.sealPresentationAsset(
          plaintext: plaintext,
          mime: mediaType.wire,
          scopeJson: _scope(context, vaultId, assetId, entryId),
          baseKey: context.baseKey,
        ),
      );
      container = sealed;
      digest = Uint8List.fromList(sha256.convert(sealed).bytes);
      await _remote.uploadEncryptedAsset(vaultId, {
        'vaultId': vaultId,
        'assetId': assetId,
        'target': target.id,
        'entryId': entryId,
        'mediaType': mediaType.wire,
        'ciphertext': VaultProtocolBytes.base64UrlEncode(sealed),
        'ciphertextSha256': VaultProtocolBytes.base64UrlEncode(digest),
      });
      return 'asset:$assetId';
    } on PresentationAssetException {
      rethrow;
    } on FormatException {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.corrupt,
      );
    } catch (_) {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.network,
      );
    } finally {
      context.clear();
      container?.fillRange(0, container.length, 0);
      digest?.fillRange(0, digest.length, 0);
    }
  }

  Future<PresentationAssetValue> load({
    required String reference,
    required PresentationAssetTarget target,
    required String vaultId,
    String? entryId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final parts = reference.split(':');
    if (parts.length != 2 || parts[0] != 'asset') {
      throw const PresentationAssetException(PresentationAssetErrorKind.scope);
    }
    final assetId = parts[1];
    VaultProtocolBytes.uuid(assetId);
    Uint8List? container;
    Uint8List? digest;
    Uint8List? plaintext;
    _AssetContext? context;
    try {
      final metadata = await _remote.getEncryptedAsset(vaultId, assetId);
      if (metadata.assetId != assetId ||
          metadata.target != target.id ||
          metadata.entryId != entryId ||
          metadata.ciphertextLength < 1 ||
          metadata.ciphertextLength > maximumCiphertextBytes) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.scope,
        );
      }
      container = await _remote.downloadEncryptedAsset(metadata);
      if (container.length != metadata.ciphertextLength) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.corrupt,
        );
      }
      digest = Uint8List.fromList(sha256.convert(container).bytes);
      final expectedDigest = VaultProtocolBytes.base64UrlDecode(
        metadata.ciphertextSha256,
      );
      final digestMatches = VaultProtocolBytes.constantTimeEquals(
        digest,
        expectedDigest,
      );
      expectedDigest.fillRange(0, expectedDigest.length, 0);
      if (!digestMatches) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.corrupt,
        );
      }
      final mediaType = PresentationAssetMediaType.values
          .where((value) => value.wire == metadata.mediaType)
          .firstOrNull;
      if (mediaType == null) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.scope,
        );
      }
      context = await _context(target, vaultId, entryId, memberPrivateKey);
      // The scope comes from the requested resource and current REST heads,
      // never from the container header.
      final opened = _call(
        () => core.openPresentationAsset(
          container: container!,
          scopeJson: _scope(context!, vaultId, assetId, entryId),
          baseKey: context.baseKey,
          expectedMime: mediaType.wire,
        ),
      );
      plaintext = opened.bytes;
      if (_inspect(plaintext) != mediaType) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.corrupt,
        );
      }
      final result = PresentationAssetValue(plaintext, mediaType);
      _liveValues.add(result);
      plaintext = null;
      return result;
    } on PresentationAssetException {
      rethrow;
    } on FormatException {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.corrupt,
      );
    } catch (_) {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.network,
      );
    } finally {
      context?.clear();
      container?.fillRange(0, container.length, 0);
      digest?.fillRange(0, digest.length, 0);
      plaintext?.fillRange(0, plaintext.length, 0);
    }
  }

  Future<void> delete(String vaultId, String reference) {
    final parts = reference.split(':');
    final assetId = parts.length >= 2 ? parts[1] : reference;
    return _remote.deleteEncryptedAsset(vaultId, assetId);
  }

  Future<_AssetContext> _context(
    PresentationAssetTarget target,
    String vaultId,
    String? entryId,
    core.SecretKeyHandle privateKey,
  ) async {
    if (privateKey.isDisposed ||
        (target == PresentationAssetTarget.entry) != (entryId != null)) {
      throw const PresentationAssetException(PresentationAssetErrorKind.scope);
    }
    final vault = await _remote.getEncryptedVault(vaultId);
    final member = MemberKeyAuthority.of(privateKey);
    final organizationId = member.organizationId;
    final generation = vault['memberKeyGeneration'] as int;
    final vaultKeyVersion =
        (vault['currentKeyEpoch'] as Map)['vaultKeyVersion'] as int;
    final vaultKey = await _keys.openMemberVaultKey(
      Map<String, dynamic>.from(vault['memberVaultKey'] as Map),
      privateKey,
      memberKeyVersion: member.keyVersion,
      expectedOrganizationId: organizationId,
      expectedVaultId: vaultId,
      expectedVaultKeyVersion: vaultKeyVersion,
      expectedMemberKeyGeneration: generation,
    );
    if (target == PresentationAssetTarget.vault) {
      return _AssetContext(
        organizationId,
        vaultKeyVersion,
        generation,
        vaultKey,
      );
    }
    try {
      final entry = await _entries.getCanonicalEntry(vaultId, entryId!);
      final keyVersion = entry['currentKeyVersion'] as int;
      final wrapper = Map<String, dynamic>.from(entry['entryKey'] as Map);
      final descriptor = wrapper['descriptor'] as Map;
      final scope = descriptor['scope'] as Map;
      final binding = descriptor['binding'] as Map;
      final wrapperGeneration = descriptor['memberKeyGeneration'] as int;
      // Authenticate the wrapper against the requested resource and REST heads,
      // never against scope/version values copied from the wrapper itself.
      if (scope['organizationId'] != organizationId ||
          scope['vaultId'] != vaultId ||
          scope['entryId'] != entryId ||
          descriptor['keyVersion'] != keyVersion ||
          wrapperGeneration > generation ||
          binding['wrappingVaultKeyVersion'] != vaultKeyVersion) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.scope,
        );
      }
      final entryDek = await _entryCrypto.openEntryDek(
        entryKey: wrapper,
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
      );
      return _AssetContext(organizationId, keyVersion, generation, entryDek);
    } finally {
      vaultKey.dispose();
    }
  }

  PresentationAssetMediaType _inspect(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maximumPlaintextBytes) {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.tooLarge,
      );
    }
    final mime = _call(
      () => core.detectPresentationAssetMediaType(bytes: bytes),
    );
    _call(() => core.validatePresentationAsset(bytes: bytes, mime: mime));
    final type = PresentationAssetMediaType.values.firstWhere(
      (value) => value.wire == mime,
    );
    final decoder = switch (type) {
      PresentationAssetMediaType.png => image.PngDecoder(),
      PresentationAssetMediaType.jpeg => image.JpegDecoder(),
      PresentationAssetMediaType.webp => image.WebPDecoder(),
    };
    try {
      final info = decoder.startDecode(bytes);
      if (info == null) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.corrupt,
        );
      }
      if (info.width < 1 ||
          info.height < 1 ||
          info.width > maximumDimension ||
          info.height > maximumDimension ||
          info.width * info.height > maximumPixels) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.dimensions,
        );
      }
      if (decoder.decodeFrame(0) == null) {
        throw const PresentationAssetException(
          PresentationAssetErrorKind.corrupt,
        );
      }
    } on PresentationAssetException {
      rethrow;
    } catch (_) {
      throw const PresentationAssetException(
        PresentationAssetErrorKind.corrupt,
      );
    }
    return type;
  }

  /// The asset scope from the requested resource and authenticated heads.
  String _scope(
    _AssetContext context,
    String vaultId,
    String assetId,
    String? entryId,
  ) => jsonEncode({
    'organizationId': context.organizationId,
    'vaultId': vaultId,
    'assetId': assetId,
    'target': entryId == null ? 1 : 2,
    'entryId': entryId,
    'keyVersion': context.keyVersion,
    'memberKeyGeneration': context.generation,
  });

  T _call<T>(T Function() operation) {
    try {
      return operation();
    } on core.PalladinCryptoException catch (error) {
      throw PresentationAssetException(switch (error.message) {
        'too-large' => PresentationAssetErrorKind.tooLarge,
        'unsupported-format' => PresentationAssetErrorKind.unsupportedFormat,
        'scope-mismatch' || 'invalid-scope' => PresentationAssetErrorKind.scope,
        _ => PresentationAssetErrorKind.corrupt,
      });
    }
  }

  String _uuidV4() {
    final b = Uint8List.fromList(
      List.generate(16, (_) => Random.secure().nextInt(256)),
    );
    b[6] = (b[6] & 15) | 64;
    b[8] = (b[8] & 63) | 128;
    final h = VaultProtocolBytes.hexEncode(b);
    b.fillRange(0, b.length, 0);
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

final class _AssetContext {
  _AssetContext(
    this.organizationId,
    this.keyVersion,
    this.generation,
    this.baseKey,
  );
  final String organizationId;
  final int keyVersion, generation;
  final core.SecretKeyHandle baseKey;
  void clear() => baseKey.dispose();
}
