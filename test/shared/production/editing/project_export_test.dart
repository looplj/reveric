// 职责: 校验剪辑工程交付的帧时间、独立轨道、可编辑字幕、素材去重和写入保护。
// 关联文件:
//   lib/shared/services/editing/project_export.dart
//   lib/shared/services/editing/project_formats.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/editing/project_export.dart';
import 'package:reveric/shared/services/editing/auto_mix.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:xml/xml.dart';

class _Library extends Fake implements MediaLibraryService {
  _Library(this.path);
  final String path;
  @override
  String resolvePath(String stored) => path;
  @override
  Future<MediaInfo> probePath(String stored) async => const MediaInfo(
    duration: Duration(seconds: 5),
    hasAudio: true,
    hasVideo: true,
    width: 640,
    height: 360,
  );
}

class _Projects extends Fake implements EditingService {
  _Projects(String path) : library = _Library(path);
  @override
  final MediaLibraryService library;
  @override
  Future<String> sourcePath(String assetId) async => 'clip.mp4';
}

class _Renderer extends Fake implements EditingRenderService {
  _Renderer(String path) : projects = _Projects(path);
  @override
  final EditingService projects;
}

const _video = EditingSource(
  assetId: 'a',
  mediaType: 'video',
  durationUs: 5000000,
  hasAudio: true,
);
final _document = EditingDocument.empty('16:9').copyWith(
  clips: const [
    EditingClip(
      id: 'first',
      trackId: 'V1',
      startFrame: 0,
      durationFrames: 1,
      content: EditingVideoContent(source: _video, audioDetached: true),
    ),
    EditingClip(
      id: 'second',
      trackId: 'V1',
      startFrame: 1,
      durationFrames: 1,
      content: EditingVideoContent(source: _video, sourceInUs: 500000),
    ),
    EditingClip(
      id: 'voice',
      trackId: 'A1',
      startFrame: 0,
      durationFrames: 2,
      content: EditingAudioContent(source: _video, sourceInUs: 250000),
    ),
    EditingClip(
      id: 'caption',
      trackId: 'T1',
      startFrame: 1,
      durationFrames: 1,
      content: EditingTextContent(text: '雨 & 夜'),
    ),
  ],
);

