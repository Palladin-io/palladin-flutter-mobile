import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../vault/data/models/member_sync_models.dart';
import '../../vault/data/services/local_current_entry_service.dart';
import '../../vault/data/services/member_sync_service.dart';
import '../../vault/domain/entities/entry_entity.dart';
import '../../vault/domain/entities/member_index_entry.dart';
import '../domain/autofill_domain.dart';
import 'autofill_credential_source.dart';

/// A passkey Entry whose MemberIndex names exactly the request's rpId. Only
/// metadata: no MemberSecret has been opened to build it.
final class PasskeyCandidate {
  const PasskeyCandidate._({
    required this.vaultId,
    required this.entryId,
    required this.label,
    required this.username,
    required this.icon,
    required this.revision,
    required this.keyVersion,
    required this.rpId,
    required this._owner,
  });
  final String vaultId;
  final String entryId;
  final String label;
  final String? username;
  final String? icon;
  final String revision;
  final int keyVersion;
  final String rpId;
  final Object _owner;
}

/// The WebAuthn assertion fields, base64url encoded. Holds no key material.
final class PasskeyAssertion {
  const PasskeyAssertion({
    required this.credentialId,
    required this.authenticatorData,
    required this.signature,
    required this.userHandle,
    required this.accessContext,
  });
  final String credentialId;
  final String authenticatorData;
  final String signature;
  final String? userHandle;

  /// The lease the native owner rechecks under its source fence.
  final MemberOfflineAccessContext accessContext;

  Map<String, Object?> toJson() => {
    'credentialId': credentialId,
    'authenticatorData': authenticatorData,
    'signature': signature,
    'userHandle': userHandle,
    'accessContext': accessContext.toJson(),
  };
}

/// What the OS needs to suggest a passkey before the provider is unlocked.
/// `credentialId` and `userHandle` are public WebAuthn identifiers.
final class PasskeyIdentity {
  const PasskeyIdentity({
    required this.vaultId,
    required this.entryId,
    required this.rpId,
    required this.username,
    required this.credentialId,
    required this.userHandle,
  });
  final String vaultId;
  final String entryId;
  final String rpId;
  final String username;
  final String credentialId;
  final String userHandle;

  Map<String, Object?> toJson() => {
    'vaultId': vaultId,
    'entryId': entryId,
    'rpId': rpId,
    'username': username,
    'credentialId': credentialId,
    'userHandle': userHandle,
  };
}

