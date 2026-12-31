import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/key_wrapper/key_wrapper.dart' show WrapperSuite;
import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../agents/data/datasources/agents_remote_data_source.dart';
import '../../../agents/domain/entities/agent.dart';
import '../../../autofill/data/autofill_mutation_notifier.dart';
import '../../../grants/data/datasources/grants_remote_datasource.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../vault/data/datasources/entry_remote_datasource.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
import '../../../vault/data/models/entry_v2_contracts.dart';
import '../../../vault/data/services/agent_visibility_projector.dart';
import '../../../vault/data/services/canonical_entry_detail_service.dart';
import '../../../vault/data/services/entry_sharing/entry_share_copy_vault_authority.dart';
import '../../../vault/data/services/entry_v2_crypto_service.dart';
import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/data/services/member_sync_session_authority_provider.dart';
import '../../../vault/data/services/vault_crypto_service.dart';
import '../../../vault/domain/entities/agent_visibility_policy.dart';
import '../../../vault/domain/entities/custom_field.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../domain/entities/submission_review.dart';
import '../../domain/repositories/submission_review_repository.dart';
import '../datasources/submission_remote_datasource.dart';
import '../services/submission_secret.dart';

/// Verifies, decrypts and decides Agent submissions on-device.
///
/// Every key use is bound to an independent authority: the organization and
/// principal of the session's own access token, the Member key and its
/// authenticated version, the Agent named by the authorized pending list and
/// the Agent-signed target. Responses being validated never supply them.
/// No plaintext is cached here; callers hold the opened review in memory.
class SubmissionReviewRepositoryImpl implements SubmissionReviewRepository {
  SubmissionReviewRepositoryImpl({
    required this._remote,
    required this._sessionAuthority,
    required this._keys,
    required this._agents,
    required this._grants,
    required this._vaults,
    required this._entries,
    required this._vaultCrypto,
    required this._entryCrypto,
    required this._canonical,
    required this._index,
    required this._autoFill,
    String Function()? newId,
  }) : _newId = newId ?? CustomField.newId;

  final SubmissionRemoteDatasource _remote;
  final MemberSyncSessionAuthorityProvider _sessionAuthority;
  final VaultSessionStore _keys;
  final AgentsRemoteDataSource _agents;
  final GrantsRemoteDatasource _grants;
  final VaultRemoteDatasource _vaults;
  final EntryRemoteDatasource _entries;
  final VaultCryptoService _vaultCrypto;
  final EntryV2CryptoService _entryCrypto;
  final CanonicalEntryDetailService _canonical;
  final MemberIndexReader _index;
  final AutoFillMutationNotifier _autoFill;
  final String Function() _newId;

  /// Bumped by [clear] and per submission on each decision, so an open still
  /// in flight never returns plaintext of a locked session or decided case.
  int _clears = 0;
  final _decisions = <String, int>{};

  @override
  void clear() {
    _clears++;
    _decisions.clear();
  }

  String _version(String submissionId) =>
      '$_clears:${_decisions[submissionId] ?? 0}';

  void _decided(String submissionId) =>
      _decisions[submissionId] = (_decisions[submissionId] ?? 0) + 1;

  @override
  Future<List<SubmissionListItem>> list(SubmissionListState state) async {
    try {
      final items = await _remote.list(state);
      return [for (final raw in items) ?_listItem(raw)];
    } on DioException catch (error) {
      throw SubmissionException(_classify(error));
    }
  }