void main() {
  late Directory temp;
  late Directory output;
  late _Renderer renderer;
  late MediaCancellation token;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('reveric_project_test_');
    output = Directory(p.join(temp.path, 'project'));
    final source = await File(
      p.join(temp.path, 'video.mp4'),
    ).writeAsString('unchanged');
    renderer = _Renderer(source.path);
    token = MediaCancellation();
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  Future<Map<String, dynamic>> export(String format, {EditingDocument? doc}) =>
      EditingProjectExportOrchestrator().export(
        document: doc ?? _document,
        renderer: renderer,
        directory: output,
        title: 'A&B',
        format: format,
        cancellation: token,
        progress: (_, _) {},
      );
  Future<String> read(String name) =>
      File(p.join(output.path, name)).readAsString();

  for (final format in ['jianying', 'capcut']) {
    test(
      '$format keeps one file, exact adjoining cuts, editable subtitles and detached audio',
      () async {
        final report = await export(format);
        final doc = jsonDecode(await read(report['project_file'] as String));
        expect(doc['duration'], 83333);
        final clips = doc['tracks'][0]['segments'];
        expect(clips[0]['target_timerange']['duration'], 41667);
        expect(clips[1]['target_timerange'], {
          'start': 41667,
          'duration': 41666,
        });
        expect(clips[1]['source_timerange']['start'], 500000);
        expect(clips[0]['volume'], 0);
        expect(clips[1]['volume'], 1);
        expect(doc['materials']['audios'], hasLength(1));
        final text = doc['materials']['texts'][0];
        expect(text['type'], 'subtitle');
        expect(jsonDecode(text['content'])['text'], '雨 & 夜');
        expect(
          jsonDecode(
            await read('draft_meta_info.json'),
          )['draft_materials'][0]['value'],
          hasLength(1),
        );
        expect(await read('media/source-1.mp4'), 'unchanged');
        expect(report['editable_clips'], 4);
        await expectLater(export(format), throwsA(isA<FileSystemException>()));
        expect(await read('media/source-1.mp4'), 'unchanged');
      },
    );
  }

  test(
    'XML escapes titles and writes only the attached audio and the separate voice',
    () async {
      await export('xml');
      final xml = XmlDocument.parse(await read('timeline.xml'));
      expect(
        xml.findAllElements('sequence').single.getElement('name')!.innerText,
        'A&B',
      );
      expect(xml.findAllElements('clipitem'), hasLength(4));
      expect(
        await read('text-1.srt'),
        contains('00:00:00,042 --> 00:00:00,083'),
      );
    },
  );
  test('OTIO keeps source clock and empty gaps', () async {
    await export('otio');
    final doc = jsonDecode(await read('timeline.otio'));
    final rows = doc['tracks']['children'];
    expect(rows[0]['children'][1]['source_range']['start_time']['value'], 12);
    expect(rows[1]['children'][0]['OTIO_SCHEMA'], 'Gap.1');
    expect(
      rows[1]['children'][1]['media_references']['DEFAULT_MEDIA']['target_url'],
      'media/source-1.mp4',
    );
  });

  test('cancelled project does not publish files', () async {
    await token.cancel();
    await expectLater(export('jianying'), throwsA(isA<MediaException>()));
    expect(await output.exists(), isFalse);
  });
  test(
    'plan identifies source snapshots and effects requiring the rendered film',
    () {
      final doc = _document.copyWith(
        colorGrade: {'grain': .1},
        clips: [
          _document.clips.first.copyWith(
            origin: const EditingOrigin(
              type: 'timeline',
              id: 'child',
              revision: 3,
            ),
          ),
          ..._document.clips.skip(1),
        ],
      );
      final plan = EditingProjectPlan(doc, 'jianying');
      expect(plan.needsReference, isTrue);
      expect(plan.rendered, {'first'});
      expect(plan.editable, 3);
    },
  );

  test(
    'Final Cut keeps relative media, rational offsets and detached sound',
    () async {
      await export('fcpxml');
      final doc = XmlDocument.parse(await read('timeline.fcpxml'));
      final clips = doc.findAllElements('asset-clip').toList();
      expect(clips, hasLength(3));
      expect(clips.first.getAttribute('srcEnable'), 'video');
      expect(clips[1].getAttribute('offset'), '1/24s');
      expect(clips[2].getAttribute('srcEnable'), 'audio');
      expect(
        doc.findAllElements('media-rep').single.getAttribute('src'),
        './media/source-1.mp4',
      );
    },
  );

  test(
    'draft folds ducking into editable volume keys on the source clock',
    () async {
      final doc = _document.copyWith(
        autoMix: EditingAutoMix(
          targetLufs: -16,
          duckDb: 10,
          hasDialogue: true,
          sources: [
            MeasuredAudio(
              assetId: 'a',
              lufs: -20,
              peakDbtp: -12,
              activeUs: [(250000, 340000)],
            ),
          ],
        ),
        clips: [
          ..._document.clips,
          const EditingClip(
            id: 'music',
            trackId: 'A3',
            startFrame: 0,
            durationFrames: 48,
            keyframes: {
              'gain_db': [EditingKeyframe(frame: 30, value: 0)],
            },
            content: EditingAudioContent(source: _video, sourceInUs: 1000000),
          ),
        ],
      );
      final report = await export('jianying', doc: doc);
      final draft = jsonDecode(await read(report['project_file'] as String));
      final track = draft['tracks'].last;
      final keys = track['segments'][0]['common_keyframes'].single;
      expect(keys['property_type'], 'KFTypeVolume');
      expect(keys['keyframe_list'].first['time_offset'], 1000000);
      expect(
        keys['keyframe_list'].first['values'].first,
        closeTo(.31623, .0001),
      );
      expect(keys['keyframe_list'].last['values'].first, 1);
      final curve = keys['keyframe_list'] as List;
      expect(curve.length, lessThan(16));
      final mix = EditingMixEnvelope(doc);
      final music = doc.clips.last;
      expect(
        curve.map((k) => k['time_offset']),
        contains(music.media!.sourceUsAt(30, doc.fps)),
      );
      for (var frame = 0; frame < music.durationFrames; frame++) {
        final time = music.media!.sourceUsAt(frame, doc.fps);
        final a = curve.lastWhere((k) => k['time_offset'] <= time);
        final b = curve.firstWhere((k) => k['time_offset'] >= time);
        final t = a == b
            ? 0.0
            : (time - a['time_offset']) / (b['time_offset'] - a['time_offset']);
        final value = a['values'].first * (1 - t) + b['values'].first * t;
        expect(
          20 * math.log(value) / math.ln10,
          closeTo(mix.gainDb(music, frame), .1001),
        );
      }
    },
  );
  test(
    'source failure keeps the destination unpublished and clears the staging copy',
    () async {
      await File(p.join(temp.path, 'video.mp4')).writeAsBytes([]);
      await expectLater(export('otio'), throwsA(isA<MediaException>()));
      expect(await output.exists(), isFalse);
      expect(await temp.list().length, 1);
    },
  );
}
