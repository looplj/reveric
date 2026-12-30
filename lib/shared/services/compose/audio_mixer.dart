// 职责: 在纯 Dart + FFmpeg 上合成 48kHz 立体声混音（源音频、WSOLA 变速不变调、程序化音效、等功率剪切与限幅）。
// 关联文件:
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/production/ffmpeg_runner.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'draw_list.dart';

const composeAudioSampleRate = 48000;

class ComposeAudioMixer {
  ComposeAudioMixer({
    required this.runner,
    required this.sources,
    required this.tempDir,
  });

  final FfmpegRunner runner;
  final Map<String, File> sources;
  final Directory tempDir;

  final _decodedSources = <String, File>{};
  final _ranges = <String, ({int start, int? end})>{};
  final _alignments = Map<Map<String, dynamic>, List<int>>.identity();
  int _origin = 0;
  int _seq = 0;

  /// 根据 AudioPlan 渲染 48kHz 立体声 float32le 文件，返回生成的临时文件。
  Future<File?> render(
    ComposeAudioPlan plan, {
    required double durationSec,
    required MediaCancellation cancellation,
    double startSec = 0,
    double? endSec,
    void Function(Float32List)? onSamples,
  }) async {
    if (plan.isEmpty) {
      return null;
    }
    final totalSamples = math.max<int>(
      1,
      (durationSec * composeAudioSampleRate).round(),
    );
    // 输出窗口与原时间线共用样本边界，跨起点音效仍按原事件时间合成。
    final first = (startSec * composeAudioSampleRate).round();
    final end = ((endSec ?? durationSec) * composeAudioSampleRate).round();
    if (first < 0 || first >= end || end > totalSamples) {
      throw const ComposeException('invalid_argument', 'Invalid audio range.');
    }
    final cut = plan.crossfadeCut;
    final skipSamples = cut != null
        ? (_num(cut['skipSec'], 0) * composeAudioSampleRate).round()
        : 0;
    final skip = math.max(0, skipSamples);
    _planSources(plan, first, end + skip);
    final outFile = File(p.join(tempDir.path, 'compose_mix_${_seq++}.f32'));
    final output = await outFile.open(mode: FileMode.write);
    const block = 5 * composeAudioSampleRate;
    try {
      for (var offset = first; offset < end; offset += block) {
        final length = math.min(end - offset, block);
        final before = await _mixWindow(plan, offset, length, cancellation);
        final after = skip > 0
            ? await _mixWindow(plan, offset + skip, length, cancellation)
            : null;
        if (after != null && cut != null) {
          int sample(String field, int fallback) => cut[field] is num
              ? (_num(cut[field], 0) * composeAudioSampleRate).round()
              : fallback;
          final a = sample('fxStartSec', 0), b = sample('fxEndSec', 0);
          _crossfade(before.fx, after.fx, offset, totalSamples, a, b);
          _crossfade(
            before.music,
            after.music,
            offset,
            totalSamples,
            sample('musicStartSec', a),
            sample('musicEndSec', b),
          );
        }
        final pcm = Float32List(length * 2);
        for (var i = 0; i < pcm.length; i++) {
          final raw = before.fx[i] + before.music[i];
          pcm[i] = _tanh(raw * plan.limiterDrive) * plan.limiterCeiling;
        }
        onSamples?.call(pcm);
        await output.writeFrom(pcm.buffer.asUint8List());
      }
      return outFile;
    } finally {
      try {
        await output.close();
      } finally {
        final files = _decodedSources.values.toList();
        _decodedSources.clear();
        _ranges.clear();
        _alignments.clear();
        for (final file in files) {
          if (await file.exists()) {
            await file.delete();
          }
        }
      }
    }
  }

  bool _normal(Map<String, dynamic> event) =>
      event['timeMap'] == null && (_num(event['speed'], 1) - 1).abs() < 1e-4;

