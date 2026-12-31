import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/notifications/presentation/widgets/notification_format.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  setUpAll(initializeDateFormatting);

  final l10n = lookupAppLocalizations(const Locale('en'));

  InboxNotification make(
    String type, {
    Map<String, dynamic> metadata = const {},
    NotificationCategory category = NotificationCategory.actionRequired,
    NotificationActionState actionState = NotificationActionState.pending,
  }) {
    return InboxNotification(
      id: 'n',
      type: type,
      category: category,
      titleKey: type,
      metadata: metadata,
      actionState: actionState,
      occurredAt: DateTime(2026, 6, 17),
    );
  }

  const allTypes = [
    'grant_pending',
    'agent_pending',
    'agent_approved',
    'agent_deactivated',
    'credential_stale',
    'grant_approved',
    'grant_revoked',
    'grant_denied',
    'submission_pending',
    'submission_approved',
    'submission_denied',
    'entry_share_received',
    'key_rotation_required',
    'mcp_catalog_pending',
    'mcp_reconnect_required',
    'mcp_reconnected',
    'future_unknown_type',
  ];

  test('every type renders exactly four rows and never an id', () {
    const ids = {
      'agentId': '11111111-1111-4111-8111-111111111111',
      'vaultId': '22222222-2222-4222-8222-222222222222',
      'entryId': '33333333-3333-4333-8333-333333333333',
      'grantId': '44444444-4444-4444-8444-444444444444',
      'submissionId': '55555555-5555-4555-8555-555555555555',
      'decidedBy': '66666666-6666-4666-8666-666666666666',
      'shareId': '77777777-7777-4777-8777-777777777777',
      'keyHint': '88888888…888888',
    };
    for (final type in allTypes) {
      final rows = notificationRows(l10n, make(type, metadata: ids));
      expect(rows, hasLength(4), reason: type);
      for (final id in ids.values) {
        expect(
          rows.where((row) => row.value.contains(id.substring(0, 8))),
          isEmpty,
          reason: '$type shows an id',
        );
      }
    }
  });

  List<String> labels(String type) =>
      notificationRows(l10n, make(type)).map((row) => row.label).toList();

  test('each type shows its agreed properties', () {
    expect(labels('grant_revoked'), ['Entry', 'Username', 'Reason', 'By']);
    expect(labels('agent_pending'), ['Agent', 'Type', 'Host', 'IP']);
    expect(labels('agent_deactivated'), ['Agent', 'Type', 'Host · IP', 'By']);
    expect(labels('credential_stale'), [
      'Entry',
      'Username',
      'Reason',
      'Host · IP',
    ]);
    expect(labels('submission_pending'), [
      'Entry',
      'Proposal',
      'Type',
      'Website',
    ]);
    for (final type in ['submission_approved', 'submission_denied']) {
      expect(labels(type), ['Entry', 'Proposal', 'Website', 'By']);
    }
    expect(labels('entry_share_received'), [
      'Entry',
      'Username',
      'Vault',
      'Received',
    ]);
  });

  test('a decided submission names the Entry, the kind and who decided', () {
    final rows = notificationRows(
      l10n,
      make(
        'submission_approved',
        metadata: const {
          'submissionKind': '2',
          'entryLabel': 'GitHub',
          'vaultName': 'Work',
          'entryHost': 'github.com',
          'actorName': 'Alex',
        },
      ),
    );
    expect(rows.map((row) => row.value), [
      'GitHub · Work',
      'Password update',
      'github.com',
      'Alex',
    ]);
  });

  test('a failing credential shows a readable reason only', () {
    String reason(String hint) => notificationRows(
      l10n,
      make('credential_stale', metadata: {'errorHint': hint}),
    )[2].value;
    expect(reason('login_rejected'), 'Login rejected');
    expect(reason('auth_failed'), 'Authentication failed');
    expect(reason('manual'), 'Reported by the agent');
    expect(reason('stack trace'), l10n.notifPlaceholder);
  });

  test('missing values fall back to the — placeholder, never drop a row', () {
    // No metadata at all → all value cells are the placeholder.
    final rows = notificationRows(l10n, make('grant_pending'));
    expect(rows.every((r) => r.value == l10n.notifPlaceholder), isTrue);
    expect(rows.map((r) => r.label), [
      l10n.notifRowEntry,
      l10n.notifRowUsername,
      l10n.notifRowMethods,
      l10n.notifRowReason,
    ]);
  });

  test('access request identifies the requested account', () {
    final rows = notificationRows(
      l10n,
      make(
        'grant_pending',
        metadata: {'entryUsername': 'alex.work@example.test'},
      ),
    );
    expect(
      rows.singleWhere((row) => row.label == l10n.notifRowUsername).value,
      'alex.work@example.test',
    );
  });

  test('agent_approved shows Agent, Type, Host · Ip, By (web parity)', () {
    final rows = notificationRows(
      l10n,
      make(
        'agent_approved',
        metadata: const {
          'agentId': 'a-1',
          'agentType': 'ci',
          'actorName': 'Patryk',
        },
        category: NotificationCategory.update,
        actionState: NotificationActionState.resolved,
      ),
    );
    expect(rows.map((r) => r.label), [
      l10n.notifRowAgent,
      l10n.notifRowType,
      l10n.notifRowHostIp,
      l10n.notifRowBy,
    ]);
  });

  test('grant_approved shows Entry, Methods, Reason, By (web parity)', () {
    final rows = notificationRows(
      l10n,
      make(
        'grant_approved',
        metadata: const {
          'methods': 'Get, Exec',
          'reason': 'deploy',
          'actorName': 'Patryk',
        },
      ),
    );
    expect(rows.map((r) => r.label), [
      l10n.notifRowEntry,
      l10n.notifRowMethods,
      l10n.notifRowReason,
      l10n.notifRowBy,
    ]);
  });

  test('grant_denied shows Entry, Methods, Reason(denyReason), By', () {
    final rows = notificationRows(
      l10n,
      make(
        'grant_denied',
        metadata: const {
          'methods': 'Get',
          'denyReason': 'not allowed',
          'actorName': 'Patryk',
        },
      ),
    );
    expect(rows.map((r) => r.label), [
      l10n.notifRowEntry,
      l10n.notifRowMethods,
      l10n.notifRowReason,
      l10n.notifRowBy,
    ]);
    expect(rows[2].value, 'not allowed');
  });

  group('agent avatar header', () {
    test('agent-bearing types use the real agent avatar', () {
      for (final type in const [
        'grant_pending',
        'grant_approved',
        'grant_revoked',
        'grant_denied',
        'agent_pending',
        'agent_approved',
      ]) {
        expect(
          notificationUsesAgentAvatar(make(type)),
          isTrue,
          reason: '$type should use the agent avatar',
        );
      }
    });

    test('credential_stale and unknown keep the glyph chip', () {
      expect(notificationUsesAgentAvatar(make('credential_stale')), isFalse);
      expect(notificationUsesAgentAvatar(make('future_unknown_type')), isFalse);
    });

    test('avatar reads agentId / agentName / agentIconKey from metadata', () {
      final n = make(
        'grant_pending',
        metadata: const {
          'agentId': 'a-1',
          'agentName': 'Acme-bot',
          'agentIconKey': 'terminal',
        },
      );
      expect(notificationAgentId(n), 'a-1');
      expect(notificationAgentName(n), 'Acme-bot');
      expect(notificationAgentIconKey(n), 'terminal');
    });

    test('avatar degrades gracefully when metadata is missing', () {
      final n = make('agent_pending');
      expect(notificationAgentId(n), '');
      expect(notificationAgentName(n), isNull);
      expect(notificationAgentIconKey(n), isNull);
    });
  });
}
