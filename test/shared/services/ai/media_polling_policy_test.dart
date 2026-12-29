// 职责: 验证异步媒体轮询按时长缩短间隔、瞬时故障退避和等待提示。
// 关联文件:
//   lib/shared/services/ai/media_polling_policy.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/ai/media_polling_policy.dart';

void main() {
  test('video first query scales from 200 seconds for a 15 second clip', () {
    for (final (seconds, first) in [
      (3, 60),
      (5, 67),
      (10, 133),
      (15, 200),
      (30, 300),
    ]) {
      expect(MediaPollingPolicy.video(seconds).initial.inSeconds, first);
    }
  });

  test('pending after a long interruption uses the current polling phase', () {
    final policy = MediaPollingPolicy.video(15);
    expect(policy.afterPending(const Duration(seconds: 200)).inSeconds, 100);
    expect(policy.afterPending(const Duration(seconds: 300)).inSeconds, 67);
    expect(policy.afterPending(const Duration(seconds: 500)).inSeconds, 33);
  });

  test(
    'success resets consecutive failures and backoff respects Retry-After',
    () {
      final schedule = MediaPollSchedule(MediaPollingPolicy.audio);
      for (final seconds in [10, 20, 40, 60, 60]) {
        schedule.retry(null);
        expect(
          schedule.delay.inSeconds,
          inInclusiveRange(seconds, seconds + 2),
        );
      }
      schedule.retry(const Duration(seconds: 90));
      expect(schedule.delay.inSeconds, 90);
      schedule.pending();
      schedule.retry(const Duration(seconds: 1));
      expect(schedule.delay.inSeconds, inInclusiveRange(10, 12));
    },
  );

  test('retry hints accept seconds and HTTP dates', () {
    expect(MediaPollingPolicy.retryAfter('75')?.inSeconds, 75);
    final date = HttpDate.format(
      DateTime.now().toUtc().add(const Duration(seconds: 120)),
    );
    expect(
      MediaPollingPolicy.retryAfter(date)?.inSeconds,
      inInclusiveRange(118, 120),
    );
    expect(MediaPollingPolicy.retryAfter('bad'), isNull);
    for (final code in [408, 429, 500, 503, 599]) {
      expect(MediaPollingPolicy.retryableStatus(code), isTrue);
    }
    for (final code in [400, 401, 403, 404, 422]) {
      expect(MediaPollingPolicy.retryableStatus(code), isFalse);
    }
  });
}
