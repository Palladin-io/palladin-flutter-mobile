import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/widgets/app_sheet_frame.dart';
import 'package:mobile_palladin/core/widgets/status_badge.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/presentation/widgets/audit_log_row.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/entry_field_row.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

const _reason = 'Deploy the staging build for the release check.';

AuditLogEntry _approval({String? reason}) => AuditLogEntry(
  id: 'approval',
  eventType: AuditEventType.grantApproved,
  rawEventType: 'grant.approved',
  actorType: AuditActorType.user,
  actorName: 'Alex Morgan',
  agentId: 'agent-1',
  agentName: 'Claude Code',
  vaultId: 'vault-1',
  entryId: 'entry-1',
  entryLabel: 'GitHub',
  entryCurrentLogin: 'alex@example.test',
  resolvedVaultName: 'Work',
  agentReason: reason,
  metadata: const {
    'method': 'inject',
    'grantType': 'granular',
    'role': 'Member',
  },
  createdAt: DateTime.now(),
);

Future<void> _pumpRow(
  WidgetTester tester,
  AuditLogEntry entry, {
  required double width,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(2400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
              child: AuditLogRow(entry: entry, agentNames: const {}),
            ),
          ),
        ),
      ),
    ),
  );
}

List<String> _chipLabels(WidgetTester tester) => tester
    .widgetList<StatusBadge>(find.byType(StatusBadge))
    .map((badge) => badge.label)
    .toList();

Finder get _overflow => find.textContaining(RegExp(r'^\+\d+$'));

void main() {
  for (final width in [280.0, 800.0]) {
    testWidgets('date stays right and "+N" reveals chips at $width', (
      tester,
    ) async {
      await _pumpRow(tester, _approval(), width: width, textScale: 1.5);
      final date = find.byWidgetPredicate(
        (widget) => widget is Text && widget.textAlign == TextAlign.right,
      );
      final rowRight = tester.getRect(find.byType(AuditLogRow)).right;
      expect(tester.getRect(date).right, closeTo(rowRight - 14, 0.1));
      expect(_overflow, findsOneWidget);
      final collapsed = _chipLabels(tester).length;
      await tester.tap(_overflow);
      await tester.pump();
      expect(_chipLabels(tester).length, greaterThan(collapsed));
      await tester.tap(find.byIcon(Icons.expand_less));
      await tester.pump();
      expect(_chipLabels(tester).length, collapsed);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('chips keep the fixed order with the reason last', (
    tester,
  ) async {
    await _pumpRow(tester, _approval(reason: _reason), width: 2000);
    expect(_overflow, findsNothing);
    expect(_chipLabels(tester), [
      'Access approved',
      'Claude Code',
      'Alex Morgan',
      'GitHub',
      'alex@example.test',
      'Work',
      'Palladin extension',
      'Member',
      'Reason',
    ]);
  });

  testWidgets('the reason folds into "+N" and expands in place', (
    tester,
  ) async {
    await _pumpRow(tester, _approval(reason: _reason), width: 320);
    expect(find.text('Reason'), findsNothing);
    await tester.tap(_overflow);
    await tester.pump();
    expect(_chipLabels(tester).last, 'Reason');
    expect(find.text(_reason), findsNothing);
    await tester.tap(find.text('Reason'));
    await tester.pumpAndSettle();
    expect(find.text(_reason), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the row opens the full sentence in the sheet', (
    tester,
  ) async {
    await _pumpRow(tester, _approval(), width: 320);
    final sentence = find.textContaining(
      'GitHub approved for Claude Code',
      findRichText: true,
    );
    expect(sentence, findsOneWidget);
    await tester.tap(sentence);
    await tester.pumpAndSettle();
    final full = find.descendant(
      of: find.byType(AppSheetFrame),
      matching: find.textContaining(
        'GitHub approved for Claude Code',
        findRichText: true,
      ),
    );
    expect(full, findsOneWidget);
    expect(tester.widget<RichText>(full).maxLines, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the exact time spans the full details card width', (
    tester,
  ) async {
    await _pumpRow(tester, _approval(), width: 320);
    await tester.tap(
      find.textContaining(
        'GitHub approved for Claude Code',
        findRichText: true,
      ),
    );
    await tester.pumpAndSettle();
    double fieldWidth(String label) => tester
        .getSize(
          find
              .ancestor(
                of: find.descendant(
                  of: find.byType(AppSheetFrame),
                  matching: find.text(label),
                ),
                matching: find.byType(EntryFieldRow),
              )
              .first,
        )
        .width;
    expect(fieldWidth('When'), greaterThan(fieldWidth('Event') * 1.8));
    expect(tester.takeException(), isNull);
  });
}
