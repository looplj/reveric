// 职责: 将试听用的立体声 PCM 绘成共用时间轴与固定电平刻度的 JPEG 分析图。
// 关联文件:
//   lib/shared/services/production/audio_inspection.dart
//   lib/shared/services/ai/media/audio.dart
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'audio_inspection.dart';

const _width = 1536, _height = 768, _left = 100, _columns = 1400;
const _waveY = 144, _waveHeight = 76;
const _specTop = 266, _specHeight = 256;
const _rmsTop = 568, _rmsHeight = 132;

Future<Uint8List> drawAudioChart(
  Uint8List pcm,
  int start,
  int end, {
  Set<int>? cuts,
}) => Isolate.run(() => _draw(pcm, start, end, cuts));

Uint8List _draw(Uint8List pcm, int start, int end, Set<int>? cuts) {
  final samples = Int16List.sublistView(pcm);
  final count = samples.length ~/ 2;
  if (count == 0 || start >= end) {
    throw const FormatException('Empty audio chart interval.');
  }
  final chart = img.Image(width: _width, height: _height);
  final text = img.ColorRgb8(218, 232, 244);
  final grid = img.ColorRgb8(59, 75, 94);
  final cyan = img.ColorRgb8(96, 216, 232);
  final gold = img.ColorRgb8(255, 195, 92);
  final cut = img.ColorRgb8(255, 112, 134);
  final quiet = img.ColorRgb8(103, 131, 165);
  img.fill(chart, color: img.ColorRgb8(14, 22, 34));
  void line(int x, int y, int x2, int y2, img.Color color, [double width = 1]) {
    img.drawLine(
      chart,
      x1: x,
      y1: y,
      x2: x2,
      y2: y2,
      color: color,
      thickness: width,
    );
  }

  void label(int x, int y, String value, [img.Color? color]) {
    img.drawString(
      chart,
      value,
      font: img.arial24,
      x: x,
      y: y,
      color: color ?? text,
    );
  }

  void tick(int y, String name) {
    label(10, y - 13, name);
    line(_left, y, _left + _columns, y, grid);
  }

  label(_left, 16, 'WAVEFORM     24 kHz stereo', cyan);
  label(630, 16, 'Quiet   -60 dBFS threshold', quiet);
  if (cuts != null) {
    label(1120, 16, 'Clip boundaries', cut);
  }
  label(_left, 227, 'SPECTROGRAM     Hz (log)     -90 to 0 dBFS');
  label(_left, 529, 'RMS     dBFS', gold);
  tick(_waveY - _waveHeight, '1');
  tick(_waveY, '0');
  tick(_waveY + _waveHeight, '-1');
  for (var i = 0; i <= 3; i++) {
    tick(_rmsTop + i * _rmsHeight ~/ 3, '${-20 * i}');
  }
  label(10, 722, cuts == null ? 'ms' : 'frame');
  final divisions = math.min(8, end - start);
  for (var i = 0; i <= divisions; i++) {
    final time = start + ((end - start) * i / divisions).round();
    final x = _left + ((time - start) * _columns / (end - start)).round();
    final name = time.toString();
    final w = name
        .split('')
        .fold(0, (n, ch) => n + img.arial24.characterXAdvance(ch));
    label((x - w ~/ 2).clamp(_left - 10, _width - 10 - w), 722, name);
    line(x, _waveY - _waveHeight, x, _waveY + _waveHeight, grid);
    line(x, _rmsTop, x, _rmsTop + _rmsHeight, grid);
  }

  // Rows run from 12 kHz to 24 Hz. Max-pool FFT bins, including both
  // channels, so a narrow tone does not disappear between logarithmic rows.
  final logRange = math.log(audioPreviewRate / 2 / 24);
  final bins = List.generate(
    _specHeight + 1,
    (i) => (_Spectrum.size / 2 * math.exp(-logRange * i / _specHeight)).round(),
  );
  final spectrum = _Spectrum();
  var previous = _rmsTop + _rmsHeight;
  for (var col = 0; col < _columns; col++) {
    final x = _left + col;
    final first = col * count ~/ _columns;
    final last = math.max(first + 1, (col + 1) * count ~/ _columns);
    var low = 0, high = 0;
    double squares = 0;
    for (var i = 2 * first; i < 2 * last; i++) {
      final v = samples[i];
      low = math.min(low, v);
      high = math.max(high, v);
      squares += v * v;
    }
    final silent = math.max(high, -low) <= 32;
    line(
      x,
      _waveY - (high * _waveHeight / 32768).round(),
      x,
      _waveY - (low * _waveHeight / 32768).round(),
      cyan,
    );
    if (silent) {
      line(x, 50, x, 57, quiet);
    }
    final power = squares / (2 * (last - first) * 32768 * 32768);
    final db = (10 * math.log(power) / math.ln10).clamp(-60, 0);
    final level = _rmsTop - (db * _rmsHeight / 60).round();
    line(col == 0 ? x : x - 1, col == 0 ? level : previous, x, level, gold, 2);
    previous = level;
    spectrum.column(samples, first, last);
    for (var row = 0; row < _specHeight; row++) {
      double peak = 0;
      for (
        var bin = bins[row + 1];
        bin < math.max(bins[row], bins[row + 1] + 1);
        bin++
      ) {
        peak = math.max(peak, spectrum.powers[bin]);
      }
      final intensity = (1 + 10 * math.log(peak) / math.ln10 / 90).clamp(
        0.0,
        1.0,
      );
      chart.setPixelRgb(
        x,
        _specTop + row,
        15 + 240 * math.min(1.0, intensity * 1.45),
        12 + 224 * intensity * intensity,
        35 + 145 * math.sin(intensity * math.pi),
      );
    }
  }
  for (final hz in [10000, 3000, 1000, 300, 100, 30]) {
    final y =
        _specTop +
        (_specHeight * math.log(audioPreviewRate / 2 / hz) / logRange).round();
    label(10, y - 13, '$hz');
    line(_left - 10, y, _left, y, text);
  }
  for (final frame in cuts ?? const <int>{}) {
    final x = _left + ((frame - start) * _columns / (end - start)).round();
    for (var y = 62; y < 700; y += 14) {
      if (y > 220 && y < 260 || y > 516 && y < 564) {
        continue;
      }
      line(x, y, x, y + 7, cut, 2);
    }
  }
  return img.encodeJpg(chart, quality: 90);
}