  @override
  Future<SubmissionReview> open(
    String submissionId, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final version = _version(submissionId);
    final authority = await _authority(memberPrivateKey);
    final opened = await _guard(() => _open(submissionId, authority));
    final agent = await _optionalAgent(opened.agentId);
    final target = opened.isUpdate
        ? await _targetPresentation(opened.target)
        : null;
    authority.assertCurrent();
    if (_version(submissionId) != version) {
      throw const SubmissionException(SubmissionErrorKind.decided);
    }
    final payload = opened.payload;
    final kind = opened.isUpdate
        ? SubmissionKind.passwordUpdate
        : SubmissionKind.newEntry;
    return SubmissionReview(
      submissionId: submissionId,
      agentId: opened.agentId,
      agentName: agent?.name ?? opened.agentName,
      agentIconKey: agent?.iconKey,
      agentIconColor: agent?.iconColor,
      kind: kind,
      entryType: payload.entryType,
      createdAt: opened.createdAt,
      canCreate: payload.canCreateEntry,
      replacesSecret: opened.isUpdate && payload.replacesSecret,
      label: payload.label,
      description: payload.description,
      username: payload.username,
      password: payload.password,
      value: payload.value,
      url: payload.url,
      notes: payload.notes,
      customFields: payload.reviewFields,
      suggestedVaultId: opened.target['suggestedVaultId'] as String?,
      target: target,
    );
  }

  @override
  Future<Map<String, SubmissionCardLabels>> cardLabels(
    List<String> submissionIds, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    if (submissionIds.isEmpty) return const {};
    final clears = _clears;
    final versions = {for (final id in submissionIds) id: _version(id)};
    final authority = await _authority(memberPrivateKey);
    final listed = [
      for (final state in SubmissionListState.values)
        ...await _guard(() => _remote.list(state)),
    ];
    final keys = await _guard(() => _openApproverKeys(authority));
    final labels = <String, SubmissionCardLabels>{};
    try {
      for (final id in submissionIds) {
        try {
          final opened = await _guard(
            () => _open(id, authority, listedItems: listed, sharedKeys: keys),
          );
          final target = opened.isUpdate
              ? await _targetPresentation(opened.target)
              : null;
          labels[id] = SubmissionCardLabels(
            entryLabel: target?.label ?? opened.payload.label,
            host: submissionHost(opened.payload.url),
            target: target,
          );
        } on SubmissionException catch (error) {
          if (error.kind == SubmissionErrorKind.locked) rethrow;
          if (error.kind == SubmissionErrorKind.unverified ||
              error.kind == SubmissionErrorKind.decided) {
            labels[id] = const SubmissionCardLabels();
          }
          // One unreadable submission never hides the rest of the list.
          AppLogger.w('Submissions', 'Submission labels unavailable');
        }
      }
    } finally {
      keys.dispose();
    }
    if (clears != _clears) {
      throw const SubmissionException(SubmissionErrorKind.locked);
    }
    // A submission decided while its labels were read never gets them back.
    labels.removeWhere((id, _) => _version(id) != versions[id]);
    return labels;
  }

  @override
  Future<SubmissionAgentAccess> agentAccess({
    required String agentId,
    required String vaultId,
    String? entryId,
  }) => _guard(() => _coverage(agentId, vaultId, entryId));

