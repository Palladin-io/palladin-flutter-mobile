import 'dart:typed_data';

import '../../support/vector_helpers.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';

void main() {
  const organizationId = 'organization-id';
  const vaultId = 'vault-id';
  const epoch = VaultKeyEpoch(
    vaultKeyVersion: 1,
    vdkVersion: 1,
    agentMessageKeyVersion: 1,
    manifestSigningKeyVersion: 1,
  );
  const wrapper = MemberVaultKeyWrapperMetadata(
    wrapperSuiteId: 'palladin-x25519-sealedbox-v1',
    wrappedKeyVersion: 1,
    memberKeyGeneration: 1,
    recipientKeyVersion: 1,
    recipientFingerprint: 'fingerprint',
  );

  void install(
    VaultSessionStore store, {
    required core.SecretKeyHandle vaultKey,
    core.SecretKeyHandle? vaultDiscoveryKey,
    String vault = vaultId,
  }) => store.install(
    organizationId: organizationId,
    vaultId: vault,
    vaultKey: vaultKey,
    vaultDiscoveryKey: vaultDiscoveryKey,
    epoch: epoch,
    memberKeyGeneration: 1,
    wrapper: wrapper,
  );

  test('clear disposes every unlocked Vault session', () {
    final store = VaultSessionStore();
    final vaultKey = testVaultKey(7);
    final discoveryKey = testVaultDiscoveryKey(9);
    final otherKey = testVaultKey(8);
    install(store, vaultKey: vaultKey, vaultDiscoveryKey: discoveryKey);
    install(store, vaultKey: otherKey, vault: 'other-vault-id');

    store.clear();

    expect(store.unlockedVaultIds, isEmpty);
    expect(vaultKey.isDisposed, isTrue);
    expect(discoveryKey.isDisposed, isTrue);
    expect(otherKey.isDisposed, isTrue);
    expect(
      () => store.vaultKey(organizationId: organizationId, vaultId: vaultId),
      throwsStateError,
    );
  });

  test('replacing and removing a session dispose its handles', () {
    final store = VaultSessionStore();
    final firstKey = testVaultKey(1);
    final firstDiscovery = testVaultDiscoveryKey(2);
    final nextKey = testVaultKey(3);
    install(store, vaultKey: firstKey, vaultDiscoveryKey: firstDiscovery);

    install(store, vaultKey: nextKey);

    expect(firstKey.isDisposed, isTrue);
    expect(firstDiscovery.isDisposed, isTrue);
    expect(
      store.vaultKey(organizationId: organizationId, vaultId: vaultId),
      same(nextKey),
    );

    store.remove(vaultId);

    expect(nextKey.isDisposed, isTrue);
    expect(store.contains(vaultId), isFalse);
  });

  test('hands out borrowed handles that stay owned by the session', () {
    final store = VaultSessionStore();
    final vaultKey = testVaultKey(7);
    final discoveryKey = testVaultDiscoveryKey(9);
    install(store, vaultKey: vaultKey, vaultDiscoveryKey: discoveryKey);

    final borrowed = store.vaultKey(
      organizationId: organizationId,
      vaultId: vaultId,
    );
    final borrowedDiscovery = store.vaultDiscoveryKey(
      organizationId: organizationId,
      vaultId: vaultId,
    );

    expect(borrowed, same(vaultKey));
    expect(borrowedDiscovery, same(discoveryKey));
    expect(
      store.vaultKey(organizationId: organizationId, vaultId: vaultId),
      same(borrowed),
    );
    expect(
      () => store.vaultKey(organizationId: 'other-org', vaultId: vaultId),
      throwsStateError,
    );
    expect(vaultKey.isDisposed, isFalse);
  });

  test(
    'a failed open with a borrowed key leaves the session key intact',
    () async {
      final store = VaultSessionStore();
      install(store, vaultKey: testVaultKey(7));
      final descriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.memberVaultMetadata,
        scope: EnvelopeScope(
          organizationId: EnvelopeId.parse(
            '00112233-4455-6677-8899-aabbccddeeff',
          ),
          vaultId: EnvelopeId.parse('11112222-3333-4444-8555-666677778888'),
        ),
        resourceRevision: 1,
        keyVersion: 1,
        memberKeyGeneration: 1,
      );
      const suite = XChaChaVaultEnvelopeSuite();
      final borrowed = store.vaultKey(
        organizationId: organizationId,
        vaultId: vaultId,
      );
      final payload = await suite.seal(
        descriptor: descriptor,
        rootKey: borrowed,
        plaintext: Uint8List.fromList([1, 2, 3]),
      );
      final tampered = payload.bytes..[30] ^= 1;

      await expectLater(
        suite.open(
          descriptor: descriptor,
          rootKey: borrowed,
          payload: EncodedSuitePayload.fromBytes(tampered),
        ),
        throwsA(isA<EnvelopeException>()),
      );

      expect(borrowed.isDisposed, isFalse);
      expect(
        await suite.open(
          descriptor: descriptor,
          rootKey: store.vaultKey(
            organizationId: organizationId,
            vaultId: vaultId,
          ),
          payload: payload,
        ),
        [1, 2, 3],
      );
    },
  );

  test('Member key replacement and clear advance the session generation', () {
    final store = VaultSessionStore();
    final initialGeneration = store.memberKeySessionGeneration;

    store.setMemberPrivateKey(testMemberPrivateKey(1));
    expect(store.memberKeySessionGeneration, initialGeneration + 1);

    store.setMemberPrivateKey(testMemberPrivateKey(7));
    expect(store.memberKeySessionGeneration, initialGeneration + 2);

    store.clear();
    expect(store.memberKeySessionGeneration, initialGeneration + 3);
  });

  test('clear drops the borrowed Member key without disposing it', () {
    final store = VaultSessionStore();
    final memberKey = testMemberPrivateKey();
    store.setMemberPrivateKey(memberKey);
    expect(store.memberPrivateKey(), same(memberKey));

    store.clear();

    expect(memberKey.isDisposed, isFalse);
    expect(store.memberPrivateKey, throwsStateError);
  });

  test('rejects a handle that is not a Member private key', () {
    final store = VaultSessionStore();
    expect(
      () => store.setMemberPrivateKey(testMasterKey()),
      throwsArgumentError,
    );
    expect(store.memberPrivateKey, throwsStateError);
  });

  test('failed replacement keeps the previous session and disposes the '
      'rejected handle', () {
    final store = VaultSessionStore();
    final originalKey = testVaultKey(7);
    install(store, vaultKey: originalKey);
    final wrongKind = testEntryKey();

    expect(() => install(store, vaultKey: wrongKind), throwsArgumentError);

    expect(wrongKind.isDisposed, isTrue);
    expect(originalKey.isDisposed, isFalse);
    expect(
      store.vaultKey(organizationId: organizationId, vaultId: vaultId),
      same(originalKey),
    );
  });
}
