import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

/// Pre-CVT-690 generic XChaCha path (Dart-built KDF info and AAD, subkey
/// handle, generic seal/open), kept only for the differential gate.
abstract final class ReferenceDescriptorEnvelope {
  static core.SecretKeyHandle _subkey(
    core.SecretKeyHandle root,
    EnvelopeDescriptor descriptor,
  ) => vectors.deriveSuiteSubkey(
    root: root,
    info: vectors.encodeKdfContext(contextJson: descriptor.coreModelJson),
  );

  static Uint8List seal(
    EnvelopeDescriptor descriptor,
    core.SecretKeyHandle root,
    Uint8List plaintext,
  ) {
    final derived = _subkey(root, descriptor);
    try {
      return vectors.vaultXchachaSeal(
        plaintext: plaintext,
        key: derived,
        aad: descriptor.encodeAad(),
      );
    } finally {
      derived.dispose();
    }
  }

  static Uint8List open(
    EnvelopeDescriptor descriptor,
    core.SecretKeyHandle root,
    Uint8List payload,
  ) {
    final derived = _subkey(root, descriptor);
    try {
      return vectors.vaultXchachaOpen(
        payload: payload,
        key: derived,
        aad: descriptor.encodeAad(),
      );
    } finally {
      derived.dispose();
    }
  }
}