  @override
  Future<SubmissionApproval> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
    required bool grantAgent,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final authority = await _authority(memberPrivateKey);
    // A decision re-verifies the current server state, never a cached review.
    final opened = await _guard(() => _open(submissionId, authority));
    if (!opened.payload.canCreateEntry) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    final secret = newEntrySecretFromSubmission(
      opened.payload,
      label: label,
      iconReference: iconReference,
    );
    final vault = await _guard(() => _vaults.getEncryptedVault(vaultId));
    authority.assertCurrent();
    final EntryShareCopyVaultAuthority coordinates;
    try {
      // The selected Vault and the token organization are the authority for
      // the Vault response, exactly as for saving a shared copy.
      coordinates = EntryShareCopyVaultAuthority.read(
        vault,
        vaultId,
        authority.owner,
      );
    } catch (_) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    final OpenedVaultProjection projection;
    try {
      projection = await _vaultCrypto.openVaultProjection(
        json: vault,
        memberPrivateKey: memberPrivateKey,
        memberKeyVersion: authority.memberKeyVersion,
        organizationId: authority.organizationId,
        vaultId: vaultId,
      );
    } catch (_) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    try {
      final discoveryKey =
          projection.vaultDiscoveryKey ??
          (throw const SubmissionException(SubmissionErrorKind.unverified));
      final entryId = await _guard(
        () => _entries.issueCreationChallenge(vaultId),
      );
      authority.assertCurrent();
      final envelopes = await _entryCrypto.seal(
        organizationId: authority.organizationId,
        vaultId: vaultId,
        entryId: entryId,
        revision: 1,
        vaultKeyVersion: coordinates.vaultKeyVersion,
        vdkVersion: coordinates.vdkVersion,
        memberKeyGeneration: coordinates.memberKeyGeneration,
        operation: 1,
        secret: secret,
        vaultKey: projection.vaultKey,
        vaultDiscoveryKey: discoveryKey,
      );
      final grant = grantAgent
          ? await _defaultGrant(
              agentId: opened.agentId,
              secret: secret.toJson(),
              organizationId: authority.organizationId,
              vaultId: vaultId,
              entryId: entryId,
              entryRevision: 1,
              memberKeyGeneration: coordinates.memberKeyGeneration,
            )
          : null;
      authority.assertCurrent();
      final body = {
        'submissionId': submissionId,
        'vaultId': vaultId,
        'entry': CreateEntryV2Request(
          vaultId: vaultId,
          entryId: entryId,
          envelopes: envelopes,
          deliveryPolicy: 'standard',
        ).toJson(),
        'grant': ?grant,
      };
      final lease = await _autoFill.beginMutation();
      Response<Map<String, dynamic>>? response;
      try {
        response = await _guard(() => _remote.approveNew(submissionId, body));
      } finally {
        try {
          if (response != null) {
            await lease.complete();
          } else {
            await lease.leaveAmbiguous();
          }
        } catch (_) {
          // A cache rebuild failure cannot undo a confirmed decision.
        }
      }
      _throwOnConflict(submissionId, response);
      _decided(submissionId);
      return SubmissionApproval(vaultId: vaultId, entryId: entryId);
    } on SubmissionException {
      rethrow;
    } catch (_) {
      AppLogger.w('Submissions', 'Approve as new Entry failed');
      throw const SubmissionException(SubmissionErrorKind.unknown);
    } finally {
      projection.dispose();
    }
  }

  @override
  Future<SubmissionApproval> approveUpdate(
    String submissionId, {
    required bool grantAgent,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final authority = await _authority(memberPrivateKey);
    final opened = await _guard(() => _open(submissionId, authority));
    final target = opened.target;
    final vaultId = target['vaultId'];
    final entryId = target['entryId'];
    final expectedRevision = target['expectedEntryRevision'];
    if (!opened.isUpdate ||
        vaultId is! String ||
        entryId is! String ||
        expectedRevision is! String) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final probe = EntryEntity(
      id: entryId,
      vaultId: vaultId,
      label: '',
      type: EntryType.key,
      createdAt: epoch,
      updatedAt: epoch,
    );
    final snapshot = await _canonicalCall(
      () => _canonical.reveal(
        expected: probe,
        memberPrivateKey: memberPrivateKey,
      ),
    );
    Response<Map<String, dynamic>>? decision;
    try {
      authority.assertCurrent();
      // The signed target and the token organization are the authority for
      // the Entry response.
      if (snapshot.entry['organizationId'] != authority.organizationId ||
          snapshot.entry['vaultId'] != vaultId ||
          snapshot.entry['id'] != entryId) {
        throw const SubmissionException(SubmissionErrorKind.unverified);
      }
      // The backend rejects a moved target too; failing here avoids sealing
      // a revision that cannot commit.
      if ('${snapshot.entry['currentRevision']}' != expectedRevision) {
        throw const SubmissionException(SubmissionErrorKind.staleTarget);
      }
      final type = EntryTypeExtension.fromWire(
        snapshot.secret['entryType'] as int,
      );
      final merged = mergeSubmissionUpdate(
        payload: opened.payload,
        currentType: switch (type) {
          EntryType.credential => SubmissionEntryType.credential,
          EntryType.key => SubmissionEntryType.key,
          _ => SubmissionEntryType.unknown,
        },
        currentLabel: snapshot.secret['memberLabel'] as String,
        currentDescription: snapshot.secret['description'] as String?,
        currentContent: snapshot.payload,
        currentPolicy: AgentVisibilityPolicy.fromJson(
          type,
          Map<String, dynamic>.from(
            snapshot.secret['agentVisibilityPolicy'] as Map,
          ),
          content: snapshot.payload,
        ),
      );
      await _canonicalCall(
        () => _canonical.update(
          snapshot: snapshot,
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: merged.label,
            type: type,
            createdAt: epoch,
            updatedAt: epoch,
          ),
          label: merged.label,
          description: merged.description,
          icon: snapshot.secret['iconReference'] as String? ?? '',
          type: type,
          content: merged.content,
          // A bare or non-web address must not gain an AutoFill domain.
          useContentUrlDomain: true,
          agentVisibilityPolicy: merged.policy,
          memberPrivateKey: memberPrivateKey,
          commit: (prepared) async {
            authority.assertCurrent();
            final grant = grantAgent
                ? await _defaultGrant(
                    agentId: opened.agentId,
                    secret: prepared.secret.toJson(),
                    organizationId: prepared.organizationId,
                    vaultId: vaultId,
                    entryId: entryId,
                    entryRevision: prepared.revision,
                    memberKeyGeneration: prepared.memberKeyGeneration,
                    existingEntryId: entryId,
                  )
                : null;
            authority.assertCurrent();
            return decision = await _remote.approveUpdate(submissionId, {
              'submissionId': submissionId,
              'entry': {
                'vaultId': vaultId,
                'entryId': entryId,
                ...prepared.body,
              },
              'grant': ?grant,
            });
          },
        ),
        conflict: () => _throwOnConflict(submissionId, decision),
      );
    } finally {
      snapshot.clear();
    }
    _decided(submissionId);
    return SubmissionApproval(vaultId: vaultId, entryId: entryId);
  }

  @override
  Future<void> deny(String submissionId) async {
    await _guard(() => _remote.deny(submissionId));
    _decided(submissionId);
  }

  @override
  Future<void> restore(String submissionId) async {
    await _guard(() => _remote.restore(submissionId));
    _decided(submissionId);
  }

  /// Opens one submission from [listedItems], by default the pending list. The
  /// authorized list names the Agent identity; the core verifies the Agent
  /// signature over the target and the payload against the contract before
  /// returning plaintext.
  Future<_OpenedSubmission> _open(
    String submissionId,
    _SessionAuthority authority, {
    List<Map<String, dynamic>>? listedItems,
    _ApproverKeys? sharedKeys,
  }) async {
    final items =
        listedItems ?? await _remote.list(SubmissionListState.pending);
    final listed = items.where((item) => item['submissionId'] == submissionId);
    if (listed.length != 1 || listed.single['agentId'] is! String) {
      throw const SubmissionException(SubmissionErrorKind.decided);
    }
    final agentId = listed.single['agentId'] as String;
    final detail = await _remote.detail(submissionId);
    final keys = sharedKeys ?? await _openApproverKeys(authority);
    void release() {
      if (sharedKeys == null) keys.dispose();
    }

    authority.assertCurrent();
    final submission = detail['submission'];
    if (submission is! Map || detail['agentSigningKey'] is! Map) {
      release();
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    final String payloadJson;
    try {
      payloadJson = core.openSubmissionAsApprover(
        submissionJson: jsonEncode(submission),
        authorityJson: jsonEncode({
          'organizationId': authority.organizationId,
          'submissionId': submissionId,
          'agentId': agentId,
          'agentSigningKey': detail['agentSigningKey'],
        }),
        approverJson: jsonEncode({
          'keyVersion': keys.summary['keyVersion'],
          'messageKeyFingerprint': keys.summary['messageKeyFingerprint'],
          'messageKeySuiteId': keys.summary['messageKeySuiteId'],
        }),
        messagePublicKey: _base64Url(keys.summary['messagePublicKey']),
        messagePrivateKey: keys.messageKey,
      );
    } on core.PalladinCryptoException {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    } finally {
      release();
    }
    authority.assertCurrent();
    final target = submission['target'];
    return _OpenedSubmission(
      agentId: agentId,
      agentName: listed.single['agentName'] as String? ?? '',
      createdAt:
          DateTime.tryParse(
            listed.single['createdAt'] as String? ?? '',
          )?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      target: target is Map
          ? Map<String, dynamic>.from(target)
          : const <String, dynamic>{},
      payload: SubmissionPayload(
        Map<String, dynamic>.from(jsonDecode(payloadJson) as Map),
      ),
    );
  }

  Future<_ApproverKeys> _openApproverKeys(_SessionAuthority authority) async {
    final response = await _remote.approverKeys();
    final manifest = response['manifest'];
    final wraps = response['myWraps'];
    if (response['status'] != 'ready' ||
        manifest is! Map ||
        wraps is! List ||
        wraps.length != 2) {
      throw const SubmissionException(
        SubmissionErrorKind.approverKeysUnavailable,
      );
    }
    authority.assertCurrent();
    core.OpenedApproverKeys? opened;
    try {
      opened = core.openOwnApproverKeys(
        manifestJson: jsonEncode(manifest),
        wrapsJson: jsonEncode(wraps),
        authorityJson: jsonEncode({
          'organizationId': authority.organizationId,
          'memberId': authority.principalId,
          'memberKeyVersion': authority.memberKeyVersion,
          'memberKeySuiteId': WrapperSuite.memberKeySuite.wireValue,
        }),
        memberPrivateKey: authority.memberPrivateKey,
      );
      final summary = Map<String, dynamic>.from(
        jsonDecode(opened.summary) as Map,
      );
      final messageKey = opened.takeMessagePrivateKey();
      try {
        // Signing is only for key-set changes, which stay on the web panel.
        opened.takeSigningSecret().dispose();
      } catch (_) {
        messageKey.dispose();
        rethrow;
      }
      return _ApproverKeys(summary, messageKey);
    } on core.PalladinCryptoException {
      throw const SubmissionException(
        SubmissionErrorKind.approverKeysUnavailable,
      );
    } finally {
      opened?.dispose();
    }
  }

  /// Grants the submitting Agent Inject on the approved Entry unless an
  /// active grant already covers it or the Agent cannot receive one.
  Future<Map<String, Object?>?> _defaultGrant({
    required String agentId,
    required Map<String, Object?> secret,
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int entryRevision,
    required int memberKeyGeneration,
    String? existingEntryId,
  }) async {
    final coverage = await _guard(
      () => _coverage(agentId, vaultId, existingEntryId),
    );
    if (coverage != SubmissionAgentAccess.none) return null;
    final Agent agent = (await _guard(
      () => _agents.getAgent(agentId),
    )).toEntity();
    if (agent.agentId != agentId) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
    final suite = WrapperSuite.tryParse(agent.keySuiteId);
    if (agent.status != AgentStatus.active ||
        agent.publicKey.isEmpty ||
        suite == null ||
        !suite.canSeal) {
      return null;
    }
    final grantable = AgentVisibilityProjector.grantableFieldIds(secret);
    if (grantable.isEmpty) return null;
    final grantId = _newId();
    final envelope = _entryCrypto.sealGrant(
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
      grantId: grantId,
      agentId: agentId,
      entryRevision: entryRevision,
      memberKeyGeneration: memberKeyGeneration,
      agentPublicKey: Uint8List.fromList(base64.decode(agent.publicKey)),
      agentKeySuite: suite,
      recipientKeyVersion: agent.recipientKeyVersion,
      approvedMethods: _injectBit,
      deliveryPolicy: _standardDeliveryPolicy,
      secret: secret,
      approvedFieldIds: AgentVisibilityProjector.grantMemberSecretFieldIds(
        secret,
        grantable,
      ),
    );
    return {
      'grantId': grantId,
      'vaultId': vaultId,
      'entryId': entryId,
      'agentId': agentId,
      'grantEntry': envelope,
      'fieldSelectionMode': 'all',
      'methods': serializeGrantMethods(const [GrantMethod.inject]),
    };
  }

  Future<SubmissionAgentAccess> _coverage(
    String agentId,
    String vaultId,
    String? entryId,
  ) async {
    final visited = <String>{};
    String? cursor;
    do {
      final page = await _grants.listOrgGrants(
        status: 'active',
        agentId: agentId,
        vaultId: vaultId,
        cursor: cursor,
        pageSize: 100,
      );
      final grants = page.grants.map((model) => model.toEntity());
      bool matches(Grant grant) =>
          grant.agentId == agentId && grant.vaultId == vaultId;
      if (grants.any((g) => matches(g) && g.scope == GrantScope.full)) {
        return SubmissionAgentAccess.fullVault;
      }
      if (entryId != null &&
          grants.any(
            (g) =>
                matches(g) &&
                g.scope == GrantScope.granular &&
                (g.entryId == entryId ||
                    g.entryScopes.any((scope) => scope.entryId == entryId)),
          )) {
        return SubmissionAgentAccess.entry;
      }
      cursor = page.nextCursor;
      if (cursor != null && !visited.add(cursor)) {
        throw const SubmissionException(SubmissionErrorKind.unknown);
      }
    } while (cursor != null);
    return SubmissionAgentAccess.none;
  }

  Future<Agent?> _optionalAgent(String agentId) async {
    try {
      final agent = (await _agents.getAgent(agentId)).toEntity();
      return agent.agentId == agentId ? agent : null;
    } catch (_) {
      return null;
    }
  }

  /// Label and icon of the signed target from the local Member index only.
  Future<SubmissionTargetEntry?> _targetPresentation(
    Map<String, dynamic> target,
  ) async {
    final vaultId = target['vaultId'];
    final entryId = target['entryId'];
    if (vaultId is! String || entryId is! String) return null;
    MemberIndexEntry? entry;
    try {
      await _index.waitForCurrent(vaultId);
      final matches = _index
          .entries(vaultId)
          .where(
            (item) =>
                item.entryId == entryId &&
                item.state != MemberEntryState.deleted &&
                !item.corrupt,
          )
          .toList(growable: false);
      entry = matches.length == 1 ? matches.single : null;
    } catch (_) {
      AppLogger.w('Submissions', 'Local target resolution failed');
    }
    return SubmissionTargetEntry(
      entryId: entryId,
      vaultId: vaultId,
      label: entry?.memberLabel,
      icon: entry?.iconReference,
    );
  }

  Future<_SessionAuthority> _authority(core.SecretKeyHandle key) async {
    final generation = _keys.memberKeySessionGeneration;
    final clears = _clears;
    final MemberSyncSessionAuthority session;
    final MemberKeyAuthority member;
    try {
      session = await _sessionAuthority.current();
      member = MemberKeyAuthority.of(key);
    } catch (_) {
      throw const SubmissionException(SubmissionErrorKind.locked);
    }
    final authority = _SessionAuthority(
      repository: this,
      memberPrivateKey: key,
      principalId: session.principalId,
      organizationId: session.organizationId,
      membershipGeneration: session.organizationMembershipGeneration,
      memberKeyVersion: member.keyVersion,
      keyGeneration: generation,
      clears: clears,
    );
    if (member.organizationId != session.organizationId) {
      throw const SubmissionException(SubmissionErrorKind.locked);
    }
    authority.assertCurrent();
    return authority;
  }

  void _throwOnConflict(
    String submissionId,
    Response<Map<String, dynamic>>? response,
  ) {
    if (response == null) {
      throw const SubmissionException(SubmissionErrorKind.unknown);
    }
    if (response.statusCode == 200) return;
    final kind = switch (response.data?['code']) {
      'stale-target-revision' => SubmissionErrorKind.staleTarget,
      'submission-already-decided' ||
      'approver-key-rotated' => SubmissionErrorKind.decided,
      'agent-already-has-access' => SubmissionErrorKind.agentHasAccess,
      _ => SubmissionErrorKind.unknown,
    };
    if (kind == SubmissionErrorKind.decided) _decided(submissionId);
    throw SubmissionException(kind);
  }

  Future<T> _canonicalCall<T>(
    Future<T> Function() call, {
    void Function()? conflict,
  }) async {
    try {
      return await call();
    } on CanonicalEntryDetailException catch (error) {
      if (error.kind == CanonicalEntryDetailError.conflict) conflict?.call();
      throw SubmissionException(switch (error.kind) {
        CanonicalEntryDetailError.conflict => SubmissionErrorKind.staleTarget,
        CanonicalEntryDetailError.forbidden => SubmissionErrorKind.forbidden,
        CanonicalEntryDetailError.network => SubmissionErrorKind.network,
        _ => SubmissionErrorKind.unverified,
      });
    }
  }

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (error) {
      throw SubmissionException(_classify(error));
    }
  }

  SubmissionErrorKind _classify(DioException error) =>
      switch (error.response?.statusCode) {
        403 => SubmissionErrorKind.forbidden,
        404 => SubmissionErrorKind.decided,
        409 => SubmissionErrorKind.decided,
        null => SubmissionErrorKind.network,
        _ => SubmissionErrorKind.unknown,
      };
}