  // 一次合成每个源只解码一次。区间按原片段时钟取并集，淡出多读尾长以识别提前结束的音轨。
  void _planSources(ComposeAudioPlan plan, int first, int end) {
    _ranges.clear();
    for (final event in plan.events) {
      if (event['kind'] != 'clip' || event['source'] is! String) {
        continue;
      }
      final key = event['source'] as String;
      final at = (_num(event['atSec'], 0) * composeAudioSampleRate).round();
      final from = math.max(0, first - at);
      final map = event['timeMap'] as Map<String, dynamic>?;
      final points = _parsePairs(map?['points']);
      final declared = event['durationSec'] is num || points.isNotEmpty
          ? math.max(
              1,
              (_num(event['durationSec'], points.isEmpty ? 0 : points.last.$1) *
                      composeAudioSampleRate)
                  .round(),
            )
          : null;
      if (at >= end || (declared != null && from >= declared)) {
        continue;
      }
      final sourceStart = math.max(
        0,
        (_num(event['sourceStartSec'], 0) * composeAudioSampleRate).round(),
      );
      final fade = math.max(
        0,
        (_num(event['fadeOutSec'], 0) * composeAudioSampleRate).round(),
      );
      final limit = end - at + fade;
      final count = declared == null ? limit : math.min(declared, limit);
      final normal = _normal(event);
      final start = normal ? sourceStart + from : 0;
      int? stop;
      if (points.isNotEmpty) {
        // 保留相关性搜索半径、完整 Hann 窗和边界的采样舍入余量。
        final last = points.map((p) => p.$2).reduce(math.max);
        stop = (last * composeAudioSampleRate).ceil() + 4096;
      } else if (_num(event['hanningBoost'], 0) <= 0 || declared != null) {
        final used = _num(event['hanningBoost'], 0) > 0 ? declared! : count;
        final speed = _num(event['speed'], 1).clamp(.1, 8.0);
        stop = sourceStart + (normal ? used : (used * speed).ceil() + 4096);
      }
      final old = _ranges[key];
      _ranges[key] = old == null
          ? (start: start, end: stop)
          : (
              start: math.min(start, old.start),
              end: stop == null || old.end == null
                  ? null
                  : math.max(stop, old.end!),
            );
    }
  }

  Future<({Float64List fx, Float64List music})> _mixWindow(
    ComposeAudioPlan plan,
    int offset,
    int length,
    MediaCancellation cancellation,
  ) async {
    _origin = offset;
    final fx = Float64List(length * 2), music = Float64List(length * 2);
    for (final event in plan.events) {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final start = (_num(event['atSec'], 0) * composeAudioSampleRate).round();
      if (start >= offset + length) {
        continue;
      }
      final kind = event['kind'] as String;
      final tail = switch (kind) {
        'tap' => 5000 + 1824,
        'subImpact' =>
          (_num(event['decaySec'], .46) * composeAudioSampleRate).ceil(),
        'sweep' =>
          (_num(event['durationSec'], .35).clamp(.02, 5.0) *
                  composeAudioSampleRate)
              .round(),
        'sparkle' =>
          (_num(event['durationSec'], .047).clamp(.005, 2.0) *
                  composeAudioSampleRate)
              .round(),
        'pcm' => (event['samples'] as List?)?.length,
        _ =>
          event['durationSec'] is num
              ? math.max(
                  1,
                  (_num(event['durationSec'], 0) * composeAudioSampleRate)
                      .round(),
                )
              : null,
      };
      if (tail != null && start + tail <= offset) {
        continue;
      }
      final bus = event['bus'] == 'music' ? music : fx;
      switch (kind) {
        case 'clip':
          await _mixClip(event, bus, length, cancellation);
        case 'tap':
          _mixTap(event, bus, length);
        case 'sweep':
          _mixSweep(event, bus, length);
        case 'subImpact':
          _mixSubImpact(event, bus, length);
        case 'sparkle':
          _mixSparkle(event, bus, length);
        case 'pcm':
          _mixPcm(event, bus, length);
      }
    }
    return (fx: fx, music: music);
  }

