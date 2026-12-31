// 职责: 验证剪辑逐帧求值、跨块转场、音频包络与缓存依赖。
// 关联文件:
//   lib/shared/services/editing/timeline_evaluator.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/editing/compose_bridge.dart
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/editing/transitions.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/editing/compose_bridge.dart';
import 'package:reveric/shared/services/editing/compose_sources.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/editing/timeline_evaluator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import '../../../helpers/fjs_library.dart';

class _Projects extends Fake implements EditingService {}

class _Scripts extends Fake implements EditingScripts {
  @override
  Future<EditingScript> read(EditingComposeRef ref) async => EditingScript(
    ref.composeId,
    1,
    'source',
    '''
    compose({config:{width:320,height:180,fps:48,durationFrames:48},
      renderFrame(ctx){ctx.fillRect([ctx.frame,0,1,1],'#fff');}});
    ''',
    const ComposeConfig(
      width: 320,
      height: 180,
      fps: 48,
      durationFrames: 48,
      sources: {},
    ),
    false,
  );
}

EditingDocument _fixture(
  String mode, {
  bool crossfade = true,
  String type = 'fade',
}) {
  final overlap = mode == 'overlap';
  final freeze = mode == 'freeze';
  return EditingDocument.empty('16:9', fps: 48).copyWith(
    clips: [
      for (final incoming in [false, true])
        EditingClip(
          id: incoming ? 'b' : 'a',
          trackId: 'V1',
          startFrame: incoming ? (overlap ? 112 : 120) : 0,
          durationFrames: 120,
          content: EditingVideoContent(
            source: EditingSource(
              assetId: incoming ? 'right' : 'left',
              mediaType: 'video',
              durationUs: freeze ? 2500000 : 4000000,
              hasAudio: true,
            ),
            sourceInUs: incoming && !freeze ? 500000 : 0,
          ),
        ),
    ],
    transitions: [
      EditingTransition(
        id: 'cross',
        trackId: 'V1',
        fromClipId: 'a',
        toClipId: 'b',
        type: type,
        durationFrames: 8,
        timeMode: mode,
        audioCrossfade: crossfade,
        params: switch (type) {
          'mask' => {'mask': 'M0 0L10 0L10 10Z'},
          'dipColor' => {'color': '#f00'},
          _ => const {},
        },
      ),
    ],
  )..validate();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initFjsForTest);
  late EditingComposeBridge bridge;
  setUp(() async {
    bridge = await EditingComposeBridge.open(
      EditingDocument.empty('16:9', fps: 48),
      _Projects(),
      FfmpegRunner(),
      Directory.systemTemp,
      MediaCancellation(),
      {},
    );
  });
  tearDown(() async => bridge.dispose());
  EditingTimelineEvaluator evaluator(EditingDocument doc) =>
      EditingTimelineEvaluator(doc, bridge, (_) async => (1920, 1080));
  Future<ComposeFramePlan> frame(EditingTimelineEvaluator e, int frame) =>
      e.evaluate(frame, (_, _) => true);

  test(
    'subject alpha and source sample the same trimmed time and crop with different resolutions',
    () async {
      const subject = EditingSubject('track', 'cutout', 'mask', null);
      const video = EditingVideoContent(
        source: EditingSource(
          assetId: 'src',
          mediaType: 'video',
          durationUs: 5000000,
        ),
        speed: 2,
        sourceInUs: 250000,
        transform: EditingTransform(crop: [.25, 0, .75, 1]),
        subject: subject,
      );
      final doc = EditingDocument.empty('16:9').copyWith(
        clips: [
          const EditingClip(
            id: 'clip',
            trackId: 'V1',
            startFrame: 0,
            durationFrames: 24,
            content: video,
          ),
        ],
      );
      final copy = EditingDocument.fromJson(doc.toJson());
      final plan = await frame(
        EditingTimelineEvaluator(
          copy,
          bridge,
          (id) async => id == 'mask' ? (512, 512) : (1920, 1080),
        ),
        12,
      );
      final draws = plan.ops.where((op) => op['op'] == 'drawVideo').toList();
      expect(draws.map((d) => d['source']), ['src', 'mask']);
      expect(draws.map((d) => d['timeSec']), [1.25, 1.25]);
      expect(draws.last['srcRect'], [128, 0, 256, 512]);
      expect(draws.last['dstRect'], draws.first['dstRect']);
      expect(plan.ops.any((o) => o['blendMode'] == 'dstIn'), isTrue);
      expect(
        video
            .copyWith(
              source: const EditingSource(
                assetId: 'new',
                mediaType: 'video',
                durationUs: 5000000,
              ),
            )
            .subject,
        isNull,
      );
    },
  );

  test(
    'half-speed 48fps Compose source preserves each frame in a 24fps edit',
    () async {
      final doc = EditingDocument.empty('16:9').copyWith(
        clips: const [
          EditingClip(
            id: 'script',
            trackId: 'V1',
            startFrame: 0,
            durationFrames: 24,
            content: EditingVideoContent(
              source: EditingSource(
                assetId: 'source',
                mediaType: 'compose',
                durationUs: 1000000,
              ),
              compose: EditingComposeRef(composeId: 'source', revision: 1),
              speed: .5,
              sourceInUs: 20833,
            ),
          ),
        ],
      )..validate();
      final live = await EditingComposeBridge.open(
        doc,
        _Projects(),
        FfmpegRunner(),
        Directory.systemTemp,
        MediaCancellation(),
        {},
        scripts: _Scripts(),
      );
      addTearDown(live.dispose);
      final e = EditingTimelineEvaluator(
        doc,
        live,
        (_) async => throw StateError('Unexpected media'),
      );
      for (final n in [0, 1, 2, 11, 12, 23]) {
        final plan = await frame(e, n);
        final draw = plan.ops.firstWhere((o) => o['op'] == 'drawRect');
        expect(draw['rect'][0], n + 1);
        expect(plan.ops.where((o) => o['op'] == 'saveLayer'), hasLength(1));
      }
    },
  );

  test('spring tracks, text and transitions match editing keyframes', () async {
    final session = await ComposeJsSession.open(r"""
      const sample = std.motion.tracks({x:[[0,0],[1,1]]},
        {durationInFrames:101, easing:'spring'});
      const curve = keyframes([[0,0],[100,1]], {easing:'spring'});
      compose({config:{width:320,height:180,fps:24,durationFrames:101},
        renderFrame(ctx,f){
          const draw = (c,p) => c.fillRect([sample(f).x,p,1+curve(f),1],'#fff');
          std.transition(ctx,{progress:f/100,easing:'spring',from:draw,to:draw});
          std.text.animated(ctx,'A',{durationInFrames:101,enter:{easing:'spring',blur:[0,1]}});
        }});
    """);
    addTearDown(session.close);
    final plans = await session.evaluateFrames([0, 5, 10, 20, 30, 60, 99, 100]);
    for (final plan in plans) {
      final expected = EditingKeyframe.ease('spring', plan.frame / 100);
      final rect = plan.ops.firstWhere((o) => o['op'] == 'drawRect')['rect'];
      final text = plan.ops.singleWhere((o) => o['op'] == 'drawText');
      expect(rect[2], closeTo(1 + expected, 1e-10));
      expect(text['opacity'], closeTo(expected.clamp(0, 1), 1e-10));
      expect(text['blur'], closeTo(expected, 1e-10));
      expect(
        rect[0],
        closeTo(expected, 1e-10),
        reason: 'track at ${plan.frame}',
      );
      expect(
        rect[1],
        closeTo(expected.clamp(0, 1), 1e-10),
        reason: 'transition at ${plan.frame}',
      );
    }
  });

  test('every transition shader mode has a unique matching GLSL branch', () {
    final glsl = File('shaders/compose/transition.frag').readAsStringSync();
    final modes = {
      for (final e in transitionPresets.entries)
        if (e.value.shaderMode case final int mode) e.key: mode,
    };
    expect(modes.values.toSet(), hasLength(modes.length));
    final constants = RegExp(r'const float mode_(\w+)\s*=\s*(\d+)\.0;');
    expect({
      for (final match in constants.allMatches(glsl))
        match[1]!: int.parse(match[2]!),
    }, modes);
    final branches = RegExp(r'uMode\s*==\s*mode_(\w+)');
    expect(
      branches.allMatches(glsl).map((m) => m[1]),
      unorderedEquals(modes.keys),
    );
  });

  test(
    'all built-in presets reuse the same scene endpoints and balance layers',
    () async {
      for (final type in EditingTransition.types.where((t) => t != 'compose')) {
        final e = evaluator(_fixture('handles', type: type));
        for (final f in [116, 119, 123]) {
          final plan = await frame(e, f);
          final sources = collectFrameMediaRequests([plan]);
          if (f == 116 || f == 123) {
            expect(sources.keys, [f == 116 ? 'left' : 'right'], reason: type);
          } else {
            final modes = {
              for (final op in plan.ops)
                if (op['effects'] case final List effects)
                  for (final effect in effects)
                    if (effect['type'] == 'sceneTransition') effect['mode'],
            };
            expect(modes, <int>{
              ?transitionPresets[type]!.shaderMode,
            }, reason: type);
          }
          var depth = 0;
          for (final op in plan.ops) {
            if (op['op'] == 'save' || op['op'] == 'saveLayer') {
              depth++;
            }
            if (op['op'] == 'restore') {
              depth--;
            }
            expect(depth, greaterThanOrEqualTo(0), reason: type);
            expect(op, isNot(contains('editingInput')));
          }
          expect(depth, 0, reason: type);
        }
      }
    },
  );
  test(
    'editing windows select correct handles and freeze at source bounds',
    () async {
      for (final mode in ['freeze', 'handles', 'overlap']) {
        final e = evaluator(_fixture(mode));
        final boundary = mode == 'overlap' ? 116 : 120;
        final first = await frame(e, boundary - 1);
        await frame(e, boundary + 3);
        final same = await frame(e, boundary - 1);
        expect(first.hasSameDrawingAs(same), isTrue);
        final before = collectFrameMediaRequests([first]);
        final after = collectFrameMediaRequests([await frame(e, boundary)]);
        expect(before['right']!.single, switch (mode) {
          'freeze' => 0,
          'handles' => closeTo(.5 - 1 / 48, .000001),
          _ => closeTo(.5 + 3 / 48, .000001),
        });
        expect(
          after['left']!.single,
          closeTo((mode == 'freeze' ? 119 : boundary) / 48, .000001),
        );
      }
    },
  );

  test('overlapping sound uses a hard midpoint cut or equal-power handles', () {
    final doc = _fixture('handles');
    final a = EditingAudioWindow(doc, doc.clips.first);
    final b = EditingAudioWindow(doc, doc.clips.last);
    expect((a.end, b.first), (124, 116));
    for (var f = 116; f <= 124; f++) {
      expect(
        math.pow(a.gainAt(f), 2) + math.pow(b.gainAt(f), 2),
        closeTo(1, 1e-10),
      );
    }
    final hard = _fixture('overlap', crossfade: false);
    expect(EditingAudioWindow(hard, hard.clips.first).end, 116);
    expect(EditingAudioWindow(hard, hard.clips.last).first, 116);
    final frozen = _fixture('freeze');
    expect(EditingAudioWindow(frozen, frozen.clips.first).end, 120);
    expect(EditingAudioWindow(frozen, frozen.clips.last).first, 120);
  });
  test(
    'cache includes neighbors and only script dependencies touching this block',
    () {
      final original = _fixture('handles');
      final doc = original.copyWith(
        effects: const [
          EditingRangeEffect(
            id: 'fx',
            startFrame: 40,
            durationFrames: 40,
            compose: EditingComposeRef(composeId: 'test', revision: 2),
          ),
        ],
      );
      String key(int start, int count, String source, String script) =>
          EditingRenderService.cacheKey(
            doc,
            start,
            count,
            (854, 480),
            part: EditingRenderPart.video,
            sourceFingerprints: {'left': source, 'compose:test.2': script},
          );
      expect(key(120, 4, '1', 'a'), isNot(key(120, 4, '2', 'a')));
      expect(key(124, 4, '1', 'a'), key(124, 4, '2', 'a'));
      expect(key(40, 1, '1', 'a'), isNot(key(40, 1, '1', 'b')));
      expect(key(80, 1, '1', 'a'), key(80, 1, '1', 'b'));
    },
  );

  test('animated text preserves highlights inside words and lines', () async {
    for (final split in ['word', 'line']) {
      final doc = EditingDocument.empty('16:9').copyWith(
        clips: [
          EditingClip(
            id: 'text',
            trackId: 'T1',
            startFrame: 0,
            durationFrames: 24,
            content: EditingTextContent(
              text: 'Hello World',
              appearance: {
                'keywords': ['ell', 'orl'],
                'animation': {'type': 'fade', 'split': split},
              },
            ),
          ),
        ],
      )..validate();
      final plan = await frame(evaluator(doc), 12);
      final spans = plan.ops
          .where((op) => op['op'] == 'drawText')
          .expand((op) => (op['spans'] as List).cast<Map>());
      expect(spans.where((s) => s['color'] != null).map((s) => s['text']), [
        'ell',
        'orl',
      ]);
    }
  });

  test(
    '48 fps motion, crop, grading and animated text use one logical canvas',
    () async {
      final doc = EditingDocument.empty('9:16', fps: 48).copyWith(
        clips: const [
          EditingClip(
            id: 'video',
            trackId: 'V1',
            startFrame: 0,
            durationFrames: 48,
            content: EditingVideoContent(
              source: EditingSource(
                assetId: 'v',
                mediaType: 'video',
                durationUs: 1000000,
              ),
              transform: EditingTransform(
                crop: [.25, 0, .75, 1],
                flipX: true,
                rotationDeg: 90,
              ),
            ),
            keyframes: {
              'scale': [
                EditingKeyframe(frame: 0, value: 1),
                EditingKeyframe(frame: 24, value: 3),
              ],
            },
            colorGrade: {'saturation': 0, 'grain': .2},
          ),
          EditingClip(
            id: 'text',
            trackId: 'T1',
            startFrame: 0,
            durationFrames: 48,
            content: EditingTextContent(
              text: '测试📷',
              appearance: {
                'keywords': ['测试'],
                'background_color': '#000',
                'animation': {'type': 'typewriter', 'stagger_frames': 6},
              },
            ),
          ),
        ],
      )..validate();
      final e = evaluator(doc);
      final plan = await frame(e, 12);
      Map<String, dynamic> op(String kind) =>
          plan.ops.firstWhere((o) => o['op'] == kind);
      expect(e.size, (1080, 1920));
      expect(op('drawVideo')['timeSec'], .25);
      expect(op('drawVideo')['srcRect'], [480, 0, 960, 1080]);
      expect(op('scale')['sx'], -2);
      expect(op('rotate')['angle'], closeTo(math.pi / 2, 1e-9));
      expect(op('drawShader')['shader'], 'noise');
      expect(op('drawRRect')['color'], '#000');
      expect(
        plan.ops
            .where((o) => o['op'] == 'drawText')
            .map((o) => o['text'])
            .join(),
        '测试📷',
      );
      expect(EditingRenderService.srt(doc), contains('00:00:01,000'));
    },
  );
}
