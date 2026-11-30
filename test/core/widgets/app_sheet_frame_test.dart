import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/widgets/app_sheet_frame.dart';

void main() {
  testWidgets('body draft survives the header moving into the scroll view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final keyboard = ValueNotifier<double>(0);
    addTearDown(keyboard.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<double>(
          valueListenable: keyboard,
          builder: (context, inset, _) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(viewInsets: EdgeInsets.only(bottom: inset)),
            // No Scaffold: it would strip the keyboard inset from its body.
            child: const Material(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: AppSheetFrame(title: 'Sheet', body: _DraftField()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'draft');
    final state = tester.state(find.byType(_DraftField));

    // 600 - 300 < 360: the frame switches to its compact layout.
    keyboard.value = 300;
    await tester.pump();
    expect(tester.state(find.byType(_DraftField)), same(state));
    expect(find.text('draft'), findsOneWidget);

    keyboard.value = 0;
    await tester.pump();
    expect(tester.state(find.byType(_DraftField)), same(state));
    expect(find.text('draft'), findsOneWidget);
  });
}

class _DraftField extends StatefulWidget {
  const _DraftField();

  @override
  State<_DraftField> createState() => _DraftFieldState();
}

class _DraftFieldState extends State<_DraftField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _controller);
}
