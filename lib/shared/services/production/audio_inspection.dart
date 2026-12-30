// 职责: 统计局部立体声 PCM 的分窗电平与低电平区间。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/ai/ffmpeg/command.dart
import 'dart:math' as math;
import 'dart:typed_data';

const audioInspectionMaxSeconds = 10;
const audioListenMaxSeconds = 60;
const audioVisualizationMaxSeconds = 600;

// Interchange format for visualize_audio, listen_audio and chat attachments.
const audioPreviewRate = 24000;
const audioPreviewFrameBytes = 4; // interleaved stereo PCM16 LE

/// 24kHz、双声道、16 位小端 PCM 的 WAV 文件头。
Uint8List audioPreviewHeader(int length) {
  if (length < 0 ||
      length > 0xffffffff - 36 ||
      length % audioPreviewFrameBytes != 0) {
    throw const FormatException('Invalid preview audio length.');
  }
  // Canonical PCM WAV with no source tags, paths or other embedded metadata.
  final bytes = Uint8List(44);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  header.setUint32(4, 36 + length, Endian.little);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 2, Endian.little);
  header.setUint32(24, audioPreviewRate, Endian.little);
  header.setUint32(
    28,
    audioPreviewRate * audioPreviewFrameBytes,
    Endian.little,
  );
  header.setUint16(32, audioPreviewFrameBytes, Endian.little);
  header.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  header.setUint32(40, length, Endian.little);
  return bytes;
}

/// Input is interleaved stereo float32 little-endian, as emitted by the mixer.
class InspectionAudio {
  InspectionAudio(Uint8List pcm) : data = ByteData.sublistView(pcm) {
    if (pcm.isEmpty || pcm.length % 8 != 0) {
      throw const FormatException('Incomplete stereo audio.');
    }
  }
  final ByteData data;
  int get samples => data.lengthInBytes ~/ 8;

  Map<String, dynamic> levels({
    required int origin,
    required int samplesPerUnit,
    required int window,
    required String unit,
  }) {
    final windows = <Map<String, dynamic>>[];
    final quiet = <Map<String, dynamic>>[];
    for (var start = 0; start < samples; start += window * samplesPerUnit) {
      final end = math.min(start + window * samplesPerUnit, samples);
      double peak = 0, squares = 0;
      for (var channel = start * 2; channel < end * 2; channel++) {
        final value = data.getFloat32(channel * 4, Endian.little);
        if (!value.isFinite) {
          throw const FormatException('Non-finite audio sample.');
        }
        peak = math.max(peak, value.abs());
        squares += value * value;
      }
      final first = origin + start ~/ samplesPerUnit;
      final last = origin + (end / samplesPerUnit).ceil();
      windows.add({
        'start_$unit': first,
        'end_$unit': last,
        'peak_dbfs': _db(peak),
        'rms_dbfs': _db(math.sqrt(squares / ((end - start) * 2))),
      });
      if (peak <= .001) {
        if (quiet.isNotEmpty && quiet.last['end_$unit'] == first) {
          quiet.last['end_$unit'] = last;
        } else {
          quiet.add({'start_$unit': first, 'end_$unit': last});
        }
      }
    }
    return {
      'windows': windows,
      'silence_peak_dbfs': -60,
      'silence_ranges': quiet,
      'beat_peaks_$unit': _beatPeaks(
        origin: origin,
        samplesPerUnit: samplesPerUnit,
      ),
    };
  }

  /// 基于 10ms 能量一阶差分（half-wave rectified onset flux）检测局部重拍峰值。
  List<Map<String, dynamic>> _beatPeaks({
    required int origin,
    required int samplesPerUnit,
  }) {
    final hop = math.max(1, samplesPerUnit * 10); // ~10ms hop at 48kHz
    final frameCount = samples ~/ hop;
    if (frameCount < 4) {
      return const [];
    }
    final energy = Float64List(frameCount);
    for (var i = 0; i < frameCount; i++) {
      final start = i * hop;
      final end = start + hop;
      var sum = 0.0;
      for (var s = start; s < end; s++) {
        final l = data.getFloat32(s * 8, Endian.little);
        final r = data.getFloat32(s * 8 + 4, Endian.little);
        final m = (l + r) * 0.5;
        sum += m * m;
      }
      energy[i] = math.sqrt(sum / hop);
    }
    return onsetPeaks(energy, origin: origin, step: hop ~/ samplesPerUnit);
  }

  /// 以 10ms 能量窗口检测起音，供电平检查与合成脚本共用。
  static List<Map<String, dynamic>> onsetPeaks(
    Float64List energy, {
    int origin = 0,
    int step = 10,
  }) {
    final frameCount = energy.length;
    final flux = Float64List(frameCount);
    var maxFlux = 0.0;
    for (var i = 1; i < frameCount; i++) {
      final diff = energy[i] - energy[i - 1];
      if (diff > 0) {
        flux[i] = diff;
        if (diff > maxFlux) {
          maxFlux = diff;
        }
      }
    }
    if (maxFlux <= 1e-4) {
      return const [];
    }
    // 最小间隔 ~160ms（16 帧），阈值取局部均值 + 18% 最大通量
    const minDistance = 16;
    final threshold = maxFlux * 0.18;
    final peaks = <Map<String, dynamic>>[];
    var lastPeak = -minDistance;
    for (var i = 1; i < frameCount - 1; i++) {
      final v = flux[i];
      if (v < threshold || v < flux[i - 1] || v < flux[i + 1]) {
        continue;
      }
      if (i - lastPeak < minDistance) {
        if (peaks.isNotEmpty &&
            v > (peaks.last['strength'] as double) * maxFlux) {
          peaks.removeLast();
        } else {
          continue;
        }
      }
      lastPeak = i;
      peaks.add({
        'at': origin + i * step,
        'strength': ((v / maxFlux) * 1000).round() / 1000,
      });
    }
    return peaks;
  }

  static double? _db(double amplitude) => amplitude == 0
      ? null
      : (200 * math.log(amplitude) / math.ln10).round() / 10;
}
