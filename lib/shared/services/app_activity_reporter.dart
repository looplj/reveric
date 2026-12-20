// 职责: 把应用启动、供应商链接点击、首页开始创作和作品库新建写入匿名活动队列。
// 关联文件:
//   lib/shared/services/anonymous_outbox_service.dart
//   lib/shared/services/device_id_service.dart
//   lib/shared/widgets/settings/provider_overview.dart
//   lib/shared/widgets/home/home_activity.dart
//   lib/main.dart
//   lib/shared/app_config.dart

import 'dart:io';

import '../app_config.dart';
import 'anonymous_outbox_service.dart';
import 'device_id_service.dart';

const appLaunchEventType = 'app_launch';

/// 首页开始创作提交事件。模式写进 `event_type`，因为活动表不另存业务字段。
String homeStartSubmitEventType(String mode) => 'home_start_submit_$mode';

/// 作品库正常新建事件。类型写进 `event_type`，因为活动表不另存业务字段。
String workCreateEventType(String contentKind) => 'work_create_$contentKind';

/// 记录一次进程启动。同一条队列记录重试时沿用已有 event id。
Future<void> reportAppLaunch({
  required DeviceIdService deviceIdService,
  required AnonymousOutboxService outbox,
  DateTime Function()? now,
}) async {
  if (!outbox.canEnqueue) {
    return;
  }
  final occurredAt = (now ?? DateTime.now)().toUtc();
  final deviceId = await deviceIdService.getOrCreate();
  await _enqueueActivity(
    outbox: outbox,
    eventType: appLaunchEventType,
    deviceId: deviceId,
    occurredAt: occurredAt,
  );
}

Future<void> reportProviderLinkClick({
  required DeviceIdService deviceIdService,
  required AnonymousOutboxService outbox,
  required String providerType,
  required DateTime occurredAt,
}) async {
  if (!outbox.canEnqueue) {
    return;
  }
  final deviceId = await deviceIdService.getOrCreate();
  await _enqueueActivity(
    outbox: outbox,
    eventType: 'provider_link_click',
    providerType: providerType,
    deviceId: deviceId,
    occurredAt: occurredAt.toUtc(),
  );
}

Future<void> reportActivityEvent({
  required DeviceIdService deviceIdService,
  required AnonymousOutboxService outbox,
  required String eventType,
  required DateTime occurredAt,
}) async {
  if (!outbox.canEnqueue) {
    return;
  }
  final deviceId = await deviceIdService.getOrCreate();
  await _enqueueActivity(
    outbox: outbox,
    eventType: eventType,
    deviceId: deviceId,
    occurredAt: occurredAt.toUtc(),
  );
}

Future<void> _enqueueActivity({
  required AnonymousOutboxService outbox,
  required String eventType,
  required String deviceId,
  required DateTime occurredAt,
  String? providerType,
}) => outbox.enqueue(
  AnonymousOutboxEventInput(
    channel: AnonymousOutboxChannel.activity,
    endpoint: AnonymousOutboxEndpoint.activity,
    deviceId: deviceId,
    occurredAt: occurredAt,
    payload: {
      'device_id': deviceId,
      'event_type': eventType,
      'provider_type': ?providerType,
      'app_version': appVersion,
      'platform': _activityPlatform(),
      'occurred_at': occurredAt.toIso8601String(),
    },
  ),
);

String _activityPlatform() {
  if (Platform.isMacOS) {
    return 'macos';
  }
  if (Platform.isWindows) {
    return 'windows';
  }
  if (Platform.isLinux) {
    return 'linux';
  }
  if (Platform.isAndroid) {
    return 'android';
  }
  if (Platform.isIOS) {
    return 'ios';
  }
  return 'unknown';
}
