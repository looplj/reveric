// 职责: 统一异步媒体任务的查询节奏、瞬时故障分类、退避和服务端等待提示。
// 关联文件:
//   lib/shared/services/ai/image.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

class MediaPollingPolicy {
  const MediaPollingPolicy(this.initial);

  static const image = MediaPollingPolicy(Duration(seconds: 30));
  static const audio = MediaPollingPolicy(Duration(seconds: 6));

  // 15 秒视频约 200 秒首次查询，按请求时长等比例推算。
  factory MediaPollingPolicy.video(int seconds) => MediaPollingPolicy(
    Duration(seconds: (seconds * 200 / 15).round().clamp(60, 300)),
  );

  final Duration initial;

  /// 已等待的时间包含网络请求和异常退避。恢复后无需从第一阶段重新开始。
  Duration afterPending(Duration elapsed) {
    Duration fraction(int divisor) =>
        Duration(seconds: (initial.inSeconds / divisor).round());
    final second = initial + fraction(2);
    if (elapsed < second) {
      return fraction(2);
    }
    if (elapsed < second + fraction(3)) {
      return fraction(3);
    }
    return fraction(6);
  }

  static final _random = Random();

  static Duration backoff(
    int failures, {
    Duration? retryAfter,
    Random? random,
  }) {
    final seconds = switch (failures) {
      1 => 10,
      2 => 20,
      3 => 40,
      _ => 60,
    };
    final delay = Duration(seconds: seconds + (random ?? _random).nextInt(3));
    return retryAfter != null && retryAfter > delay ? retryAfter : delay;
  }

  static bool retryableStatus(int? status) =>
      status == 408 ||
      status == 429 ||
      (status != null && status >= 500 && status <= 599);

  static bool transportFailure(Object error) =>
      error is! http.RequestAbortedException &&
      (error is TimeoutException ||
          error is SocketException ||
          error is HandshakeException ||
          error is http.ClientException);

  static Duration? retryAfter(String? value) {
    if (value == null) {
      return null;
    }
    final seconds = int.tryParse(value);
    if (seconds != null) {
      return Duration(seconds: max(0, seconds));
    }
    try {
      final delay = HttpDate.parse(value).difference(DateTime.now().toUtc());
      return delay.isNegative ? Duration.zero : delay;
    } on HttpException {
      return null;
    }
  }
}

/// 图片和音频在内存中等待，视频用持久化的提交时间和下次查询时间。
class MediaPollSchedule {
  MediaPollSchedule(this.policy, {bool resume = false, Duration? interval})
    : _interval = interval,
      delay = resume ? Duration.zero : interval ?? policy.initial;

  final MediaPollingPolicy policy;
  final Duration? _interval;
  final _clock = Stopwatch()..start();
  Duration _waited = Duration.zero;
  Duration delay;
  int _failures = 0;

  void pending() {
    _failures = 0;
    final elapsed = _clock.elapsed;
    delay =
        _interval ?? policy.afterPending(elapsed > _waited ? elapsed : _waited);
  }

  void retry(Duration? retryAfter) {
    delay = MediaPollingPolicy.backoff(++_failures, retryAfter: retryAfter);
  }

  Future<void> wait(Future<void> stopped) async {
    if (delay <= Duration.zero) {
      return;
    }
    final ready = Completer<void>();
    final timer = Timer(delay, ready.complete);
    try {
      await Future.any([ready.future, stopped]);
      _waited += delay;
    } finally {
      timer.cancel();
    }
  }
}
