import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/config/env_config.dart';
import 'package:mobile_palladin/core/storage/secure_token_storage.dart';
import 'package:mobile_palladin/features/notifications/data/services/notification_signalr_service.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/push_message.dart';
import 'package:mocktail/mocktail.dart';

/// Arguments of the hub call `ReceiveNotification(type, NotificationPayload)`
/// as the backend serializes them.
List<Object?> _hubCall(String type, {Map<String, Object?>? metadata}) => [
  type,
  <String, Object?>{
    'subjectId': '11111111-1111-4111-8111-111111111111',
    'type': type,
    'category': 'actionRequired',
    'titleKey': 'notification.$type.title',
    'metadata':
        metadata ?? {'submissionId': '11111111-1111-4111-8111-111111111111'},
    'occurredAt': '2026-12-30T10:15:30.123456789Z',
  },
];

void main() {
  late NotificationSignalRService service;
  late List<PushMessage> received;

  setUp(() {
    received = [];
    service = NotificationSignalRService(
      config: _Config(),
      tokenStorage: _Tokens(),
    )..onNotification = received.add;
  });

  test('delivers a notification from the backend hub payload', () {
    service.handleNotification(_hubCall('submission_pending'));

    final message = received.single;
    expect(message.type, PushNotificationType.submissionPending);
    expect(message.category, 'actionRequired');
    expect(message.subjectId, '11111111-1111-4111-8111-111111111111');
    expect(
      message.occurredAt,
      DateTime.utc(2026, 12, 30, 10, 15, 30, 123, 456),
    );
  });

  test('never forwards hub metadata', () {
    service.handleNotification(
      _hubCall('grant_pending', metadata: {'grantId': 'g', 'vaultId': 'v'}),
    );

    expect(received.single.toRoutingData().keys, {
      'type',
      'category',
      'subjectId',
      'occurredAt',
    });
  });

  test('ignores a payload without its structural fields', () {
    service.handleNotification(['grant_pending', <String, Object?>{}]);
    service.handleNotification(['grant_pending']);
    expect(received, isEmpty);
  });
}

class _Config extends Mock implements EnvConfig {}

class _Tokens extends Mock implements SecureTokenStorage {}