/// Radix-2 STFT. A complex input packs L and R into one transform. The sum
/// of powers at +k and -k cancels the cross term, preserving opposite phases.
class _Spectrum {
  static const size = 2048;
  final powers = Float64List(size ~/ 2 + 1);
  final _re = Float64List(size), _im = Float64List(size);
  final _cos = List.generate(size, (i) => math.cos(2 * math.pi * i / size));
  final _sin = List.generate(size, (i) => math.sin(-2 * math.pi * i / size));
  final _reverse = Uint16List(size);

  _Spectrum() {
    for (var i = 1; i < size; i++) {
      _reverse[i] = (_reverse[i >> 1] >> 1) | ((i & 1) * (size ~/ 2));
    }
  }

  void column(Int16List samples, int first, int last) {
    powers.fillRange(0, powers.length, 0);
    // Long intervals get overlapping windows instead of skipping transients.
    final windows = ((last - first) / (size ~/ 2)).ceil();
    for (var w = 0; w < windows; w++) {
      final center = first + ((w + .5) * (last - first) / windows).floor();
      for (var i = 0; i < size; i++) {
        final offset = (center + i - size ~/ 2) * 2;
        final index = _reverse[i];
        if (offset < 0 || offset >= samples.length) {
          _re[index] = _im[index] = 0;
        } else {
          // Hann with coherent gain compensation for a full-scale sinusoid.
          final scale = (1 - _cos[i]) * 2 / (32768 * size);
          _re[index] = samples[offset] * scale;
          _im[index] = samples[offset + 1] * scale;
        }
      }
      for (var half = 1; half < size; half *= 2) {
        final step = size ~/ (2 * half);
        for (var base = 0; base < size; base += 2 * half) {
          for (var i = base; i < base + half; i++) {
            final j = i + half, k = (i - base) * step;
            final r = _cos[k] * _re[j] - _sin[k] * _im[j];
            final a = _sin[k] * _re[j] + _cos[k] * _im[j];
            _re[j] = _re[i] - r;
            _im[j] = _im[i] - a;
            _re[i] += r;
            _im[i] += a;
          }
        }
      }
      for (var i = 1; i < powers.length; i++) {
        final j = size - i;
        final power =
            (_re[i] * _re[i] +
                _im[i] * _im[i] +
                _re[j] * _re[j] +
                _im[j] * _im[j]) /
            4;
        powers[i] = math.max(powers[i], power);
      }
    }
  }
}
