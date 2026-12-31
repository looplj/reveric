// 职责: 验证自动混音的原素材测量、时钟映射、手动控制保留和预览缓存失效。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/auto_mix.dart
//   lib/shared/services/editing/render_service.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/editing/auto_mix.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';

const _voice = EditingSource(
  assetId: 'voice',
  mediaType: 'audio',
  durationUs: 6000000,
);
const _music = EditingSource(
  assetId: 'music',
  mediaType: 'audio',
  durationUs: 12000000,
);
const _dialogue = EditingClip(
  id: 'v',
  trackId: 'A1',
  startFrame: 48,
  durationFrames: 48,
  content: EditingAudioContent(
    source: _voice,
    sourceInUs: 1000000,
    speed: 2,
    gainDb: -2,
  ),
);
const _bed = EditingClip(
  id: 'm',
  trackId: 'A3',
  startFrame: 0,
  durationFrames: 288,
  content: EditingAudioContent(source: _music),
  keyframes: {
    'gain_db': [EditingKeyframe(frame: 0, value: -3)],
  },
);

const _report = '''
[silencedetect] silence_start: 0
[silencedetect] silence_end: 2 | silence_duration: 2
[silencedetect] silence_start: 4
[silencedetect] silence_end: 6 | silence_duration: 2
[Parsed_loudnorm_4] {"input_i" : "-20.0", "input_tp" : "-7.0"}
''';

class _Library extends Fake implements MediaLibraryService {
  @override
  String resolvePath(String stored) => stored;
}

class _Projects extends Fake implements EditingService {
  @override
  final library = _Library();
  _Projects([this.root]);
  final Directory? root;
  @override
  Future<String> sourcePath(String assetId) async =>
      root == null ? assetId : p.join(root!.path, '$assetId.wav');

  @override
  Future<EditingDocument> pinCompose(
    EditingDocument document, {
    MediaCancellation? cancellation,
    String resolution = '1080p',
  }) async => document;
}

class _Runner extends FfmpegRunner {
  final measured = <String>[];
  bool cancelAfterRead = false;
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    final id = arguments[arguments.indexOf('-i') + 1];
    measured.add(id);
    if (cancelAfterRead) {
      await cancellation.cancel();
    }
    return id == 'voice' ? _report : '{"input_i":"-18", "input_tp":"-5"}';
  }
}

const _binary = String.fromEnvironment('FFMPEG_TEST_BIN');

class _NativeRunner extends FfmpegRunner {
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    final result = await Process.run(_binary, arguments);
    if (result.exitCode != 0) {
      throw StateError('FFmpeg failed ${result.stderr}');
    }
    return result.stderr as String;
  }
}