  Future<File> _decodeSourceAudio(
    String sourceKey,
    MediaCancellation cancellation, {
    int start = 0,
    int? end,
  }) async {
    final cached = _decodedSources[sourceKey];
    if (cached != null) {
      return cached;
    }
    final file = sources[sourceKey];
    if (file == null || !await file.exists()) {
      throw ComposeException(
        'source_missing',
        'Audio source "$sourceKey" is not available.',
      );
    }
    final rawFile = File(p.join(tempDir.path, 'src_audio_${_seq++}.f32'));
    _decodedSources[sourceKey] = rawFile;
    await runner.execute(
      [
        '-y',
        '-i',
        file.path,
        '-vn',
        if (start > 0 || end != null) ...[
          '-af',
          'aresample=48000,atrim=start_sample=$start${end == null ? '' : ':end_sample=$end'}',
        ],
        '-ac',
        '2',
        '-ar',
        '$composeAudioSampleRate',
        '-f',
        'f32le',
        rawFile.path,
      ],
      probe: false,
      cancellation: cancellation,
    );
    return rawFile;
  }

  Future<Float32List> _readAudio(File file, int start, int frames) async {
    final handle = await file.open();
    try {
      await handle.setPosition(start * 8);
      final bytes = await handle.read(frames * 8);
      if (bytes.length != frames * 8) {
        throw const ComposeException(
          'decode_failed',
          'Incomplete stereo audio.',
        );
      }
      if (Endian.host == Endian.little && bytes.offsetInBytes % 4 == 0) {
        return Float32List.sublistView(bytes);
      }
      final view = ByteData.sublistView(bytes);
      return Float32List.fromList(
        List.generate(frames * 2, (i) => view.getFloat32(i * 4, Endian.little)),
      );
    } finally {
      await handle.close();
    }
  }

