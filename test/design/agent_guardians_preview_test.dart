import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/audit/presentation/widgets/audit_log_content.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/widgets/sheet_action_buttons.dart';
import 'package:mobile_palladin/features/agents/presentation/guardians/guardian_rows.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_card.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/notifications/presentation/widgets/notification_card.dart';
import 'package:mobile_palladin/features/shell/presentation/widgets/app_bottom_nav.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/vault_card.dart';

import '../../design/mobile/activity_adapters.dart';
import '../../design/mobile/bootstrap.dart';
import '../../design/mobile/guardians_adapters.dart';
import '../../design/mobile/main.dart';
import '../../design/mobile/pairing_adapters.dart';
import '../../design/mobile/settings_adapters.dart';
import '../../design/mobile/submission_adapters.dart';
import '../../design/mobile/vault_adapters.dart';

const _shared = 'demo-agent-shared';
const _personal = 'demo-agent-personal';

void main() {
  late GuardiansPreview preview;

  Future<void> open(
    WidgetTester tester,
    String viewer,
    String route, {
    String? scenario,
    String? access,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(700, 844);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      guardiansPreview = null;
      await getIt.reset();
    });
    preview = guardiansPreview = prepareGuardiansPreview({
      'as': viewer,
      'scenario': ?scenario,
      'access': ?access,
    })!;
    await registerPreviewBootstrap();
    await registerVaultPreview();
    registerActivityPreview();
    await registerSettingsPreview();
    registerPairingPreview();
    await registerGuardiansPreview(preview);
    registerSubmissionPreview();
    final auth = getIt<AuthBloc>().state as AuthAuthenticated;
    await getIt<VaultListCubit>().loadVaults(auth.privateKey);
    await tester.pumpWidget(MobilePreviewApp(initialRoute: route));
    await tester.pumpAndSettle();
  }

  Finder valueRow(String label, String value) => find.byWidgetPredicate(
    (widget) =>
        widget is GuardianValueRow &&
        widget.label == label &&
        widget.value == value,
  );

  Future<void> hideVault(WidgetTester tester, String name) async {
    final row = find.ancestor(
      of: find.text(name),
      matching: find.byType(VaultCard),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip('Hide vault')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapTip(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text, {int index = 0}) async {
    final target = find.text(text).at(index);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  int? inboxBadge(WidgetTester tester) =>
      tester.widget<AppBottomNav>(find.byType(AppBottomNav)).inboxBadgeCount;

  testWidgets('administrator starts with own Agents and can show all', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, 'patryk', '/agents');
    expect(find.byType(AgentCard), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tap(tester, 'Everyone\'s');
    expect(find.byType(AgentCard), findsNWidgets(6));
    expect(find.textContaining('· Ania Kowalska'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('first guardian confirms the visible Vaults', (tester) async {
    await open(tester, 'patryk', '/agents/$_personal');
    await tap(tester, 'Guardians');
    await tapTip(tester, 'Add guardian');
    await tap(tester, 'Ania Kowalska');
    await tap(tester, 'Next (1)');
    expect(
      find.textContaining('Ania Kowalska can learn the names'),
      findsOneWidget,
    );
    await tap(tester, 'Zarząd');
    expect(
      find.textContaining('The Agent will lose access to: Bank firmowy'),
      findsOneWidget,
    );
    await tap(tester, 'Add');
    expect(find.text('Key rotation recommended'), findsOneWidget);
    await tap(tester, 'Done');
    expect(preview.of(_personal).guardians.single.name, 'Ania Kowalska');
    expect(preview.isVaultVisible(_personal, 'demo-vault-board'), isFalse);
    expect(preview.isVaultVisible(_personal, 'demo-vault-finance'), isTrue);
  });

  testWidgets('a Vault stays visible while another person shows it', (
    tester,
  ) async {
    await open(tester, 'ania', '/agents/$_shared');
    await tap(tester, 'Visible Vaults');
    await hideVault(tester, 'Produkcja');
    expect(find.textContaining('Shown by Piotr Nowak'), findsOneWidget);
    expect(preview.isVaultVisible(_shared, 'demo-vault-b'), isTrue);

    await hideVault(tester, 'Marketing');
    expect(
      find.textContaining('ACCESSES TO REVOKE: 1', findRichText: true),
      findsOneWidget,
    );
    await tap(tester, 'Hide vault', index: 1);
    expect(find.text('Key rotation recommended'), findsOneWidget);
    expect(preview.isVaultVisible(_shared, 'demo-vault-a'), isFalse);
    await tap(tester, 'Done');
  });

  testWidgets('hiding a Vault without access still recommends rotation', (
    tester,
  ) async {
    await open(tester, 'patryk', '/agents/$_personal');
    await tap(tester, 'Visible Vaults');
    for (final name in ['Kadry', 'Umowy']) {
      await hideVault(tester, name);
      expect(
        find.textContaining('ACCESSES TO REVOKE', findRichText: true),
        findsNothing,
      );
      expect(find.text('Key rotation recommended'), findsOneWidget);
      await tap(tester, 'Done');
    }
    final cards = (await activityPreview.list()).items.where(
      (item) => item.type == 'key_rotation_required',
    );
    expect(cards.single.metadata['rotationVaults'], 'Kadry, Umowy');
    expect(inboxBadge(tester), 2, reason: 'rotation and the pending Agent');
  });

  testWidgets('rotation counts for members of the Vault only', (tester) async {
    await open(tester, 'patryk', '/agents/$_shared');
    await preview.removeGuardian(_shared, 'demo-piotr');
    await tap(tester, 'Piotr');
    expect(inboxBadge(tester), 1);
    await tester.tap(find.byIcon(Icons.notifications_outlined).last);
    await tester.pumpAndSettle();
    expect(find.text('Serwery'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    await tap(tester, 'Marta');
    expect(inboxBadge(tester), 0);
  });

  testWidgets('an administrator cannot add guardians and replaces the owner', (
    tester,
  ) async {
    await open(tester, 'patryk', '/agents/$_shared');
    await tap(tester, 'Guardians');
    expect(find.byTooltip('Add guardian'), findsNothing);
    expect(find.text('Owner'), findsOneWidget);
    expect(find.text('Guardian'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('Owner\nAdds guardians', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('\n\nGuardian\nDecides', findRichText: true),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove'), findsOneWidget);
    await tapTip(tester, 'Hand over');
    await tap(tester, 'Marta Zielińska');
    expect(find.text('No longer looks after the agent'), findsOneWidget);
    expect(find.text('1 vault'), findsOneWidget);
    expect(
      find.text('The Agent will lose access to 1 vault you are not in'),
      findsOneWidget,
    );
    expect(find.text('Next'), findsNothing);
    await tap(tester, 'Hand over');
    final data = preview.of(_shared);
    expect(data.owner?.name, 'Marta Zielińska');
    expect(data.guardians.single.name, 'Piotr Nowak');
    expect(preview.isVaultVisible(_shared, 'demo-vault-a'), isFalse);
    expect(preview.guards[_shared]!.shown['demo-vault-b'], {
      'demo-marta',
      'demo-piotr',
    });
  });

  testWidgets('the owner confirms Vaults only for a person who is new', (
    tester,
  ) async {
    await open(tester, 'ania', '/agents/$_shared');
    await tap(tester, 'Guardians');
    await tapTip(tester, 'Hand over');
    await tap(tester, 'Piotr Nowak', index: 1);
    expect(find.text('Next'), findsNothing);
    await tap(tester, 'Marta Zielińska');
    expect(find.text('Ania Kowalska · Guardian'), findsOneWidget);
    await tap(tester, 'Next');
    expect(find.text('Also shown by Piotr Nowak'), findsOneWidget);
    await tap(tester, 'Hand over');
    final data = preview.of(_shared);
    expect(data.owner?.name, 'Marta Zielińska');
    expect(data.isGuardian, isTrue);
    expect(preview.isVaultVisible(_shared, 'demo-vault-a'), isTrue);
  });

  testWidgets('the first decision closes a request for everyone', (
    tester,
  ) async {
    await open(tester, 'piotr', '/inbox');
    expect(find.byType(NotificationCard), findsNWidgets(2));
    expect(inboxBadge(tester), 2);
    await tap(tester, 'Ania');
    expect(find.byType(NotificationCard), findsNWidgets(2));
    final request = (await activityPreview.listPendingGrants()).singleWhere(
      (grant) => grant.vaultId == 'demo-vault-b',
    );
    await activityPreview.denyGrant(grant: request);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(inboxBadge(tester), 1);
    await tap(tester, 'Piotr');
    expect(inboxBadge(tester), 1);
    expect(
      (await activityPreview.listPendingGrants()).single.vaultId,
      'demo-vault-c',
    );
    await tap(tester, 'Patryk');
    expect(
      find.text('Access request'),
      findsNothing,
      reason: 'an administrator does not get requests of other people',
    );
  });

  testWidgets('access in a foreign Vault has no name and no action', (
    tester,
  ) async {
    await open(tester, 'ania', '/agents/$_shared');
    await tap(tester, 'Grants');
    expect(find.text('A vault you have no access to'), findsOneWidget);
    expect(find.textContaining('Grafana'), findsNothing);
    expect(find.text('Revoke grant'), findsNWidgets(2));
  });

  testWidgets('approval makes the approver the owner', (tester) async {
    await open(tester, 'patryk', '/agents/demo-agent-pending');
    await tap(tester, 'Approve Agent');
    expect(find.text('All (5)'), findsOneWidget);
    await tap(tester, 'All (5)');
    await tap(tester, 'Zarząd');
    await tap(tester, 'Done');
    expect(find.text('4 of 5'), findsOneWidget);
    await tap(tester, 'Connect');
    final data = preview.of('demo-agent-pending');
    expect(data.isOwner, isTrue);
    expect(data.vaults.where((item) => item.shownByMe), hasLength(4));
  });

  testWidgets('removing a member deactivates or hands over their Agents', (
    tester,
  ) async {
    await open(tester, 'patryk', '/settings/team/demo-marta');
    await tester.tap(find.byIcon(Icons.person_remove_outlined));
    await tester.pumpAndSettle();
    expect(find.textContaining('Deactivate'), findsNWidgets(2));
    expect(find.text('Owner of 2 Agents'), findsOneWidget);
    expect(valueRow('Vaults only this person can access', '1'), findsOneWidget);
    await tap(tester, 'Raporty tygodniowe');
    await tap(tester, 'Owner: Piotr Nowak');
    expect(
      find.textContaining('Accesses to revoke'),
      findsNothing,
      reason: 'Piotr is in the shared Vault and keeps showing it',
    );
    await tap(tester, 'Remove');
    expect(preview.of('demo-agent-reports').owner?.name, 'Piotr Nowak');
    expect(preview.of('demo-agent-marta').owner, isNull);
    expect(preview.activity.isActive('demo-agent-marta'), isFalse);

    await tester.pumpWidget(
      MobilePreviewApp(
        key: const ValueKey('ownerless'),
        initialRoute: '/agents/demo-agent-marta',
      ),
    );
    await tester.pumpAndSettle();
    Future<void> toBottom() async {
      await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
      await tester.pumpAndSettle();
    }

    await toBottom();
    expect(find.text('Reactivate Agent'), findsNothing);
    await tap(tester, 'Choose owner');
    await tap(tester, 'Ania Kowalska');
    await tester.tap(find.text('Choose owner').last);
    await tester.pumpAndSettle();
    expect(preview.of('demo-agent-marta').owner?.name, 'Ania Kowalska');
    await toBottom();
    expect(find.text('Choose owner'), findsNothing);
    expect(find.text('Reactivate Agent'), findsOneWidget);
  });

  group('a failed preview blocks the change it describes', () {
    const offline =
        'Cannot connect to server. Check your connection and try again.';
    VoidCallback? confirm(WidgetTester tester) => tester
        .widget<SheetActionButtons>(find.byType(SheetActionButtons).last)
        .onConfirm;

    testWidgets('member removal keeps no stale plan', (tester) async {
      await open(tester, 'patryk', '/settings/team/demo-marta');
      await tester.tap(find.byIcon(Icons.person_remove_outlined));
      await tester.pumpAndSettle();
      expect(confirm(tester), isNotNull);
      preview.previewsFail = true;
      await tap(tester, 'Raporty tygodniowe');
      await tap(tester, 'Owner: Piotr Nowak');
      expect(find.text(offline), findsOneWidget);
      expect(confirm(tester), isNull);
      expect(preview.of('demo-agent-reports').owner?.name, 'Marta Zielińska');
    });

    testWidgets('a new owner is not chosen blind', (tester) async {
      await open(tester, 'patryk', '/agents/$_shared');
      await tap(tester, 'Guardians');
      preview.previewsFail = true;
      await tapTip(tester, 'Hand over');
      await tap(tester, 'Marta Zielińska');
      expect(find.text(offline), findsOneWidget);
      expect(confirm(tester), isNull);
    });

    testWidgets('a Vault stays visible', (tester) async {
      await open(tester, 'patryk', '/agents/$_personal');
      await tap(tester, 'Visible Vaults');
      preview.previewsFail = true;
      await hideVault(tester, 'Kadry');
      expect(find.text(offline), findsOneWidget);
      expect(find.text('Key rotation recommended'), findsNothing);
      expect(preview.isVaultVisible(_personal, 'demo-vault-hr'), isTrue);
    });
  });

  testWidgets('a Vault of its only member leaves with that member', (
    tester,
  ) async {
    await open(tester, 'patryk', '/settings/team/demo-ania');
    await tester.tap(find.byIcon(Icons.person_remove_outlined));
    await tester.pumpAndSettle();
    expect(find.textContaining('Only person'), findsNothing);
    expect(valueRow('Vaults only this person can access', '2'), findsOneWidget);
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(preview.members, hasLength(3));
    expect(preview.vaultMembers.containsKey('demo-vault-a'), isFalse);
  });

  testWidgets('stepping down hides own Vaults and leaves the Agent', (
    tester,
  ) async {
    await open(tester, 'piotr', '/agents/$_shared');
    await tap(tester, 'Guardians');
    await tapTip(tester, 'Step down');
    await tap(tester, 'Step down');
    expect(find.text('Key rotation recommended'), findsOneWidget);
    await tap(tester, 'Done');
    expect(preview.of(_shared).guardians, isEmpty);
    expect(preview.isVaultVisible(_shared, 'demo-vault-c'), isFalse);
    expect(find.byType(AgentCard), findsOneWidget);
  });

  testWidgets('member details list their Agents with roles', (tester) async {
    await open(tester, 'patryk', '/settings/team/demo-marta');
    await tap(tester, 'Agents');
    expect(find.byType(AgentCard), findsNWidgets(2));
    expect(find.textContaining('· Owner'), findsNWidgets(2));
    expect(find.text('Search agents…'), findsOneWidget);
    await tap(tester, 'Raporty tygodniowe');
    expect(find.text('Guardians'), findsOneWidget);
  });

  testWidgets('only an administrator, owner or guardian opens an Agent', (
    tester,
  ) async {
    await open(tester, 'member', '/agents/$_shared');
    expect(find.text('Agent not found'), findsOneWidget);
    expect(find.text('Guardians'), findsNothing);
    expect(preview.canOpen(_shared), isFalse);
    expect(preview.canOpen('demo-agent-marta'), isTrue);
  });

  testWidgets('team access without Agent management hides the Agents tab', (
    tester,
  ) async {
    await open(tester, 'ania', '/settings/team/demo-marta', access: 'team');
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Details'), findsNothing);
    expect(find.text('marta@example.com'), findsWidgets);
  });

  testWidgets('a long picker searches and scrolls inside the sheet', (
    tester,
  ) async {
    await open(tester, 'patryk', '/agents/$_personal', scenario: 'team');
    await tap(tester, 'Guardians');
    await tapTip(tester, 'Add guardian');
    expect(find.text('Search people…'), findsNWidgets(2));
    final search = find.text('Search people…').last;
    final pinned = tester.getTopLeft(search);
    await tester.drag(find.text('Bartosz Krawczyk'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(search), pinned, reason: 'only the list scrolls');
    await tap(tester, 'Zofia Nowicka');
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Ewa');
    await tester.pumpAndSettle();
    expect(find.text('Ewa Pawłowska'), findsOneWidget);
    expect(find.text('Ania Kowalska'), findsNothing);
  });

  testWidgets('a selection survives search and shows its count', (
    tester,
  ) async {
    await open(tester, 'ania', '/agents/$_shared', scenario: 'team');
    await tap(tester, 'Guardians');
    await tapTip(tester, 'Add guardian');
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'Zofia');
    await tester.pumpAndSettle();
    await tap(tester, 'Zofia Nowicka');
    await tester.enterText(search, 'Oskar');
    await tester.pumpAndSettle();
    expect(find.text('Zofia Nowicka'), findsNothing);
    await tap(tester, 'Oskar Dudek');
    expect(find.text('Add (2)'), findsOneWidget);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    final checked = find.descendant(
      of: find.ancestor(
        of: find.text('Zofia Nowicka'),
        matching: find.byType(GuardianRow),
      ),
      matching: find.byIcon(Icons.check_box),
    );
    expect(checked, findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsNWidgets(2));
  });

  testWidgets('Agent Vaults list only own Vaults, searchable when long', (
    tester,
  ) async {
    await open(tester, 'patryk', '/agents/$_personal', scenario: 'many');
    await tap(tester, 'Visible Vaults');
    expect(find.text('Search vaults…'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Zarząd');
    await tester.pumpAndSettle();
    expect(find.byType(VaultCard), findsOneWidget);
  });

  testWidgets('Agent Vaults hide other people\'s Vaults', (tester) async {
    await open(tester, 'ania', '/agents/$_shared');
    await tap(tester, 'Visible Vaults');
    expect(find.text("Other people's vaults"), findsNothing);
    expect(find.byType(VaultCard), findsWidgets);
    expect(find.text('Search vaults…'), findsOneWidget);
  });

  testWidgets('a long guardian list is searchable', (tester) async {
    await open(tester, 'ania', '/agents/$_shared', scenario: 'team');
    await tap(tester, 'Guardians');
    await tester.enterText(find.byType(TextField), 'Adam');
    await tester.pumpAndSettle();
    expect(find.text('Adam Kaczmarek'), findsOneWidget);
    expect(find.text('Piotr Nowak'), findsNothing);
    expect(find.byTooltip('Remove'), findsOneWidget);
  });

  testWidgets('the add button shows hidden Vaults again', (tester) async {
    await open(tester, 'patryk', '/agents/$_personal');
    await tap(tester, 'Visible Vaults');
    await hideVault(tester, 'Kadry');
    await tap(tester, 'Done');
    expect(find.text('Kadry'), findsNothing);
    await tapTip(tester, 'Show');
    await tap(tester, 'Kadry');
    await tap(tester, 'Show (1)');
    expect(preview.isVaultVisible(_personal, 'demo-vault-hr'), isTrue);
    expect(find.text('Kadry'), findsOneWidget);
    expect(find.byTooltip('Show'), findsNothing);
  });

  testWidgets('a new Vault is visible to Agents its creator owns', (
    tester,
  ) async {
    void create(String id) {
      final date = DateTime.utc(2026, 12, 19);
      vaultPreview.vaults[id] = VaultEntity(
        id: id,
        name: id,
        icon: 'lock',
        color: '#E54645',
        grantMode: GrantMode.granular,
        createdAt: date,
        updatedAt: date,
        entryCount: 0,
        activeGrantCount: 0,
        memberCount: 1,
      );
      preview.collect();
    }

    await open(tester, 'piotr', '/agents/demo-agent-foreign');
    create('demo-vault-piotr-new');
    expect(
      preview.isVaultVisible('demo-agent-foreign', 'demo-vault-piotr-new'),
      isTrue,
    );
    expect(
      preview.isVaultVisible(_shared, 'demo-vault-piotr-new'),
      isFalse,
      reason: 'Piotr only guards this Agent',
    );
    await preview.switchTo('demo-ania');
    create('demo-vault-ania-new');
    expect(
      preview.isVaultVisible(_shared, 'demo-vault-ania-new'),
      isTrue,
      reason: 'Ania owns it although Piotr guards it too',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('Agent management alone pairs an active Agent it owns', (
    tester,
  ) async {
    await open(
      tester,
      'ania',
      '/agent-pairing/${previewPairingIds['hardened']}',
      access: 'agentsOwn',
    );
    await tap(tester, 'Connect');
    final paired = activityPreview.agents.singleWhere(
      (agent) => agent.agentId == 'agent-paired-hardened',
    );
    expect(paired.isActive, isTrue);
    expect(preview.of(paired.agentId).owner?.name, 'Ania Kowalska');
    expect(find.byIcon(Icons.tune), findsNothing, reason: 'no "All" filter');
  });

  testWidgets('Agent management alone shows no Agents tab of a member', (
    tester,
  ) async {
    await open(
      tester,
      'ania',
      '/settings/team/demo-marta',
      access: 'agentsOwn',
    );
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets('the owner reads the Agent history without AuditView', (
    tester,
  ) async {
    await open(tester, 'ania', '/agents/$_shared');
    expect(
      preview.viewer.permissions & Permissions.auditView,
      0,
      reason: 'members have no organization audit access',
    );
    await tap(tester, 'Logs');
    expect(find.byType(AuditLogContent), findsOneWidget);
  });

  testWidgets('member Agents tab marks guardianship', (tester) async {
    await open(tester, 'patryk', '/settings/team/demo-piotr');
    await tap(tester, 'Agents');
    expect(find.textContaining('· Guardian'), findsWidgets);
  });

  group('devops scenario', () {
    testWidgets('member Agents tab searches a long list', (tester) async {
      await open(
        tester,
        'patryk',
        '/settings/team/demo-kamil',
        scenario: 'devops',
      );
      await tap(tester, 'Agents');
      await tester.enterText(find.byType(TextField), 'Terraform');
      await tester.pumpAndSettle();
      expect(find.byType(AgentCard), findsWidgets);
      expect(find.text('Terraform plan'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No results for this search'), findsOneWidget);
    });

    Future<void> openRemoval(WidgetTester tester) async {
      await open(
        tester,
        'patryk',
        '/settings/team/demo-kamil',
        scenario: 'devops',
      );
      await tester.tap(find.byIcon(Icons.person_remove_outlined));
      await tester.pumpAndSettle();
    }

    Future<void> chooseAll(WidgetTester tester, String choice) async {
      expect(find.text('Vaults'), findsOneWidget);
      await tap(tester, 'All');
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    testWidgets('each Agent can be found by name in the removal sheet', (
      tester,
    ) async {
      await openRemoval(tester);
      await tap(tester, 'Each agent');
      await tester.enterText(find.byType(TextField).last, 'Terraform');
      await tester.pumpAndSettle();
      expect(find.text('Terraform plan'), findsOneWidget);
      expect(find.text('Kopie S3'), findsNothing);
    });

    testWidgets('member Agents tab filters by status', (tester) async {
      await open(
        tester,
        'patryk',
        '/settings/team/demo-kamil',
        scenario: 'devops',
      );
      await tap(tester, 'Agents');
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tap(tester, 'Deactivated');
      expect(find.byType(AgentCard), findsOneWidget);
      expect(find.text('Czyszczenie logów'), findsOneWidget);
    });

    testWidgets('one choice hands over all Agents, one can differ', (
      tester,
    ) async {
      await openRemoval(tester);
      expect(valueRow('Accesses to revoke', '16'), findsOneWidget);
      expect(
        valueRow('Vaults only this person can access', '1'),
        findsOneWidget,
      );
      expect(find.textContaining('Cost Explorer'), findsNothing);
      await tester.tap(find.text('16'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining(
          'Cost Explorer, Rola wdrożeniowa, Konto główne AWS',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.info_outline), findsNWidgets(2));
      await tester.tap(find.byIcon(Icons.info_outline).first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('already deactivated will be deleted'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.info_outline).last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('can access will be deleted with them'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.textContaining('vaults you are not in'), findsNothing);
      expect(find.text('Owner of 19 Agents'), findsOneWidget);
      expect(find.text('Czyszczenie logów'), findsNothing);
      expect(find.text('Raport kosztów AWS'), findsNothing);
      await chooseAll(tester, 'Owner: Piotr Nowak');
      expect(valueRow('Accesses to revoke', '7'), findsOneWidget);
      await tap(tester, 'Each agent');
      expect(find.text('Piotr Nowak: 19'), findsOneWidget);
      await tap(tester, 'Raport kosztów AWS');
      await tester.tap(find.text('Owner: Patryk · You').last);
      await tester.pumpAndSettle();
      expect(find.text('Different per agent'), findsOneWidget);
      expect(find.text('Piotr Nowak: 18 · Patryk: 1'), findsOneWidget);
      expect(valueRow('Accesses to revoke', '6'), findsOneWidget);
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(preview.of('demo-agent-costs').owner?.name, 'Patryk');
      expect(preview.of('demo-agent-gha-1').owner?.name, 'Piotr Nowak');
      expect(
        preview.activity.agents.map((agent) => agent.agentId),
        isNot(contains('demo-agent-logs')),
        reason: 'a deactivated Agent is deleted with its owner',
      );
    });

    testWidgets('Kamil keeps the Agents he paired after approval', (
      tester,
    ) async {
      await open(
        tester,
        'patryk',
        '/agents/demo-agent-oncall',
        scenario: 'devops',
      );
      await tap(tester, 'Approve Agent');
      expect(find.text('Kamil Wójcik'), findsOneWidget);
      expect(find.text('All (5)'), findsNothing);
      await tap(tester, 'Connect');
      expect(preview.of('demo-agent-oncall').owner?.name, 'Kamil Wójcik');
    });

    testWidgets('a Vault lists own Agents, those not seeing it first', (
      tester,
    ) async {
      await open(tester, 'kamil', '/vaults/demo-vault-aws');
      await tap(tester, 'Settings', index: 0);
      await tap(tester, 'Visible to agents');
      final titles = find.descendant(
        of: find.byType(GuardianRow),
        matching: find.byType(Text),
      );
      expect(
        tester.widget<Text>(titles.first).data,
        isNot('Deploy bot – produkcja'),
      );
      await tap(tester, 'GitHub Actions runner 01');
      expect(
        preview.isVaultVisible('demo-agent-gha-1', 'demo-vault-aws'),
        isTrue,
      );
    });
  });
}
