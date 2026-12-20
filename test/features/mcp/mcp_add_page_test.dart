import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_add.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_add_repository.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/pages/mcp_add_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/mcp_server_fixture.dart';
import '../../support/supplied_text_finder.dart';

class _Add extends Mock implements McpAddRepository {}

class _Mcp extends Mock implements McpRepository {}

class _Auth extends MockBloc<AuthEvent, AuthState> implements AuthBloc {}

void main() {
  late _Add add;

  const source = McpAddSource(
    host: 'mcp.example.com',
    name: 'mcp.example.com',
    extraHeaderNames: [],
    keyHeaderName: null,
    hasPastedKey: false,
    keyHeaderCandidates: [],
  );

  setUp(() {
    add = _Add();
    final mcp = _Mcp();
    when(() => mcp.keyEntries(any())).thenReturn(const []);
    getIt
      ..registerSingleton<McpAddRepository>(add)
      ..registerSingleton<McpRepository>(mcp);
    addTearDown(getIt.reset);
  });

  late StreamController<AuthState> authStates;

  Future<List<Object?>> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final auth = _Auth();
    authStates = StreamController<AuthState>();
    addTearDown(authStates.close);
    whenListen(
      auth,
      authStates.stream,
      initialState: const AuthAuthenticated(
        userId: 'user',
        isOnboarded: true,
        isVaultLocked: false,
      ),
    );
    final popped = <Object?>[];
    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: auth,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => popped.add(
                await Navigator.of(context).push<Object?>(
                  MaterialPageRoute<Object?>(
                    builder: (_) => const McpAddPage(vaultId: 'vault'),
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return popped;
  }

  testWidgets('a local address gets its own message', (tester) async {
    when(
      () => add.read(any()),
    ).thenThrow(const McpAddException(McpAddErrorKind.localAddress));
    await open(tester);
    await tester.enterText(find.byType(TextField), 'https://printer.local');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text('Local and private addresses are not supported.'),
      findsOneWidget,
    );
  });

  testWidgets('a key is tested, the tools shown, then the server saved', (
    tester,
  ) async {
    when(() => add.read(any())).thenReturn(source);
    when(() => add.detect()).thenAnswer(
      (_) async => const McpAddDetection(authKind: McpAuthKind.apiKey),
    );
    var attempts = 0;
    when(
      () => add.connectWithKey(
        headerName: any(named: 'headerName'),
        value: any(named: 'value'),
        keyEntry: any(named: 'keyEntry'),
      ),
    ).thenAnswer((_) async {
      if (attempts++ == 0) {
        throw const McpAddException(McpAddErrorKind.rejected);
      }
      return McpAddTools(
        tools: [testMcpTool('query-run')],
        skippedToolCount: 0,
      );
    });
    when(
      () => add.save(
        vaultId: 'vault',
        name: any(named: 'name'),
        keyLabel: any(named: 'keyLabel'),
        iconReference: any(named: 'iconReference'),
      ),
    ).thenAnswer((_) async => 'entry');
    final popped = await open(tester);
    await tester.enterText(
      find.byType(TextField),
      'https://mcp.example.com/mcp',
    );
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'synthetic-api-key');
    await tester.pump();
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(find.text('The server rejected this key.'), findsOneWidget);

    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(findText('query-run'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    verify(
      () => add.save(
        vaultId: 'vault',
        name: 'mcp.example.com',
        keyLabel: 'mcp.example.com API key',
        iconReference: null,
      ),
    ).called(1);
    expect(popped, ['entry']);
    verify(() => add.clear()).called(greaterThan(0));
  });

  testWidgets('the sign-in host is shown before signing in', (tester) async {
    when(() => add.read(any())).thenReturn(source);
    when(() => add.detect()).thenAnswer(
      (_) async => const McpAddDetection(
        authKind: McpAuthKind.oauth,
        signInHost: 'auth.example.com',
      ),
    );
    var attempts = 0;
    when(() => add.signIn()).thenAnswer((_) async {
      if (attempts++ == 0) {
        throw const McpAddException(McpAddErrorKind.signInNotCompleted);
      }
      return McpAddTools(
        tools: [testMcpTool('query-run')],
        skippedToolCount: 0,
        account: 'synthetic@example.invalid',
        automaticRefresh: true,
      );
    });
    await open(tester);
    await tester.enterText(
      find.byType(TextField),
      'https://mcp.example.com/mcp',
    );
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('auth.example.com'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sign-in not completed'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(findText('synthetic@example.invalid'), findsOneWidget);
  });

  testWidgets('an API key can be used instead of the sign-in', (tester) async {
    when(() => add.read(any())).thenReturn(source);
    when(() => add.detect()).thenAnswer(
      (_) async => const McpAddDetection(
        authKind: McpAuthKind.oauth,
        signInHost: 'auth.example.com',
      ),
    );
    await open(tester);
    await tester.enterText(
      find.byType(TextField),
      'https://mcp.example.com/mcp',
    );
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use an API key'));
    await tester.pumpAndSettle();
    expect(find.text('Test connection'), findsOneWidget);
    verifyNever(() => add.signIn());
  });

  testWidgets('a lock wipes the add even with a sheet open', (tester) async {
    await open(tester);
    showModalBottomSheet<void>(
      context: tester.element(find.byType(TextField)),
      useRootNavigator: true,
      builder: (_) => const Text('Sheet'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sheet'), findsOneWidget);
    clearInteractions(add);
    authStates.add(
      const AuthAuthenticated(
        userId: 'user',
        isOnboarded: true,
        isVaultLocked: true,
      ),
    );
    await tester.pumpAndSettle();
    verify(() => add.clear()).called(greaterThanOrEqualTo(1));
    expect(find.text('Sheet'), findsNothing);
    expect(find.byType(McpAddPage), findsNothing);
  });
}
