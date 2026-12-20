import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/features/settings/domain/entities/organization_management.dart';
import 'package:mobile_palladin/features/settings/presentation/widgets/permission_fields.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  // Keys exactly as the backend roles catalogue sends them (enum names).
  const catalogue = [
    AssignablePermission(key: 'AgentOwn', value: 1024, canAssign: true),
    AssignablePermission(key: 'AgentManage', value: 16, canAssign: true),
  ];

  Future<List<int>> pump(WidgetTester tester, Locale locale) async {
    final changes = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PermissionFields(
            permissions: catalogue,
            mask: Permissions.agentManage,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return changes;
  }

  testWidgets('AgentOwn is "Manage agents" and sets bit 1024', (tester) async {
    final changes = await pump(tester, const Locale('en'));
    expect(find.text('Manage agents'), findsOneWidget);
    expect(
      find.text(
        'Connect your own Agents and manage the Agents you own or look after.',
      ),
      findsOneWidget,
    );
    expect(find.text('Administer agents'), findsOneWidget);
    expect(find.text('AgentOwn'), findsNothing);

    await tester.tap(find.text('Manage agents'));
    await tester.pumpAndSettle();
    expect(changes.single, Permissions.agentManage | Permissions.agentOwn);
  });

  testWidgets('AgentOwn is "Zarządzanie agentami" in Polish', (tester) async {
    await pump(tester, const Locale('pl'));
    expect(find.text('Zarządzanie agentami'), findsOneWidget);
    expect(find.text('Administracja agentami'), findsOneWidget);
  });
}
