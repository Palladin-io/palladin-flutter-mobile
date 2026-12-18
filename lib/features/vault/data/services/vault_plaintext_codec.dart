import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../domain/entities/vault_plaintext.dart';

/// Vault plaintext kinds with one canonical writer in the shared core.
enum VaultPlaintextKind {
  memberVaultMetadata,
  memberIndex,
  memberSecret,
  agentDiscovery,
  grantPayload,
  grantPayloadV2,
  grantPayloadV3,
}

/// Validates and canonically encodes Vault plaintext through the shared core,
/// so every client writes byte-identical, policy-checked plaintext.
abstract final class VaultPlaintextCodec {
  static Uint8List encode(
    VaultPlaintextKind kind,
    Map<String, Object?> value,
  ) => _guard(
    () => core.plaintextEncode(kind: kind.name, valueJson: jsonEncode(value)),
  );

  /// The validated, normalized value of opened plaintext bytes.
  static Map<String, dynamic> parse(VaultPlaintextKind kind, Uint8List bytes) {
    final value = jsonDecode(
      _guard(() => core.plaintextParse(kind: kind.name, bytes: bytes)),
    );
    if (value is! Map<String, dynamic>) {
      throw const VaultPlaintextFormatException('Plaintext is not an object.');
    }
    return value;
  }

  static Uint8List encodeGrantPayload(Map<String, Object?> payload) =>
      encode(switch (payload['schema']) {
        'palladin.grant-payload.v2' => VaultPlaintextKind.grantPayloadV2,
        'palladin.grant-payload.v3' => VaultPlaintextKind.grantPayloadV3,
        _ => VaultPlaintextKind.grantPayload,
      }, payload);

  /// The Member list and search projection: the first 20 text/multiline
  /// custom fields in field order, as in every other client.
  static Map<String, Object?> memberIndex(MemberSecret secret) =>
      _project(VaultPlaintextKind.memberIndex, secret)!;

  /// [memberIndex] of a canonical MemberSecret object.
  static Map<String, Object?> memberIndexOfJson(Map<String, Object?> secret) =>
      _projectJson(VaultPlaintextKind.memberIndex, secret)!;

  /// The Agent Discovery plaintext, or `null` for a non-discoverable Entry.
  static Map<String, Object?>? agentDiscovery(MemberSecret secret) =>
      _project(VaultPlaintextKind.agentDiscovery, secret);

  /// [agentDiscovery] of an authenticated canonical MemberSecret object.
  static Map<String, Object?>? agentDiscoveryOfJson(
    Map<String, dynamic> secret,
  ) => _projectJson(VaultPlaintextKind.agentDiscovery, secret);

  static Map<String, Object?>? _project(
    VaultPlaintextKind kind,
    MemberSecret secret,
  ) => _projectJson(kind, secret.toJson());

  static Map<String, Object?>? _projectJson(
    VaultPlaintextKind kind,
    Map<String, Object?> secret,
  ) {
    final projected = _guard(
      () => core.plaintextProject(
        kind: kind.name,
        secretJson: jsonEncode(secret),
        fieldIds: const [],
        nowMs: 0,
      ),
    );
    return jsonDecode(projected) as Map<String, Object?>?;
  }

  static T _guard<T>(T Function() operation) {
    try {
      return operation();
    } on core.PalladinCryptoException catch (error) {
      throw VaultPlaintextFormatException(error.message);
    }
  }
}
