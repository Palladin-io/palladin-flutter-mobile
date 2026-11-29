import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/config/env_config.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_avatar.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_format.dart';

const _assetId = '11111111-1111-4111-8111-111111111111';

void main() {
  setUp(() {
    getIt.registerSingleton<EnvConfig>(
      EnvConfig.staging(apiBaseUrl: 'https://stage.example.test'),
    );
  });
  tearDown(() => getIt.reset());

  Future<void> pumpAvatar(WidgetTester tester, String iconKey) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentAvatar(agentId: 'a1', name: 'Agent', iconKey: iconKey),
          ),
        ),
      );

  testWidgets('uploaded icon loads only from the configured asset origin', (
    tester,
  ) async {
    final embedded = Uri.encodeComponent('https://untrusted.example/x.png');
    await pumpAvatar(tester, 'public-asset:$_assetId|1|$embedded');
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as NetworkImage).url,
      'https://stage.example.test/api/public-assets/$_assetId/revisions/1/content',
    );
  });

  for (final iconKey in [
    'https://untrusted.example/track.png',
    'http://untrusted.example/track.png',
    'http://127.0.0.1:8080/track.png?viewer=peer',
    'file:///data/user/0/io.palladin.mobile/avatar.png',
  ]) {
    testWidgets('server-supplied URL renders the letter avatar: $iconKey', (
      tester,
    ) async {
      await pumpAvatar(tester, iconKey);
      await tester.pump();

      // No Image means no NetworkImage/FileImage provider and no fetch.
      expect(find.byType(Image), findsNothing);
      expect(find.text('A'), findsOneWidget);
    });
  }

  BoxDecoration frameOf(WidgetTester tester) =>
      tester.widget<Container>(find.byType(Container).first).decoration!
          as BoxDecoration;

  testWidgets('glyph keeps a neutral fill with a border in the chosen colour', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AgentAvatar(
            agentId: 'a1',
            name: 'Reports',
            iconKey: 'cloud',
            iconColor: '#A78BFA',
          ),
        ),
      ),
    );

    final decoration = frameOf(tester);
    final border = decoration.border! as Border;
    expect(decoration.color, AppColors.cardFill(Brightness.light));
    expect(border.top.color, AppColors.vaultViolet);
    expect(border.top.width, 1.5);
    expect(tester.widget<Icon>(find.byType(Icon)).color, AppColors.vaultViolet);
  });

  testWidgets('initials border and text use the agent id tint', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AgentAvatar(agentId: 'agent-7', name: 'Release manager'),
        ),
      ),
    );

    final border = frameOf(tester).border! as Border;
    expect(find.text('RM'), findsOneWidget);
    expect(border.top.color, AppColors.vaultViolet);
    expect(
      tester.widget<Text>(find.text('RM')).style!.color,
      AppColors.vaultViolet,
    );
  });

  test('initials palette matches web and the browser extension', () {
    expect(
      agentAvatarColor('01a213b1-0000-4000-8000-000000000001'),
      AppColors.vaultBlue,
    );
    expect(agentAvatarColor('agent-7'), AppColors.vaultViolet);
    expect(agentAvatarColor('x'), AppColors.vaultPeach);
    expect(agentAvatarColor(''), AppColors.vaultSlate);
  });

  test('initials use letters and digits only, one per word', () {
    expect(agentInitials('Adam | CEO'), 'AC');
    expect(agentInitials('Agent'), 'A');
    expect(agentInitials('  '), '');
  });

  testWidgets('uploaded icon fills the tile without a border', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AgentAvatar(
            agentId: 'a1',
            name: 'Design reviewer',
            iconKey: 'public-asset:$_assetId|1|x',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ClipRRect), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ClipRRect), matching: find.byType(Image)),
      findsOneWidget,
    );
  });
}
