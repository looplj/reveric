// 职责: 在用户同意匿名上报后，把首页开始创作和作品库新建写入活动队列。
// 关联文件:
//   lib/shared/services/app_activity_reporter.dart
//   lib/shared/providers/anonymous_reporting_providers.dart
//   lib/shared/providers/device_id_providers.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/shared/logger/app_logger.dart

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../logger/app_logger.dart';
import '../../providers/anonymous_reporting_providers.dart';
import '../../providers/device_id_providers.dart';
import '../../services/app_activity_reporter.dart';
import '../../services/home_quick_create.dart';

final _log = AppLogger.forModule('HomeActivity');

/// 首页开始创作提交上报。失败只记日志，不打断当前交互。
void queueHomeStartSubmit(BuildContext context, HomeCreationMode mode) {
  queueAnonymousActivityEvent(context, homeStartSubmitEventType(mode.name));
}

/// 作品库正常新建上报。失败只记日志，不打断当前交互。
void queueWorkCreate(BuildContext context, String contentKind) {
  queueAnonymousActivityEvent(context, workCreateEventType(contentKind));
}

void queueAnonymousActivityEvent(BuildContext context, String eventType) {
  unawaited(_queueAnonymousActivityEvent(context, eventType));
}

Future<void> _queueAnonymousActivityEvent(
  BuildContext context,
  String eventType,
) async {
  final occurredAt = DateTime.now();
  try {
    final container = ProviderScope.containerOf(context, listen: false);
    final consent = await container.read(
      anonymousReportingConsentProvider.future,
    );
    if (!consent) {
      return;
    }
    await reportActivityEvent(
      deviceIdService: container.read(deviceIdServiceProvider),
      outbox: container.read(anonymousOutboxServiceProvider),
      eventType: eventType,
      occurredAt: occurredAt,
    );
  } catch (error, stackTrace) {
    _log.error(
      'Failed to queue activity event: $eventType',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
