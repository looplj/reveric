// 职责: 解码受限音频区间并交付聊天 WAV 或工具会话中的音频与分析图。
// 关联文件:
//   lib/shared/services/ai/ffmpeg/command.dart
//   lib/shared/services/ai/files/session_files.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/production/audio_inspection.dart
//   lib/shared/services/production/audio_chart.dart
import 'dart:io';
import 'dart:typed_data';
import '../../../models/editing/document.dart';
import '../../../models/production/media.dart';
import '../../editing/render_service.dart';
import '../../production/audio_chart.dart';
import '../../production/audio_inspection.dart';
import '../../production/ffmpeg_runner.dart';
import '../ffmpeg/options.dart';
import '../files/session_files.dart';

class AudioTooLongException implements Exception {
  const AudioTooLongException();
}

void _check(MediaCancellation token) {
  if (token.cancelled) {
    throw const MediaException(MediaFailure.cancelled);
  }
}

Future<({Uint8List bytes, int durationMs})> prepareAudioAttachment(
  File source, {
  FfmpegRunner? runner,
  MediaCancellation? cancellation,
}) async {
  final pcm = await decodeAudioInterval(
    source,
    runner ?? FfmpegRunner(),
    cancellation ?? MediaCancellation(),
    0,
    null,
  );
  return (bytes: _wave(pcm), durationMs: _durationMs(pcm));
}

/// Keep full precision for measurements. For whole attachments decode one
/// extra millisecond so oversized files are rejected, never silently truncated.
Future<Uint8List> decodeAudioInterval(
  File source,
  FfmpegRunner runner,
  MediaCancellation cancellation,
  int startMs,
  int? endMs, {
  bool levels = false,
}) async {
  _check(cancellation);
  final rate = levels ? editingSampleRate : audioPreviewRate;
  final frameBytes = levels ? 8 : audioPreviewFrameBytes;
  final durationMs = endMs == null
      ? audioListenMaxSeconds * 1000 + 1
      : endMs - startMs;
  final dir = await Directory.systemTemp.createTemp('reveric_ffmpeg_audio_');
  try {
    final output = File('${dir.path}/source.pcm');
    await runner.execute(
      [
        '-v',
        'error',
        '-protocol_whitelist',
        'file',
        '-format_whitelist',
        ffmpegFileDemuxers,
        if (startMs > 0) ...['-ss', '${startMs}ms'],
        '-i',
        source.path,
        '-t',
        '${durationMs}ms',
        '-map',
        '0:a:0',
        // Bound decoded samples even when a stream contains broken timestamps.
        '-af',
        'aresample=$rate,atrim=end_sample=${durationMs * (rate ~/ 1000)}',
        '-ar',
        '$rate',
        '-ac',
        '2',
        '-f',
        levels ? 'f32le' : 's16le',
        output.path,
      ],
      probe: false,
      cancellation: cancellation,
    );
    _check(cancellation);
    final length = await output.length();
    if (length == 0 || length % frameBytes != 0) {
      throw const FormatException('Empty or incomplete audio stream.');
    }
    if (endMs == null) {
      if (length > audioListenMaxSeconds * rate * frameBytes) {
        throw const AudioTooLongException();
      }
    } else if (length != durationMs * (rate ~/ 1000) * frameBytes) {
      throw const FormatException(
        'The audio stream does not cover the full requested interval.',
      );
    }
    final bytes = await output.readAsBytes();
    _check(cancellation);
    return bytes;
  } finally {
    await dir.delete(recursive: true);
  }
}

int _durationMs(Uint8List pcm) =>
    (pcm.length * 1000 / (audioPreviewFrameBytes * audioPreviewRate)).ceil();

Uint8List _wave(Uint8List pcm) {
  // Canonical PCM WAV with no source tags, paths or other embedded metadata.
  final bytes = Uint8List(44 + pcm.length);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  header.setUint32(4, 36 + pcm.length, Endian.little);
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
  header.setUint32(40, pcm.length, Endian.little);
  bytes.setRange(44, bytes.length, pcm);
  return bytes;
}

Future<Map<String, dynamic>> editingAudioContent(
  SessionFiles files,
  String sessionId,
  EditingRenderService renderer,
  EditingDocument document,
  int start,
  int end,
  MediaCancellation cancellation, {
  required bool listen,
  String? soloClipId,
}) async {
  final pcm = await renderer.previewAudio(
    document,
    start,
    end,
    cancellation: cancellation,
    soloClipId: soloClipId,
  );
  if (pcm.length !=
      (end - start) *
          (audioPreviewRate ~/ editingFps) *
          audioPreviewFrameBytes) {
    throw const FormatException('Incomplete timeline audio.');
  }
  final cuts = <int>{
    for (final clip in document.clips)
      if (soloClipId == null || clip.id == soloClipId)
        for (final frame in [clip.startFrame, clip.endFrame])
          if (frame > start && frame < end) frame,
  };
  return {
    ...await deliverAudioContent(
      files,
      sessionId,
      pcm,
      start,
      end,
      cancellation,
      listen: listen,
      cuts: cuts,
    ),
    'start_frame': start,
    'end_frame': end,
    'solo_clip_id': ?soloClipId,
  };
}

Future<Map<String, dynamic>> deliverAudioContent(
  SessionFiles files,
  String sessionId,
  Uint8List pcm,
  int start,
  int end,
  MediaCancellation cancellation, {
  required bool listen,
  Set<int>? cuts,
}) async {
  _check(cancellation);
  final bytes = listen
      ? _wave(pcm)
      : await drawAudioChart(pcm, start, end, cuts: cuts);
  _check(cancellation);
  final file = await files.allocate(sessionId, listen ? '.wav' : '.jpg');
  try {
    await file.writeAsBytes(bytes, flush: true);
    _check(cancellation);
    final path = files.reference(file);
    final duration = _durationMs(pcm);
    return {
      'ok': true,
      'duration_ms': duration,
      'content_format': 'session_files_v1',
      'file_path': path,
      'content': [
        {
          'type': listen ? 'audio' : 'image',
          'file_path': path,
          'mime_type': listen ? 'audio/wav' : 'image/jpeg',
          if (listen) 'duration_ms': duration,
        },
      ],
    };
  } catch (_) {
    if (await file.exists()) {
      await file.delete();
    }
    rethrow;
  }
}
