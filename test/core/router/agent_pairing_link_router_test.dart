import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/deep_link/pending_link_route.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/core/router/app_router.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';

class _Auth extends MockBloc<AuthEvent, AuthState> implements AuthBloc {}

const _id = '0f1e2d3c-4b5a-4968-8778-a6b5c4d3e2f1';

AuthAuthenticated _session({required bool locked, int permissions = 0}) =>
    AuthAuthenticated(
      userId: 'member-1',
      isOnboarded: true,
      isVaultLocked: locked,
      permissions: permissions,
    );

void main() {
  late _Auth auth;
  late PendingLinkRoute pendingLink;
  late BuildContext routeContext;

  setUp(() {
    pendingLink = PendingLinkRoute();
    auth = _Auth();
    whenListen(
      auth,
      const Stream<AuthState>.empty(),
      initialState: _session(locked: true),
    );
  });

  Future<String> resolve(WidgetTester tester, String location) async {
    final router = createRouter(auth, pendingLink: pendingLink);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            routeContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    router.go(location);
    final matches = await router.routeInformationParser
        .parseRouteInformationWithDependencies(
          router.routeInformationProvider.value,
          routeContext,
        );
    return matches.uri.toString();
  }

  testWidgets('a link opened while locked resumes once after unlock', (
    tester,
  ) async {
    expect(await resolve(tester, '/agent-pairing/$_id'), '/unlock');

    when(() => auth.state).thenReturn(
      _session(
        locked: false,
        permissions: Permissions.agentManage | Permissions.readApiKey,
      ),
    );
    expect(await resolve(tester, '/unlock'), '/agents?pairing=$_id');
    expect(await resolve(tester, '/unlock'), '/');
  });

  testWidgets('members who cannot pair are not shown the approval', (
    tester,
  ) async {
    when(
      () => auth.state,
    ).thenReturn(_session(locked: false, permissions: Permissions.agentManage));
    expect(await resolve(tester, '/agent-pairing/$_id'), '/');
  });

  testWidgets('a malformed id never reaches the approval sheet', (
    tester,
  ) async {
    when(() => auth.state).thenReturn(
      _session(
        locked: false,
        permissions: Permissions.agentManage | Permissions.writeApiKey,
      ),
    );
    expect(await resolve(tester, '/agent-pairing/not-a-uuid'), '/agents');
  });
}
