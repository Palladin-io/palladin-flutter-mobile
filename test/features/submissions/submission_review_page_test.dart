import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/widgets/app_toggle.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/public_asset_catalog/domain/services/website_icon_service.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/submissions/presentation/cubit/submission_review_cubit.dart';
import 'package:mobile_palladin/features/submissions/presentation/pages/submission_review_page.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/custom_field.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/totp_config.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/totp_display.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'support/fake_submission_repository.dart';

final _created = DateTime.utc(2026, 12, 11, 10);

SubmissionReview _review({
  SubmissionKind kind = SubmissionKind.newEntry,
  SubmissionTargetEntry? target,
  List<SubmissionCustomField> customFields = const [],
}) => SubmissionReview(
  submissionId: 's1',
  agentId: 'agent-1',
  agentName: 'Codex',
  kind: kind,
  entryType: SubmissionEntryType.credential,
  createdAt: _created,
  canCreate: true,
  replacesSecret: kind == SubmissionKind.passwordUpdate,
  label: kind == SubmissionKind.newEntry ? 'Example' : null,
  username: kind == SubmissionKind.newEntry ? 'alice' : null,
  password: 'synthetic-secret',
  suggestedVaultId: 'vault-work',
  target: target,
  customFields: customFields,
);

final _vaults = [
  for (final (id, name) in [('vault-home', 'Home'), ('vault-work', 'Work')])
    VaultEntity(
      id: id,
      name: name,
      grantMode: GrantMode.granular,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      entryCount: 0,
      activeGrantCount: 0,
      memberCount: 1,
    ),
];

void main() {
  late FakeSubmissionRepository repository;
  late StreamController<void> sessionEnded;

  setUp(() {
    repository = FakeSubmissionRepository(reviews: {'s1': _review()});
    sessionEnded = StreamController<void>.broadcast();
    final key = vectors.importKeyBytes(
      kindName: 'member-private-key',
      bytes: List.filled(32, 1),
    );
    final vaults = _Vaults();
    when(() => vaults.state).thenReturn(VaultListLoaded(_vaults));
    final icons = _Icons();
    when(() => icons.ensureOne(any())).thenAnswer((_) async => null);
    getIt
      ..registerSingleton<VaultListCubit>(vaults)
      ..registerSingleton<WebsiteIconService>(icons)
      ..registerFactoryParam<SubmissionReviewCubit, String, void>(
        (id, _) => SubmissionReviewCubit(
          submissionId: id,
          repository: repository,
          index: _Index(),
          memberKey: () => key,
          sessionEnded: sessionEnded.stream,
        ),
      );
  });

  tearDown(() async {
    await sessionEnded.close();
    await getIt.reset();
  });

  final navigator = GlobalKey<NavigatorState>();

  Future<void> pump(WidgetTester tester) async {
    final auth = _Auth();
    when(() => auth.state).thenReturn(const AuthInitial());
    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: auth,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Inbox')),
        ),
      ),
    );
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const SubmissionReviewPage(submissionId: 's1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('new Entry: secret masked, suggested Vault, default access', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('synthetic-secret'), findsNothing);
    expect(find.text('alice'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.controller.text == 'Work',
      ),
      findsOneWidget,
    );
    expect(repository.calls, contains('access:vault-work:'));
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(repository.calls, contains('approveNew:s1:Example:vault-work:true'));
  });

  testWidgets('custom fields read like Entry details, without IDs or seeds', (
    tester,
  ) async {
    const seed = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
    repository = FakeSubmissionRepository(
      reviews: {
        's1': _review(
          customFields: const [
            SubmissionCustomField(
              id: 'custom:code',
              label: 'Admin code',
              type: CustomFieldType.totp,
              totp: TotpConfig(secret: seed),
            ),
            SubmissionCustomField(
              id: 'custom:note',
              type: CustomFieldType.text,
              value: 'first\nsecond',
            ),
            SubmissionCustomField(
              id: 'custom:pin',
              label: 'PIN',
              type: CustomFieldType.concealed,
              value: '4821',
            ),
          ],
        ),
      },
    );
    await pump(tester);
    final code = find.byType(TotpDisplay, skipOffstage: false);
    await tester.ensureVisible(code);
    expect(find.text('Admin code'), findsOneWidget);
    expect(
      find.descendant(
        of: code,
        matching: find.textContaining(RegExp(r'^\d{3} \d{3}$')),
      ),
      findsOneWidget,
    );
    expect(find.text('Existing field', skipOffstage: false), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('first\nsecond', skipOffstage: false)),
      isNot(isA<Text>().having((text) => text.maxLines, 'maxLines', 1)),
    );
    expect(find.text('4821', skipOffstage: false), findsNothing);
    for (final hidden in [seed, 'custom:']) {
      expect(find.textContaining(hidden, skipOffstage: false), findsNothing);
    }
  });

  testWidgets('the reviewer can withhold Agent access', (tester) async {
    await pump(tester);
    await tester.ensureVisible(find.byType(AppToggle));
    await tester.tap(find.byType(AppToggle));
    await tester.pumpAndSettle();
    expect(find.text('Codex gets no access to this entry.'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(
      repository.calls,
      contains('approveNew:s1:Example:vault-work:false'),
    );
  });

  testWidgets('existing FULL access is shown and gets no second grant', (
    tester,
  ) async {
    repository.access = SubmissionAgentAccess.fullVault;
    await pump(tester);
    expect(
      find.textContaining('already has full access to this vault'),
      findsOneWidget,
    );
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(
      repository.calls,
      contains('approveNew:s1:Example:vault-work:false'),
    );
  });

  testWidgets('update: target Entry, warning, stale target blocks Approve', (
    tester,
  ) async {
    repository.reviews = {
      's1': _review(
        kind: SubmissionKind.passwordUpdate,
        target: const SubmissionTargetEntry(
          entryId: 'entry-1',
          vaultId: 'vault-work',
          label: 'GitHub',
        ),
      ),
    };
    await pump(tester);
    expect(find.text('GitHub'), findsOneWidget);
    expect(
      find.textContaining(
        'Password probably already changed',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(repository.calls, contains('access:vault-work:entry-1'));
    repository.failure = const SubmissionException(
      SubmissionErrorKind.staleTarget,
    );
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Entry changed', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(
      repository.calls.where((call) => call.startsWith('approveUpdate')),
      hasLength(1),
    );
  });

  testWidgets('approval keys not ready still offer Deny', (tester) async {
    repository.failure = const SubmissionException(
      SubmissionErrorKind.approverKeysUnavailable,
    );
    await pump(tester);
    expect(
      find.textContaining('Review key not ready', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();
    expect(repository.calls, contains('deny:s1'));
    expect(find.text('Inbox'), findsOneWidget);
  });

  testWidgets('lock removes the plaintext from the screen', (tester) async {
    await pump(tester);
    expect(find.text('alice'), findsOneWidget);
    sessionEnded.add(null);
    await tester.pumpAndSettle();
    expect(find.text('alice'), findsNothing);
    expect(find.text('Inbox'), findsOneWidget);
  });
}

class _Vaults extends MockCubit<VaultListState> implements VaultListCubit {}

class _Auth extends MockBloc<AuthEvent, AuthState> implements AuthBloc {}

class _Icons extends Mock implements WebsiteIconService {}

class _Index implements MemberIndexReader {
  @override
  Future<void> waitForCurrent(String vaultId) async {}

  @override
  List<MemberIndexEntry> entries(String vaultId) => const [];
}
