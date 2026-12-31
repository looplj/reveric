// 职责: 验证合成布局、纹理、动画、粒子、相机和转场在跳帧、逆序和临界时间的行为。
// 关联文件:
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/spec.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/canvas_renderer.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/frame_decoder.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/spec.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

import '../../../helpers/fjs_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initFjsForTest);

  Future<ComposeJsSession> open(String init, String draw) async {
    final session = await ComposeJsSession.open('''
      $init
      compose({
        config:{width:320,height:240,fps:24,durationFrames:240},
        renderFrame(ctx,f,t){ $draw }
      });
    ''');
    addTearDown(session.close);
    return session;
  }

  test(
    'flex allocates remaining space and align anchors nested rectangles',
    () async {
      final session = await open(
        r"""
      const row=std.layout.flex([80,1200,920,160],{gap:24,align:'center',
        items:[{width:120,height:120},{flex:1},{width:160,height:56}]});
      const column=std.layout.flex(row[1],{direction:'column',gap:10,align:'end',
        items:[{flex:1,width:200},{flex:2}]});
      const badge=std.layout.align(column[1],{alignment:'topRight',inset:12,width:160,height:56});
      const overflow=std.layout.flex([0,0,10,20],{items:[{width:15},{flex:1}]});
    """,
        r"""
      for (const r of [...row,...column,badge,...overflow]) { ctx.fillRect(r,'#fff'); }
    """,
      );
      final plan = (await session.evaluateFrames([0])).single;
      expect(plan.ops.map((op) => op['rect']), [
        [80, 1220, 120, 120],
        [224, 1200, 592, 160],
        [840, 1252, 160, 56],
        [616, 1200, 200, 50],
        [224, 1260, 592, 100],
        [644, 1272, 160, 56],
        [0, 0, 15, 20],
        [15, 0, 0, 20],
      ]);
    },
  );

  test(
    'invalid layout and field parameters are located before rendering',
    () async {
      final session = await open('const r=[0,0,100,60];', r"""
      const cases=[
        ()=>std.layout.flex(r,{items:[{width:10,flex:2}]}),
        ()=>std.layout.flex(r,{direction:'column',items:[{width:10}]}),
        ()=>std.layout.flex(r,{items:[{flex:0}]}),
        ()=>std.layout.align(r,{inset:31}),
        ()=>std.layout.align(r,{alignment:'up'}),
        ()=>ctx.drawShader('fbm',{params:{scale:0}}),
        ()=>ctx.drawShader('noise',{params:{colors:['#000','red']}}),
        ()=>ctx.drawShader('voronoi',{params:{seed:2.5}}),
        ()=>ctx.saveLayer({effects:[{type:'flowDisplacement',strength:-1}]}),
        ()=>ctx.drawImage('x',{effects:[{type:'flowDisplacement',typo:true}]}),
        ()=>ctx.drawVideo('x',0,{effects:[{type:'flowDisplacement',time:NaN}]})
      ];
      cases[f]();
    """);
      for (final (i, field) in [
        'layout.flex.items[0].flex',
        'layout.flex.items[0].height',
        'layout.flex.items[0].flex',
        'layout.align.inset',
        'layout.align.alignment',
        'params.scale',
        'params.colors[1]',
        'params.seed',
        'effects[0].strength',
        'effects[0].typo',
        'effects[0].time',
      ].indexed) {
        await expectLater(
          session.evaluateFrames([i]),
          throwsA(
            isA<ComposeException>()
                .having((e) => e.details?['frame'], 'frame', i)
                .having((e) => e.details?['field'], 'field', field),
          ),
        );
      }
    },
  );

  test(
    'shader spec draws three inset panels and a seekable warped line',
    () async {
      final spec = composeSpec('shaders')['spec'] as String;
      final session = await ComposeJsSession.open(
        spec.split('```js').last.split('```').first,
      );
      addTearDown(session.close);
      final plans = await session.evaluateFrames([24, 0, 24]);
      expect(plans.first.ops, plans.last.ops);
      final panels = plans.first.ops.where((op) => op['op'] == 'drawShader');
      expect(panels.map((op) => op['shader']), ['noise', 'fbm', 'voronoi']);
      expect(panels.map((op) => op['rect']), [
        [6, 6, 144, 228],
        [168, 6, 144, 228],
        [330, 6, 144, 228],
      ]);
      final layer = plans.first.ops.singleWhere(
        (op) => op['op'] == 'saveLayer',
      );
      expect(layer['effects'], [
        {'type': 'flowDisplacement', 'time': 1, 'strength': .035},
      ]);
    },
  );

  Future<List<Uint8List>> render(
    List<ComposeFramePlan> plans, {
    double scale = 1,
  }) async {
    final decoder = ComposeFrameDecoder(
      runner: FfmpegRunner(),
      sources: const {},
      tempDir: Directory.systemTemp,
    );
    addTearDown(decoder.dispose);
    final renderer = ComposeCanvasRenderer(enableGpu: false);
    addTearDown(renderer.releaseTextures);
    return [
      for (final plan in plans)
        await renderer.renderFrame(
          plan,
          width: 320,
          height: 240,
          decoder: decoder,
          scale: scale,
        ),
    ];
  }

  test(
    'noise fields are local, seekable and respect premultiplied alpha',
    () async {
      final session = await open('', r"""
      const name=['noise','fbm','voronoi'][f%3];
      const params={seed:f>=9 ? 8 : 7,time:f>=3 && f<6 ? 1 : 0,scale:4};
      ctx.drawShader(name,{rect:[0,0,128,128],params});
      ctx.layer({position:[144,0]},c=>c.drawShader(name,{rect:[0,0,128,128],params}));
      ctx.drawShader(name,{rect:[16,160,64,64],opacity:.5,
        params:{colors:['#80ff0000','#80ff0000']}});
    """);
      final plans = await session.evaluateFrames([
        0,
        1,
        2,
        3,
        4,
        5,
        9,
        10,
        11,
        0,
      ]);
      for (final scale in [1.0, .5]) {
        final samples = <List<int>>[];
        for (final pixels in await render(plans, scale: scale)) {
          int red(int x, int y) =>
              pixels[4 *
                  ((y * scale).floor() * (320 * scale).floor() +
                      (x * scale).floor())];
          expect(red(32, 180), closeTo(64, 1));
          expect(red(8, 180), 0);
          final field = <int>[];
          for (var y = 4; y < 128; y += 12) {
            for (var x = 4; x < 128; x += 12) {
              expect(red(x + 144, y), closeTo(red(x, y), 1));
              field.add(red(x, y));
            }
          }
          expect(field.toSet().length, greaterThan(20));
          samples.add(field);
        }
        expect(samples.last, samples.first);
        expect(samples.take(9).map((s) => s.join(',')).toSet(), hasLength(9));
      }
    },
  );

  test(
    'flow displacement warps a layer, preserves zero and repeats on seek',
    () async {
      final session = await open('', r"""
      const effects=f===0 ? [] : [{type:'flowDisplacement',time:t,strength:f===1 ? 0 : .1}];
      ctx.layer({effects},c=>c.fillRect([0,115,320,10],'#fff'));
    """);
      final plans = await session.evaluateFrames([0, 1, 2, 24, 2]);
      final images = await render(plans);
      expect(images[0], images[1]);
      expect(images[2], images.last);
      expect(images[2], isNot(images[3]));
      var outside = 0;
      for (var y = 90; y < 150; y++) {
        if (y >= 115 && y < 125) {
          continue;
        }
        for (var x = 0; x < 320; x++) {
          if (images[2][4 * (y * 320 + x)] > 128) {
            outside++;
          }
        }
      }
      expect(outside, greaterThan(300));
    },
  );

  test(
    'tracks use outgoing easing, clamped ends and alternating cycles',
    () async {
      final session = await open(
        r"""
      const sample=std.motion.tracks({
        position:[[0,[10,30]],[1,[30,10]]],
        color:[[0,'#000'],[1,'#80FFFFFF']],
        width:[[0,2,'hold'],[.5,8],[1,10]],
        opacity:[[0,0,[.42,0,.58,1]],[1,1]]
      },{from:2,durationInFrames:5,iterations:2,alternate:true});
    """,
        r"""
      const v=sample(f);
      ctx.fillRect([...v.position,v.width,10],v.color,{opacity:v.opacity});
    """,
      );
      final plans = await session.evaluateFrames([4, 6, 3, 7, 8, 11, 0, 200]);
      final ops = plans.map((p) => p.ops.single).toList();
      expect(ops[0]['rect'], [20, 20, 8, 10]);
      expect(ops[0]['color'], '#c0808080');
      expect(ops[0]['opacity'], closeTo(.5, 1e-6));
      expect(ops[2]['rect'], [15, 25, 2, 10]);
      expect(ops[3], ops[1]);
      expect(ops[4]['rect'], [25, 15, 9, 10]);
      expect(ops[5], ops[6]);
      expect(ops[7], ops[6]);
    },
  );

  test(
    'unequal path segments use distance and cubic tangent follows travel',
    () async {
      final session = await open(
        r"""
      const line=std.motion.path([[0,0],[0,0],[90,0],[90,10]]);
      const curve=std.motion.path([[0,0],[0,100],[100,100],[100,0]],{cubic:true});
    """,
        r"""
      for(const path of [line,curve]){
        const q=path.at(f/100);
        ctx.fillRect([...q.position,q.rotation,path.length],'#FFF');
      }
    """,
      );
      final plans = await session.evaluateFrames([50, 95]);
      expect(plans.first.ops.first['rect'], [50, 0, 0, 100]);
      final arc = plans.first.ops.last['rect'] as List;
      expect(arc[0], closeTo(50, .001));
      expect(arc[1], closeTo(75, .001));
      expect(arc[2], closeTo(0, .05));
      expect(arc[3], closeTo(200, .1));
      expect(plans.last.ops.first['rect'], [90, 5, math.pi / 2, 100]);
    },
  );

  test(
    'morph resamples outlines, repeat isolates staggered local transforms',
    () async {
      final session = await open(
        r"""
      const path=std.shape.morph(std.shape.create('polygon',{sides:3,radius:20}),
        std.shape.create('star',{sides:5,radius:60}),{samples:60});
    """,
        r"""
      std.motion.repeat(ctx,{count:4,columns:2,origin:[10,20],step:[30,50],stagger:3},(c,i,frame)=>{
        std.shape.draw(c,path(frame/12),{color:'#FFF'});
      });
      std.shape.draw(ctx,std.shape.create('wave',{samples:8}),{closed:false,style:'stroke'});
    """,
      );
      final plans = await session.evaluateFrames([0, 6, 12]);
      for (final (i, plan) in plans.indexed) {
        final count = [1, 3, 4][i];
        expect(plan.ops.where((op) => op['op'] == 'restore'), hasLength(count));
        final paths = plan.ops.where((op) => op['op'] == 'drawPath').toList();
        expect(paths, hasLength(count + 1));
        expect(paths.first['path'].first[2], closeTo(-20 - 20 * i, .001));
        expect(paths.first['path'].last, ['Z']);
        expect(paths.last['path'].last.first, 'L');
      }
      final move = plans.last.ops.where((op) => op['op'] == 'translate').last;
      expect([move['dx'], move['dy']], [40, 70]);
    },
  );

  test(
    'particle birth, ballistic displacement, color and death are seekable',
    () async {
      final session = await open(r"""
      const emit=std.motion.emitter({burst:2,startSec:1,lifeSec:2,origin:[1,2],speed:10,angle:0,spread:0,
        acceleration:[0,20],size:[6,2],color:'#f00',endColor:'#00f'});
    """, 'emit(ctx);');
      final plans = await session.evaluateFrames([48, 23, 24, 72, 48]);
      final items = plans.first.ops.single['items'] as Float32List;
      expect(items, hasLength(14));
      expect(items.take(7), [11, 12, 4, .5, 0, .5, .5]);
      expect(plans[1].ops, isEmpty);
      expect(plans[2].ops.single['items'].take(3), [1, 2, 6]);
      expect(plans[3].ops, isEmpty);
      expect((await session.evaluateFrames([48])).single.ops, plans.first.ops);
    },
  );

  test(
    'continuous emitter uses birth origin and exact drag on both ends of trails',
    () async {
      final session = await open(r"""
      const emit=std.motion.emitter({kind:'line',rate:2,durationSec:1,lifeSec:2,origin:t=>[100*t,0],
        angle:0,spread:0,speed:10,drag:2,trailSec:.25});
    """, 'emit(ctx);');
      final plans = await session.evaluateFrames([24, 60]);
      final items = plans.first.ops.single['items'] as Float32List;
      expect(items, hasLength(16));
      expect(items[0], closeTo(5 * (1 - math.exp(-1.5)), .0001));
      expect(items[2], closeTo(5 * (1 - math.exp(-2)), .0001));
      expect(items[10], closeTo(50 + 5 * (1 - math.exp(-1)), .0001));
      expect(plans.last.ops, isEmpty);
    },
  );

  test(
    'dense emitter preserves seeded identities across arbitrary seeks',
    () async {
      final session = await open(r"""
      const emit=std.motion.emitter({kind:'rect',seed:117,rate:2048,lifeSec:{min:.3,max:1},area:[320,50]});
    """, 'emit(ctx);');
      final late = (await session.evaluateFrames([192])).single;
      final plans = await session.evaluateFrames([0, 12, 192, 191]);
      expect(late.ops.single['items'], hasLength(greaterThan(1024 * 8)));
      expect(plans[2].ops, late.ops);
      expect(plans[3].ops, isNot(equals(late.ops)));
    },
  );

  test(
    'projection, clipping, stable depth order and billboard orientation',
    () async {
      final session = await open('', r"""
      const cam=std.camera.perspective(ctx,{fovDeg:90,position:[160,120,120],near:5,far:300});
      const q=cam.project([170,130,60]);
      ctx.fillRect([q.x,q.y,q.scale,q.depth],'#fff');
      if(cam.project([160,120,117])!==null || cam.project([160,120,-200])!==null){throw Error('clip');}
      cam.draw([60,0,0,130,-200].map((z,i)=>({
        position:[160,120,z],size:[20,20],draw:c=>c.drawText('plane'+i)
      })));
      const orbit=std.camera.perspective(ctx,{orbit:[Math.PI/2,0,120],fovDeg:90});
      const center=orbit.project([160,120,0]);
      ctx.fillRect([center.x,center.y,1,1],'#fff');
      orbit.draw([{size:[20,20],billboard:true,draw:c=>c.fillRect([0,0,20,20],'#fff')}]);
      cam.draw([{size:[80,80],position:[160,120,110],rotation:[0,Math.PI/4,0],draw:c=>c.clear('#ff0')}]);
    """);
      final ops = (await session.evaluateFrames([0])).single.ops;
      final rect = ops.first['rect'] as List;
      expect(rect[0], closeTo(180, .0001));
      expect(rect[1], closeTo(140, .0001));
      expect(rect[2], closeTo(2, .0001));
      expect(ops.where((o) => o['op'] == 'drawText').map((o) => o['text']), [
        'plane1',
        'plane2',
        'plane0',
      ]);
      final transforms = ops.where((o) => o['op'] == 'transform').toList();
      expect(transforms, hasLength(5));
      final billboard = transforms[3]['matrix'] as List;
      expect(billboard[0], closeTo(1, .0001));
      expect(billboard[12], closeTo(150, .0001));
      final clipped =
          ops.where((o) => o['op'] == 'clipPath').last['path'] as List;
      expect(clipped.first[1], closeTo(40 - 5 * math.sqrt2, .001));
    },
  );

  test(
    'orbit projection agrees with the projected plane anchor including roll',
    () async {
      final session = await open('', r"""
      const cam=std.camera.perspective(ctx,{orbit:[.4,.12,400],roll:-.25});
      const at=[185,68,-43], q=cam.project(at);
      ctx.fillRect([q.x,q.y,1,1],'#fff');
      cam.draw([{position:at,size:[32,16],anchor:[4,7],rotation:[.2,.7,-.3],draw:c=>c.clear('#fff')}]);
    """);
      final ops = (await session.evaluateFrames([1])).single.ops;
      final point = ops.first['rect'] as List;
      final matrix = List<num>.from(
        ops.firstWhere((o) => o['op'] == 'transform')['matrix'] as List,
      );
      num apply(int i) => matrix[i] * 4 + matrix[4 + i] * 7 + matrix[12 + i];
      expect(point[0], closeTo(apply(0) / apply(3), 1e-6));
      expect(point[1], closeTo(apply(1) / apply(3), 1e-6));
    },
  );

  test(
    'decimal emitter offsets retain the exact birth and death boundary',
    () async {
      final session = await open(
        r"""
      const emit=std.motion.emitter({startSec:.1,rate:10,lifeSec:.2,durationSec:.3});
    """,
        r"""
      const count=emit(ctx,[.3,.4,.5][f]);
      ctx.drawText(String(count));
    """,
      );
      final plans = await session.evaluateFrames([0, 1, 2]);
      expect(plans.map((p) => p.ops.last['text']), ['2', '1', '0']);
    },
  );

  test(
    'built-in motion example plans every frame and reproduces a seek',
    () async {
      final spec = composeSpec('motion')['spec'] as String;
      final script = spec.split('```js').last.split('```').first;
      final session = await ComposeJsSession.open(script);
      addTearDown(session.close);
      final first = await session.evaluateFrames([35]);
      final full = await session.evaluateFrames(List.generate(72, (i) => i));
      expect(full[35].ops, first.single.ops);
      expect(
        full[35].ops.map((op) => op['op']),
        containsAll(['transform', 'drawPath', 'drawParticles']),
      );
    },
  );

  test(
    'the documented sequence example executes at its scene boundaries',
    () async {
      final doc = composeSpec('examples')['spec'] as String;
      final script = doc.split('```js').last.split('```').first;
      final session = await ComposeJsSession.open(script);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([95, 96, 113, 143]);
      expect(plans.first.ops.map((op) => op['op']), ['drawVideo']);
      for (final plan in plans.skip(1)) {
        expect(plan.ops.map((op) => op['op']), contains('drawText'));
      }
      expect(plans[2].ops.map((op) => op['op']), contains('drawShader'));
      expect(
        (await session.evaluateAudio()).events.single['kind'],
        'subImpact',
      );
    },
  );

  test(
    'transition example eases the composite and syncs one audio hit',
    () async {
      final spec = composeSpec('stdlib')['spec'] as String;
      final script = spec.split('```js').last.split('```').first;
      final session = await ComposeJsSession.open(script);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([12, 0, 24, 6, 12]);
      expect(plans.first.ops, plans.last.ops);
      expect(
        plans[3].ops.where((op) => op['op'] == 'saveLayer').last['opacity'],
        closeTo(1 / 64, 1e-8),
      );
      for (final (index, color) in [(1, '#151b29'), (2, '#fa6')]) {
        final ops = plans[index].ops;
        expect(ops.singleWhere((op) => op['op'] == 'clear')['color'], color);
        expect(ops.any((op) => op.containsKey('effects')), isFalse);
      }
      final mid = plans.first.ops;
      final effects =
          mid.singleWhere((op) => op['effects'] != null)['effects'] as List;
      expect(effects.map((e) => e['type']), [
        'directionalBlur',
        'radialBlur',
        'chromaticGlitch',
      ]);
      expect(effects[1]['center'], [.5, 860 / 1920]);
      expect(mid.where((op) => op['op'] == 'clear'), hasLength(2));
      expect(
        mid.singleWhere((op) => op['color'] == '#fff')['opacity'],
        closeTo(.3, 1e-6),
      );
      final audio = await session.evaluateAudio();
      expect(audio.events.map((e) => e['kind']), ['sweep', 'subImpact']);
      expect(
        audio.events.last['atSec'],
        plans.first.frame / session.config.fps,
      );
    },
  );

  test('wipe uses eased progress and preserves the true endpoints', () async {
    final session = await open('', r"""
      std.transition(ctx,{type:'wipe',direction:'up',progress:f/10,
        easing:u=>u===0 || u===1 ? .5 : u*u, effects:{shake:.4,flash:.5},
        from:c=>c.clear('#f00'),to:c=>c.clear('#00f')});
    """);
    final plans = await session.evaluateFrames([0, 5, 10]);
    expect(
      plans.first.ops.singleWhere((o) => o['op'] == 'clear')['color'],
      '#f00',
    );
    expect(
      plans.last.ops.singleWhere((o) => o['op'] == 'clear')['color'],
      '#00f',
    );
    final mid = plans[1].ops;
    expect(mid.any((op) => op['op'] == 'translate'), isTrue);
    expect(
      mid.where((o) => o['op'] == 'clipRect').map((o) => o['rect']),
      contains(equals([0, 180, 320, 60])),
    );
    expect(mid.any((op) => op['color'] == '#fff'), isTrue);
  });

  test(
    'nested sequences, copies and text use local time and restore the parent',
    () async {
      final session = await open(
        r"""
      const emit=std.motion.emitter({burst:1,lifeSec:1,size:4,alpha:.5,speed:0});
    """,
        r"""
      ctx.sequence(96,48,(scene,lf,lt,p)=>{
        if(scene.frame!==lf || scene.t!==lt || scene.absoluteFrame!==f ||
            scene.absoluteT!==t || p!==lf/47){throw Error('scene clock');}
        std.text.animated(scene,'AB',{stagger:2,durationInFrames:1,keywords:['A'],highlightColor:'#fff'});
        scene.sequence(2,3,(c,n,seconds,progress)=>{
          c.fillRect([c.frame,c.t,progress,c.absoluteFrame],'#fed');
          std.motion.repeat(c,{count:2,stagger:1},(copy,i,age,time)=>{
            copy.fillRect([i,copy.keyframes(x=>x,{unit:'frames'}),age,time],'#abc');
            emit(copy);
          });
        });
        scene.fillRect([scene.frame,scene.t,1,1],'#def');
      });
      ctx.fillRect([ctx.frame,ctx.t,1,1],'#aaa');
    """,
      );
      final plans = await session.evaluateFrames([99, 96, 95, 99]);
      expect(plans.first.ops, plans.last.ops);
      expect(plans[2].ops.single['rect'], [95, 95 / 24, 1, 1]);
      final text = plans[1].ops.singleWhere((o) => o['op'] == 'drawText');
      expect(text['opacity'], 1);
      expect(text, isNot(contains('highlightColor')));
      final ops = plans.first.ops;
      expect(ops.where((o) => o['op'] == 'drawText'), hasLength(2));
      expect(ops.where((o) => o['op'] == 'drawRect').map((o) => o['rect']), [
        [1, 1 / 24, .5, 99],
        [0, 1, 1, 1 / 24],
        [1, 0, 0, 0],
        [3, 3 / 24, 1, 1],
        [99, 99 / 24, 1, 1],
      ]);
      for (final op in ops.where((o) => o['op'] == 'drawParticles')) {
        expect(op['items'][2], 4);
        expect(op['items'][6], .5);
      }
    },
  );

  test(
    'camera and mask callbacks receive the scoped drawing context first',
    () async {
      final session = await open('', r"""
      ctx.timeline([{from:10,durationInFrames:3,draw:(c,frame,t,p)=>{
        std.camera.shake(c,{strength:0},s=>s.fillRect([s.frame,0,1,1],'#fff'));
        std.fx.cardFlip3D(c,100,100,p,a=>a.clear('#abc'),b=>b.clear('#def'));
        std.transition(c,{type:'mask',progress:p,from:a=>a.clear('#111'),to:b=>b.clear('#222'),
          params:{mask:(m,u)=>'M0 0L'+m.width*u+' 0L0 80Z'}});
      }}]);
    """);
      final frames = await session.evaluateFrames([10, 11, 12]);
      expect(
        frames.first.ops
            .where((o) => o['op'] == 'clear')
            .map((o) => o['color']),
        ['#abc', '#111'],
      );
      expect(
        frames.last.ops.where((o) => o['op'] == 'clear').map((o) => o['color']),
        ['#def', '#222'],
      );
      expect(frames[1].ops.singleWhere((o) => o['op'] == 'drawRect')['rect'], [
        1,
        0,
        1,
        1,
      ]);
      expect(
        frames[1].ops.singleWhere((o) => o['op'] == 'clipPath')['path'],
        'M0 0L160 0L0 80Z',
      );
    },
  );

  test(
    'whipPan applies one blur and explicit zero disables preset defaults',
    () async {
      final session = await open('', r"""
      const options=[{type:'whipPan'}, {type:'whipPan',effects:{motionBlur:.5}},
        {type:'whipPan',effects:{motionBlur:0}}, {type:'defocus',params:{blur:0}}];
      std.transition(ctx,{...options[f],progress:.5,from:a=>a.clear('#abc'),to:b=>b.clear('#def')});
    """);
      final frames = await session.evaluateFrames([0, 1, 2, 3]);
      for (final (i, expected) in [.8, .5].indexed) {
        final effect = frames[i].ops
            .singleWhere((o) => o['effects'] != null)['effects']
            .single;
        expect(effect['type'], 'directionalBlur');
        expect(effect['amount'], closeTo(.22 * expected, 1e-8));
      }
      expect(frames[2].ops.any((o) => o['effects'] != null), isFalse);
      expect(
        frames[3].ops
            .where((o) => o['op'] == 'saveLayer')
            .map((o) => o['blur']),
        [0, 0],
      );
    },
  );

  test('errors identify the exact script option before any drawing', () async {
    final session = await open('', r"""
      const draw=()=>{};
      const transition=opts=>std.transition(ctx,{progress:0,from:draw,to:draw,...opts});
      const cases=[
        ()=>std.text.animated(ctx,'Hi',{enter:{y:36}}),
        ()=>std.text.animated(ctx,'Hi',{durationInFrames:0}),
        ()=>std.text.animated(ctx,'Hi',{timestampsSec:[0,NaN]}),
        ()=>transition({type:'push',motionBlur:.5}),
        ()=>transition({type:'push',params:{zoom:2}}),
        ()=>transition({type:'lightLeak',params:{color:'bad'}}),
        ()=>transition({type:'matchZoom',params:{toFocus:[0,NaN]}}),
        ()=>std.camera.perspective(ctx).draw([{draw},{draw,size:[0,2]}]),
        ()=>std.motion.emitter({speed:{min:5,max:1}}),
        ()=>std.motion.emitter({alpha:[1,2]}),
        ()=>std.fx.ambientBg(ctx,{glows:[{x:.2,y:.3,falloff:-1}]}),
        ()=>std.fx.ambientBg(ctx,{glows:[{x:.2,y:.3,falloff:1,strength:1,color:'#1234'}]}),
        ()=>std.fx.ambientBg(ctx,{base:'#11223344x'}),
        ()=>std.shape.create('ellipse',{radius:95,ry:95,samples:96}),
        ()=>std.shape.draw(ctx,[[0,0],[10,NaN]]),
        ()=>std.camera.shake(ctx,{decay:.5},draw),
        ()=>ctx.drawRect([0,0,1,1],{gradient:{colors:['#fff','#000','#111'],stops:[0,1]}}),
        ()=>ctx.drawText('x',{strokeGradient:{colors:['#fff','#000'],stops:[1,.5]}}),
      ];cases[f]();
    """);
    for (final (i, field) in [
      'text.animated.enter.y',
      'text.animated.durationInFrames',
      'text.animated.timestampsSec[1]',
      'transition.motionBlur',
      'transition.params.zoom',
      'transition.params.color',
      'transition.params.toFocus',
      'camera.perspective.planes[1].size',
      'motion.emitter.speed.max',
      'motion.emitter.alpha[1]',
      'fx.ambientBg.glows[0].falloff',
      'fx.ambientBg.glows[0].color',
      'fx.ambientBg.base',
      'shape.create.samples',
      'shape.draw.points',
      'camera.shake.decay',
      'gradient.stops',
      'strokeGradient.stops[1]',
    ].indexed) {
      await expectLater(
        session.evaluateFrames([i]),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.details?['frame'], 'frame', i)
              .having((e) => e.details?['field'], 'field', field),
        ),
      );
    }
  });

  test('raw scene transitions require a registered integer mode', () async {
    final session = await open('', r"""
      const modes = [undefined, null, '0', 0.5, -1, 99, 0, 15];
      ctx.clear('#000');
      ctx.saveLayer({effects:[
        {type:'colorGrade'},
        {type:'sceneTransition', mode:modes[f], progress:0.5}
      ]});
      ctx.fillRect([0,0,20,20], '#fff');
      ctx.restore();
    """);
    for (var frame = 0; frame < 6; frame++) {
      await expectLater(
        session.evaluateFrames([frame]),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'invalid_script')
              .having((e) => e.details?['frame'], 'frame', frame)
              .having((e) => e.details?['op_index'], 'op_index', 1)
              .having((e) => e.details?['field'], 'field', 'effects[1].mode'),
        ),
      );
    }
    final valid = await session.evaluateFrames([6, 7]);
    expect(valid.map((p) => p.ops[1]['effects'][1]['mode']), [0, 15]);
  });

  test(
    'invalid transition options identify the field even on boundary frames',
    () async {
      final session = await open('', r"""
      const cases=[{type:'unknown'}, {type:'dipColor',params:{color:'bad'}}, {focus:[10]},
        {easing:'cubic'}, {effects:[]}, {effects:{shake:-1}}, {effects:{unknown:1}},
        {effects:{flash:Infinity}}, {easing:()=>NaN}];
      std.transition(ctx,{from:()=>{},to:()=>{},progress:f === 8 ? .5 : 0,...cases[f]});
    """);
      for (final (i, field) in [
        'type',
        'params.color',
        'focus',
        'easing',
        'effects',
        'effects.shake',
        'effects.unknown',
        'effects.flash',
        'easing',
      ].indexed) {
        await expectLater(
          session.evaluateFrames([i]),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.details?['field'],
              'field',
              'transition.$field',
            ),
          ),
        );
      }
    },
  );

  test('invalid animation input reports frame and offending field', () async {
    final session = await open('', r"""
      if(f===0){std.motion.tracks({x:[[0,0],[0,1]]},{durationInFrames:2});}
      if(f===1){std.motion.emitter({rate:5000,lifeSec:1});}
      if(f===2){std.camera.perspective(ctx,{position:[160,120,0]});}
      if(f===3){std.motion.path([[1,1],[1,1]]);}
    """);
    for (final (i, field) in [
      'motion.tracks.x[1]',
      'motion.emitter.rate',
      'camera.perspective.position',
      'motion.path.points',
    ].indexed) {
      await expectLater(
        session.evaluateFrames([i]),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.details?['frame'], 'frame', i)
              .having((e) => e.details?['field'], 'field', field),
        ),
      );
    }
  });
}
