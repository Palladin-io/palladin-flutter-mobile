import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mobile_palladin/core/theme/app_spacing.dart';
import 'package:mobile_palladin/features/grants/presentation/widgets/org_grant_card.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/notifications/presentation/widgets/notification_card.dart';
import 'package:mobile_palladin/features/notifications/presentation/widgets/notification_format.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

const _types = [
  ...notificationFilterTypes,
  'key_rotation_required',
  'mcp_catalog_pending',
  'mcp_reconnect_required',
  'mcp_reconnected',
];

InboxNotification _item(String type, Map<String, dynamic> metadata) =>
    InboxNotification(
      id: 'n',
      type: type,
      category: NotificationCategory.update,
      titleKey: '',
      metadata: metadata,
      actionState: NotificationActionState.none,
      occurredAt: DateTime.now(),
    );

double _width(String text, double size, double weight) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: 'CardInter',
        fontSize: size,
        fontVariations: [FontVariation('wght', weight)],
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDateFormatting);
  setUpAll(
    () =>
        (FontLoader('CardInter')..addFont(
              File(
                'assets/fonts/Inter.ttf',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load(),
  );

  for (final locale in ['en', 'pl']) {
    final l10n = lookupAppLocalizations(Locale(locale));

    test('labels and titles fit one line in the app font in $locale', () {
      // The test font is monospaced at 1 em; Inter must really be in use.
      expect(_width('iiii', 11, 500), lessThan(_width('MMMM', 11, 500) / 2));
      // Screen and card padding, avatar, gaps and the longest timestamp.
      const titleWidth =
          360 -
          2 * AppSpacing.screenH -
          2 * AppSpacing.cardPadding -
          36 -
          2 * AppSpacing.innerGap -
          2;
      for (final type in _types) {
        final item = _item(type, const {});
        for (final row in notificationRows(l10n, item)) {
          expect(
            _width(row.label, 11, 500),
            lessThanOrEqualTo(GrantDetailRow.labelWidth),
            reason: '$type: ${row.label}',
          );
        }
        expect(
          _width(notificationTitle(l10n, item), 13, 600) +
              _width(notificationRelativeTime(l10n, item), 10, 400),
          lessThanOrEqualTo(titleWidth),
          reason: '$type: ${notificationTitle(l10n, item)}',
        );
      }
    });
  }

  Future<List<String>> pumpCard(
    WidgetTester tester,
    InboxNotification item, {
    bool known = true,
  }) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: NotificationCard(
            item: item,
            onTap: () => opened.add('card'),
            onOpenAgent: known ? () => opened.add('agent') : null,
            onOpenEntry: known ? () => opened.add('entry') : null,
          ),
        ),
      ),
    );
    return opened;
  }

  final approved = _item('submission_approved', const {
    'agentName': 'Codex',
    'entryLabel': 'GitHub',
    'vaultName': 'Work',
    'submissionKind': '1',
    'entryHost': 'github.com',
    'actorName': 'Alex Morgan',
  });

  testWidgets('a decided submission shows who decided and opens its names', (
    tester,
  ) async {
    final opened = await pumpCard(tester, approved);
    expect(find.text('Submission approved'), findsOneWidget);
    expect(find.text('Alex Morgan'), findsOneWidget);
    await tester.tap(find.text('GitHub · Work'));
    await tester.tap(find.text('Codex proposed a secret', findRichText: true));
    expect(opened, ['entry', 'agent']);
  });

  testWidgets('the Agent row of an Agent card opens the Agent', (tester) async {
    final opened = await pumpCard(
      tester,
      _item('agent_deactivated', const {'agentName': 'Codex'}),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(GrantDetailRow),
        matching: find.text('Codex'),
      ),
    );
    expect(opened, ['agent']);
  });

  testWidgets('an unknown target is plain text', (tester) async {
    final opened = await pumpCard(tester, approved, known: false);
    await tester.tap(find.text('GitHub · Work'));
    expect(opened, isEmpty);
  });

  testWidgets('a cut value shows its full text on long press', (tester) async {
    final name = 'Very long entry name ' * 8;
    await pumpCard(
      tester,
      _item('entry_share_received', {'entryLabel': name.trim()}),
    );
    await tester.longPress(find.text(name.trim()));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(name.trim()), findsNWidgets(2));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
