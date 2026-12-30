// 职责: 验证合成动画、图形、粒子、相机和转场在跳帧、逆序和临界时间的行为。
// 关联文件:
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/spec.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/spec.dart';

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
    'tracks use outgoing easing, clamped ends and alternating cycles',
    () async {
      final session = await open(
        r"""
      const sample=std.motion({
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
      const line=std.motionPath([[0,0],[0,0],[90,0],[90,10]]);
      const curve=std.motionPath([[0,0],[0,100],[100,100],[100,0]],{cubic:true});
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
      const path=std.morph(std.shape('polygon',{sides:3,radius:20}),
        std.shape('star',{sides:5,radius:60}),{samples:60});
    """,
        r"""
      std.repeat(ctx,{count:4,columns:2,origin:[10,20],step:[30,50],stagger:3},(c,i,frame)=>{
        std.drawShape(c,path(frame/12),{color:'#FFF'});
      });
      std.drawShape(ctx,std.shape('wave',{samples:8}),{closed:false,style:'stroke'});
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
      const emit=std.emitter({burst:2,startSec:1,life:2,origin:[1,2],speed:10,angle:0,spread:0,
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
      const emit=std.emitter({kind:'line',rate:2,durationSec:1,life:2,origin:t=>[100*t,0],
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
      const emit=std.emitter({kind:'rect',seed:117,rate:2048,life:[.3,1],area:[320,50]});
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
      const cam=std.camera3D(ctx,{fov:90,position:[160,120,120],near:5,far:300});
      const q=cam.project([170,130,60]);
      ctx.fillRect([q.x,q.y,q.scale,q.depth],'#fff');
      if(cam.project([160,120,117])!==null || cam.project([160,120,-200])!==null){throw Error('clip');}
      cam.draw([60,0,0,130,-200].map((z,i)=>({
        position:[160,120,z],size:[20,20],draw:c=>c.drawText('plane'+i)
      })));
      const orbit=std.camera3D(ctx,{orbit:[Math.PI/2,0,120],fov:90});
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
      const cam=std.camera3D(ctx,{orbit:[.4,.12,400],roll:-.25});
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
      const emit=std.emitter({startSec:.1,rate:10,life:.2,durationSec:.3});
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
    'transition example eases the composite and syncs one audio hit',
    () async {
      final spec = composeSpec('stdlib')['spec'] as String;
      final script = spec.split('```js').last.split('```').first;
      final session = await ComposeJsSession.open(script);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([12, 0, 24, 6, 12]);
      expect(plans.first.ops, plans.last.ops);
      expect(plans[3].ops.first['progress'], closeTo(1 / 64, 1e-8));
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

  test(
    'legacy presets support composite effects and preserve the true endpoints',
    () async {
      final session = await open('', r"""
      std.transition(ctx,{type:'wipe',direction:'up',progress:f/10,
        easing:u=>u===0 || u===1 ? .5 : u*u, effects:{shake:.4,flash:.5},
        from:c=>c.clear('#f00'),to:c=>c.clear('#00f')});
    """);
      final plans = await session.evaluateFrames([0, 5, 10]);
      expect(plans.map((p) => p.ops.first['progress']), [0, .25, 1]);
      final mid = plans[1].ops;
      expect(mid.any((op) => op['op'] == 'translate'), isTrue);
      expect(
        mid.where((o) => o['op'] == 'clipRect').map((o) => o['rect']),
        contains(equals([0, 180, 320, 60])),
      );
      expect(mid.any((op) => op['color'] == '#fff'), isTrue);
    },
  );

  test(
    'invalid transition options identify the field even on boundary frames',
    () async {
      final session = await open('', r"""
      const cases=[{type:'unknown'}, {type:'dipColor',color:'bad'}, {focus:[10]},
        {easing:'cubic'}, {effects:[]}, {effects:{shake:-1}}, {effects:{unknown:1}},
        {effects:{flash:Infinity}}, {easing:()=>NaN}];
      std.transition(ctx,{from:()=>{},to:()=>{},progress:f === 8 ? .5 : 0,...cases[f]});
    """);
      for (final (i, field) in [
        'type',
        'color',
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
      if(f===0){std.motion({x:[[0,0],[0,1]]},{durationInFrames:2});}
      if(f===1){std.emitter({rate:5000,life:1});}
      if(f===2){std.camera3D(ctx,{position:[160,120,0]});}
      if(f===3){std.motionPath([[1,1],[1,1]]);}
    """);
    for (final (i, field) in [
      'motion.x[1]',
      'emitter.rate',
      'camera3D.position',
      'motionPath.points',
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
