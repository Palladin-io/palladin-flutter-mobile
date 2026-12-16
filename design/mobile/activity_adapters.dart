// Offline, synthetic data boundaries for the production mobile UI preview.
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';
import 'asset_adapters.dart';
import 'vault_adapters.dart';
import 'package:mobile_palladin/features/notifications/data/services/notification_presentation_resolver.dart';
import 'package:mobile_palladin/features/audit/presentation/cubit/entry_logs_cubit.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/vault_members_repository.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agents_repository.dart';
import 'package:mobile_palladin/features/approval/domain/repositories/approval_repository.dart';
import 'package:mobile_palladin/features/approval/data/services/grant_approval_review_service.dart';
import 'package:mobile_palladin/features/approval/presentation/cubit/grant_approval_cubit.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/notification_preference.dart';
import 'package:mobile_palladin/features/notifications/domain/repositories/notification_center_repository.dart';
import 'package:mobile_palladin/features/notifications/presentation/cubit/notification_center_cubit.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/domain/repositories/audit_repository.dart';
import 'package:mobile_palladin/features/audit/presentation/audit_presentation_resolver.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

/// Passkey Entry targeted by [ActivityPreviewStore.addPasskeyRequest].
const passkeyRequestEntry = 'entry-passkey-github';
const passkeyWork = 'entry-passkey-github-work';

final activityPreview = ActivityPreviewStore();

void registerActivityPreview() {
  getIt.allowReassignment = true;
  getIt.registerSingleton<NotificationPresentationResolver>(
    NotificationPresentationResolver(
      index: vaultPreview,
      grants: activityPreview,
      agents: activityPreview,
    ),
  );
  getIt.registerFactoryParam<EntryLogsCubit, String, String>(
    (vaultId, entryId) => EntryLogsCubit(
      auditRepository: activityPreview,
      agentsRepository: activityPreview,
      vaultListCubit: getIt<VaultListCubit>(),
      vaultMembersRepository: getIt<VaultMembersRepository>(),
      memberSync: vaultPreview,
      vaultId: vaultId,
      entryId: entryId,
      presentationResolver: PreviewAuditNames(),
    ),
  );
  getIt.registerSingleton<AgentsRepository>(activityPreview);
  getIt.registerSingleton<GrantsRepository>(activityPreview);
  getIt.registerSingleton<ApprovalRepository>(activityPreview);
  getIt.registerSingleton<NotificationCenterRepository>(activityPreview);
  getIt.registerSingleton<AuditRepository>(activityPreview);
  getIt.registerSingleton<AuditPresentationResolver>(PreviewAuditNames());
  getIt.registerLazySingleton<NotificationCenterCubit>(
    () => NotificationCenterCubit(repository: activityPreview),
  );
  getIt.registerFactoryParam<GrantApprovalCubit, PendingGrant, void>(
    (grant, _) => GrantApprovalCubit(
      repository: activityPreview,
      reviewService: PreviewApprovalReviewer(),
      grant: grant,
    ),
  );
}

