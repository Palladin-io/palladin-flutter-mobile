import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// [find.text] for screens that isolate supplied text: the isolate marks are
/// ignored. Tests of the isolation itself use [find.text].
Finder findText(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      (widget.data ?? widget.textSpan?.toPlainText())?.replaceAll(
            RegExp('[\\u2068\\u2069]'),
            '',
          ) ==
          text,
  description: 'text "$text"',
);
