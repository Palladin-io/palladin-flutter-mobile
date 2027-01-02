import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/presentation/audit_log_format.dart';
import 'package:mobile_palladin/features/audit/presentation/audit_presentation_resolver.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

AuditLogEntry _entry(String wire, Map<String, String> metadata) =>
    AuditLogEntry(
      id: 'log',
      eventType: AuditEventType.fromWire(wire),
      rawEventType: wire,
      actorType: AuditActorType.user,
      createdAt: DateTime(2026, 12, 19),
      actorName: 'Ania',
      agentName: 'Deploy',
      userId: 'user-ania',
      agentId: 'agent-1',
      resolvedVaultName: 'Produkcja',
      metadata: metadata,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppLocalizations en;

  setUpAll(() async {
    en = await AppLocalizations.delegate.load(const Locale('en'));
  });

  String sentence(String wire, Map<String, String> metadata) =>
      auditEventSentence(
        en,
        _entry(wire, metadata),
        const {},
      )!.map((part) => part.text).join();

  test('guardianship events read like the web panel', () {
    expect(
      sentence('agent.owner-changed', {
        'change': 'handed-over',
        'memberName': 'Marta',
      }),
      'Ania handed Deploy over to Marta',
    );
    expect(
      sentence('agent.owner-changed', {
        'change': 'member-removed',
        'previousOwnerId': 'user-kamil',
        'memberName': 'Kamil',
      }),
      'Deploy has no owner after Kamil was removed',
    );
    expect(
      sentence('agent.guardian-removed', {
        'reason': 'resigned',
        'memberName': 'Piotr',
      }),
      'Piotr stepped down as guardian of Deploy',
    );
    expect(
      sentence('agent.vault-hidden', {'visible': 'true'}),
      'Ania stopped showing vault Produkcja to Deploy',
    );
    expect(
      sentence('agent.vault-hidden', {'visible': 'false'}),
      'Ania hid vault Produkcja from Deploy',
    );
  });

  test('colours follow the audit taxonomy', () {
    for (final wire in [
      'agent.owner-changed',
      'agent.guardian-added',
      'agent.vault-shown',
    ]) {
      expect(
        auditEventColor(AuditEventType.fromWire(wire)),
        AppColors.vaultBlue,
      );
    }
    for (final wire in ['agent.guardian-removed', 'agent.vault-hidden']) {
      expect(
        auditEventColor(AuditEventType.fromWire(wire)),
        AppColors.textTertiary,
      );
    }
  });

  test('names the person an event is about, not only its actor', () {
    expect(
      LocalAuditPresentationResolver.guardianshipMemberId(
        _entry('agent.owner-changed', {
          'previousOwnerId': 'user-ania',
          'newOwnerId': 'user-marta',
        }),
      ),
      'user-marta',
    );
    expect(
      LocalAuditPresentationResolver.guardianshipMemberId(
        _entry('agent.guardian-added', {'guardianId': 'user-piotr'}),
      ),
      'user-piotr',
    );
  });
}
