import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/recovery/data/models/recover_account_request.dart';

void main() {
  test('recovery request carries the unpadded base64url proof', () {
    final proof = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final expected = base64Url.encode(proof).replaceAll('=', '');
    final request = RecoverAccountRequest(
      baseCredentialRevision: 1,
      basePrivateKeyWrapRevision: 1,
      newKdfSalt: Uint8List(16),
      newEncryptedPrivateKey: Uint8List(48),
      newRecoverySalt: Uint8List(16),
      newEncryptedPrivateKeyByRecovery: Uint8List(48),
      recoveryProof: proof,
    );

    final json = request.toJson();
    expect(json['recoveryProof'], expected);
    expect(json['securityVersion'], 2);
    expect(json['kdfProfileId'], 'identity-argon2id-account-secret-v2');
    request.wipeSecrets();
    expect(proof, everyElement(0));
  });
}
