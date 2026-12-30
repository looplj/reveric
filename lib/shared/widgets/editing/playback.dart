// 职责: 用音频播放位置调度合成帧，管理剪辑播放、跳转、截帧和预览资源的生命周期。
// 关联文件:
//   lib/shared/widgets/editing/preview.dart
//   lib/shared/services/editing/live_preview.dart
//   lib/shared/services/production/playback_service.dart
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import '../../logger/app_logger.dart';
import '../../models/editing/document.dart';
import '../../services/editing/render_service.dart';
import '../../services/production/playback_service.dart';
import '../../utils/random_id.dart';

final _log = AppLogger.forModule('EditingPlayback');

typedef EditingPicture = ({ui.Image image, int frame});

/// 仅播放状态的改变通知整个预览区。画面和时间码各有独立的刷新边界。
class EditingPlayback extends ChangeNotifier {
  EditingPlayback(
    this.document,
    this.renderer,
    this.player,
    this.playhead,
    this.resolution,
  ) {
    playhead.addListener(_seek);
    player.active.addListener(_ownerChanged);
  }
  final EditingDocument document;
  final EditingRenderer renderer;
  final PlaybackService player;
  final ValueNotifier<int> playhead;
  final int resolution;
  final picture = ValueNotifier<EditingPicture?>(null);
  final _queue = Queue<EditingPicture>();
  EditingLivePreview? _source;
  String? _owner;
  bool _playerRequested = false;
  Future<void> _controls = Future.value();
  Timer? _timer, _seekTimer;
  bool _writing = false, _disposed = false;
  bool preparing = false, playing = false, failed = false;
  int _start = 0, _next = 0, _due = 0;
  bool get active => _owner != null || _seekTimer != null;
  bool _valid(String id) => !_disposed && id == _owner;

