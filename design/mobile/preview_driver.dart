import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Opens nested preview states with real pointer events, so product widgets
/// need no preview-only constructor parameters.
abstract final class PreviewDriver {
  static int _pointer = 900;

  static Element? _find(bool Function(Widget) test, bool first) {
    Element? match;
    void visit(Element element) {
      final render = element.renderObject;
      if (test(element.widget) && render is RenderBox && render.attached) {
        // Later matches are painted above earlier routes.
        if (!first || match == null) match = element;
      }
      element.debugVisitOnstageChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.debugVisitOnstageChildren(visit);
    return match;
  }

  static Future<Element?> _wait(
    bool Function(Widget) test, {
    bool first = false,
  }) async {
    for (var attempt = 0; attempt < 120; attempt++) {
      final element = _find(test, first);
      if (element != null) {
        // Let a route or sheet transition settle before using its geometry.
        await Future<void>.delayed(const Duration(milliseconds: 450));
        return _find(test, first);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return null;
  }

  static Future<void> tap(
    bool Function(Widget) test, {
    bool first = false,
  }) async {
    final element = await _wait(test, first: first);
    if (element == null) return;
    if (element.mounted) {
      await Scrollable.ensureVisible(element, alignment: 0.5);
    }
    if (!element.mounted) return;
    final box = element.renderObject! as RenderBox;
    final position = box.localToGlobal(box.size.center(Offset.zero));
    final pointer = ++_pointer;
    GestureBinding.instance
      ..handlePointerEvent(
        PointerDownEvent(pointer: pointer, position: position),
      )
      ..handlePointerEvent(
        PointerUpEvent(pointer: pointer, position: position),
      );
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }

  static Future<void> tapIcon(IconData icon, {bool first = false}) =>
      tap((widget) => widget is Icon && widget.icon == icon, first: first);

  static Future<void> tapText(String text, {bool first = false}) =>
      tap((widget) => widget is Text && widget.data == text, first: first);

  static Future<void> type(String text) async {
    final element = await _wait(
      (widget) => widget is EditableText && widget.obscureText,
    );
    if (element is! StatefulElement) return;
    (element.state as EditableTextState).userUpdateTextEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