const _injectBit = 4;

/// Key and Credential Entries use the standard delivery policy.
const _standardDeliveryPolicy = 0;

SubmissionListItem? _listItem(Map<String, dynamic> raw) {
  final id = raw['submissionId'];
  final agentId = raw['agentId'];
  if (id is! String || agentId is! String) return null;
  final target = raw['target'] is Map ? raw['target'] as Map : const {};
  return SubmissionListItem(
    submissionId: id,
    agentId: agentId,
    agentName: raw['agentName'] as String? ?? '',
    kind: switch (raw['submissionKind']) {
      1 => SubmissionKind.newEntry,
      2 => SubmissionKind.passwordUpdate,
      _ => SubmissionKind.unknown,
    },
    entryType: switch (raw['entryType']) {
      0 => SubmissionEntryType.key,
      1 => SubmissionEntryType.credential,
      _ => SubmissionEntryType.unknown,
    },
    createdAt:
        DateTime.tryParse(raw['createdAt'] as String? ?? '')?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0),
    suggestedVaultId:
        raw['suggestedVaultId'] as String? ??
        target['suggestedVaultId'] as String?,
  );
}

Uint8List _base64Url(Object? value) {
  if (value is! String) {
    throw const SubmissionException(SubmissionErrorKind.unverified);
  }
  return Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));
}

