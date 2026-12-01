import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/analytics/analytics_service.dart';
import '../../../../core/utils/app_logger.dart';
import '../../domain/entities/push_message.dart';
import '../../domain/repositories/notification_center_repository.dart';

/// Drives deep-link navigation in response to a tapped push notification.
///
/// The [PushNotificationService] forwards every *tapped* message (from
/// the background, terminated, or cold-start paths) here. This cubit
/// resolves it to a target route string and emits it; a [BlocListener]
/// in `app.dart` performs the actual `router.go(...)`. Keeping the
/// route resolution here means the navigation table is unit-testable and
/// the widget layer stays dumb.
///
/// Emits `null` for messages that have no meaningful destination (e.g.
/// [PushNotificationType.unknown]) so the listener can no-op.
class PushNavigationCubit extends Cubit<String?> {
  PushNavigationCubit({
    required AnalyticsService analytics,
    required NotificationCenterRepository repository,
  }) : _analytics = analytics,
       _repository = repository,
       super(null);

  final AnalyticsService _analytics;
  final NotificationCenterRepository _repository;
  PushMessage? _pending;
  bool _sessionReady = false;
  bool _resolving = false;
  int _accountGeneration = 0;

  /// Handles a notification the user tapped. Fires the
  /// `mb:push:notification-tapped` analytics event and keeps the tap until
  /// the account is unlocked: a tap usually starts or resumes a locked app,
  /// whose unlock redirect would otherwise discard the destination.
  Future<void> onNotificationTapped(PushMessage message) async {
    AppLogger.i('Push', 'Notification tapped');
    _analytics.capture(
      'push',
      'notification-tapped',
      properties: {'type': message.type.name},
    );
    _pending = message;
    await _resolvePending();
  }

  /// The unlocked session can call the API and render the Inbox.
  Future<void> sessionReady() async {
    _sessionReady = true;
    await _resolvePending();
  }

  /// Keeps a pending tap so unlocking the same session continues to it.
  void sessionLocked() => _sessionReady = false;

  /// Drops any tap that belonged to the signed-out account.
  void reset() {
    _accountGeneration++;
    _sessionReady = false;
    _pending = null;
    emit(null);
  }

  Future<void> _resolvePending() async {
    while (_sessionReady && !_resolving && _pending != null) {
      final message = _pending!;
      final generation = _accountGeneration;
      _pending = null;
      _resolving = true;
      try {
        final id = await _resolveAuthorizedInboxId(message);
        if (generation != _accountGeneration) continue;
        if (!_sessionReady) {
          // Locked mid-lookup: retry against the Inbox after unlock.
          _pending ??= message;
          continue;
        }
        if (id != null) {
          emit(null);
          emit('/inbox?focus=${Uri.encodeQueryComponent(id)}');
        }
      } catch (_) {
        // 401/403/404, deleted references and network failures fail closed.
        AppLogger.w('Push', 'Inbox notification could not be resolved');
        if (generation == _accountGeneration && !_sessionReady) {
          _pending ??= message;
        }
      } finally {
        _resolving = false;
      }
    }
  }

  /// Clears the pending navigation target after the listener consumes it.
  void consumed() => emit(null);

  /// Resolves one structural event against at most 500 current Inbox rows.
  /// Pages are inspected and discarded one at a time; the feed is not
  /// accumulated in memory.
  Future<String?> _resolveAuthorizedInboxId(PushMessage message) async {
    String? cursor;
    var inspected = 0;
    do {
      final page = await _repository.list(cursor: cursor);
      for (final item in page.items) {
        inspected++;
        if (item.subjectId == message.subjectId &&
            item.type == message.type.wireValue &&
            item.category.name == message.category &&
            item.occurredAt.toUtc() == message.occurredAt.toUtc()) {
          return item.id;
        }
        if (inspected >= 500) return null;
      }
      final next = page.nextCursor;
      if (next == null || next == cursor) return null;
      cursor = next;
    } while (true);
  }
}
