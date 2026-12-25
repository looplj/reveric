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

  final Map<String, Float32List> _decodedSources = {};
  int _seq = 0;

  /// 根据 AudioPlan 渲染 48kHz 立体声 float32le 文件，返回生成的临时文件。
  Future<File?> render(
    ComposeAudioPlan plan, {
    required double durationSec,
    required MediaCancellation cancellation,
    double startSec = 0,
    double? endSec,
  }) async {
    if (plan.isEmpty) {
      return null;
    }
    final totalSamples = math.max<int>(
      1,
      (durationSec * composeAudioSampleRate).round(),
    );
    // 以全片时间合成跨起点的音效和 WSOLA，最后按帧边界截取，保留淡入淡出和交叉剪切。
    final first = (startSec * composeAudioSampleRate).round();
    final end = ((endSec ?? durationSec) * composeAudioSampleRate).round();
    if (first < 0 || first >= end || end > totalSamples) {
      throw const ComposeException('invalid_argument', 'Invalid audio range.');
    }
    final cut = plan.crossfadeCut;
    final skipSamples = cut != null
        ? (_num(cut['skipSec'], 0) * composeAudioSampleRate).round()
        : 0;
    // 有交叉剪切时不能截短原始渐变区间，否则切点附近的混音权重会变化。
    final bufferSamples = skipSamples > 0 ? totalSamples + skipSamples : end;

    final fxBus = Float64List(bufferSamples * 2);
    final musicBus = Float64List(bufferSamples * 2);

    for (final event in plan.events) {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      if ((_num(event['atSec'], 0) * composeAudioSampleRate).round() >=
          bufferSamples) {
        continue;
      }
      final kind = event['kind'] as String;
      final bus = event['bus'] == 'music' ? musicBus : fxBus;
      switch (kind) {
        case 'clip':
          await _mixClip(event, bus, bufferSamples, cancellation);
        case 'tap':
          _mixTap(event, bus, bufferSamples);
        case 'sweep':
          _mixSweep(event, bus, bufferSamples);
        case 'subImpact':
          _mixSubImpact(event, bus, bufferSamples);
        case 'sparkle':
          _mixSparkle(event, bus, bufferSamples);
        case 'pcm':
          _mixPcm(event, bus, bufferSamples);
      }
    }

    Float64List finalFx = fxBus;
    Float64List finalMusic = musicBus;
    if (cut != null && skipSamples > 0) {
      final fxStart = (_num(cut['fxStartSec'], 0) * composeAudioSampleRate)
          .round();
      final fxEnd = (_num(cut['fxEndSec'], 0) * composeAudioSampleRate).round();
      final mStart =
          (_num(cut['musicStartSec'], fxStart / composeAudioSampleRate) *
                  composeAudioSampleRate)
              .round();
      final mEnd =
          (_num(cut['musicEndSec'], fxEnd / composeAudioSampleRate) *
                  composeAudioSampleRate)
              .round();
      finalFx = _equalPowerCut(
        fxBus,
        bufferSamples,
        skipSamples,
        fxStart,
        fxEnd,
      );
      finalMusic = _equalPowerCut(
        musicBus,
        bufferSamples,
        skipSamples,
        mStart,
        mEnd,
      );
    }

    final outSamples = end - first;
    final outF32 = Float32List(outSamples * 2);
    final drive = plan.limiterDrive;
    final ceiling = plan.limiterCeiling;
    for (var i = 0; i < outSamples * 2; i++) {
      final sample = first * 2 + i;
      final raw = finalFx[sample] + finalMusic[sample];
      outF32[i] = (_tanh(raw * drive) * ceiling);
    }

    final outFile = File(p.join(tempDir.path, 'compose_mix_${_seq++}.f32'));
    await outFile.writeAsBytes(outF32.buffer.asUint8List(), flush: true);
    return outFile;
  }

  Future<Float32List> _decodeSourceAudio(
    String sourceKey,
    MediaCancellation cancellation,
  ) async {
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
    try {
      await runner.execute(
        [
          '-y',
          '-i',
          file.path,
          '-vn',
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
      final bytes = await rawFile.readAsBytes();
      final aligned = bytes.length - (bytes.length % 8);
      if (Endian.host == Endian.little && bytes.offsetInBytes % 4 == 0) {
        final floats = Float32List.sublistView(bytes, 0, aligned);
        _decodedSources[sourceKey] = floats;
        return floats;
      }
      final floats = Float32List(aligned ~/ 4);
      final view = ByteData.sublistView(bytes, 0, aligned);
      for (var i = 0; i < floats.length; i++) {
        floats[i] = view.getFloat32(i * 4, Endian.little);
      }
      _decodedSources[sourceKey] = floats;
      return floats;
    } finally {
      if (await rawFile.exists()) {
        await rawFile.delete();
      }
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
    final pcm = await _decodeSourceAudio(sourceKey, cancellation);
    final srcSamples = pcm.length ~/ 2;
    if (srcSamples <= 0) {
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
    final available = totalSamples - (atSec * composeAudioSampleRate).round();
    if (available <= 0) {
      return;
    }
    int clipSamples;
    Float64List rendered;
    if (timeMap != null) {
      // WSOLA 变速不变调时间重映射（无需外部 rubberband）
      final points = _parsePairs(timeMap['points']);
      final durSec = _num(event['durationSec'], points.last.$1);
      clipSamples = math.max(1, (durSec * composeAudioSampleRate).round());
      final outCount = math.min(clipSamples, available);
      rendered = _wsolaTimeMap(
        pcm,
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
        final copyCount = math.min(outCount, maxSrcAvail);
        rendered = Float64List(copyCount * 2);
        for (var i = 0; i < copyCount * 2; i++) {
          rendered[i] = pcm[startIdx * 2 + i];
        }
      } else {
        final srcEndSec = srcStartSec + durSec * speed;
        rendered = _wsolaTimeMap(pcm, srcSamples, [
          (0.0, srcStartSec),
          (durSec, srcEndSec),
        ], outCount);
      }
    }

    final fadeInSamples = (fadeInSec * composeAudioSampleRate).round();
    final fadeOutSamples = (fadeOutSec * composeAudioSampleRate).round();
    final hanningBoost = _num(event['hanningBoost'], 0);

    for (var i = 0; i < rendered.length ~/ 2; i++) {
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
      rendered[i * 2] *= env;
      rendered[i * 2 + 1] *= env;
    }

    _addStereo(bus, totalSamples, atSec, rendered, gain: gain, pan: pan);
  }

  /// 轻量纯 Dart WSOLA（75% 重叠 Hann 窗 + 相位互相关对齐），实现变速不变调时间映射。
  Float64List _wsolaTimeMap(
    Float32List src,
    int srcSamples,
    List<(double, double)> timeMap,
    int outSamples, {
    bool pchip = false,
  }) {
    final slopes = pchip && timeMap.length > 2 ? _pchipSlopes(timeMap) : null;
    const winLen = 2048;
    const hop = 512; // 75% overlap
    const searchRadius = 160;
    const corrLen = 256;

    final hann = Float64List(winLen);
    for (var i = 0; i < winLen; i++) {
      hann[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (winLen - 1)));
    }

    final out = Float64List(outSamples * 2);
    final weight = Float64List(outSamples);
    var lastSrcStart = -1;

    for (var outPos = 0; outPos < outSamples; outPos += hop) {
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
      if (lastSrcStart >= 0) {
        final naturalNext = lastSrcStart + hop;
        if (naturalNext + corrLen < srcSamples) {
          var bestScore = double.negativeInfinity;
          final lo = math.max<int>(0, targetSrc - searchRadius);
          final hi = math.min<int>(
            srcSamples - winLen,
            targetSrc + searchRadius,
          );
          for (var cand = lo; cand <= hi; cand += 4) {
            var score = 0.0;
            for (var k = 0; k < corrLen; k += 4) {
              final a =
                  src[(naturalNext + k) * 2] + src[(naturalNext + k) * 2 + 1];
              final b = src[(cand + k) * 2] + src[(cand + k) * 2 + 1];
              score += a * b;
            }
            if (score > bestScore) {
              bestScore = score;
              bestSrc = cand;
            }
          }
        }
      }
      lastSrcStart = bestSrc;

      final limit = math.min(
        winLen,
        math.min(outSamples - outPos, srcSamples - bestSrc),
      );
      for (var i = 0; i < limit; i++) {
        final w = hann[i];
        final sIdx = (bestSrc + i) * 2;
        final oIdx = (outPos + i) * 2;
        out[oIdx] += src[sIdx] * w;
        out[oIdx + 1] += src[sIdx + 1] * w;
        weight[outPos + i] += w;
      }
    }

    for (var i = 0; i < outSamples; i++) {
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
    final n = math.min(totalSamples, (seconds * composeAudioSampleRate).ceil());
    final mono = Float64List(n);
    for (var i = 0; i < n; i++) {
      final u = i / composeAudioSampleRate;
      mono[i] =
          math.sin(2 * math.pi * (freq * u + drop * (1 - math.exp(-43 * u)))) *
          math.exp(-u * decay);
    }
    _addMono(bus, totalSamples, atSec, mono, gain: gain, pan: pan);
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
    if (channels == 2) {
      final buf = Float64List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        buf[i] = _num(raw[i], 0);
      }
      _addStereo(bus, totalSamples, atSec, buf, gain: gain, pan: pan);
    } else {
      final buf = Float64List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        buf[i] = _num(raw[i], 0);
      }
      _addMono(bus, totalSamples, atSec, buf, gain: gain, pan: pan);
    }
  }

  void _addMono(
    Float64List bus,
    int totalSamples,
    double atSec,
    Float64List mono, {
    required double gain,
    required double pan,
  }) {
    final start = (atSec * composeAudioSampleRate).round();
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
    Float64List stereo, {
    required double gain,
    required double pan,
  }) {
    final start = (atSec * composeAudioSampleRate).round();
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

  /// 等功率余弦无缝剪切，从信号中切除 [skip] 个样本并在 [start, stop) 处做平滑交叉淡化。
  Float64List _equalPowerCut(
    Float64List sig,
    int frames,
    int skip,
    int start,
    int stop,
  ) {
    if (skip <= 0 || skip >= frames) {
      return sig;
    }
    final outFrames = frames - skip;
    final out = Float64List(outFrames * 2);
    final safeStart = start.clamp(0, outFrames);
    final safeStop = stop.clamp(safeStart, outFrames);
    for (var i = 0; i < safeStart; i++) {
      out[i * 2] = sig[i * 2];
      out[i * 2 + 1] = sig[i * 2 + 1];
    }
    final fadeLen = safeStop - safeStart;
    for (var i = 0; i < fadeLen; i++) {
      final angle = 0.5 * math.pi * (fadeLen <= 1 ? 1.0 : i / (fadeLen - 1));
      final c = math.cos(angle);
      final s = math.sin(angle);
      final aIdx = (safeStart + i) * 2;
      final bIdx = (safeStart + skip + i) * 2;
      out[aIdx] = sig[aIdx] * c + sig[bIdx] * s;
      out[aIdx + 1] = sig[aIdx + 1] * c + sig[bIdx + 1] * s;
    }
    for (var i = safeStop; i < outFrames; i++) {
      final srcIdx = (i + skip) * 2;
      out[i * 2] = sig[srcIdx];
      out[i * 2 + 1] = sig[srcIdx + 1];
    }
    return out;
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
