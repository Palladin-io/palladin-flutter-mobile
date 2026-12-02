import '../entities/inbox_notification.dart';
import '../entities/notification_preference.dart';

abstract interface class NotificationCenterRepository {
  Future<NotificationPage> list({String? cursor});

  Future<NotificationSummary> summary();

  Future<void> markRead(String id);

  Future<void> markAllRead();

  Future<NotificationPreferenceSettings> preferences();

  Future<NotificationPreferenceSettings> updatePreference({
    required String type,
    bool? inboxEnabled,
    bool? signalREnabled,
    bool? pushEnabled,
  });

  Future<NotificationPreferenceSettings> updateShowAgentNameInPush(bool value);
}
