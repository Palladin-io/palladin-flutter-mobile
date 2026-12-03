import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/notifications/data/datasources/notification_center_remote_datasource.dart';

class _PreferencesAdapter implements HttpClientAdapter {
  Map<String, Object?> response = const {};
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    return ResponseBody.fromString(
      jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _item = <String, Object?>{
  'type': 'grant_pending',
  'category': 'ActionRequired',
  'inboxEnabled': true,
  'signalREnabled': true,
  'pushEnabled': true,
  'mandatory': true,
};

void main() {
  late _PreferencesAdapter adapter;
  late NotificationCenterRemoteDatasource datasource;

  setUp(() {
    adapter = _PreferencesAdapter();
    datasource = NotificationCenterRemoteDatasource(
      Dio(BaseOptions(baseUrl: 'https://api.example.test'))
        ..httpClientAdapter = adapter,
    );
  });

  test('preferences parses items and the agent name flag', () async {
    adapter.response = {
      'items': [_item],
      'showAgentNameInPush': false,
    };

    final settings = (await datasource.preferences()).toEntity();

    expect(adapter.lastRequest?.method, 'GET');
    expect(adapter.lastRequest?.path, '/api/notifications/preferences');
    expect(settings.items.single.type, 'grant_pending');
    expect(settings.showAgentNameInPush, isFalse);
  });

  test('a response without the agent name flag keeps it on', () async {
    adapter.response = {
      'items': [_item],
    };

    final settings = (await datasource.preferences()).toEntity();

    expect(settings.showAgentNameInPush, isTrue);
  });

  test(
    'updateShowAgentNameInPush sends only the flag with empty items',
    () async {
      adapter.response = {
        'items': [_item],
        'showAgentNameInPush': false,
      };

      final settings = (await datasource.updateShowAgentNameInPush(
        false,
      )).toEntity();

      expect(adapter.lastRequest?.method, 'PUT');
      expect(adapter.lastRequest?.path, '/api/notifications/preferences');
      expect(adapter.lastRequest?.data, {
        'items': <dynamic>[],
        'showAgentNameInPush': false,
      });
      expect(settings.showAgentNameInPush, isFalse);
      expect(settings.items, hasLength(1));
    },
  );

  test('per-type update omits the agent name flag', () async {
    adapter.response = {
      'items': [_item],
      'showAgentNameInPush': true,
    };

    await datasource.updatePreferences(
      type: 'grant_pending',
      inboxEnabled: true,
      signalREnabled: true,
      pushEnabled: false,
    );

    final body = adapter.lastRequest?.data as Map<String, dynamic>;
    expect(body.containsKey('showAgentNameInPush'), isFalse);
    expect(body['items'], [
      {
        'type': 'grant_pending',
        'inboxEnabled': true,
        'signalREnabled': true,
        'pushEnabled': false,
      },
    ]);
  });
}