class ActivityPreviewStore
    implements
        AgentsRepository,
        GrantsRepository,
        ApprovalRepository,
        NotificationCenterRepository,
        AuditRepository {
  final agents = <Agent>[
    Agent(
      agentId: 'agent-claude',
      name: 'Claude Code',
      type: 'claudeCode',
      iconKey: previewAgentAsset.reference,
      description: 'Development assistant for the Palladin workspace',
      status: AgentStatus.active,
      publicKeyPrefix: 'DEMOCLAD',
      publicKeySuffix: 'A12345',
      publicKey: 'synthetic-public-key-claude',
      createdAt: DateTime.now().subtract(const Duration(days: 12)),
      enrolledAt: DateTime.now().subtract(const Duration(days: 12)),
      enrolledByName: 'Alex Morgan',
      lastAccessAt: DateTime.now().subtract(const Duration(minutes: 8)),
      lastHostname: 'studio-mac',
      lastIp: '192.0.2.14',
      keyProtection: AgentKeyProtection.hardened,
    ),
    Agent(
      agentId: 'agent-codex',
      name: 'Codex',
      type: 'other',
      iconKey: 'terminal',
      iconColor: '#60A5FA',
      description: 'Code review and maintenance',
      status: AgentStatus.active,
      publicKeyPrefix: 'DEMOCODX',
      publicKeySuffix: 'B12345',
      publicKey: 'synthetic-public-key-codex',
      createdAt: DateTime.now().subtract(const Duration(days: 6)),
      lastHostname: 'workstation',
      keyProtection: AgentKeyProtection.convenience,
    ),
    Agent(
      agentId: 'agent-designer',
      name: 'Design reviewer',
      type: 'other',
      iconKey: 'public-asset:10000000-0000-4000-8000-000000000004',
      status: AgentStatus.active,
      publicKeyPrefix: 'DEMODSGN',
      publicKeySuffix: 'D12345',
      createdAt: DateTime.now().subtract(const Duration(days: 3)),
    ),
    Agent(
      agentId: 'agent-release',
      name: 'Release Runner',
      type: 'other',
      description: 'Publishes tagged builds',
      status: AgentStatus.active,
      publicKeyPrefix: 'DEMORELR',
      publicKeySuffix: 'E12345',
      publicKey: 'synthetic-public-key-release',
      createdAt: DateTime.now().subtract(const Duration(days: 3)),
      lastHostname: 'release-runner-01',
    ),
    Agent(
      agentId: 'agent-reviewer',
      name: 'Review assistant',
      type: 'other',
      iconKey: 'cloud',
      iconColor: '#A78BFA',
      status: AgentStatus.pending,
      publicKeyPrefix: 'DEMOREVW',
      publicKeySuffix: 'C12345',
      createdAt: DateTime.now().subtract(const Duration(minutes: 20)),
    ),
  ];
  final grants = <Grant>[];
  final pending = <PendingGrant>[];
  final notifications = <InboxNotification>[];
  final logs = <AuditLogEntry>[];
  final preferenceRows = <NotificationPreference>[];
  bool showAgentNameInPush = true;

  ActivityPreviewStore() {
    for (var i = 0; i < 2; i++) {
      final entry = i == 0 ? 'entry-github' : 'entry-notion';
      final agent = i == 0 ? 'agent-claude' : 'agent-codex';
      final id = 'request-${i + 1}';
      pending.add(
        PendingGrant(
          grantId: id,
          vaultId: 'vault-work',
          agentId: agent,
          entryId: entry,
          agentPublicKey: 'synthetic-public-key',
          encryptedReason: null,
          agentName: i == 0 ? 'Claude Code' : 'Codex',
          vaultName: 'Work',
          entryLabel: entryNames[entry],
          createdAt: DateTime.now().subtract(Duration(minutes: 5 + i * 8)),
          requestedMethods: const [GrantMethod.inject],
          recipientAgentKeyVersion: 1,
          agentKeyProtection: i == 0
              ? AgentKeyProtection.hardened
              : AgentKeyProtection.convenience,
        ),
      );
      _addGrant(
        id: id,
        vaultId: 'vault-work',
        agentId: agent,
        entryId: entry,
        scope: GrantScope.granular,
        status: GrantStatus.pending,
      );
      _notify(
        'grant_pending',
        id,
        agentId: agent,
        entryId: entry,
        pending: true,
      );
    }
    _addGrant(
      id: 'grant-active',
      vaultId: 'vault-work',
      agentId: 'agent-claude',
      entryId: 'entry-github',
      scope: GrantScope.granular,
      status: GrantStatus.active,
    );
    _addGrant(
      id: 'grant-expired',
      vaultId: 'vault-personal',
      agentId: 'agent-codex',
      entryId: 'entry-google',
      scope: GrantScope.granular,
      status: GrantStatus.expired,
    );
    _notify(
      'agent_pending',
      'agent-reviewer',
      agentId: 'agent-reviewer',
      pending: true,
    );
    _notify(
      'grant_approved',
      'grant-active',
      agentId: 'agent-claude',
      entryId: 'entry-github',
    );
    _notify(
      'grant_expired',
      'grant-expired',
      agentId: 'agent-codex',
      entryId: 'entry-google',
    );
    var historicalOffset = 0;
    for (final entry in entryNames.keys) {
      for (final type in [
        AuditEventType.credentialAccessed,
        AuditEventType.grantApproved,
        AuditEventType.grantExpired,
        AuditEventType.entryUpdated,
        AuditEventType.entryCreated,
      ]) {
        _log(
          type,
          entryId: entry,
          occurredAt: DateTime.now().subtract(
            Duration(minutes: historicalOffset++ * 35),
          ),
          vaultId: entry == 'entry-google' ? 'vault-personal' : 'vault-work',
          method: type == AuditEventType.credentialAccessed
              ? _demoMethods[entry]
              : null,
          reason:
              type == AuditEventType.credentialAccessed ||
                  type == AuditEventType.grantApproved
              ? _demoReasons[entry]
              : null,
        );
      }
    }
    _seedChipCatalogue();
    for (final type in [
      'grant_pending',
      'agent_pending',
      'grant_approved',
      'grant_revoked',
      'grant_expired',
      'agent_approved',
      'credential_stale',
    ]) {
      preferenceRows.add(
        NotificationPreference(
          type: type,
          category: type.endsWith('pending') ? 'ActionRequired' : 'Update',
          inboxEnabled: true,
          signalREnabled: true,
          pushEnabled: true,
          mandatory: [
            'grant_pending',
            'agent_pending',
            'grant_revoked',
          ].contains(type),
        ),
      );
    }
  }

  static const entryNames = {
    'entry-github': 'GitHub',
    'entry-google': 'Google',
    'entry-notion': 'Notion',
    'entry-api': 'Production API',
  };
  static const _demoMethods = {
    'entry-github': 'exec',
    'entry-google': 'inject',
    'entry-notion': 'get',
    'entry-api': 'exec',
  };
  static const _demoReasons = {
    'entry-github':
        'Deploy to staging after PR #42 merged - I need to run gh release create and publish the build artifacts for version 0.16.0.',
    'entry-notion': 'Update the sprint planning page with the release notes.',
    'entry-api': 'Scheduled API key smoke test for today.',
  };
  static const _demoLogins = {
    'entry-github': 'alex@example.test',
    'entry-google': 'alex.personal@example.test',
    'entry-notion': 'alex.work@example.test',
  };
  static const _connectionTypes = {
    AuditEventType.credentialAccessed,
    AuditEventType.credentialAccessDenied,
    AuditEventType.grantRequested,
    AuditEventType.agentSubmissionSubmitted,
    AuditEventType.loginFailed,
  };
  // Documentation-only addresses (RFC 5737 / RFC 3849) and fictional hosts.
  static const _demoConnections = {
    'agent-claude': {
      'ipAddress': '203.0.113.24',
      'hostname': 'build-runner-03',
    },
    'agent-codex': {'ipAddress': '2001:db8::4a', 'hostname': 'alex-macbook'},
    'login': {'ipAddress': '198.51.100.77', 'hostname': 'kiosk-17'},
  };
  static const vaultNames = {
    'vault-personal': 'Personal',
    'vault-work': 'Work',
    'vault-development': 'Development',
  };
  static const _entryHosts = {
    'entry-github': 'github.com',
    'entry-google': 'google.com',
    'entry-notion': 'notion.so',
  };
  String _agentName(String id) =>
      agents.firstWhere((a) => a.agentId == id).name ?? id;

  /// One fictional row per chip kind and per newly rendered event type, so
  /// the preview shows every audit chip and sentence.
  void _seedChipCatalogue() {
    var minutes = 3;
    DateTime at() => DateTime.now().subtract(Duration(minutes: minutes += 11));
    _log(
      AuditEventType.grantRequested,
      entryId: 'entry-notion',
      agentId: 'agent-codex',
      occurredAt: at(),
      reason: _demoReasons['entry-notion'],
      metadata: const {'requestedMethods': 'get'},
    );
    _log(
      AuditEventType.grantApproved,
      agentId: 'agent-release',
      occurredAt: at(),
      metadata: const {'grantType': 'full', 'method': 'exec'},
    );
    _log(
      AuditEventType.credentialAccessDenied,
      entryId: 'entry-api',
      agentId: 'agent-release',
      occurredAt: at(),
      metadata: const {'denialCode': 'grant_expired'},
    );
    _log(
      AuditEventType.grantConsumed,
      entryId: 'entry-github',
      occurredAt: at(),
    );
    _log(
      AuditEventType.grantSuperseded,
      entryId: 'entry-notion',
      agentId: 'agent-codex',
      occurredAt: at(),
    );
    _log(
      AuditEventType.grantDenied,
      entryId: 'entry-google',
      vaultId: 'vault-personal',
      agentId: 'agent-codex',
      occurredAt: at(),
    );
    _log(
      AuditEventType.entryShareDelivered,
      entryId: 'entry-notion',
      agentId: null,
      actorType: AuditActorType.externalRecipient,
      occurredAt: at(),
      metadata: const {'shareId': 'share-7c1e09a4-5d2b-4f8e-9a61-3b0c2d4e5f60'},
    );
    for (final (type, actor) in [
      (AuditEventType.agentSubmissionSubmitted, AuditActorType.agent),
      (AuditEventType.agentSubmissionApproved, AuditActorType.user),
      (AuditEventType.agentSubmissionDenied, AuditActorType.user),
      (AuditEventType.agentSubmissionUsed, AuditActorType.agent),
      (AuditEventType.agentSubmissionRewrapped, AuditActorType.user),
      (AuditEventType.agentSubmissionRewrapSourceServed, AuditActorType.user),
      (AuditEventType.agentSubmissionRestored, AuditActorType.user),
      (AuditEventType.agentSubmissionPurged, AuditActorType.system),
    ]) {
      _log(
        type,
        actorType: actor,
        agentId: type == AuditEventType.agentSubmissionDenied
            ? 'agent-codex'
            : 'agent-claude',
        occurredAt: at(),
        metadata: {
          'submissionId': 'submission-${type.index}',
          'submissionKind': 'newEntry',
          'entryType': 'credential',
          'state': type.wire.split('.').last,
        },
      );
    }
    _log(
      AuditEventType.vaultExported,
      agentId: null,
      occurredAt: at(),
      metadata: const {'format': 'csv', 'entryCount': '4'},
    );
    _log(
      AuditEventType.apikeyCreated,
      vaultId: null,
      agentId: null,
      objectName: 'CI deploy',
      occurredAt: at(),
      metadata: const {
        'keyId': 'apikey-ci',
        'keyName': 'CI deploy',
        'keySuffix': 'q7Rk',
      },
    );
    _log(
      AuditEventType.orgMemberInvited,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {'role': 'Member'},
    );
    _log(
      AuditEventType.orgInvitationResent,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {'role': 'Member'},
    );
    _log(
      AuditEventType.orgInvitationRoleChanged,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {'role': 'Admin', 'previousRole': 'Member'},
    );
    _log(
      AuditEventType.orgInvitationCancelled,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {'role': 'Admin'},
    );
    _log(
      AuditEventType.orgMemberJoined,
      vaultId: null,
      agentId: null,
      actorName: 'Jordan Lee',
      userId: 'demo-user-jordan',
      occurredAt: at(),
      metadata: const {
        'memberId': 'demo-user-jordan',
        'memberName': 'Jordan Lee',
        'role': 'Member',
      },
    );
    _log(
      AuditEventType.orgMemberRoleChanged,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {
        'memberId': 'demo-user-jordan',
        'memberName': 'Jordan Lee',
        'oldRoles': 'Member',
        'newRoles': 'Admin',
      },
    );
    _log(
      AuditEventType.orgMemberRemoved,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {'memberId': 'demo-user-sam', 'memberName': 'Sam Rivera'},
    );
    _log(
      AuditEventType.loginFailed,
      vaultId: null,
      agentId: null,
      actorType: AuditActorType.system,
      objectName: 'Alex Morgan',
      occurredAt: at(),
      metadata: const {'targetUserId': 'demo-user', 'factor': 'password'},
    );
    _log(
      AuditEventType.loginFailed,
      vaultId: null,
      agentId: null,
      actorType: AuditActorType.system,
      occurredAt: at(),
      metadata: const {
        'targetUserId': '5f0c2a9e-31d4-4b7a-8e6f-0a1b2c3d4e5f',
        'factor': 'totp',
      },
    );
    _log(
      AuditEventType.auditExportRequested,
      vaultId: null,
      agentId: null,
      occurredAt: at(),
      metadata: const {
        'plan': 'pro',
        'filtersUsed': 'true',
        'jobId': 'export-job-1',
      },
    );
  }

  static AuditActorType _defaultActor(AuditEventType type) => switch (type) {
    AuditEventType.credentialAccessed ||
    AuditEventType.credentialAccessDenied ||
    AuditEventType.grantRequested => AuditActorType.agent,
    AuditEventType.grantConsumed ||
    AuditEventType.grantExpired ||
    AuditEventType.grantSuperseded => AuditActorType.system,
    _ => AuditActorType.user,
  };

  void _log(
    AuditEventType type, {
    String? entryId,
    String? vaultId = 'vault-work',
    String? agentId = 'agent-claude',
    AuditActorType? actorType,
    String? actorName,
    String? userId = 'demo-user',
    String? objectName,
    DateTime? occurredAt,
    String? reason,
    String? method,
    String? login,
    Map<String, String> metadata = const {},
  }) {
    final actor = actorType ?? _defaultActor(type);
    final agent = agentId == null ? null : _agentName(agentId);
    final agentIcon = agents.where((a) => a.agentId == agentId).firstOrNull;
    final vault = vaultPreview.vaults[vaultId];
    final entryLogin =
        login ??
        (type.group == AuditEventGroup.credentialAccess ||
                type.group == AuditEventGroup.grants
            ? _demoLogins[entryId]
            : null);
    final connection = _connectionTypes.contains(type)
        ? _demoConnections[type == AuditEventType.loginFailed
              ? 'login'
              : agentId]
        : null;
    logs.insert(
      0,
      AuditLogEntry(
        id: 'audit-${logs.length + 1}',
        eventType: type,
        rawEventType: type.wire,
        actorType: actor,
        agentId: agentId,
        userId: actor == AuditActorType.user ? userId : null,
        vaultId: vaultId,
        entryId: entryId,
        createdAt: occurredAt ?? DateTime.now(),
        result: AuditResult.succeeded,
        agentName: agent,
        actorName: switch (actor) {
          AuditActorType.agent => agent,
          AuditActorType.user => actorName ?? 'Alex Morgan',
          _ => null,
        },
        entryLabel: entryNames[entryId],
        entryCurrentLogin: entryLogin,
        resolvedObjectName:
            objectName ?? entryNames[entryId] ?? vaultNames[vaultId],
        resolvedVaultName: vaultNames[vaultId],
        agentIconKey: agentIcon?.iconKey,
        agentIconColor: agentIcon?.iconColor,
        entryIcon: previewPublicAssets[_entryHosts[entryId]]?.reference,
        vaultIcon: vault?.icon,
        vaultColor: vault?.color,
        localPresentationOnly: true,
        agentReason: reason,
        metadata: {
          if (method != null) ...{
            'method': method,
            'grantType': entryId == 'entry-api' ? 'full' : 'granular',
          } else if (type == AuditEventType.grantApproved)
            'method': 'inject',
          ...?connection,
          ...metadata,
        },
      ),
    );
    logs.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  void _notify(
    String type,
    String subject, {
    required String agentId,
    String? entryId,
    bool pending = false,
  }) {
    final matchingGrants = grants.where((g) => g.id == subject);
    final grant = matchingGrants.isEmpty ? null : matchingGrants.first;
    notifications.insert(
      0,
      InboxNotification(
        id: 'notification-${notifications.length + 1}',
        subjectId: subject,
        type: type,
        titleKey: type,
        category: pending
            ? NotificationCategory.actionRequired
            : NotificationCategory.update,
        actionState: pending
            ? NotificationActionState.pending
            : NotificationActionState.none,
        occurredAt: DateTime.now().subtract(
          Duration(minutes: notifications.length * 9),
        ),
        metadata: {
          'agentId': agentId,
          'agentName': _agentName(agentId),
          if (agentId == 'agent-reviewer') 'agentKeyProtection': 'convenience',
          'vaultId': _vaultOf(entryId),
          'vaultName': vaultNames[_vaultOf(entryId)],
          'grantId': subject,
          'grantType': grant?.scope.name ?? 'granular',
          if (grant != null)
            'methods': grant.methods
                .map((method) => method.wireName)
                .join(', '),
          'entryId': ?entryId,
          if (entryId != null) 'entryLabel': _labelOf(entryId),
          if (entryId != null && entryId != 'entry-api')
            'entryIsPasskey': entryId == passkeyRequestEntry,
          if (entryId != null && entryId != 'entry-api')
            'entryUsername': switch (entryId) {
              'entry-notion' => 'alex.work@example.test',
              passkeyRequestEntry => 'alice-dev',
              _ => 'alex@example.test',
            },
          'actorName': 'Alex Morgan',
          'reason': 'Sign in to complete the requested workspace task.',
          'host': 'studio-mac',
          'ip': '192.0.2.14',
          'keyHint': 'DEMOREVW…C12345',
        },
      ),
    );
  }

  static String _vaultOf(String? entryId) => switch (entryId) {
    'entry-google' => 'vault-personal',
    passkeyRequestEntry || passkeyWork => 'vault-development',
    _ => 'vault-work',
  };
  static String? _labelOf(String entryId) =>
      entryNames[entryId] ?? vaultPreview.records[entryId]?.label;

  /// `state=inbox|approve`: an Agent asks to use the GitHub passkey.
  void addPasskeyRequest() {
    const id = 'request-passkey';
    pending.insert(
      0,
      PendingGrant(
        grantId: id,
        vaultId: 'vault-development',
        agentId: 'agent-claude',
        entryId: passkeyRequestEntry,
        agentPublicKey: 'synthetic-public-key',
        encryptedReason: null,
        agentName: 'Claude Code',
        vaultName: 'Development',
        entryLabel: 'GitHub',
        createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
        requestedMethods: const [GrantMethod.inject],
        recipientAgentKeyVersion: 1,
        agentKeyProtection: AgentKeyProtection.hardened,
      ),
    );
    _addGrant(
      id: id,
      vaultId: 'vault-development',
      agentId: 'agent-claude',
      entryId: passkeyRequestEntry,
      scope: GrantScope.granular,
      status: GrantStatus.pending,
    );
    _addGrant(
      id: 'grant-passkey-expired',
      vaultId: 'vault-development',
      agentId: 'agent-claude',
      entryId: passkeyWork,
      scope: GrantScope.granular,
      status: GrantStatus.expired,
    );
    _notify(
      'grant_pending',
      id,
      agentId: 'agent-claude',
      entryId: passkeyRequestEntry,
      pending: true,
    );
  }

  void _resolve(String subject) {
    for (var i = 0; i < notifications.length; i++) {
      if (notifications[i].subjectId == subject) {
        notifications[i] = notifications[i].copyWith(
          actionState: NotificationActionState.resolved,
          markRead: true,
        );
      }
    }
  }

  void _addGrant({
    required String id,
    required String vaultId,
    required String agentId,
    String? entryId,
    required GrantScope scope,
    required GrantStatus status,
    GrantLimit limit = const GrantLifetime(),
    List<GrantMethod> methods = const [GrantMethod.inject],
  }) {
    grants.removeWhere((g) => g.id == id);
    grants.insert(
      0,
      Grant(
        id: id,
        vaultId: vaultId,
        agentId: agentId,
        agentName: _agentName(agentId),
        vaultName: vaultNames[vaultId],
        entryId: entryId,
        entryLabel: entryId == null ? null : _labelOf(entryId),
        scope: scope,
        status: status,
        createdAt: DateTime.now(),
        methods: methods,
        expiresAt: limit is GrantExpiry ? limit.expiresAt : null,
        queryLimit: limit is GrantUseLimit ? limit.maxUses : null,
        queryCount: 0,
        createdBy: 'demo-user',
        createdByName: 'Alex Morgan',
        approvedByName: 'Alex Morgan',
        reason: 'Complete the requested workspace task.',
        canRevoke: status == GrantStatus.active,
        canGrantAgain: status.isTerminal,
        recipientAgentKeyVersion: 1,
        agentAccessEpoch: 1,
      ),
    );
  }

  @override
  Future<List<Agent>> listAgents() async => List.of(agents);
  @override
  Future<Agent> getAgent(String agentId) async =>
      agents.firstWhere((a) => a.agentId == agentId);
  void _editAgent(
    String id, {
    AgentStatus? status,
    String? name,
    String? description,
    String? type,
    String? iconKey,
    String? iconColor,
  }) {
    final i = agents.indexWhere((a) => a.agentId == id);
    final a = agents[i];
    agents[i] = Agent(
      agentId: id,
      name: name ?? a.name,
      description: description ?? a.description,
      type: type ?? a.type,
      iconKey: iconKey ?? a.iconKey,
      iconColor: iconColor ?? a.iconColor,
      status: status ?? a.status,
      publicKeyPrefix: a.publicKeyPrefix,
      publicKeySuffix: a.publicKeySuffix,
      publicKey: a.publicKey,
      createdAt: a.createdAt,
      enrolledAt: a.enrolledAt,
      enrolledByName: a.enrolledByName,
      lastAccessAt: a.lastAccessAt,
      lastHostname: a.lastHostname,
      lastIp: a.lastIp,
      keyProtection: a.keyProtection,
    );
  }

  @override
  Future<void> approveAgent(
    String agentId, {
    String? name,
    String? type,
    String? iconKey,
    String? iconColor,
  }) async {
    _editAgent(
      agentId,
      status: AgentStatus.active,
      name: name,
      type: type,
      iconKey: iconKey,
      iconColor: iconColor,
    );
    _resolve(agentId);
    _notify('agent_approved', agentId, agentId: agentId);
    _log(AuditEventType.agentEnrolled, agentId: agentId);
  }

  @override
  Future<void> deactivateAgent(String agentId) async {
    _editAgent(agentId, status: AgentStatus.deactivated);
    for (final g in List.of(
      grants,
    ).where((g) => g.agentId == agentId && g.status == GrantStatus.active)) {
      await revokeGrant(g.vaultId, g.id);
    }
    _log(AuditEventType.agentBlocked, agentId: agentId);
  }

  @override
  Future<void> reactivateAgent(String agentId) async {
    _editAgent(agentId, status: AgentStatus.active);
    _log(AuditEventType.agentReactivated, agentId: agentId);
  }

  @override
  Future<void> updateAgent(
    String agentId, {
    String? name,
    String? description,
    String? type,
    String? iconKey,
    String? iconColor,
  }) async => _editAgent(
    agentId,
    name: name,
    description: description,
    type: type,
    iconKey: iconKey,
    iconColor: iconColor,
  );

  @override
  Future<GrantListPage> listGrants(
    String vaultId, {
    String? status,
    String? agentId,
    String? cursor,
    int pageSize = 50,
  }) => listOrgGrants(
    vaultId: vaultId,
    status: status,
    agentId: agentId,
    cursor: cursor,
    pageSize: pageSize,
  );
  @override
  Future<GrantListPage> listOrgGrants({
    String? status,
    String? agentId,
    String? vaultId,
    String? entryId,
    String? query,
    String? cursor,
    int pageSize = 50,
  }) async => GrantListPage(
    grants: grants
        .where(
          (g) =>
              (status == null || g.status.name == status) &&
              (agentId == null || g.agentId == agentId) &&
              (vaultId == null || g.vaultId == vaultId) &&
              (entryId == null ||
                  g.entryId == entryId ||
                  g.scope == GrantScope.full) &&
              (query == null ||
                  '${g.agentName} ${g.entryLabel} ${g.vaultName}'
                      .toLowerCase()
                      .contains(query.toLowerCase())),
        )
        .toList(),
  );
  @override
  Future<Grant> getGrant(String vaultId, String grantId) async =>
      grants.firstWhere((g) => g.vaultId == vaultId && g.id == grantId);
  @override
  Future<T> withPresentationReads<T>(
    Future<T> Function(GrantReader read) operation,
  ) => operation(getGrant);
  @override
  Future<void> revokeGrant(String vaultId, String grantId) async {
    final g = await getGrant(vaultId, grantId);
    _addGrant(
      id: g.id,
      vaultId: vaultId,
      agentId: g.agentId!,
      entryId: g.entryId,
      scope: g.scope,
      status: GrantStatus.revoked,
      methods: g.methods,
    );
    _notify('grant_revoked', g.id, agentId: g.agentId!, entryId: g.entryId);
    _log(
      AuditEventType.grantRevoked,
      vaultId: vaultId,
      entryId: g.entryId,
      agentId: g.agentId,
    );
  }

  @override
  Future<List<PendingGrant>> listPendingGrants() async => List.of(pending);
  @override
  Future<void> approveGrant({
    required PendingGrant grant,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
    required List<String> fieldIds,
    required String reviewedEntryRevision,
  }) async {
    _addGrant(
      id: grant.grantId,
      vaultId: grant.vaultId,
      agentId: grant.agentId,
      entryId: grant.entryId,
      scope: GrantScope.granular,
      status: GrantStatus.active,
      limit: limit,
      methods: methods,
    );
    pending.removeWhere((g) => g.grantId == grant.grantId);
    _resolve(grant.grantId);
    _notify(
      'grant_approved',
      grant.grantId,
      agentId: grant.agentId,
      entryId: grant.entryId,
    );
    _log(
      AuditEventType.grantApproved,
      vaultId: grant.vaultId,
      entryId: grant.entryId,
      agentId: grant.agentId,
    );
  }

  @override
  Future<void> denyGrant({required PendingGrant grant}) async {
    _addGrant(
      id: grant.grantId,
      vaultId: grant.vaultId,
      agentId: grant.agentId,
      entryId: grant.entryId,
      scope: GrantScope.granular,
      status: GrantStatus.denied,
    );
    pending.removeWhere((g) => g.grantId == grant.grantId);
    _resolve(grant.grantId);
    _notify(
      'grant_denied',
      grant.grantId,
      agentId: grant.agentId,
      entryId: grant.entryId,
    );
    _log(
      AuditEventType.grantDenied,
      vaultId: grant.vaultId,
      entryId: grant.entryId,
      agentId: grant.agentId,
    );
  }

  @override
  Future<void> createFullGrant({
    required String vaultId,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
  }) async => _create(vaultId, agentId, null, GrantScope.full, limit, methods);
  @override
  Future<void> createGranularGrant({
    required String vaultId,
    required String entryId,
    List<String>? selectedFieldIds,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
  }) async =>
      _create(vaultId, agentId, entryId, GrantScope.granular, limit, methods);
  @override
  Future<void> createScriptExecutionGrant({
    required String vaultId,
    required String scriptEntryId,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
  }) async => _create(
    vaultId,
    agentId,
    scriptEntryId,
    GrantScope.scriptExecution,
    limit,
    [GrantMethod.exec],
  );
  void _create(
    String vault,
    String agent,
    String? entry,
    GrantScope scope,
    GrantLimit limit,
    List<GrantMethod> methods,
  ) {
    final id = 'grant-local-${grants.length + 1}';
    _addGrant(
      id: id,
      vaultId: vault,
      agentId: agent,
      entryId: entry,
      scope: scope,
      status: GrantStatus.active,
      limit: limit,
      methods: methods,
    );
    _notify('grant_approved', id, agentId: agent, entryId: entry);
    _log(
      AuditEventType.grantCreated,
      vaultId: vault,
      entryId: entry,
      agentId: agent,
      metadata: {'grantType': scope == GrantScope.full ? 'full' : 'granular'},
    );
  }

  @override
  Future<NotificationPage> list({String? cursor}) async =>
      NotificationPage(items: List.of(notifications));
  @override
  Future<NotificationSummary> summary() async => NotificationSummary(
    unreadCount: notifications
        .where((n) => !n.isRead && !n.isCollapsedPending)
        .length,
    pendingActionCount: notifications.where((n) => n.isOpenAction).length,
  );
  @override
  Future<void> markRead(String id) async {
    final i = notifications.indexWhere((n) => n.id == id);
    notifications[i] = notifications[i].copyWith(markRead: true);
  }

  @override
  Future<void> markAllRead() async {
    for (var i = 0; i < notifications.length; i++) {
      notifications[i] = notifications[i].copyWith(markRead: true);
    }
  }

  @override
  Future<NotificationPreferenceSettings> preferences() async =>
      NotificationPreferenceSettings(
        items: List.of(preferenceRows),
        showAgentNameInPush: showAgentNameInPush,
      );
  @override
  Future<NotificationPreferenceSettings> updateShowAgentNameInPush(
    bool value,
  ) async {
    showAgentNameInPush = value;
    return preferences();
  }

  @override
  Future<NotificationPreferenceSettings> updatePreference({
    required String type,
    bool? inboxEnabled,
    bool? signalREnabled,
    bool? pushEnabled,
  }) async {
    final i = preferenceRows.indexWhere((p) => p.type == type);
    final p = preferenceRows[i];
    preferenceRows[i] = p.copyWith(
      inboxEnabled: p.mandatory ? true : inboxEnabled,
      signalREnabled: p.mandatory ? true : signalREnabled,
      pushEnabled: pushEnabled,
    );
    return preferences();
  }

  @override
  Future<AuditLogPage> listVaultLogs(
    String vaultId, {
    List<String> actions = const [],
    String? agentId,
    String? userId,
    String? entryId,
    DateTime? from,
    DateTime? to,
    String? cursor,
    int pageSize = 50,
  }) => listOrgLogs(
    vaultId: vaultId,
    actions: actions,
    agentId: agentId,
    userId: userId,
    entryId: entryId,
    from: from,
    to: to,
  );
  @override
  Future<AuditLogPage> listOrgLogs({
    List<String> actions = const [],
    String? vaultId,
    String? agentId,
    String? userId,
    String? entryId,
    DateTime? from,
    DateTime? to,
    String? cursor,
    int pageSize = 50,
  }) async => AuditLogPage(
    entries: logs
        .where(
          (e) =>
              (vaultId == null || e.vaultId == vaultId) &&
              (entryId == null || e.entryId == entryId) &&
              (agentId == null || e.agentId == agentId) &&
              (userId == null || e.userId == userId) &&
              (actions.isEmpty || actions.contains(e.rawEventType)) &&
              (from == null || !e.occurredAt.isBefore(from)) &&
              (to == null || !e.occurredAt.isAfter(to)),
        )
        .toList(),
  );
}

class PreviewApprovalReviewer implements GrantApprovalReviewer {
  @override
  Future<GrantApprovalReview> open({
    required PendingGrant grant,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => GrantApprovalReview(
    reason: 'Sign in to complete the requested workspace task.',
    entryLabel: grant.entryLabel ?? 'GitHub',
    entryRevision: '1',
    agentName: grant.agentName,
    entryType: grant.entryId == passkeyRequestEntry
        ? EntryType.passkey
        : EntryType.credential,
    passkeyAccount: grant.entryId == passkeyRequestEntry ? 'alice-dev' : null,
    fields: [
      const GrantableApprovalField(
        id: 'credential.username',
        label: 'Username',
        access: AgentFieldAccess.onGrantValue,
      ),
      const GrantableApprovalField(
        id: 'credential.password',
        label: 'Password',
        access: AgentFieldAccess.onGrantValue,
      ),
    ],
  );
}

class PreviewAuditNames implements AuditPresentationResolver {
  @override
  Future<AuditPresentationNames> resolveNames(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async => AuditPresentationNames(
    agents: {
      for (final a in activityPreview.agents) a.agentId: a.name ?? a.agentId,
    },
    vaults: ActivityPreviewStore.vaultNames,
    entries: ActivityPreviewStore.entryNames,
    members: const {'demo-user': 'Alex Morgan'},
  );
  @override
  Future<AuditPresentationNames> resolveEntryNames(
    List<AuditLogEntry> page, {
    required String scopedVaultId,
  }) => resolveNames(page);
  // Fixture rows already carry their fictional reasons.
  @override
  Future<Map<String, String>> resolveReasons(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async => {for (final entry in page) entry.id: ?entry.agentReason};
  @override
  List<AuditLogEntry> applyNames(
    List<AuditLogEntry> page,
    AuditPresentationNames names,
  ) => page;
}
