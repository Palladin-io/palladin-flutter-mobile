import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_spacing.dart';
import 'package:mobile_palladin/core/widgets/info_zone.dart';
import 'package:mobile_palladin/features/agents/data/repositories/agent_pairing_repository.dart';
import 'package:mobile_palladin/features/agents/domain/agent_pairing_metadata.dart';
import 'package:mobile_palladin/features/agents/presentation/bloc/agent_pairing_cubit.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/add_agent_sheet.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_avatar.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_pairing_sheet.dart';
import 'package:mobile_palladin/core/widgets/icon_picker_grid.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_format.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/approve_agent_sheet.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

const _id = '0f1e2d3c-4b5a-4968-8778-a6b5c4d3e2f1';

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: home),
);

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('Agent approval keeps its colour choice in the icon browser', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(const ApproveAgentSheet(agentId: 'a1', initialName: 'Bot')),
    );
    await tester.ensureVisible(find.byType(IconMoreTile));
    await tester.tap(find.byType(IconMoreTile));
    await tester.pumpAndSettle();
    expect(find.text('Color'), findsOneWidget);
  });

  testWidgets('Add Agent copies the pairing message for the chosen name', (
    tester,
  ) async {
    _phone(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      _app(
        const AddAgentSheet(
          apiBaseUrl: 'https://api.stage.palladin.io',
          canCreateApiKey: false,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'Build assistant');
    await tester.pump();
    expect(find.text('CLI profile: build-assistant'), findsOneWidget);
    expect(find.byType(InfoZone), findsOneWidget);

    await tester.tap(find.text('Copy message'));
    await tester.pump();

    expect(
      copied,
      contains(
        'palladin pair-agent --id build-assistant '
        '--host https://api.stage.palladin.io --setup-descriptor '
        '${AgentPairingMetadata.setupDescriptor('Build assistant')}',
      ),
    );
    expect(
      copied,
      contains(
        'type returned by Palladin. Confirm the connection with `status` for '
        'this profile; do not request access to any Entry just to test it.',
      ),
    );
    expect(find.text('Agent message copied'), findsOneWidget);
  });

  group('pairing approval', () {
    late List<RequestOptions> requests;

    AgentPairingCubit cubit() {
      requests = [];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              final action = options.path.split('/$_id/').last;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: switch (action) {
                    'claim' => {
                      'pairingId': _id,
                      'hostname': 'sandbox-runner',
                      'ip': null,
                      'displayName': 'Build bot',
                      'type': 'claudeCode',
                      'publicKeyHint': 'MCowBQYD…Ed3k=',
                      'expiresAt': DateTime.now()
                          .add(const Duration(minutes: 10))
                          .toUtc()
                          .toIso8601String(),
                      'canCreateApiKey': true,
                      'apiKeys': [
                        {
                          'apiKeyId': 'key-1',
                          'name': 'CI',
                          'keyHint': 'pl_••••ab12',
                        },
                      ],
                      'keyProtection': 'convenience',
                    },
                    'approve-with-new-key' => {'agentId': 'agent-9'},
                    'approve' => {'agentId': 'agent-8'},
                    _ => null,
                  },
                ),
              );
            },
          ),
        );
      return AgentPairingCubit(
        repository: AgentPairingRepository(dio),
        pairingId: _id,
        canReadApiKeys: true,
        languageCode: 'en',
        random: Random(1),
      );
    }

    testWidgets('approves with a new key and returns the Agent id', (
      tester,
    ) async {
      _phone(tester);
      String? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await AgentPairingSheet.show(
                context,
                createCubit: cubit,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('sandbox-runner'), findsOneWidget);
      expect(find.text('MCowBQYD…Ed3k='), findsOneWidget);
      // Identity and read-only data come first, then inputs, then the zone.
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final order = [
        find.byType(AgentAvatar).first,
        find.text('sandbox-runner'),
        find.text('MCowBQYD…Ed3k='),
        find.text('Display name'),
        find.text('Agent type'),
        find.text('Logical API key'),
        find.text('Icon'),
      ];
      for (var k = 1; k < order.length; k++) {
        expect(top(order[k - 1]), lessThan(top(order[k])));
      }
      expect(top(find.text('Icon')), lessThan(top(find.byType(InfoZone))));
      // Identity card and the prefilled type field.
      expect(find.text('Claude Code'), findsNWidgets(2));
      expect(find.text('CI · pl_••••ab12'), findsOneWidget);
      expect(find.byType(InfoZone), findsOneWidget);

      await tester.ensureVisible(find.text('CI · pl_••••ab12'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CI · pl_••••ab12'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create a new API key').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '').last,
        'Bot key',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      expect(requests.map((r) => r.path.split('/$_id/').last), [
        'claim',
        'display-name/reserve',
        'approve-with-new-key',
      ]);
      expect(requests.last.data['newApiKeyName'], 'Bot key');
      expect(requests.last.data.containsKey('type'), isFalse);
      // The default initials tile stays selected, so no icon is sent.
      expect(requests.last.data.containsKey('iconKey'), isFalse);
      expect(result, 'agent-9');
    });

    testWidgets(
      'inputs render the same 44dp box and text inset at any density',
      (tester) async {
        _phone(tester);
        // App font metrics and Material 3 (with its outline input gap), as
        // in production.
        await (FontLoader('InterMetrics')..addFont(
              Future.value(
                ByteData.sublistView(
                  File('assets/fonts/Inter.ttf').readAsBytesSync(),
                ),
              ),
            ))
            .load();
        await tester.pumpWidget(
          MaterialApp(
            // Compact is the default density of desktop hosts such as the
            // browser preview.
            theme: ThemeData(
              fontFamily: 'InterMetrics',
              visualDensity: VisualDensity.compact,
            ),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      AgentPairingSheet.show(context, createCubit: cubit),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final name = find.byType(InputDecorator).first;
        final type = find.byType(InputDecorator).at(1);
        final dropdown = find
            .ancestor(
              of: find.byType(DropdownButtonHideUnderline),
              matching: find.byType(Container),
            )
            .first;
        for (final box in [name, type, dropdown]) {
          expect(tester.getSize(box).height, AppSpacing.controlHeight);
        }
        double inset(Finder box, Finder text) =>
            tester.getTopLeft(text).dx - tester.getTopLeft(box).dx;
        final nameInset = inset(
          name,
          find.descendant(of: name, matching: find.byType(EditableText)),
        );
        expect(
          inset(dropdown, find.text('CI · pl_••••ab12').first),
          closeTo(nameInset, 0.5),
        );
        final chevrons = find.byIcon(Icons.expand_more);
        expect(
          tester.getCenter(chevrons.first).dx,
          closeTo(tester.getCenter(chevrons.last).dx, 0.5),
        );
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('icon browser offers icons only; approve sends just the icon', (
      tester,
    ) async {
      _phone(tester);
      String? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await AgentPairingSheet.show(
                context,
                createCubit: cubit,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byType(IconMoreTile));
      await tester.tap(find.byType(IconMoreTile));
      await tester.pumpAndSettle();
      expect(find.text('Browse icons'), findsOneWidget);
      expect(find.text('Color'), findsNothing);
      await tester.tap(find.byIcon(agentIconData('memory')).last);
      await tester.pump();
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      final body = requests.last.data as Map;
      expect(requests.last.path, endsWith('/approve'));
      expect(body['iconKey'], 'memory');
      expect(body.keys.where((k) => k.toString().contains('olor')), isEmpty);
      expect(result, 'agent-8');
    });

    testWidgets('reject ends the request', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  AgentPairingSheet.show(context, createCubit: cubit),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();

      expect(
        find.text('This pairing request has already been rejected.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