/// Reads and uses stored passkeys for a provider request.
///
/// SECURITY: the native request owner authorizes the rpId for the calling
/// origin (Apple's associated-domain check, or Android's privileged-browser
/// origin and Digital Asset Links). This class only narrows to Entries that
/// were registered for exactly that rpId and never trusts the Entry's rpId as
/// the expected value.
class PasskeyCredentialSource {
  PasskeyCredentialSource({
    required this._memberIndex,
    required this._localEntries,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final MemberIndexReader _memberIndex;
  final LocalCurrentEntryService _localEntries;
  final DateTime Function() _now;

  Future<List<PasskeyCandidate>> candidates({
    required Iterable<String> vaultIds,
    required String rpId,
    required void Function() validateRequest,
  }) async {
    _requireRpId(rpId);
    validateRequest();
    final result = <PasskeyCandidate>[];
    for (final vaultId in vaultIds.toSet()) {
      await _memberIndex.waitForCurrent(vaultId);
      validateRequest();
      for (final entry in _memberIndex.entries(vaultId)) {
        if (!_matches(entry, rpId)) continue;
        result.add(
          PasskeyCandidate._(
            vaultId: vaultId,
            entryId: entry.entryId,
            label: entry.memberLabel,
            username: entry.username,
            icon: entry.iconReference,
            revision: entry.revision,
            keyVersion: entry.currentKeyVersion,
            rpId: rpId,
            owner: this,
          ),
        );
      }
    }
    validateRequest();
    result.sort((a, b) {
      final label = a.label.compareTo(b.label);
      if (label != 0) return label;
      final vault = a.vaultId.compareTo(b.vaultId);
      return vault != 0 ? vault : a.entryId.compareTo(b.entryId);
    });
    return List.unmodifiable(result);
  }

  /// Signs `authenticatorData || clientDataHash` with the chosen passkey. An
  /// unlocked provider plus this explicit choice is the user verification.
  Future<PasskeyAssertion> sign({
    required PasskeyCandidate candidate,
    required String rpId,
    required Uint8List clientDataHash,
    required Set<String> allowCredentials,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
  }) => _withSecret(
    candidate: candidate,
    rpId: rpId,
    memberPrivateKey: memberPrivateKey,
    validateRequest: validateRequest,
    use: (secret, content, context) {
      if (allowCredentials.isNotEmpty &&
          !allowCredentials.contains(content['credentialId'])) {
        throw const AutoFillCredentialException(
          AutoFillCredentialFailure.bindingMismatch,
        );
      }
      final result = jsonDecode(
        core.passkeySign(
          secretJson: jsonEncode(secret),
          expectedRpId: rpId,
          clientDataHash: clientDataHash,
        ),
      ) as Map<String, dynamic>;
      return PasskeyAssertion(
        credentialId: result['credentialId'] as String,
        authenticatorData: result['authenticatorData'] as String,
        signature: result['signature'] as String,
        userHandle: result['userHandle'] as String?,
        accessContext: context,
      );
    },
  );

  /// The stored passkey registered for this account or excluded by the
  /// service, if any. Opens only passkeys of exactly this rpId.
  Future<PasskeyCandidate?> duplicate({
    required Iterable<String> vaultIds,
    required String rpId,
    required String userHandle,
    required Set<String> excludeCredentials,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
  }) async {
    for (final candidate in await candidates(
      vaultIds: vaultIds,
      rpId: rpId,
      validateRequest: validateRequest,
    )) {
      final match = await _withSecret(
        candidate: candidate,
        rpId: rpId,
        memberPrivateKey: memberPrivateKey,
        validateRequest: validateRequest,
        use: (_, content, _) =>
            content['userHandle'] == userHandle ||
            excludeCredentials.contains(content['credentialId']),
      );
      if (match) return candidate;
    }
    return null;
  }

  /// Every current passkey with its rpId, from metadata only. Account names
  /// for system suggestions; never authority to sign.
  Future<List<PasskeyCandidate>> metadata({
    required Iterable<String> vaultIds,
    required void Function() validateRequest,
  }) async {
    final result = <PasskeyCandidate>[];
    for (final vaultId in vaultIds.toSet()) {
      await _memberIndex.waitForCurrent(vaultId);
      validateRequest();
      for (final entry in _memberIndex.entries(vaultId)) {
        if (!_eligible(entry)) continue;
        for (final rpId in _domains(entry)) {
          result.add(
            PasskeyCandidate._(
              vaultId: vaultId,
              entryId: entry.entryId,
              label: entry.memberLabel,
              username: entry.username,
              icon: entry.iconReference,
              revision: entry.revision,
              keyVersion: entry.currentKeyVersion,
              rpId: rpId,
              owner: this,
            ),
          );
        }
      }
    }
    validateRequest();
    return List.unmodifiable(result);
  }

  /// Changes whenever a passkey that could be suggested changes; metadata only.
  Future<String> identityRevision({
    required Iterable<String> vaultIds,
    required void Function() validateRequest,
  }) async {
    final parts = <String>[];
    for (final vaultId in vaultIds.toSet()) {
      await _memberIndex.waitForCurrent(vaultId);
      validateRequest();
      for (final entry in _memberIndex.entries(vaultId)) {
        if (!_eligible(entry)) continue;
        parts.add(
          [
            vaultId,
            entry.entryId,
            entry.revision,
            entry.currentKeyVersion,
            ...(_domains(entry).toList()..sort()),
          ].join('\u0000'),
        );
      }
    }
    return (parts..sort()).join('\n');
  }

  /// Identities of every current passkey, for the OS suggestion list.
  Future<List<PasskeyIdentity>> identities({
    required Iterable<String> vaultIds,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
  }) async {
    final result = <PasskeyIdentity>[];
    for (final vaultId in vaultIds.toSet()) {
      await _memberIndex.waitForCurrent(vaultId);
      validateRequest();
      final rpIds = {
        for (final entry in _memberIndex.entries(vaultId))
          if (_eligible(entry)) ..._domains(entry),
      };
      for (final rpId in rpIds) {
        for (final candidate in await candidates(
          vaultIds: [vaultId],
          rpId: rpId,
          validateRequest: validateRequest,
        )) {
          final identity = await _withSecret(
            candidate: candidate,
            rpId: rpId,
            memberPrivateKey: memberPrivateKey,
            validateRequest: validateRequest,
            use: (_, content, _) {
              final userHandle = content['userHandle'];
              // An imported passkey without a user handle cannot be offered
              // as a discoverable credential.
              if (userHandle is! String || userHandle.isEmpty) return null;
              return PasskeyIdentity(
                vaultId: candidate.vaultId,
                entryId: candidate.entryId,
                rpId: rpId,
                username: (content['username'] as String?) ?? '',
                credentialId: content['credentialId'] as String,
                userHandle: userHandle,
              );
            },
          );
          if (identity != null) result.add(identity);
        }
      }
    }
    return List.unmodifiable(result);
  }

  Future<T> _withSecret<T>({
    required PasskeyCandidate candidate,
    required String rpId,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
    required T Function(
      Map<String, dynamic> secret,
      Map<String, dynamic> content,
      MemberOfflineAccessContext context,
    )
    use,
  }) async {
    void validate() => _validateCandidate(candidate, rpId, validateRequest);

    validate();
    LocalCurrentEntryReveal? reveal;
    try {
      reveal = await _localEntries.revealCurrentWithAuthority(
        vaultId: candidate.vaultId,
        entryId: candidate.entryId,
        memberPrivateKey: memberPrivateKey,
      );
      validate();
      final snapshot = reveal.snapshot;
      final context = reveal.accessContext;
      final secret = snapshot.canonicalSecret;
      final content = secret?['content'];
      if (secret == null ||
          content is! Map<String, dynamic> ||
          snapshot.entry['id'] != candidate.entryId ||
          snapshot.entry['vaultId'] != candidate.vaultId ||
          context.vaultId != candidate.vaultId ||
          snapshot.entry['organizationId'] != context.organizationId ||
          snapshot.entry['currentRevision'] != candidate.revision ||
          snapshot.entry['currentKeyVersion'] != candidate.keyVersion ||
          snapshot.entry['state'] != 'active' ||
          secret['entryType'] != 'passkey' ||
          content['rpId'] != rpId) {
        throw const AutoFillCredentialException(
          AutoFillCredentialFailure.bindingMismatch,
        );
      }
      validateAutoFillLease(context, _now());
      return use(secret, content, context);
    } finally {
      reveal?.clear();
    }
  }

  void _validateCandidate(
    PasskeyCandidate candidate,
    String rpId,
    void Function() validateRequest,
  ) {
    validateRequest();
    if (!identical(candidate._owner, this) ||
        candidate.rpId != rpId ||
        !_memberIndex
            .entries(candidate.vaultId)
            .any(
              (entry) =>
                  _matches(entry, rpId) &&
                  entry.entryId == candidate.entryId &&
                  entry.revision == candidate.revision &&
                  entry.currentKeyVersion == candidate.keyVersion,
            )) {
      throw const AutoFillCredentialException(
        AutoFillCredentialFailure.staleSelection,
      );
    }
  }

  static void _requireRpId(String rpId) {
    if (normalizeAutoFillDomain(rpId) != rpId) {
      throw const AutoFillCredentialException(
        AutoFillCredentialFailure.invalidHost,
      );
    }
  }

  static bool _matches(MemberIndexEntry entry, String rpId) =>
      _eligible(entry) && _domains(entry).contains(rpId);

  static bool _eligible(MemberIndexEntry entry) =>
      !entry.corrupt &&
      entry.state == MemberEntryState.active &&
      entry.entryType == EntryType.passkey.toWire();

  // The MemberIndex `urlDomain` of a passkey carries its rpId.
  static Set<String> _domains(MemberIndexEntry entry) => entry.autofillDomains
      .map(normalizeAutoFillDomain)
      .whereType<String>()
      .toSet();
}
