// 职责: 验证代码合成引擎的 Layer 1 正交原语、Layer 2 JS 标准库、SVG 路径解析、脚本版本库、音频合成与重拍检测。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/svg_path_parser.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/compose/spec.dart
//   lib/shared/services/production/audio_inspection.dart
// 遵循的 Rules: .agents/rules/testing.md

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase;
import 'package:flutter_test/flutter_test.dart';
import '../../../helpers/fjs_library.dart';
import 'package:reveric/shared/services/compose/audio_mixer.dart';
import 'package:reveric/shared/services/compose/beat.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/library.dart';
import 'package:reveric/shared/services/compose/spec.dart';
import 'package:reveric/shared/services/compose/svg_path_parser.dart';
import 'package:reveric/shared/services/compose/text_layout.dart';
import 'package:reveric/shared/services/production/audio_inspection.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fjsLibPath = findNativeFjsLibrary();
  setUpAll(() async {
    if (fjsLibPath != null) {
      await initFjsForTest();
    }
  });

  group('composeSpec', () {
    test(
      'returns core and topic documentation including stdlib and rejects unknown topic',
      () {
        final core = composeSpec(null);
        expect(core['ok'], isTrue);
        expect(core['topic'], 'core');
        expect((core['spec'] as String), contains('compose({'));

        for (final topic in const [
          'drawing',
          'stdlib',
          'motion',
          'shaders',
          'mesh',
          'audio',
          'examples',
        ]) {
          final doc = composeSpec(topic);
          expect(doc['ok'], isTrue);
          expect((doc['spec'] as String).isNotEmpty, isTrue);
        }

        expect(() => composeSpec('nonexistent'), throwsFormatException);
      },
    );
  });

  group('SVG path parser & trimComposePath', () {
    test('parses SVG path commands and trims path length proportionally', () {
      final linePath = parseComposePath('M 0 0 L 100 0 l 0 100 H 0 Z');
      final fullLen = linePath.computeMetrics().fold<double>(
        0,
        (sum, m) => sum + m.length,
      );
      expect(fullLen, closeTo(400.0, 0.5));

      final halfPath = trimComposePath(linePath, 0.0, 0.5);
      final halfLen = halfPath.computeMetrics().fold<double>(
        0,
        (sum, m) => sum + m.length,
      );
      expect(halfLen, closeTo(200.0, 1.0));

      final arcPath = parseComposePath('M 100,0 A 100,100 0 1 1 100,200');
      final arcLen = arcPath.computeMetrics().fold<double>(
        0,
        (sum, m) => sum + m.length,
      );
      expect(arcLen, closeTo(math.pi * 100, 2.0));
    });
  });

  group('ComposeJsSession — Layer 1 primitives & Layer 2 stdlib', () {
    test('spec lists every callable exposed under std and gpu', () async {
      final topics = composeSpec(null)['available_topics'] as List<String>;
      final docs = topics.map((topic) => composeSpec(topic)['spec']).join('\n');
      final documented = RegExp(
        r'\b(?:std|gpu)(?:\.\w+)+(?=\()',
      ).allMatches(docs).map((match) => match[0]!).toSet();
      final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:24,durationFrames:1},
          renderFrame(ctx) {
            function list(prefix, group) {
              for (const [key, value] of Object.entries(group)) {
                const name = prefix + '.' + key;
                if (typeof value === 'function') { ctx.drawText(name, {x:0,y:0}); }
                else { list(name, value); }
              }
            }
            list('std', std);
            list('gpu', gpu);
          }
        });
      """);
      addTearDown(session.close);
      final frame = (await session.evaluateFrames([0])).single;
      expect(frame.ops.map((op) => op['text']), unorderedEquals(documented));
    });

    test(
      'evaluates splines, Layer 1 ops, std.* components, Sequence, spring and audio',
      () async {
        const script = r'''
        const cam = pchip([[0, 100], [10, 200], [20, 200], [30, 50]]);
        const speed = hermiteSpline([[0, 0, 1], [10, 15, 2]]);
        const smooth = cubicSpline([[0, 10], [5, 20], [10, 15]]);
        const sparks = std.motion.emitter({kind:'line',burst:24,lifeSec:1,seed:7});
        compose({
          config: {
            width: 1080,
            height: 1920,
            fps: 48,
            durationFrames: 48,
            sources: {
              film: { path: "film.mp4" },
            },
          },
          renderFrame(ctx, frame, t) {
            std.fx.ambientBg(ctx, { grain: 0.004 });
            ctx.drawVideo("film", speed(frame) / 24, {
              srcRect: [cam(frame), 0, 600, 1080],
              dstRect: [0, 0, 1080, 1920],
              effects: [
                { type: "colorGrade", sCurve: 0.02, sharpen: 0.14 },
                { type: "radialBlur", center: [0.5, 0.5], strength: 0.08 },
              ],
            });
            ctx.sequence(5, 20, function (ctx, lf, _lt, progress) {
              const s = spring({ frame: lf, fps: 48, from: 0.5, to: 1.0 });
              ctx.scale(s, s, 540, 960);
              ctx.save();
              ctx.translate(smooth(Math.min(frame, 10)), 0);
              ctx.clipPath('M0 0 L1080 0 L1080 820 L0 1080 Z');
              ctx.drawText("姿势要帅", {x:540, y:945, fontSize:164, anchorX:0.5, anchorY:0.5});
              ctx.restore();
              ctx.drawShader('beamGlint', {blendMode:'plus',params:{glintX:t,strength:1,cut:0.5}});
              sparks(ctx);
              std.chart.progressRing(ctx, 200, 200, 80, progress, { label: "50%" });
              std.fx.cardFlip3D(ctx, 540, 500, progress,
                function () { ctx.fillRRect([400, 400, 280, 200], 16, "#2244FF"); },
                function () { ctx.fillRRect([400, 400, 280, 200], 16, "#FF4488"); }
              );
              std.chart.bar(ctx, [100, 1400, 880, 300], [
                { label: "A", value: 40 },
                { label: "B", value: 90 },
              ], progress, { stagger: 0.15 });
              std.text.karaoke(ctx, "代码驱动视频合成", progress, { x: 540, y: 1200 });
            });
            ctx.drawText([
              { text: "Reveric ", color: "#FFFFFF", weight: 800 },
              { text: "Compose", color: "#56B4FF", italic: true },
            ], { x: 100, y: 100, fontSize: 54, maxWidth: 800 });
            ctx.saveLayer({
              blendMode: "srcOver",
              colorMatrix: colorMatrix.saturate(1.2),
              effects: [{ type: "bloomGlow", threshold: 0.65, intensity: 0.7 }],
            });
            ctx.drawVertices({
              mode: "triangles",
              positions: [0, 0, 100, 0, 50, 100],
              colors: ["#FF0000", "#00FF00", "#0000FF"],
            });
            ctx.restore();
          },
          renderAudio(audio) {
            audio.addTap(0.1, { gain: 0.2, pitchHz: 520 });
            audio.addSubImpact(0.5, { gain: 0.35, freqHz: 54 });
            audio.setLimiter({ drive: 1.2, ceiling: 0.95 });
          },
        });
      ''';

        final session = await ComposeJsSession.open(script);
        try {
          expect(session.config.width, 1080);
          expect(session.config.height, 1920);
          expect(session.config.fps, 48);
          expect(session.config.durationFrames, 48);
          expect(session.config.sources['film']?.path, 'film.mp4');

          final plans = await session.evaluateFrames([0, 5, 10]);
          expect(plans.length, 3);

          // Frame 0 is outside Sequence(5, 20): only ambientBg (drawShader), drawVideo, rich drawText, saveLayer/drawVertices/restore
          expect(plans[0].ops.map((o) => o['op']), [
            'drawShader',
            'drawVideo',
            'drawText',
            'saveLayer',
            'drawVertices',
            'restore',
          ]);

          // Frame 10 is inside Sequence(5, 20): std.* expands purely to Layer 1 ops (clipPath, drawText, drawShader, drawParticles, drawPath, transform, etc.)
          final ops10 = plans[2].ops.map((o) => o['op']).toSet();
          expect(
            ops10,
            containsAll([
              'drawShader',
              'drawVideo',
              'scale',
              'translate',
              'clipPath',
              'drawText',
              'drawParticles',
              'drawPath',
              'transform',
              'drawRRect',
              'clipRect',
              'saveLayer',
              'drawVertices',
            ]),
          );
          final sparks = plans[2].ops.singleWhere(
            (o) => o['op'] == 'drawParticles',
          );
          expect(sparks['kind'], 'line');
          expect(sparks['stride'], 8);
          expect(sparks['items'], isA<Float32List>());
          expect(plans[0].ops.first['shader'], 'proceduralBg');
          expect(plans[2].ops.map((o) => o['shader']), contains('beamGlint'));

          // Monotone PCHIP flat plateau stays bounded
          final src0 = plans[0].ops[1]['srcRect'] as List;
          final src10 = plans[2].ops[1]['srcRect'] as List;
          expect((src0[0] as num).toDouble(), closeTo(100, 1e-6));
          expect((src10[0] as num).toDouble(), closeTo(200, 1e-6));

          final requests = collectFrameMediaRequests(plans);
          expect(requests.keys, ['film']);
          expect(requests['film']!.length, 3);

          final audio = await session.evaluateAudio();
          expect(audio.events.length, 2);
          expect(audio.limiterDrive, closeTo(1.2, 1e-6));
          expect(audio.limiterCeiling, closeTo(0.95, 1e-6));
        } finally {
          await session.close();
        }
      },
    );

    test(
      'spring physics and interpolate helpers behave deterministically across damping regimes',
      () async {
        const script = r'''
        compose({
          config: { width: 320, height: 320, fps: 48, durationFrames: 96 },
          renderFrame(ctx, frame) {
            const under = spring({ frame: frame, fps: 48, from: 0, to: 100, config: { mass: 1, stiffness: 200, damping: 12 } });
            const crit = spring({ frame: frame, fps: 48, from: 0, to: 100, config: { mass: 1, stiffness: 100, damping: 20 } });
            const over = spring({ frame: frame, fps: 48, from: 0, to: 100, config: { mass: 1, stiffness: 100, damping: 40 } });
            const clamped = interpolate(frame, [10, 30], [0, 200], { extrapolate: 'clamp', easing: easeOutCubic });
            ctx.fillRect([under, crit, Math.max(1, over), Math.max(1, clamped)], "#FFFFFF");
          },
        });
      ''';
        final session = await ComposeJsSession.open(script);
        try {
          final plans = await session.evaluateFrames([0, 15, 95]);
          final r0 = plans[0].ops.first['rect'] as List;
          final r15 = plans[1].ops.first['rect'] as List;
          final r95 = plans[2].ops.first['rect'] as List;
          expect((r0[0] as num).toDouble(), closeTo(0, 1e-6));
          expect((r95[0] as num).toDouble(), closeTo(100, 1.0));
          expect((r95[1] as num).toDouble(), closeTo(100, 1.0));
          expect((r95[2] as num).toDouble(), closeTo(100, 5.0));
          expect(
            (r0[3] as num).toDouble(),
            closeTo(1, 1e-6),
          ); // clamped at 0 -> max(1, 0)
          expect((r15[3] as num).toDouble(), greaterThan(50));
          expect((r95[3] as num).toDouble(), closeTo(200, 1e-6));
        } finally {
          await session.close();
        }
      },
    );

    test(
      'measures once per style and uses declared source geometry with group transforms',
      () async {
        final session = await ComposeJsSession.open(r"""
        const width = keyframes([[0,100],[1,200]],{easing:'smooth'});
        const ramp = timeMap([[0,0],[.5,.25],[1,1]],{interpolation:'pchip'});
        compose({
          config:{width:320,height:320,fps:24,durationFrames:48,
            sources:{phone:{path:'in.mp4'}}},
          renderFrame(c,f,t){
            const box = c.layoutText("AB", {fontSize:28, align:"center"});
            const crop = c.source('phone').at(ramp.at(t)).crop(0,0,160,80);
            c.cached('bg', () => c.clear('#222'));
            c.layer({position:[160,160],anchor:[10,10],scale:1.5,rotation:.2,
              inverseMask:'M0 0L5 0L5 5Z',blur:2,opacity:.8}, () => {
              c.draw(crop,{width:c.keyframes(width)});
              c.drawText('AB',{x:box.caretAt(1)[0],y:box.boundsOf(0,2)[3]});
            });
            c.timeline([{durationInFrames:6, draw:()=>c.clear('#000')},
              {durationInFrames:7,draw:(c,i,local,p)=>c.translate(i,p)}]);
            c.stagger(12,[{durationInFrames:5,draw:()=>c.scale(2)},
              {durationInFrames:2,draw:()=>c.scale(3)}]);
          },
          renderAudio(a) {a.addClip('phone',{timeMap:ramp});}
        });
      """);
        addTearDown(session.close);
        var probes = 0;
        session.sourceMetadataLoader = (key) async {
          expect(key, 'phone');
          probes++;
          return {
            'width': 320,
            'height': 160,
            'duration': 1,
            'fps': 24,
            'isImage': false,
          };
        };
        final plans = await session.evaluateFrames([6, 12, 24]);
        expect(probes, 1);
        final ops = plans[1].ops;
        final video = ops.singleWhere((op) => op['op'] == 'drawVideo');
        expect(video['timeSec'], .25);
        expect(video['srcRect'], [0, 0, 160, 80]);
        expect(video['dstRect'], [85, 122.5, 150, 75]);
        expect(
          ops.singleWhere((op) => op['op'] == 'drawText')['x'],
          greaterThan(0),
        );
        expect(
          ops
              .where((op) => op['op'] == 'save' || op['op'] == 'saveLayer')
              .length,
          ops.where((op) => op['op'] == 'restore').length,
        );
        expect(ops.any((op) => op['blendMode'] == 'dstOut'), isTrue);
        expect(ops.any((op) => op['op'] == 'scale' && op['sx'] == 3), isTrue);
        expect(
          ops.any(
            (op) => op['op'] == 'translate' && op['dx'] == 6 && op['dy'] == 1,
          ),
          isTrue,
        );
        expect(
          (await session.evaluateAudio())
              .events
              .single['timeMap']['interpolation'],
          'pchip',
        );
      },
    );

    test('64 layouts leave room for metadata and retain a hot title', () async {
      final session = await ComposeJsSession.open(r"""
        let attempts = 0;
        compose({
          config:{width:320,height:320,fps:24,durationFrames:2,
            sources:{img:{path:'still.png'}}},
          renderFrame(c,f){
            if (f === 1) { attempts++; }
            const title = c.layoutText('title');
            if (f === 0) {
              for (let i = 1; i < 64; i++) { c.layoutText(String(i)); }
              c.translate(c.source('img').width, c.layoutText('title').width);
            } else {
              c.layoutText('new');
              c.translate(attempts, title.width);
            }
          }
        });
      """);
      addTearDown(session.close);
      session.sourceMetadataLoader = (_) async => {'width': 160, 'height': 80};
      final first = (await session.evaluateFrames([0])).single.ops.single;
      expect(first['dx'], 160);
      final second = (await session.evaluateFrames([1])).single.ops.single;
      // 新排版触发一次重启。标题虽最早加入缓存，但命中后应保留。
      expect(second['dx'], 2);
      expect(second['dy'], first['dy']);
    });

    test('layout limit spans frame restarts and reports the frame', () async {
      final session = await ComposeJsSession.open(r"""
        compose({
          config:{width:320,height:320,fps:24,durationFrames:3},
          renderFrame(c,f){
            if (f === 1) {
              c.cached('title', () => c.drawText('title', {x:c.layoutText('title').width}));
              for (let i = 0; i < 64; i++) { c.layoutText(String(i)); }
            }
            c.translate(f, c.layoutText('0').width);
          }
        });
      """);
      addTearDown(session.close);
      await expectLater(
        session.evaluateFrames([0, 1, 2]),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'resource_limit')
              .having((e) => e.details?['frame'], 'frame', 1)
              .having((e) => e.details?['field'], 'field', 'layoutText'),
        ),
      );
      final last = (await session.evaluateFrames([2])).single.ops.single;
      expect(last['dx'], 2);
    });

    test('text cursor and karaoke clip follow native layout', () async {
      final session = await ComposeJsSession.open(r"""
        compose({
          config:{width:320,height:320,fps:24,durationFrames:1},
          renderFrame(c){
            std.text.typewriter(c,['Wi中'],2,{
              x:10,y:40,fontSize:24,weight:600,showCursor:true,cursorGap:5
            });
            std.text.karaoke(c,'Wi中',.75,{
              x:160,y:120,fontSize:24,weight:600,anchorX:.25,anchorY:1
            });
          }
        });
      """);
      addTearDown(session.close);
      final ops = (await session.evaluateFrames([0])).single.ops;
      const style = {'fontSize': 24, 'weight': 600};
      final prefix = measureComposeText('Wi', style);
      final cursor = ops.singleWhere((o) => o['op'] == 'drawRRect')['rect'];
      final caretX = prefix['carets'].last[0] as double;
      expect(cursor[0], closeTo(10 + caretX + 5, 1e-5));

      final box = measureComposeText('Wi中', style);
      final width = box['width'] as double;
      final height = box['height'] as double;
      final clip = ops.singleWhere((o) => o['op'] == 'clipRect')['rect'];
      expect(clip, [160 - width * .25, 120 - height, width * .75, height]);
    });

    test('typewriter counts graphemes and spaces across lines', () async {
      final session = await ComposeJsSession.open(r"""
        compose({
          config:{width:320,height:320,fps:24,durationFrames:5},
          renderFrame(c,f){
            std.text.typewriter(c,['👩‍💻 e\u0301','中A'],f,{
              x:10,y:40,lineStep:40,fontSize:24,showCursor:true,cursorGap:5
            });
          }
        });
      """);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([0, 1, 2, 3, 4]);
      expect(plans.first.ops, isEmpty);
      expect(
        plans.map(
          (p) =>
              p.ops.where((o) => o['op'] == 'drawText').map((o) => o['text']),
        ),
        [
          [],
          ['👩‍💻'],
          ['👩‍💻 '],
          ['👩‍💻 e\u0301'],
          ['👩‍💻 e\u0301', '中'],
        ],
      );
      final cursor = plans.last.ops.singleWhere(
        (o) => o['op'] == 'drawRRect',
      )['rect'];
      final box = measureComposeText('中', {'fontSize': 24, 'weight': 600});
      final caret = box['carets'].last;
      expect(cursor[0], closeTo(15 + caret[0], 1e-5));
      final midY = 80 - box['height'] / 2 + caret[1] + caret[2] / 2;
      expect(cursor[1] + cursor[3] / 2, closeTo(midY, 1e-5));
    });

    test(
      'typewriter keeps a single caret on the last visible line during a hold',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:24,durationFrames:4},
          renderFrame(c,f){
            const lines = f === 3 ? ['',''] : ['A','','👩‍💻B',''];
            std.text.typewriter(c,lines,f === 0 ? 3 : 50,{showCursor:f !== 2});
          }
        });
      """);
        addTearDown(session.close);
        final plans = await session.evaluateFrames([0, 1, 2, 3]);
        expect(plans[0].ops.map((op) => op['op']), [
          'drawText',
          'drawText',
          'drawRRect',
        ]);
        expect(plans[1].hasSameDrawingAs(plans[0]), isTrue);
        expect(plans[2].ops.map((op) => op['op']), ['drawText', 'drawText']);
        expect(plans[3].ops, isEmpty);
      },
    );

    test('karaoke sweeps aligned lines in reading order', () async {
      final session = await ComposeJsSession.open(r"""
        compose({
          config:{width:320,height:320,fps:24,durationFrames:2},
          renderFrame(c,f){
            std.text.karaoke(c,'ABAB\nAB',f ? .8 : .25,{
              x:10,y:20,fontSize:24,maxWidth:240,align:'right',anchorX:0,anchorY:0
            });
          }
        });
      """);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([0, 1]);
      final box = measureComposeText('ABAB\nAB', {
        'fontSize': 24,
        'align': 'right',
        'maxWidth': 240,
      });
      final lines = box['lines'] as List;
      final first = lines.first;
      final clip = plans.first.ops.singleWhere(
        (o) => o['op'] == 'clipRect',
      )['rect'];
      expect(clip[0], closeTo(10 + first['left'], 1e-5));
      expect(
        clip[2],
        closeTo((first['width'] + lines.last['width']) / 4, 1e-5),
      );
      expect(clip[3], closeTo(first['height'], 1e-5));
      final path = parseComposePath(
        plans.last.ops.singleWhere((o) => o['op'] == 'clipPath')['path'],
      );
      ui.Offset point(int row, double fraction) {
        final line = lines[row];
        return ui.Offset(
          10.0 + line['left'] + line['width'] * fraction,
          20.0 + line['top'] + line['height'] / 2,
        );
      }

      expect(path.contains(point(0, .9)), isTrue);
      expect(path.contains(point(1, .25)), isTrue);
      expect(path.contains(point(1, .75)), isFalse);
    });

    test(
      'karaoke keeps the last highlighted line just below full progress',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:24,durationFrames:1},
          renderFrame(c){
            // These widths leave a positive residue when subtracted from the target in turn.
            const lines = [0,12.8,0,25.6,9.6,0].map((width,i) =>
              ({left:0,top:i*10,width,height:10}));
            const layoutText = () => ({lines,width:25.6,height:60});
            std.text.karaoke({...c,layoutText},'\nA\n\nBB\nC\n',1-Number.EPSILON/2,
              {x:0,y:0,anchorX:0,anchorY:0,activeColor:'#abc'});
          }
        });
      """);
        addTearDown(session.close);
        final ops = (await session.evaluateFrames([0])).single.ops;
        final path = parseComposePath(
          ops.singleWhere((op) => op['op'] == 'clipPath')['path'],
        );
        expect(path.contains(const ui.Offset(9, 45)), isTrue);
        expect(ops.lastWhere((op) => op['op'] == 'drawText')['color'], '#abc');
      },
    );

    test(
      'karaoke ignores an inactive highlight color when reusing frames',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:24,durationFrames:3},
          renderFrame(c,f){
            std.text.karaoke(c,'ABC',f === 2 ? 1 : 0,
              {baseColor:'#123',activeColor:f ? '#456' : '#789'});
          }
        });
      """);
        addTearDown(session.close);
        final plans = await session.evaluateFrames([0, 1, 2]);
        expect(plans[0].hasSameDrawingAs(plans[1]), isTrue);
        expect(plans[2].ops.map((op) => op['color']), ['#123', '#456']);
        for (final op in plans[2].ops) {
          expect(op, isNot(contains('baseColor')));
          expect(op, isNot(contains('activeColor')));
        }
      },
    );

    test(
      'rimLight only defaults an omitted color and rejects partial hex parses',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:24,durationFrames:9},
          renderFrame(c,f){
            const opts = [{},{color:'#B3DDFF'},{color:'#abc'},{color:'#80aabbcc'},
              {color:'bad'},{color:''},{color:null},{color:'#1z2233'},{color:'bad',opacity:0}];
            std.fx.rimLight(c,[0,0,80,40],5,opts[f]);
          }
        });
      """);
        addTearDown(session.close);
        final plans = await session.evaluateFrames([0, 1, 2, 3]);
        expect(plans[0].hasSameDrawingAs(plans[1]), isTrue);
        expect(plans[2].hasSameDrawingAs(plans[3]), isTrue);
        expect(
          plans[2].ops.single['gradient']['colors'][2],
          startsWith('rgba(170,187,204,'),
        );
        for (var frame = 4; frame < 9; frame++) {
          await expectLater(
            session.evaluateFrames([frame]),
            throwsA(
              isA<ComposeException>()
                  .having((e) => e.code, 'code', 'invalid_script')
                  .having((e) => e.details?['frame'], 'frame', frame)
                  .having(
                    (e) => e.details?['field'],
                    'field',
                    'fx.rimLight.color',
                  ),
            ),
          );
        }
      },
    );

    test(
      'packed sprites, particles and vertices survive the FJS binary boundary',
      () async {
        final session = await ComposeJsSession.open(r"""
        const points = new Float32Array([0,2,3,4,5,6]);
        compose({
          config:{width:320,height:320,fps:24,durationFrames:3,sources:{icon:{path:'icon.png'}}},
          renderFrame(c,f){
            points[0]=f;
            c.drawParticles({items:points,stride:3});
            c.drawAtlas('icon',{rects:new Float32Array([0,0,10,10]),
              transforms:new Float64Array([1,0,10,20]),colors:new Uint32Array([0xff00aa00])});
            c.drawVertices({positions:points,indices:new Uint16Array([0,1,2]),
              colors:new Uint32Array([0xff0000ff,0xff00ff00,0xffff0000])});
            c.drawParticles({items:new Float32Array(4096*3),stride:3});
          }
        });
      """);
        addTearDown(session.close);
        final plans = await session.evaluateFrames([1, 2]);
        expect(collectFrameMediaRequests(plans), {
          'icon': [0.0],
        });
        for (final p in plans) {
          expect(p.ops.first['items'], isA<Float32List>());
          expect(p.ops.first['items'][0], p.frame);
          expect(p.ops[1]['colors'], [0xff00aa00]);
          expect(p.ops[1]['transforms'], isA<Float64List>());
          expect(p.ops[2]['indices'], isA<Uint16List>());
          expect(p.ops[2]['colors'], isA<Uint32List>());
          expect(p.ops[2]['colors'][2], 0xffff0000);
          expect(p.ops.last['stride'], 3);
          expect(p.ops.last['items'].length, 4096 * 3);
        }
      },
    );

    test(
      'frame batches shrink on real payloads and recover on light frames',
      () async {
        final session = await ComposeJsSession.open(r"""
        const points = new Float32Array(65536*2);
        let calls=0;
        compose({config:{width:320,height:240,fps:24,durationFrames:100,
          sources:{img:{path:'still.png'}}},
          renderFrame(c,f){
            if(f===2){ c.source('img'); }
            c.translate(f,++calls);
            if(f<4){
              points[0]=f;
              c.drawVertices({positions:points});
              points[0]=-1;
            }
            if(f===4){ c.drawText('x'.repeat(280000)); }
          }});
      """, limits: const ComposeRuntimeLimits(heapBytes: 8 * 1024 * 1024));
        addTearDown(session.close);
        var probes = 0;
        session.sourceMetadataLoader = (_) async {
          probes++;
          return {'width': 160, 'height': 160, 'isImage': true};
        };
        final frames = [1, 2, 3, 2, 4, ...List.generate(48, (i) => i + 10)];
        final batches = await session.frameBatches(frames).toList();
        final plans = batches.expand((batch) => batch).toList();
        expect(batches.first, hasLength(1));
        expect(batches.last, hasLength(48));
        expect(plans.map((p) => p.frame), frames);
        expect(probes, 1);
        for (final (index, plan) in plans.indexed) {
          expect(plan.ops.first['dy'], index + 1);
          if (plan.frame < 4) {
            expect(plan.ops.last['positions'][0], plan.frame);
          }
        }
      },
    );

    test('typed PCM snapshots stay binary and validate samples', () async {
      final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:240,fps:24,durationFrames:2},
          renderFrame(){},
          renderAudio(a){
            const buf=new Float32Array([0,.25,-.5,0]);
            a.addPcm(0,buf.subarray(1,3));
            buf.fill(1);
            a.addPcm(0,new Float64Array([.125,-.75]),{channels:2});
            a.addPcm(0,[0,.5]);
          }});
      """);
      addTearDown(session.close);
      final audio = await session.evaluateAudio();
      expect(audio.events.first['samples'], isA<Float32List>());
      expect(audio.events.first['samples'], [.25, -.5]);
      expect(audio.events[1]['samples'], isA<Float64List>());
      expect(audio.events[1]['samples'], [.125, -.75]);
      expect(audio.events.last['samples'], [0, .5]);
      final invalid = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:240,fps:24,durationFrames:2},
          renderFrame(){},renderAudio(a){a.addPcm(0,new Float32Array([0,NaN]));}});
      """);
      addTearDown(invalid.close);
      await expectLater(
        invalid.evaluateAudio(),
        throwsA(
          isA<ComposeException>().having(
            (e) => e.details?['field'],
            'field',
            'audio.events[0].samples[1]',
          ),
        ),
      );
    });

    test('heap errors identify the budget, batch and failing frame', () async {
      const heap = 8 * 1024 * 1024;
      final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:240,fps:24,durationFrames:20},
          renderFrame(c,f){
            if(f===7){throw null;}
            if(f===9){new Uint8Array(32*1024*1024);}
            c.clear('#fff');
          }});
      """, limits: const ComposeRuntimeLimits(heapBytes: heap));
      addTearDown(session.close);
      for (final f in [7, 9]) {
        await expectLater(
          session.evaluateFrames([5, f, 6]),
          throwsA(
            isA<ComposeException>()
                .having((e) => e.details?['stage'], 'stage', 'renderFrame')
                .having((e) => e.details?['frame'], 'frame', f)
                .having((e) => e.details?['batch_first_frame'], 'first', 5)
                .having((e) => e.details?['batch_size'], 'size', 3)
                .having((e) => e.details?['heap_limit_bytes'], 'budget', heap)
                .having((e) => e.message, 'diagnostic', isNot('Frame $f: null'))
                .having(
                  (e) => e.code,
                  'code',
                  f == 9 ? 'memory_limit' : 'invalid_script',
                ),
          ),
        );
      }
    });

    test(
      'identifies the offending frame and field for invalid colors and binary data',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({config:{width:320,height:320,fps:48,durationFrames:900},
          renderFrame(c,f){
            if(f===880){std.fx.ambientBg(c,{base:'#04060bx'});}
            if(f===881){c.drawParticles({items:new Float32Array([NaN,0,1]),stride:3});}
            if(f===882){c.drawText('Title',{gradient:{colors:['#fff','rgba(NaN,2,3,1)']}});}
            if(f===884){c.fillRRect([0,0,1/0,10],4,'#fff');}
            if(f===883){c.drawAtlas('icon',{rects:[0,0,1,1],transforms:[]});}
            if(f===885){c.drawParticles({items:new Float32Array(5),stride:3});}
            if(f===886){c.drawParticles({items:new Float32Array(3),stride:0});}
            if(f===887){c.drawParticles({items:new Float32Array(4097*3),stride:3});}
            if(f===888){c.drawVertices({positions:[0,0,2,0,0,2],colors:new Uint32Array(2)});}
            c.drawText('Title',{color:'#04060b'});
          }});
      """);
        addTearDown(session.close);
        for (final (frame, field) in [
          (880, 'fx.ambientBg.base'),
          (881, 'items[0]'),
          (882, 'gradient.colors[1]'),
          (883, 'transforms'),
          (884, 'rect[2]'),
          (885, 'items'),
          (886, 'stride'),
          (887, 'items'),
          (888, 'colors'),
        ]) {
          await expectLater(
            session.evaluateFrames([1, frame, 899]),
            throwsA(
              isA<ComposeException>()
                  .having((e) => e.details?['frame'], 'frame', frame)
                  .having((e) => e.details?['field'], 'field', field),
            ),
          );
        }
        expect(
          (await session.evaluateFrames([
            0,
          ])).single.ops.any((v) => v['op'] == 'drawText'),
          isTrue,
        );
      },
    );

    for (final (call, field) in [
      ('a.addTap(0,{pitchHz:0})', 'addTap.pitchHz'),
      ('a.addSubImpact(0,{decaySec:-1})', 'addSubImpact.decaySec'),
    ]) {
      test('invalid $field is reported during renderAudio', () async {
        final session = await ComposeJsSession.open("""
          compose({
            config:{width:320,height:320,fps:24,durationFrames:3},
            renderFrame(){},
            renderAudio(a){$call;}
          });
        """);
        addTearDown(session.close);
        await expectLater(
          session.evaluateAudio(),
          throwsA(
            isA<ComposeException>()
                .having((e) => e.details?['stage'], 'stage', 'renderAudio')
                .having((e) => e.details?['field'], 'field', field),
          ),
        );
      });
    }

    test(
      'source cover follows normalized focus; contain keeps the whole image',
      () async {
        final session = await ComposeJsSession.open(r"""
        compose({
          config:{width:320,height:320,fps:24,durationFrames:2,
            sources:{img:{path:"still.png"}}},
          renderFrame(c){
            const src = c.source("img").freeze();
            c.camera({focus:[160,80],zoom:2},()=>{
              c.draw(src,{dstRect:[0,0,100,100],fit:'cover',focus:[1,.5]});
              c.draw(src,{dstRect:[0,0,100,100],fit:'contain'});
            });
          }
        });
      """);
        addTearDown(session.close);
        session.sourceMetadataLoader = (_) async => {
          'width': 320,
          'height': 160,
          'duration': 0,
          'isImage': true,
          'fps': 1,
        };
        final ops = (await session.evaluateFrames([0])).single.ops;
        final images = ops.where((op) => op['op'] == 'drawImage');
        expect(images.first['srcRect'], [160, 0, 160, 160]);
        expect(images.last['dstRect'], [0, 25, 100, 50]);
        expect(ops.last['op'], 'restore');
      },
    );

    test(
      'rejects invalid dimensions, non-finite numbers and unknown ops',
      () async {
        await expectLater(
          ComposeJsSession.open('''
          compose({
            config: { width: 1081, height: 1920, fps: 48, durationFrames: 10 },
            renderFrame(ctx) {},
          });
        '''),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.code,
              'code',
              'invalid_script',
            ),
          ),
        );

        final nanSession = await ComposeJsSession.open('''
        compose({
          config: { width: 320, height: 320, fps: 24, durationFrames: 10 },
          renderFrame(ctx) {
            ctx.fillRRect([0, 0, 1 / 0, 100], 8, "#FFFFFF");
          },
        });
      ''');
        try {
          await expectLater(
            nanSession.evaluateFrames([0]),
            throwsA(isA<ComposeException>()),
          );
        } finally {
          await nanSession.close();
        }
      },
    );
  });

  test(
    'animated text respects graphemes, highlights, cue times and lines',
    () async {
      final session = await ComposeJsSession.open(r"""
      compose({config:{width:640,height:320,fps:24,durationFrames:60},renderFrame(c,f) {
        const result=std.text.animated(c,[{text:'中'},{text:'👩‍💻',color:'#FF0000'}],{
          fontSize:40,keywords:['中'],timestampsSec:[0,0.5],enter:{rotation:[1,0],scale:[0.8,1]}});
        if(result.count!==2) throw Error('grapheme split '+result.count);
        if(f===24) {
          std.text.animated(c,'one two',{split:'word',stagger:0});
          std.text.animated(c,'hi\nthere',{split:'line',stagger:0});
          const fit=std.text.animated(c,'fit',{fontSize:100,maxHeight:50,autoFit:true,stagger:0});
          if(fit.fontSize>=100 || fit.truncated) throw Error('auto fit');
        }
      }});
    """);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([0, 12, 24]);
      final texts = plans
          .map(
            (p) => p.ops
                .where((op) => op['op'] == 'drawText')
                .map((op) => op['spans'][0])
                .toList(),
          )
          .toList();
      expect(texts.first.single['color'], '#FFD65A');
      expect(texts[1].last['text'], '👩‍💻');
      expect(texts.last.map((v) => v['text']), [
        '中',
        '👩‍💻',
        'one',
        'two',
        'hi',
        'there',
        'f',
        'i',
        't',
      ]);
    },
  );

  test(
    'transitions isolate scenes, static groups replay and beats load once',
    () async {
      final samples = Float32List(12000);
      for (var i = 1200; i < 1320; i++) {
        samples[i] = i.isOdd ? .6 : -.6;
      }
      final beat = composeBeatEnvelope(samples.buffer.asUint8List());
      var loads = 0;
      final session = await ComposeJsSession.open(r"""
      compose({config:{width:320,height:240,fps:20,durationFrames:21,sources:{song:{path:'beat.wav'}}},
        renderFrame(c,f){
          const hit=c.beat('song');
          c.staticLayer('title',()=>c.drawText('Title'));
          c.drawRect([0,0,10,10],{opacity:hit.pulse,high:hit.high});
          for(const type of ['fade','wipe','mask','push','whipPan','zoom','matchZoom','glitch','lightLeak','defocus']){
            std.transition(c,{type,params:type==='mask'?{mask:'M0 0 L80 0 L80 80 Z'}:{},progress:f/20,
              from:a=>a.clear('#FF0000'),to:b=>b.clear('#0000FF')});
          }
        }});
    """);
      addTearDown(session.close);
      session.beatLoader = (key) async {
        loads++;
        return beat;
      };
      final plans = await session.evaluateFrames([0, 2, 10, 20]);
      expect(loads, 1);
      for (final p in plans) {
        expect(p.ops.first['textureKey'], 'title');
        expect(p.ops.where((op) => op['op'] == 'drawText'), hasLength(1));
        expect(
          p.ops.where((op) => op['op'] == 'clear'),
          hasLength(p.frame == 0 || p.frame == 20 ? 10 : 20),
        );
      }
      final pulse = plans[1].ops.firstWhere((op) => op['op'] == 'drawRect');
      expect(pulse['opacity'], 1);
      expect(pulse['high'], greaterThan(0));
      expect(
        plans[2].ops.firstWhere((op) => op['op'] == 'drawRect')['opacity'],
        lessThan(.1),
      );
    },
  );

  group('ComposeLibrary', () {
    test('persists revisions, enforces optimistic locking and paginates', () async {
      final root = NovelContentDatabase.forTest(NativeDatabase.memory());
      try {
        final lib = ComposeLibrary('work_alpha', root);
        const cfg = ComposeConfig(
          width: 1080,
          height: 1920,
          fps: 48,
          durationFrames: 120,
          sources: {},
        );
        final v1 = await lib.publish(
          composeId: null,
          expectedRevision: null,
          name: 'Intro Edit',
          source:
              'compose({config:{width:1080,height:1920,fps:48,durationFrames:120},renderFrame(){}});',
          config: cfg,
          diagnostics: const {'first_frame_ops': 0},
        );
        final id = v1['compose_id'] as String;
        expect(v1['revision'], 1);

        final v2 = await lib.publish(
          composeId: id,
          expectedRevision: 1,
          name: 'Intro Edit v2',
          source:
              'compose({config:{width:1080,height:1920,fps:48,durationFrames:120},renderFrame(c){c.clear("#000");}});',
          config: cfg,
          diagnostics: const {'first_frame_ops': 1},
        );
        expect(v2['revision'], 2);

        await expectLater(
          lib.publish(
            composeId: id,
            expectedRevision: 1,
            name: 'Stale',
            source: 'stale',
            config: cfg,
            diagnostics: const {},
          ),
          throwsA(
            isA<ComposeException>().having((e) => e.code, 'code', 'conflict'),
          ),
        );

        final listed = await lib.list();
        expect(listed['total'], 1);
        final latest = await lib.read(id);
        expect(latest['revision'], 2);
        expect(latest['name'], 'Intro Edit v2');
        final rev1 = await lib.read(id, revision: 1);
        expect(rev1['name'], 'Intro Edit');
        expect((await lib.latestSummaries([id]))[id]!['revision'], 2);
        final other = ComposeLibrary('another_work', root);
        await expectLater(
          other.publish(
            composeId: id,
            expectedRevision: 0,
            name: 'Invalid',
            source: 'x',
            config: cfg,
            diagnostics: const {},
          ),
          throwsA(isA<ComposeException>()),
        );
        expect((await other.list())['total'], 0);
        final outcomes = await Future.wait([
          for (final name in ['first', 'second'])
            lib
                .publish(
                  composeId: id,
                  expectedRevision: 2,
                  name: name,
                  source: name,
                  config: cfg,
                  diagnostics: const {},
                )
                .then<Object>(
                  (row) => row['revision'] as int,
                  onError: (Object error) =>
                      error is ComposeException ? error.code : throw error,
                ),
        ]);
        expect(outcomes, unorderedEquals([3, 'conflict']));
        expect((await root.select(root.videoCompositions).get()).length, 3);
      } finally {
        await root.close();
      }
    });
  });

  group('ComposeAudioMixer (pure Dart SFX & crossfade)', () {
    test(
      'synthesizes tap, sweep, subImpact, sparkle with limiter and cut',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'compose_audio_test_',
        );
        try {
          final mixer = ComposeAudioMixer(
            runner: FfmpegRunner(),
            sources: const {},
            tempDir: tempDir,
          );
          const plan = ComposeAudioPlan(
            events: [
              {'kind': 'tap', 'atSec': 0.05, 'gain': 0.25, 'pitchHz': 500},
              {
                'kind': 'sweep',
                'atSec': 0.15,
                'durationSec': 0.25,
                'gain': 0.12,
              },
              {'kind': 'subImpact', 'atSec': 0.4, 'gain': 0.4, 'freqHz': 54},
              {
                'kind': 'sparkle',
                'atSec': 0.55,
                'durationSec': 0.05,
                'gain': 0.1,
              },
            ],
            limiterDrive: 1.23,
            limiterCeiling: 0.948,
          );
          final out = await mixer.render(
            plan,
            durationSec: 1.0,
            cancellation: MediaCancellation(),
          );
          expect(out, isNotNull);
          final bytes = await out!.readAsBytes();
          expect(bytes.length, composeAudioSampleRate * 2 * 4);
          final view = ByteData.sublistView(bytes);
          var maxAbs = 0.0;
          for (var i = 0; i < composeAudioSampleRate * 2; i++) {
            final v = view.getFloat32(i * 4, Endian.little);
            expect(v.isFinite, isTrue);
            if (v.abs() > maxAbs) {
              maxAbs = v.abs();
            }
          }
          expect(maxAbs, greaterThan(0.15));
          expect(maxAbs, lessThanOrEqualTo(0.95));
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );
  });

  group('InspectionAudio beat peak detection', () {
    test('detects sharp rhythmic onset peaks in beat_peaks_ms', () {
      const sr = 48000;
      const samples = sr * 2;
      final pcm = ByteData(samples * 8);
      for (final hitMs in const [400, 1200]) {
        final start = hitMs * 48;
        for (var i = 0; i < 48 * 40; i++) {
          final env = math.exp(-i / (48 * 10));
          final v = math.sin(2 * math.pi * 120 * i / sr) * env * 0.85;
          pcm.setFloat32((start + i) * 8, v, Endian.little);
          pcm.setFloat32((start + i) * 8 + 4, v, Endian.little);
        }
      }
      final result = InspectionAudio(
        pcm.buffer.asUint8List(),
      ).levels(origin: 0, samplesPerUnit: 48, window: 100, unit: 'ms');
      final peaks = (result['beat_peaks_ms'] as List)
          .cast<Map<String, dynamic>>();
      expect(peaks.length, greaterThanOrEqualTo(2));
      expect(peaks.any((p) => ((p['at'] as int) - 400).abs() <= 25), isTrue);
      expect(peaks.any((p) => ((p['at'] as int) - 1200).abs() <= 25), isTrue);
    });
  });
}
