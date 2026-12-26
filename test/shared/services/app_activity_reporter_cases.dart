// 职责: 验证应用启动、供应商链接点击、首页开始创作和作品库新建的匿名活动载荷。
// 关联文件:
//   lib/shared/services/app_activity_reporter.dart
//   lib/shared/services/anonymous_outbox_service.dart

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/app_config.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/services/app_activity_reporter.dart';
import 'package:reveric/shared/services/device_id_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'reportAppLaunch queues an activity event without model usage',
    () async {
      SharedPreferences.setMockInitialValues({});
      final database = AppDatabase.forTest(NativeDatabase.memory());
      final outbox = AnonymousOutboxService(
        database: database,
        httpClient: _UnusedClient(),
        getBaseUrl: () => 'https://anonymous.example',
        getEnabled: () => true,
        autoFlush: false,
      );
      addTearDown(() async {
        outbox.dispose();
        await database.close();
      });

      final occurredAt = DateTime.utc(2026, 11, 24, 10);
      await reportAppLaunch(
        deviceIdService: DeviceIdService(),
        outbox: outbox,
        now: () => occurredAt,
      );

      final row = await database
          .select(database.anonymousOutboxEvents)
          .getSingle();
      expect(row.channel, 'activity');
      expect(row.endpoint, 'activity');
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      expect(payload['event_type'], appLaunchEventType);
      expect(payload, isNot(contains('provider_type')));
      expect(payload['device_id'], row.deviceId);
      expect(payload['occurred_at'], occurredAt.toIso8601String());
      expect(payload.containsKey('model'), isFalse);
      expect(payload.containsKey('input_tokens'), isFalse);
      expect(payload.containsKey('session_id'), isFalse);
    },
  );

  test(
    'distinct link clicks use the same anonymous device ID as app launch',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('', 204);
      });
      final outbox = AnonymousOutboxService(
        database: database,
        httpClient: client,
        getBaseUrl: () => 'https://anonymous.example',
        getEnabled: () => true,
        autoFlush: false,
      );
      addTearDown(() async {
        outbox.dispose();
        client.close();
        await database.close();
      });

      final occurredAt = DateTime.utc(2026, 11, 24, 10);
      final deviceIdService = _TestDeviceIdService();
      await reportAppLaunch(
        deviceIdService: deviceIdService,
        outbox: outbox,
        now: () => occurredAt,
      );
      for (final type in ['api88', 'token91', 'token91']) {
        await reportProviderLinkClick(
          deviceIdService: deviceIdService,
          outbox: outbox,
          providerType: type,
          occurredAt: occurredAt,
        );
      }
      await outbox.flush();

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/analysis/activity/events');
      final events = (jsonDecode(request.body) as Map)['events'] as List;
      expect(events, hasLength(4));
      expect(events.map((event) => event['event_id']).toSet(), hasLength(4));
      expect(events.first['event_type'], appLaunchEventType);
      expect(events.map((event) => event['device_id']).toSet(), {
        _TestDeviceIdService.id,
      });
      for (final (index, type) in ['api88', 'token91', 'token91'].indexed) {
        expect(events[index + 1], {
          'event_type': 'provider_link_click',
          'provider_type': type,
          'event_id': isNotEmpty,
          'device_id': _TestDeviceIdService.id,
          'app_version': appVersion,
          'platform': isNotEmpty,
          'occurred_at': occurredAt.toIso8601String(),
        });
      }
    },
  );

  test('home start submit queues activity events without idea text', () async {
    SharedPreferences.setMockInitialValues({});
    final database = AppDatabase.forTest(NativeDatabase.memory());
    final outbox = AnonymousOutboxService(
      database: database,
      httpClient: _UnusedClient(),
      getBaseUrl: () => 'https://anonymous.example',
      getEnabled: () => true,
      autoFlush: false,
    );
    addTearDown(() async {
      outbox.dispose();
      await database.close();
    });

    final occurredAt = DateTime.utc(2026, 12, 20, 9);
    await reportActivityEvent(
      deviceIdService: _TestDeviceIdService(),
      outbox: outbox,
      eventType: homeStartSubmitEventType('novel'),
      occurredAt: occurredAt,
    );

    final row = await database
        .select(database.anonymousOutboxEvents)
        .getSingle();
    expect(row.channel, 'activity');
    expect(row.endpoint, 'activity');
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    expect(payload['event_type'], 'home_start_submit_novel');
    expect(payload, isNot(contains('provider_type')));
    expect(payload, isNot(contains('idea')));
    expect(payload['device_id'], _TestDeviceIdService.id);
    expect(payload['occurred_at'], occurredAt.toIso8601String());
  });

  test('work create queues activity events without work metadata', () async {
    SharedPreferences.setMockInitialValues({});
    final database = AppDatabase.forTest(NativeDatabase.memory());
    final outbox = AnonymousOutboxService(
      database: database,
      httpClient: _UnusedClient(),
      getBaseUrl: () => 'https://anonymous.example',
      getEnabled: () => true,
      autoFlush: false,
    );
    addTearDown(() async {
      outbox.dispose();
      await database.close();
    });

    final occurredAt = DateTime.utc(2026, 12, 20, 10);
    await reportActivityEvent(
      deviceIdService: _TestDeviceIdService(),
      outbox: outbox,
      eventType: workCreateEventType('screenplay'),
      occurredAt: occurredAt,
    );

    final row = await database
        .select(database.anonymousOutboxEvents)
        .getSingle();
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    expect(payload['event_type'], 'work_create_screenplay');
    expect(payload, isNot(contains('provider_type')));
    expect(payload, isNot(contains('title')));
    expect(payload, isNot(contains('content_kind')));
    expect(payload['device_id'], _TestDeviceIdService.id);
  });
}

class _TestDeviceIdService extends DeviceIdService {
  static const id = 'anonymous-test-device';

  @override
  Future<String> getOrCreate() async => id;
}

class _UnusedClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    throw UnsupportedError('unused');
  }
}