final class _SessionAuthority {
  _SessionAuthority({
    required this.repository,
    required this.memberPrivateKey,
    required this.principalId,
    required this.organizationId,
    required this.membershipGeneration,
    required this.memberKeyVersion,
    required this.keyGeneration,
    required this.clears,
  });

  final SubmissionReviewRepositoryImpl repository;
  final core.SecretKeyHandle memberPrivateKey;
  final String principalId;
  final String organizationId;
  final String membershipGeneration;
  final int memberKeyVersion;
  final int keyGeneration;
  final int clears;

  ({
    String principalId,
    String organizationId,
    String authorizationGeneration,
    int keyGeneration,
  })
  get owner => (
    principalId: principalId,
    organizationId: organizationId,
    authorizationGeneration: membershipGeneration,
    keyGeneration: keyGeneration,
  );

  void assertCurrent() {
    if (memberPrivateKey.isDisposed ||
        repository._keys.memberKeySessionGeneration != keyGeneration ||
        repository._clears != clears) {
      throw const SubmissionException(SubmissionErrorKind.locked);
    }
  }
}

final class _ApproverKeys {
  _ApproverKeys(this.summary, this.messageKey);

  final Map<String, dynamic> summary;
  final core.SecretKeyHandle messageKey;

  void dispose() => messageKey.dispose();
}

final class _OpenedSubmission {
  const _OpenedSubmission({
    required this.agentId,
    required this.agentName,
    required this.createdAt,
    required this.target,
    required this.payload,
  });

  final String agentId;
  final String agentName;
  final DateTime createdAt;

  /// Agent-signed target, verified by the core with the payload.
  final Map<String, dynamic> target;
  final SubmissionPayload payload;

  bool get isUpdate => target['kind'] == 'update';
}