void main() {
  final raw = EditingDocument.empty('16:9').copyWith(clips: [_dialogue, _bed]);
  Future<EditingAutoMix> analyze(EditingDocument doc, {_Runner? runner}) =>
      analyzeEditingMix(
        _Projects(),
        doc,
        runner: runner ?? _Runner(),
        cancellation: MediaCancellation(),
      );

  test(
    'cancelled analysis neither starts another scan nor returns late measurements',
    () async {
      final runner = _Runner();
      final token = MediaCancellation();
      final cancelled = throwsA(
        isA<MediaException>().having(
          (e) => e.reason,
          'reason',
          MediaFailure.cancelled,
        ),
      );
      await token.cancel();
      await expectLater(
        analyzeEditingMix(
          _Projects(),
          raw,
          runner: runner,
          cancellation: token,
        ),
        cancelled,
      );
      expect(runner.measured, isEmpty);
      runner.cancelAfterRead = true;
      await expectLater(
        analyze(raw.copyWith(clips: [_dialogue]), runner: runner),
        cancelled,
      );
      expect(runner.measured, ['voice']);
    },
  );

  test(
    'locked tracks stay untouched and locking after a mix does not alter playback',
    () async {
      final locked = raw.copyWith(
        tracks: [
          for (final track in raw.tracks)
            track.id == 'A3' ? track.copyWith(locked: true) : track,
        ],
      );
      final before = locked.copyWith(autoMix: await analyze(locked));
      final after = locked.copyWith(autoMix: await analyze(raw));
      expect(EditingMixEnvelope(before).gainDb(_bed, 72), 0);
      expect(EditingMixEnvelope(after).gainDb(_bed, 72), -12);
      expect(
        EditingDocument.fromJson(before.toJson()).autoMix!.lockedTrackIds,
        {'A3'},
      );
    },
  );

  test(
    'measures each recording once, retaining raw keys and clip gain across save and clear',
    () async {
      final runner = _Runner();
      final doc = raw.copyWith(
        clips: [
          ...raw.clips,
          _dialogue.copyWith(id: 'repeat', startFrame: 156),
        ],
      );
      final mix = await analyze(doc, runner: runner);
      expect(mix.hasDialogue, isTrue);
      expect(mix.sources['voice']!.activeUs, [(2000000, 4000000)]);
      expect(runner.measured, ['voice', 'music']);
      final saved = doc.copyWith(autoMix: mix);
      final reloaded = EditingDocument.fromJson(
        jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>,
      );
      expect(reloaded.toJson(), saved.toJson());
      expect(reloaded.copyWith(clearAutoMix: true).toJson(), doc.toJson());
      expect(
        EditingAudioWindow(reloaded, _dialogue).gainAt(72),
        closeTo(math.pow(10, 2 / 20), 1e-8),
      );
      final music = EditingAudioWindow(reloaded, _bed);
      expect(music.gainAt(30), closeTo(math.pow(10, -5 / 20), 1e-8));
      expect(music.gainAt(72), closeTo(math.pow(10, -15 / 20), 1e-8));
      expect(music.gainAt(180), music.gainAt(72));
    },
  );

  test(
    'duck follows speech after trim, speed, move, mute and a source replacement',
    () async {
      final doc = raw.copyWith(autoMix: await analyze(raw));
      final shifted = doc.copyWith(
        clips: [_dialogue.copyWith(startFrame: 120), _bed],
      );
      final gain = EditingMixEnvelope(doc);
      expect(gain.gainDb(_bed, 48), -2);
      expect(gain.gainDb(_bed, 59), allOf(greaterThan(-12), lessThan(-2)));
      expect(gain.gainDb(_bed, 72), -12);
      expect(gain.gainDb(_bed, 84), -12);
      expect(gain.gainDb(_bed, 101), -2);
      expect(EditingMixEnvelope(shifted).gainDb(_bed, 72), -2);
      expect(EditingMixEnvelope(shifted).gainDb(_bed, 144), -12);
      final muted = doc.copyWith(
        tracks: [
          for (final t in doc.tracks)
            t.id == 'A1' ? t.copyWith(muted: true) : t,
        ],
      );
      expect(EditingMixEnvelope(muted).gainDb(_bed, 72), 0);
      final removed = doc.copyWith(clips: [_bed]);
      expect(removed.autoMix!.sources.containsKey('voice'), isFalse);
      expect(EditingMixEnvelope(removed).gainDb(_bed, 72), 0);
    },
  );

  test(
    'moving dialogue invalidates music release in a later audio block only',
    () async {
      final doc = raw.copyWith(autoMix: await analyze(raw));
      final shifted = doc.copyWith(
        clips: [_dialogue.copyWith(startFrame: 130), _bed],
      );
      final renamed = doc.copyWith(
        clips: [
          _dialogue.copyWith(name: 'Voice'),
          _bed,
        ],
        tracks: [
          for (final t in doc.tracks) t.copyWith(name: 'Track', locked: true),
        ],
      );
      String key(EditingDocument d, EditingRenderPart part) =>
          EditingRenderService.cacheKey(d, 96, 4, (854, 480), part: part);
      expect(
        key(doc, EditingRenderPart.audio),
        key(renamed, EditingRenderPart.audio),
      );
      expect(
        key(doc, EditingRenderPart.audio),
        isNot(key(shifted, EditingRenderPart.audio)),
      );
      expect(
        key(doc, EditingRenderPart.video),
        key(shifted, EditingRenderPart.video),
      );
      expect(
        key(raw, EditingRenderPart.video),
        key(doc, EditingRenderPart.video),
      );
    },
  );

  test('silence, invalid report and invalid settings are distinct', () async {
    expect(
      parseMixMeasurement(_voice, '{"input_i":"-inf","input_tp":"-inf"}'),
      isNull,
    );
    expect(() => parseMixMeasurement(_voice, ''), throwsFormatException);
    expect(
      () => EditingAutoMix.checkTargets(double.nan, 1),
      throwsFormatException,
    );
    expect(() => EditingAutoMix.checkTargets(-16, 40), throwsFormatException);
    final doc = raw.copyWith(
      clips: [_dialogue.copyWith(durationFrames: 12), _bed],
    );
    expect((await analyze(doc)).hasDialogue, isFalse);
  });

  test(
    'host FFmpeg measures LUFS and moves the real music dip with a trimmed double-speed voice',
    () async {
      final dir = await Directory.systemTemp.createTemp('reveric_mix_test_');
      final projects = _Projects(dir);
      final runner = _NativeRunner();
      final renderer = EditingRenderService(projects, runner);
      final token = MediaCancellation();
      try {
        for (final (id, signal) in [
          (
            'voice',
            'sine=frequency=400:duration=2:sample_rate=48000,adelay=2000,apad=whole_dur=6',
          ),
          ('music', 'sine=frequency=800:duration=12:sample_rate=48000'),
        ]) {
          await runner.execute(
            ['-f', 'lavfi', '-i', signal, await projects.sourcePath(id)],
            probe: false,
            cancellation: token,
          );
        }
        final mix = await analyzeEditingMix(
          projects,
          raw,
          cancellation: token,
          runner: runner,
        );
        expect(mix.hasDialogue, isTrue);
        final voice = mix.sources['voice']!;
        expect(voice.lufs, inInclusiveRange(-26.0, -18.0));
        expect(voice.peakDbtp, inInclusiveRange(-24.0, -16.0));
        expect(voice.activeUs.single.$1, closeTo(2000000, 1000));
        expect(voice.activeUs.single.$2, closeTo(4000000, 1000));
        final doc = raw.copyWith(autoMix: mix);
        final moved = doc.copyWith(
          clips: [_dialogue.copyWith(startFrame: 120), _bed],
        );
        Future<void> verify(EditingDocument d, int during, int outside) async {
          final result = await renderer.inspectAudio(
            d,
            0,
            192,
            cancellation: token,
          );
          expect(result.mix.samples, editingSampleRate * 8);
          final music = result.clips.singleWhere((c) => c['clip_id'] == 'm');
          final windows = music['windows'] as List;
          double rms(int index) => windows[index]['rms_dbfs'] as double;
          expect(rms(during) - rms(outside), closeTo(-10, .1));
          final preview = await renderer.previewAudio(
            d,
            0,
            192,
            cancellation: token,
          );
          expect(preview.length, 8 * 24000 * 4);
        }

        await verify(doc, 72, 144);
        await verify(moved, 144, 72);
      } finally {
        await renderer.dispose();
        await dir.delete(recursive: true);
      }
    },
    skip: _binary.isEmpty
        ? 'Set FFMPEG_TEST_BIN for native mix checks.'
        : false,
  );
}