  Future<void> _mixClip(
    Map<String, dynamic> event,
    Float64List bus,
    int totalSamples,
    MediaCancellation cancellation,
  ) async {
    final sourceKey = event['source'];
    if (sourceKey is! String || sourceKey.isEmpty) {
      return;
    }

    final atSec = _num(event['atSec'], 0);
    final gain = _num(event['gain'], 1);
    final pan = _num(event['pan'], 0).clamp(-1.0, 1.0);
    final fadeInSec = _num(event['fadeInSec'], 0);
    final fadeOutSec = _num(event['fadeOutSec'], 0);
    final envelope = _parsePairs(event['envelope']);
    final timeMap = event['timeMap'] as Map<String, dynamic>?;

    // 不生成预览终点后的采样，但淡出与包络仍按原片段完整长度计算。
    final at = (atSec * composeAudioSampleRate).round();
    final available = _origin + totalSamples - at;
    final first = math.max(0, _origin - at);
    final range = _ranges[sourceKey];
    if (range == null || available <= 0) {
      return;
    }
    final file = await _decodeSourceAudio(
      sourceKey,
      cancellation,
      start: range.start,
      end: range.end,
    );
    final samples = await file.length() ~/ 8;
    if (samples == 0) {
      return;
    }
    final srcSamples = range.start + samples;
    int clipSamples;
    Float64List rendered;
    if (timeMap != null) {
      // WSOLA 变速不变调时间重映射（无需外部 rubberband）
      final points = _parsePairs(timeMap['points']);
      final durSec = _num(event['durationSec'], points.last.$1);
      clipSamples = math.max(1, (durSec * composeAudioSampleRate).round());
      final outCount = math.min(clipSamples, available);
      if (outCount <= first) {
        return;
      }
      rendered = await _wsolaTimeMap(
        file,
        event,
        first,
        cancellation,
        srcSamples,
        points,
        outCount,
        pchip: timeMap['interpolation'] == 'pchip',
      );
    } else {
      final srcStartSec = _num(event['sourceStartSec'], 0);
      final speed = _num(event['speed'], 1).clamp(0.1, 8.0);
      final startIdx = (srcStartSec * composeAudioSampleRate).round().clamp(
        0,
        srcSamples,
      );
      final maxSrcAvail = srcSamples - startIdx;
      final durSec = _num(
        event['durationSec'],
        (maxSrcAvail / composeAudioSampleRate) / speed,
      );
      clipSamples = math.max(1, (durSec * composeAudioSampleRate).round());
      final outCount = math.min(clipSamples, available);
      if ((speed - 1.0).abs() < 1e-4) {
        clipSamples = math.min(clipSamples, maxSrcAvail);
        final copyCount = math.min(outCount, maxSrcAvail) - first;
        if (copyCount <= 0) {
          return;
        }
        final slice = await _readAudio(
          file,
          startIdx + first - range.start,
          copyCount,
        );
        rendered = Float64List.fromList(slice);
      } else {
        final srcEndSec = srcStartSec + durSec * speed;
        if (outCount <= first) {
          return;
        }
        rendered = await _wsolaTimeMap(
          file,
          event,
          first,
          cancellation,
          srcSamples,
          [(0.0, srcStartSec), (durSec, srcEndSec)],
          outCount,
        );
      }
    }

    final fadeInSamples = (fadeInSec * composeAudioSampleRate).round();
    final fadeOutSamples = (fadeOutSec * composeAudioSampleRate).round();
    final hanningBoost = _num(event['hanningBoost'], 0);

    final offset = first;
    for (var j = 0; j < rendered.length ~/ 2; j++) {
      final i = j + offset;
      var env = 1.0;
      if (envelope.isNotEmpty) {
        env *= _interpPairs(i / composeAudioSampleRate, envelope);
      }
      if (fadeInSamples > 0 && i < fadeInSamples) {
        env *= i / fadeInSamples;
      }
      if (fadeOutSamples > 0 && i >= clipSamples - fadeOutSamples) {
        env *= (clipSamples - 1 - i) / fadeOutSamples;
      }
      if (hanningBoost > 0 && clipSamples > 1) {
        final h = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (clipSamples - 1)));
        env *= math.min(1.0, h * hanningBoost);
      }
      rendered[j * 2] *= env;
      rendered[j * 2 + 1] *= env;
    }

    _addStereo(
      bus,
      totalSamples,
      (at + offset) / composeAudioSampleRate,
      rendered,
      gain: gain,
      pan: pan,
    );
  }

  /// 轻量纯 Dart WSOLA（75% 重叠 Hann 窗 + 相位互相关对齐），实现变速不变调时间映射。
  Future<Float64List> _wsolaTimeMap(
    File file,
    Map<String, dynamic> event,
    int first,
    MediaCancellation cancellation,
    int srcSamples,
    List<(double, double)> timeMap,
    int outSamples, {
    bool pchip = false,
  }) async {
    final slopes = pchip && timeMap.length > 2 ? _pchipSlopes(timeMap) : null;
    const winLen = 2048;
    const hop = 512; // 75% overlap
    const searchRadius = 160;
    const corrLen = 256;

    final hann = Float64List(winLen);
    for (var i = 0; i < winLen; i++) {
      hann[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (winLen - 1)));
    }

    final out = Float64List((outSamples - first) * 2);
    final weight = Float64List(outSamples - first);
    // 每个 hop 只保存已选的源样本位置。预览从头恢复相位，但只为目标窗口叠加波形。
    final positions = _alignments.putIfAbsent(event, () => []);
    final startHop = math.min(
      positions.length,
      math.max(0, first - winLen + 1) ~/ hop,
    );
    var src = Float32List(0);
    var base = 0;
    bool covers(int begin, int end) =>
        begin >= base && end <= base + src.length ~/ 2;
    Future<void> load(int begin) async {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      base = math.max(0, begin - 4096);
      src = await _readAudio(
        file,
        base,
        math.min(srcSamples - base, composeAudioSampleRate * 2),
      );
    }

    for (var index = startHop; index * hop < outSamples; index++) {
      final outPos = index * hop;
      final targetSec = _interpPairs(
        outPos / composeAudioSampleRate,
        timeMap,
        slopes,
      );
      final targetSrc = (targetSec * composeAudioSampleRate)
          .round()
          .clamp(0, math.max<int>(0, srcSamples - 1))
          .toInt();
      var bestSrc = targetSrc;
      if (index < positions.length) {
        bestSrc = positions[index];
      } else {
        if (index > 0) {
          final naturalNext = positions.last + hop;
          final lo = math.max(0, targetSrc - searchRadius);
          final hi = math.min(srcSamples - winLen, targetSrc + searchRadius);
          if (naturalNext + corrLen < srcSamples && lo <= hi) {
            if (!covers(naturalNext, naturalNext + corrLen)) {
              await load(naturalNext);
            }
            final reference = src;
            final refOffset = naturalNext - base;
            if (!covers(lo, hi + winLen)) {
              await load(lo);
            }
            var bestScore = double.negativeInfinity;
            for (var cand = lo; cand <= hi; cand += 4) {
              var score = 0.0;
              for (var k = 0; k < corrLen; k += 4) {
                final a = (refOffset + k) * 2;
                final b = (cand - base + k) * 2;
                score +=
                    (reference[a] + reference[a + 1]) * (src[b] + src[b + 1]);
              }
              if (score > bestScore) {
                bestScore = score;
                bestSrc = cand;
              }
            }
          }
        }
        positions.add(bestSrc);
      }
      if (outPos + winLen <= first) {
        continue;
      }
      final limit = math.min(
        winLen,
        math.min(outSamples - outPos, srcSamples - bestSrc),
      );
      if (!covers(bestSrc, bestSrc + limit)) {
        await load(bestSrc);
      }
      for (var i = math.max(0, first - outPos); i < limit; i++) {
        final w = hann[i];
        final sIdx = (bestSrc - base + i) * 2;
        final oIdx = (outPos - first + i) * 2;
        out[oIdx] += src[sIdx] * w;
        out[oIdx + 1] += src[sIdx + 1] * w;
        weight[outPos - first + i] += w;
      }
    }

    for (var i = 0; i < weight.length; i++) {
      final w = weight[i];
      if (w > 1e-4) {
        out[i * 2] /= w;
        out[i * 2 + 1] /= w;
      }
    }
    return out;
  }

  void _mixTap(Map<String, dynamic> event, Float64List bus, int totalSamples) {
    final atSec = _num(event['atSec'], 0);
    final gain = _num(event['gain'], 0.14);
    final pitchHz = _num(event['pitchHz'], 480);
    final pan = _num(event['pan'], 0).clamp(-1.0, 1.0);
    final seed = _num(event['seed'], (atSec * 10000).round() + 17).round();
    final rng = _AudioRng(seed);
    const n = 5000;
    final hi = _bandpassNoise(n, 1700, 8800, rng);
    final mid = _bandpassNoise(n, 470, 1800, rng);
    final mono = Float64List(n);
    for (var i = 0; i < n; i++) {
      final u = i / composeAudioSampleRate;
      mono[i] =
          hi[i] * 0.45 * math.exp(-u * 270) +
          mid[i] * 0.50 * math.exp(-u * 155) +
          math.sin(2 * math.pi * u * pitchHz) * math.exp(-u * 130);
    }
    _addMono(bus, totalSamples, atSec, mono, gain: gain, pan: pan);
    _addMono(
      bus,
      totalSamples,
      atSec + 0.038,
      mono,
      gain: gain * 0.14,
      pan: -pan,
    );
  }

  void _mixSweep(
    Map<String, dynamic> event,
    Float64List bus,
    int totalSamples,
  ) {
    final atSec = _num(event['atSec'], 0);
    final durSec = _num(event['durationSec'], 0.35).clamp(0.02, 5.0);
    final gain = _num(event['gain'], 0.05);
    final lowHz = _num(event['lowHz'], 90);
    final highHz = _num(event['highHz'], 1200);
    final reverse = event['reverse'] == true;
    final seed = _num(event['seed'], (atSec * 10000).round() + 53).round();
    final rng = _AudioRng(seed);
    final n = math.max(16, (durSec * composeAudioSampleRate).round());
    for (final side in const [-1.0, 1.0]) {
      final nz = _bandpassNoise(n, lowHz, highHz, rng);
      for (var i = 0; i < n; i++) {
        final x = i / n;
        final q = reverse ? 1.0 - x : x;
        nz[i] *= math.pow(q, 3) * math.pow(math.max(0.0, 1.0 - q), 0.6) * 5.0;
      }
      final pan = _num(event['pan'], 0).clamp(-1.0, 1.0);
      final channelGain = gain * (1 - math.max(0.0, -side * pan));
      _addMono(bus, totalSamples, atSec, nz, gain: channelGain, pan: side);
    }
  }

  void _mixSubImpact(
    Map<String, dynamic> event,
    Float64List bus,
    int totalSamples,
  ) {
    final atSec = _num(event['atSec'], 0);
    final gain = _num(event['gain'], 0.33);
    final freq = _num(event['freqHz'], 54);
    final drop = _num(event['dropHz'], 1.65);
    // decaySec 指包络衰减至峰值的 1% 所需的时间。
    final seconds = _num(event['decaySec'], 0.46);
    final decay = math.log(100) / seconds;
    final pan = _num(event['pan'], 0).clamp(-1.0, 1.0);
    final start = (atSec * composeAudioSampleRate).round() - _origin;
    final first = math.max(0, -start);
    final end = math.min(
      totalSamples - start,
      (seconds * composeAudioSampleRate).ceil(),
    );
    if (end <= first) {
      return;
    }
    final mono = Float64List(end - first);
    for (var i = first; i < end; i++) {
      final u = i / composeAudioSampleRate;
      mono[i - first] =
          math.sin(2 * math.pi * (freq * u + drop * (1 - math.exp(-43 * u)))) *
          math.exp(-u * decay);
    }
    _addMono(
      bus,
      totalSamples,
      atSec + first / composeAudioSampleRate,
      mono,
      gain: gain,
      pan: pan,
    );
  }

  void _mixSparkle(
    Map<String, dynamic> event,
    Float64List bus,
    int totalSamples,
  ) {
    final atSec = _num(event['atSec'], 0);
    final durSec = _num(event['durationSec'], 0.047).clamp(0.005, 2.0);
    final gain = _num(event['gain'], 0.03);
    final lowHz = _num(event['lowHz'], 900);
    final highHz = _num(event['highHz'], 9500);
    final pan = _num(event['pan'], 0).clamp(-1.0, 1.0);
    final seed = _num(event['seed'], (atSec * 10000).round() + 97).round();
    final rng = _AudioRng(seed);
    final n = math.max(16, (durSec * composeAudioSampleRate).round());
    final nz = _bandpassNoise(n, lowHz, highHz, rng);
    for (var i = 0; i < n; i++) {
      nz[i] *= math.exp(-i / 450.0);
    }
    _addMono(bus, totalSamples, atSec, nz, gain: gain, pan: pan);
  }

  void _mixPcm(Map<String, dynamic> event, Float64List bus, int totalSamples) {
    final raw = event['samples'];
    if (raw is! List || raw.isEmpty) {
      return;
    }
    final atSec = _num(event['atSec'], 0);
    final gain = _num(event['gain'], 1.0);
    final pan = _num(event['pan'], 0.0).clamp(-1.0, 1.0);
    final channels = _num(event['channels'], 1).round();
    // JS 浮点缓冲区已校验，可直接混入当前窗口，避免每个窗口复制整段 PCM。
    final List<double> samples;
    if (raw is List<double>) {
      samples = raw;
    } else {
      final converted = Float64List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        converted[i] = _num(raw[i], 0);
      }
      samples = converted;
    }
    if (channels == 2) {
      _addStereo(bus, totalSamples, atSec, samples, gain: gain, pan: pan);
    } else {
      _addMono(bus, totalSamples, atSec, samples, gain: gain, pan: pan);
    }
  }

  void _addMono(
    Float64List bus,
    int totalSamples,
    double atSec,
    List<double> mono, {
    required double gain,
    required double pan,
  }) {
    final start = (atSec * composeAudioSampleRate).round() - _origin;
    final leftG = gain * (1.0 - math.max(0.0, pan));
    final rightG = gain * (1.0 + math.min(0.0, pan));
    final i0 = math.max(0, -start);
    final i1 = math.min(mono.length, totalSamples - start);
    for (var i = i0; i < i1; i++) {
      final idx = (start + i) * 2;
      final v = mono[i];
      bus[idx] += v * leftG;
      bus[idx + 1] += v * rightG;
    }
  }

  void _addStereo(
    Float64List bus,
    int totalSamples,
    double atSec,
    List<double> stereo, {
    required double gain,
    required double pan,
  }) {
    final start = (atSec * composeAudioSampleRate).round() - _origin;
    final leftG = gain * (1.0 - math.max(0.0, pan));
    final rightG = gain * (1.0 + math.min(0.0, pan));
    final frames = stereo.length ~/ 2;
    final i0 = math.max(0, -start);
    final i1 = math.min(frames, totalSamples - start);
    for (var i = i0; i < i1; i++) {
      final dst = (start + i) * 2;
      final src = i * 2;
      bus[dst] += stereo[src] * leftG;
      bus[dst + 1] += stereo[src + 1] * rightG;
    }
  }

  // 窗口只裁剪参与混音的样本。渐变权重始终按全片绝对时间计算。
  void _crossfade(
    Float64List before,
    Float64List after,
    int origin,
    int total,
    int start,
    int stop,
  ) {
    final a = start.clamp(0, total), b = stop.clamp(a, total);
    for (var j = 0; j < before.length; j += 2) {
      final i = origin + j ~/ 2;
      if (i < a) {
        continue;
      }
      if (i >= b) {
        before[j] = after[j];
        before[j + 1] = after[j + 1];
        continue;
      }
      final angle = .5 * math.pi * (b - a <= 1 ? 1.0 : (i - a) / (b - a - 1));
      final c = math.cos(angle), s = math.sin(angle);
      before[j] = before[j] * c + after[j] * s;
      before[j + 1] = before[j + 1] * c + after[j + 1] * s;
    }
  }

  /// 双二阶串联带通滤波器（1 阶高通 + 1 阶低通级联 biquad）生成归一化带通噪声。
  Float64List _bandpassNoise(
    int n,
    double lowHz,
    double highHz,
    _AudioRng rng,
  ) {
    final buf = Float64List(n);
    for (var i = 0; i < n; i++) {
      buf[i] = rng.normal();
    }
    final lo = lowHz.clamp(20.0, composeAudioSampleRate * 0.45);
    final hi = highHz.clamp(lo + 10.0, composeAudioSampleRate * 0.48);
    _applyBiquadHighpass(buf, lo);
    _applyBiquadLowpass(buf, hi);
    var sumSq = 0.0;
    for (var i = 0; i < n; i++) {
      sumSq += buf[i] * buf[i];
    }
    final std = math.sqrt(sumSq / math.max(1, n));
    if (std > 1e-8) {
      for (var i = 0; i < n; i++) {
        buf[i] /= std;
      }
    }
    return buf;
  }

  void _applyBiquadLowpass(Float64List x, double cutoffHz) {
    final w0 = 2 * math.pi * cutoffHz / composeAudioSampleRate;
    final cosW = math.cos(w0);
    final alpha = math.sin(w0) / math.sqrt(2);
    final a0 = 1 + alpha;
    final b0 = ((1 - cosW) / 2) / a0;
    final b1 = (1 - cosW) / a0;
    final b2 = ((1 - cosW) / 2) / a0;
    final a1 = (-2 * cosW) / a0;
    final a2 = (1 - alpha) / a0;
    _biquadProcess(x, b0, b1, b2, a1, a2);
  }

  void _applyBiquadHighpass(Float64List x, double cutoffHz) {
    final w0 = 2 * math.pi * cutoffHz / composeAudioSampleRate;
    final cosW = math.cos(w0);
    final alpha = math.sin(w0) / math.sqrt(2);
    final a0 = 1 + alpha;
    final b0 = ((1 + cosW) / 2) / a0;
    final b1 = -(1 + cosW) / a0;
    final b2 = ((1 + cosW) / 2) / a0;
    final a1 = (-2 * cosW) / a0;
    final a2 = (1 - alpha) / a0;
    _biquadProcess(x, b0, b1, b2, a1, a2);
  }

  void _biquadProcess(
    Float64List x,
    double b0,
    double b1,
    double b2,
    double a1,
    double a2,
  ) {
    double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    for (var i = 0; i < x.length; i++) {
      final x0 = x[i];
      final y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = x0;
      y2 = y1;
      y1 = y0;
      x[i] = y0;
    }
  }

  static List<(double, double)> _parsePairs(Object? raw) {
    if (raw is! List) {
      return const [];
    }
    final out = <(double, double)>[];
    for (final item in raw) {
      if (item is List &&
          item.length >= 2 &&
          item[0] is num &&
          item[1] is num) {
        out.add(((item[0] as num).toDouble(), (item[1] as num).toDouble()));
      }
    }
    return out;
  }

  // 与 JS pchip(points) 同一组端点斜率规则；每个 clip 只计算一次。
  static List<double> _pchipSlopes(List<(double, double)> points) {
    final n = points.length;
    final h = List.generate(n - 1, (i) => points[i + 1].$1 - points[i].$1);
    final delta = List.generate(
      n - 1,
      (i) => (points[i + 1].$2 - points[i].$2) / h[i],
    );
    double edge(int a, int b) {
      final slope =
          ((2 * h[a] + h[b]) * delta[a] - h[a] * delta[b]) / (h[a] + h[b]);
      if (slope * delta[a] <= 0) {
        return 0;
      }
      if (delta[a] * delta[b] <= 0 && slope.abs() > 3 * delta[a].abs()) {
        return 3 * delta[a];
      }
      return slope;
    }

    final slopes = List<double>.filled(n, 0);
    slopes[0] = edge(0, 1);
    slopes[n - 1] = edge(n - 2, n - 3);
    for (var i = 1; i < n - 1; i++) {
      if (delta[i - 1] * delta[i] > 0) {
        final w1 = 2 * h[i] + h[i - 1];
        final w2 = h[i] + 2 * h[i - 1];
        slopes[i] = (w1 + w2) / (w1 / delta[i - 1] + w2 / delta[i]);
      }
    }
    return slopes;
  }

  static double _interpPairs(
    double x,
    List<(double, double)> pairs, [
    List<double>? slopes,
  ]) {
    if (pairs.isEmpty) {
      return 1.0;
    }
    if (x <= pairs.first.$1) {
      return pairs.first.$2;
    }
    if (x >= pairs.last.$1) {
      return pairs.last.$2;
    }
    var lo = 0;
    var hi = pairs.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (pairs[mid].$1 <= x) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final span = pairs[hi].$1 - pairs[lo].$1;
    if (span <= 0) {
      return pairs[lo].$2;
    }
    final u = (x - pairs[lo].$1) / span;
    if (slopes != null) {
      final u2 = u * u;
      final u3 = u2 * u;
      return (2 * u3 - 3 * u2 + 1) * pairs[lo].$2 +
          (u3 - 2 * u2 + u) * span * slopes[lo] +
          (-2 * u3 + 3 * u2) * pairs[hi].$2 +
          (u3 - u2) * span * slopes[hi];
    }
    return pairs[lo].$2 + (pairs[hi].$2 - pairs[lo].$2) * u;
  }

  static double _tanh(double x) {
    if (x > 20) {
      return 1.0;
    }
    if (x < -20) {
      return -1.0;
    }
    final e2x = math.exp(2 * x);
    return (e2x - 1) / (e2x + 1);
  }

  static double _num(Object? value, double fallback) =>
      value is num && value.isFinite ? value.toDouble() : fallback;
}

class _AudioRng {
  _AudioRng(int seed) : _state = (seed == 0 ? 1 : seed) & 0xFFFFFFFF;
  int _state;

  double next() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = ((_state ^ (_state >> 15)) * (1 | _state)) & 0xFFFFFFFF;
    t = (t + (((t ^ (t >> 7)) * (61 | t)) & 0xFFFFFFFF)) ^ t;
    return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0;
  }

  double normal() {
    final u = math.max(1e-12, next());
    final v = next();
    return math.sqrt(-2.0 * math.log(u)) * math.cos(2.0 * math.pi * v);
  }
}