  void _show(EditingPicture? value) {
    final previous = picture.value;
    if (!_disposed) {
      picture.value = value;
    }
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => previous.image.dispose(),
      );
    }
    if (value != null) {
      _writing = true;
      try {
        playhead.value = value.frame;
      } finally {
        _writing = false;
      }
    }
  }

  void _ownerChanged() {
    if (!preparing && active && player.active.value != _owner) {
      _stop();
    }
  }

  void _seek() {
    if (_disposed || _writing) {
      return;
    }
    if (failed) {
      failed = false;
      notifyListeners();
    }
    if (!active) {
      return;
    }
    final waiting = _seekTimer != null;
    final resume =
        (playing || preparing) && playhead.value < document.totalFrames;
    if (waiting) {
      _seekTimer!.cancel();
      _seekTimer = null;
    } else {
      _stop(notify: false);
    }
    preparing = resume;
    if (resume) {
      _seekTimer = Timer(const Duration(milliseconds: 80), () {
        _seekTimer = null;
        final id = _owner = buildRandomId('editing');
        unawaited(_startAt(id, playhead.value));
      });
    }
    if (!waiting || !resume) {
      notifyListeners();
    }
  }

  // 停播时保留最后显示的合成帧，直到静态预览接替它。
  void finishStillRequest() {
    if (!_disposed && !active && picture.value != null) {
      _show(null);
    }
  }

  void _stop({bool notify = true}) {
    _timer?.cancel();
    _seekTimer?.cancel();
    _seekTimer = null;
    final owner = _playerRequested ? _owner : null;
    _playerRequested = false;
    _controls = Future.value();
    _owner = null;
    playing = preparing = false;
    final source = _source;
    _source = null;
    for (final entry in _queue) {
      entry.image.dispose();
    }
    _queue.clear();
    if (_disposed) {
      _show(null);
    }
    if (owner != null || source != null) {
      unawaited(_release(owner, source));
    }
    if (notify && !_disposed) {
      notifyListeners();
    }
  }

  Future<void> _release(String? owner, EditingLivePreview? source) async {
    try {
      await Future.wait([
        if (owner != null) player.release(owner),
        if (source != null) source.dispose(),
      ]);
    } catch (error, stack) {
      _log.error('Preview release failed', error: error, stackTrace: stack);
    }
  }

  void _fail(String id, Object error, StackTrace stack) {
    if (!_valid(id)) {
      return;
    }
    _log.error(
      'Live playback failed frame=${playhead.value}',
      error: error,
      stackTrace: stack,
    );
    failed = true;
    _stop();
  }

  Future<void> toggle() async {
    if (_disposed || document.totalFrames == 0) {
      return;
    }
    if (preparing) {
      _stop();
      return;
    }
    final current = _owner;
    if (current != null) {
      await _setPlaying(current, !playing);
      return;
    }
    if (playhead.value >= document.totalFrames) {
      playhead.value = 0;
    }
    final id = _owner = buildRandomId('editing');
    failed = false;
    preparing = true;
    notifyListeners();
    await _startAt(id, playhead.value);
  }

  Future<void> pause() async {
    if (preparing) {
      _stop();
      return;
    }
    final id = _owner;
    if (id != null && playing) {
      await _setPlaying(id, false);
    }
  }

  Future<void> _setPlaying(String id, bool play) {
    playing = play;
    final result = _controls = _controls.then((_) async {
      if (!_valid(id) || player.active.value != id) {
        return;
      }
      try {
        if (play) {
          await player.player.play();
        } else {
          await player.player.pause();
        }
      } catch (error, stack) {
        _fail(id, error, stack);
      }
    });
    notifyListeners();
    return result;
  }

  Future<EditingPicture> capture() async {
    final value = picture.value;
    if (value == null) {
      throw StateError('No displayed timeline frame');
    }
    final copy = value.image.clone();
    await pause();
    return (frame: value.frame, image: copy);
  }

  Future<void> _startAt(String id, int start) async {
    try {
      final source = await renderer.openPreview(
        document,
        start,
        resolution: resolution,
      );
      if (!_valid(id)) {
        await source.dispose();
        return;
      }
      _source = source;
      _start = _due = start;
      _next = start + 1;
      final image = await source.frame(start);
      if (!_valid(id)) {
        image.dispose();
        return;
      }
      _show((frame: start, image: image));
      _playerRequested = true;
      await player
          .open(owner: id, path: source.audio.toString())
          .timeout(const Duration(seconds: 15));
      if (!_valid(id)) {
        return;
      }
      if (player.active.value != id) {
        _stop();
        return;
      }
      await player.player.play();
      if (!_valid(id)) {
        return;
      }
      if (player.active.value != id) {
        _stop();
        return;
      }
      preparing = false;
      playing = true;
      notifyListeners();
      // 用合成后的预览帧吸收解码耗时波动。最多预取 750ms，按 RGBA 估算 48 MiB，保留原有的五帧下限。
      final limit = math.min(
        (document.fps * 0.75).ceil(),
        math.max(5, (48 * 1024 * 1024) ~/ (image.width * image.height * 4)),
      );
      // 每个会话至多一个时钟查询和一个在途绘制。新会话不会等待旧解码任务返回。
      var polling = false, drawing = false;
      void fill() {
        if (drawing || !playing || !_valid(id)) {
          return;
        }
        drawing = true;
        unawaited(() async {
          try {
            while (_valid(id) && playing && _queue.length < limit) {
              final n = math.max(_due, _next);
              if (n >= document.totalFrames) {
                break;
              }
              _next = n + 1;
              final next = await source.frame(n);
              if (!_valid(id)) {
                next.dispose();
                break;
              }
              _queue.add((frame: n, image: next));
              if (playing) {
                _present();
              }
            }
          } catch (error, stack) {
            _fail(id, error, stack);
          } finally {
            drawing = false;
          }
        }());
      }

      fill();
      _timer = Timer.periodic(Duration(microseconds: 500000 ~/ document.fps), (
        _,
      ) async {
        if (polling || !playing || !_valid(id)) {
          return;
        }
        polling = true;
        try {
          final clock = player.player;
          if (clock.value.hasError) {
            throw StateError('Preview audio stream failed');
          }
          final position = await clock.position;
          if (!_valid(id) || !playing) {
            return;
          }
          if (position == null) {
            throw StateError('No audio playback position');
          }
          final frame =
              _start + editingFrames(position.inMicroseconds, document.fps);
          if (clock.value.isCompleted || frame >= document.totalFrames) {
            _stop();
            if (!_disposed) {
              playhead.value = document.totalFrames;
            }
            return;
          }
          _due = math.max(_due, frame);
          _present();
          fill();
        } catch (error, stack) {
          _fail(id, error, stack);
        } finally {
          polling = false;
        }
      });
    } catch (error, stack) {
      _fail(id, error, stack);
    }
  }

  void _present() {
    EditingPicture? latest;
    while (_queue.isNotEmpty && _queue.first.frame <= _due) {
      latest?.image.dispose();
      latest = _queue.removeFirst();
    }
    if (latest != null) {
      _show(latest);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    player.active.removeListener(_ownerChanged);
    playhead.removeListener(_seek);
    _stop(notify: false);
    picture.dispose();
    super.dispose();
  }
}
