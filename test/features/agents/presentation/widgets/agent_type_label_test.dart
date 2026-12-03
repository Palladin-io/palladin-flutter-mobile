import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_format.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  test('built-in type resolves to its localized label', () {
    expect(agentTypeLabel(l10n, 'claudeCode'), 'Claude Code');
  });

  test('custom self-reported type is shown as-is', () {
    expect(agentTypeLabel(l10n, ' custom/runtime '), 'custom/runtime');
  });

  test('unset or blank type has no label', () {
    expect(agentTypeLabel(l10n, null), isNull);
    expect(agentTypeLabel(l10n, '   '), isNull);
  });
}
