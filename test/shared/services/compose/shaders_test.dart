// 职责: 在桌面端用 QuickJS 和同版 impellerc 验证自定义着色器的注册、传输和诊断。
// 关联文件:
//   lib/shared/services/compose/shader_compiler.dart
//   lib/shared/services/compose/shader_prelude.dart
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/render_orchestrator.dart
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/compose/shader_compiler.dart';
import 'package:reveric/shared/services/compose/spec.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

import '../../../helpers/fjs_library.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String> getApplicationSupportPath() async => root.path;
}

class _CompilerFile extends Fake implements File {
  _CompilerFile(this.path);
  @override
  final String path;
  int reads = 0;

  @override
  Future<bool> exists() async => true;

  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    if (++reads == 1) {
      return Stream.error(const FileSystemException('temporary read failure'));
    }
    return File(path).openRead(start, end);
  }
}

// 每个 isolate 有独立的编译器摘要缓存，避免依赖测试执行顺序。
Future<(String, int)> _retryCompilerRead(Directory root) async {
  PathProviderPlatform.instance = _Paths(root);
  await RevericPaths.initialize();
  const definitions = [
    {
      'name': 'test',
      'uniforms': <String, String>{},
      'fragment': 'vec4 mainImage(vec2 uv){return vec4(1.);}',
    },
  ];
  late _CompilerFile compiler;
  String? code;
  try {
    await IOOverrides.runZoned(
      () => compileComposeShaders(definitions),
      createFile: (path) => compiler = _CompilerFile(path),
    );
  } on ComposeException catch (error) {
    code = error.code;
  }
  await compileComposeShaders(definitions);
  await compileComposeShaders(definitions);
  return (code!, compiler.reads);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initFjsForTest);
  late Directory root;
  setUp(() async {
    final previous = PathProviderPlatform.instance;
    root = await Directory.systemTemp.createTemp('compose_glsl_test_');
    PathProviderPlatform.instance = _Paths(root);
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    });
    await RevericPaths.initialize();
  });

  String script(String init, String draw) =>
      '''
  $init
  compose({config:{width:320,height:180,fps:24,durationFrames:48},
    renderFrame(ctx,f,t){$draw}
  });
  ''';
  const dual = r"""
    const names = ['left','right'];
    const blend = gpu.fragment({inputs:names,fragment:
      'vec4 mainImage(vec2 uv){return mix(sampleLeft(uv),sampleRight(uv),progress);}'});
    names.reverse();
  """;

  test(
    'dual inputs preserve declaration order, dimensions and local clocks on retry',
    () async {
      final session = await ComposeJsSession.open('''
      $dual
      compose({config:{role:'transition',width:320,height:180,fps:24,durationFrames:48},
        renderFrame(ctx){
          ctx.drawShader(blend,{rect:[10,20,160,90],inputs:{
            right:c=>c.drawInput('to'),
            left:c=>{
              c.layoutText('retry',{fontSize:24});
              c.fillRect([0,0,c.width,c.height],'#fff');
              c.sequence(4,5,s=>s.drawShader(blend,{inputs:{
                left:a=>a.drawShader('noise'),right:b=>b.drawInput('from')
              }}));
            }
          }});
          ctx.fillRect([0,0,ctx.width,ctx.height],'#fff');
        }
      });
    ''');
      addTearDown(session.close);
      expect(session.programs.single.dualInput, isTrue);
      final plan = await session.timelineFrame(5, const {}, progress: .1123);
      final ops = plan.ops;
      expect(ops.first['rect'], [10, 20, 160, 90]);
      expect(ops.first['values'][2], .1123);
      expect(ops[1]['rect'], [0, 0, 160, 90]);
      final nested = ops.lastWhere((op) => op.containsKey('program'));
      expect(nested['rect'], [0, 0, 160, 90]);
      expect(nested['values'], [1 / 24, 1, .25, 1]);
      expect(ops.singleWhere((op) => op['shader'] == 'noise')['rect'], [
        0,
        0,
        160,
        90,
      ]);
      expect(
        ops
            .where((op) => op.containsKey('editingInput'))
            .map((op) => op['editingInput']),
        ['from', 'to'],
      );
      final scales = ops.where((op) => op['op'] == 'scale');
      expect(scales.map((op) => [op['sx'], op['sy']]), [
        [.5, .5],
        [.5, .5],
      ]);
      expect(ops.last['rect'], [0, 0, 320, 180]);
      expect(
        plan.hasSameDrawingAs(
          await session.timelineFrame(5, const {}, progress: .1123),
        ),
        isTrue,
      );
    },
  );

  test(
    'dual inputs cache each drawing kind by logical width and height',
    () async {
      final session = await ComposeJsSession.open(
        script(dual, r"""
        const rect = [[0,0,80,60],[0,0,160,60],[0,0,80,90],[20,10,80,60]][f];
        function paint(c, color) {
          if (f === 3) { throw Error('expected reuse at the original size'); }
          c.fillRect([0,0,c.width,c.height], color);
        }
        ctx.drawShader(blend,{rect,inputs:{
          left:c=>c.staticLayer('paper',d=>paint(d,'#f00')),
          right:c=>c.cached('paper',d=>paint(d,'#00f'))
        }});
      """),
      );
      addTearDown(session.close);
      final plans = await session.evaluateFrames([0, 1, 2, 3]);
      for (final plan in plans) {
        final draws = plan.ops.where((op) => op['op'] == 'drawRect');
        expect(draws.map((op) => op['color']), ['#f00', '#00f']);
        final rect = plan.ops.first['rect'] as List;
        expect(
          draws.map((op) => op['rect']),
          everyElement([0, 0, rect[2], rect[3]]),
        );
      }
    },
  );

  test(
    'dual shader declarations reject ambiguous, malformed and conflicting slots',
    () async {
      for (final fields in [
        "inputs:['a']",
        "inputs:['a','b','c']",
        "inputs:['a','a']",
        "inputs:['a','b'], input:false",
        "inputs:['a','b'], input:true",
      ]) {
        await expectLater(
          ComposeJsSession.open(
            script("gpu.fragment({$fields,fragment:'bad'});", ''),
          ),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.message,
              'reason',
              contains('fragment.inputs'),
            ),
          ),
        );
      }
      for (final fields in [
        "inputs:['a','B']",
        "inputs:['a','name;']",
        "inputs:['a',42]",
        "inputs:['a','b'], uniforms:{sampleB:'float'}",
        "inputs:['a','b'], uniforms:{b:'float'}",
      ]) {
        await expectLater(
          ComposeJsSession.open(
            script("gpu.fragment({$fields,fragment:'bad'});", ''),
          ),
          throwsA(
            isA<ComposeException>()
                .having((e) => e.code, 'code', 'invalid_script')
                .having((e) => e.details?['field'], 'field', 'inputs[1]'),
          ),
        );
      }
    },
  );

  test(
    'dual shader inputs validate both callbacks, restore after errors and share call limits',
    () async {
      final session = await ComposeJsSession.open(
        script(dual, r"""
      const left=c=>c.clear('#fff'),right=c=>c.clear('#000');
      const draw=inputs=>ctx.drawShader(blend,{inputs});
      const cases=[
        ()=>ctx.drawShader(blend),
        ()=>draw({left}),
        ()=>draw({left,right,extra:left}),
        ()=>draw({left,right:123}),
        ()=>draw({left,right:async c=>c.clear('#000')}),
        ()=>ctx.saveLayer({effects:[{type:blend}]}),
        ()=>ctx.drawShader(blend,{rect:[0,0,0,32],inputs:{left,right}}),
        ()=>{
          try {
            ctx.drawShader(blend,{rect:[0,0,32,32],inputs:{left,right:()=>{throw Error('stop');}}});
          } catch (_) {}
          ctx.fillRect([0,0,ctx.width,ctx.height],'#fff');
        },
        ()=>{for (let i=0;i<33;i++){draw({left,right});}}
      ];
      cases[f]();
    """),
      );
      addTearDown(session.close);
      for (final (frame, field) in [
        'drawShader.inputs',
        'drawShader.inputs.right',
        'drawShader.inputs.extra',
        'drawShader.inputs.right',
        'drawShader.inputs.right',
        'effect',
        'drawShader.rect',
      ].indexed) {
        await expectLater(
          session.evaluateFrames([frame]),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.details?['field'],
              'field',
              field,
            ),
          ),
        );
      }
      expect((await session.evaluateFrames([7])).single.ops.single['rect'], [
        0,
        0,
        320,
        180,
      ]);
      await expectLater(
        session.evaluateFrames([8]),
        throwsA(
          isA<ComposeException>().having(
            (e) => e.code,
            'code',
            'resource_limit',
          ),
        ),
      );
    },
  );

  test(
    'local clock, typed params, input effects and immutable mesh data',
    () async {
      final source = script(
        r"""
      const bg=gpu.fragment('vec4 mainImage(vec2 uv){return vec4(uv,progress,1.);}');
      const fx=gpu.fragment({input:true,fragment:'vec4 mainImage(vec2 uv){return sampleSource(uv);}'});
      let count=0;
      const surface=gpu.mesh({name:'kite',grid:[2,1],attributes:(u,v)=>{count++;return [u,v,0,1];},
        uniforms:{size:'vec2',gain:'float',tint:'vec3',bias:'vec4'},varyings:{color:'vec4'},
        vertex:'vec2 mainVertex(vec2 uv,vec4 attr){color=vec4(attr.xy,0.,1.)+bias;return uv*size;}',
        fragment:'vec4 mainImage(vec2 uv){return color*vec4(tint*gain,1.);}'});
      const effects=[{type:fx}];
    """,
        r"""
      ctx.sequence(6,5,c=>{
        c.drawShader(bg);
        c.layer({effects},d=>d.drawMesh(surface,{params:{
          size:[300,160],gain:count,tint:[.5,.25,0],bias:[0,0,0,0]}}));
      });
    """,
      );
      final session = await ComposeJsSession.open(source);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([8, 6, 10, 8]);
      expect(plans.first.hasSameDrawingAs(plans.last), isTrue);
      final mesh = session.programs.last;
      expect(mesh.vertices, hasLength(36));
      expect(mesh.indices, [0, 2, 1, 1, 2, 3, 2, 4, 3, 3, 4, 5]);
      for (final (i, plan) in plans.indexed) {
        expect(plan.programs, same(session.programs));
        final draw = plan.ops.singleWhere((o) => o['op'] == 'drawMesh');
        expect(draw['values'].sublist(4), [
          300,
          160,
          0,
          0,
          6,
          0,
          0,
          0,
          .5,
          .25,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        expect(draw.containsKey('data'), false);
        expect(plan.ops.singleWhere((o) => o['op'] == 'drawShader')['rect'], [
          0,
          0,
          320,
          180,
        ]);
        final effect = plan.ops
            .singleWhere((o) => o['op'] == 'saveLayer')['effects']
            .single;
        final t = [2, 0, 4, 2][i];
        for (final op in [
          draw,
          effect,
          plan.ops.singleWhere((o) => o['op'] == 'drawShader'),
        ]) {
          expect(op['values'].sublist(0, 4), [t / 24, t, t / 4, 1]);
        }
      }
    },
  );

  test(
    'a transient compiler read failure permits retry and caches success',
    () async {
      final directory = root;
      final result = await Isolate.run(() => _retryCompilerRead(directory));
      expect(result, ('shader_unavailable', 2));
    },
  );

  test('cache hits reuse bytes and damaged entries are recompiled', () async {
    final source = script(r"""
      const s=gpu.fragment(`vec4 mainImage(vec2 uv){
        float a=0.0; for(int i=0; i<6; i++){a+=sin(float(i)+uv.x);}
        return vec4(uv,a,1.);
      }`);
    """, 'ctx.drawShader(s);');
    final render = ComposeRenderOrchestrator();
    await render.validate(source);
    final file =
        await root
                .list(recursive: true)
                .where((f) => f.path.endsWith('.shaderbundle'))
                .single
            as File;
    expect(file.parent.path, p.join(root.path, 'cache', 'compose_shaders'));
    final first = await file.readAsBytes();
    final key = first
        .take(32)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    expect(p.basename(file.path), '$key.shaderbundle');
    await file.setLastModified(DateTime(2020));
    final stamp = await file.lastModified();
    await render.validate(source);
    expect(await file.lastModified(), stamp);
    await file.writeAsBytes(first..last ^= 1);
    final next = await ComposeJsSession.open(source);
    addTearDown(next.close);
    expect(next.programs.single.bundle, (await file.readAsBytes()).sublist(64));
    expect(next.programs.single.bundle.last, isNot(first.last));
  });

  test(
    'shader eviction bounds count and bytes without touching unrelated files',
    () async {
      final dir = await Directory(
        p.join(root.path, 'cache', 'compose_shaders'),
      ).create(recursive: true);
      File entry(int n) => File(
        p.join(
          dir.path,
          '${n.toRadixString(16).padLeft(64, '0')}.shaderbundle',
        ),
      );
      for (var i = 0; i < 256; i++) {
        await entry(i).create();
      }
      await entry(0).setLastModified(DateTime(2000));
      final unrelated = await File(
        p.join(dir.path, 'keep.shaderbundle'),
      ).create();
      await unrelated.setLastModified(DateTime(1999));
      final nested = await Directory(
        p.join(dir.path, 'compile-other'),
      ).create();
      final other = await File(
        p.join(nested.path, p.basename(entry(0).path)),
      ).create();
      final render = ComposeRenderOrchestrator();
      Future<void> compile(int n) async {
        await render.validate(
          script(
            "gpu.fragment('vec4 mainImage(vec2 uv){return vec4($n.0);}');",
            '',
          ),
        );
      }

      await compile(0);
      expect(await entry(0).exists(), isFalse);
      expect(await entry(1).exists(), isTrue);
      await entry(1).delete();
      await entry(2).delete();
      final large = await entry(256).open(mode: FileMode.write);
      try {
        await large.truncate(128 * 1024 * 1024);
      } finally {
        await large.close();
      }
      await entry(256).setLastModified(DateTime(2000));
      await compile(1);
      expect(await entry(256).exists(), isFalse);
      expect(await unrelated.exists(), isTrue);
      expect(await other.exists(), isTrue);
      expect(await dir.list().where((e) => e is File).length, 256);
    },
  );

  test('only rejected loops get loop guidance', () async {
    for (final (code, hint) in [
      ('while(true){}', 'literal bound'),
      ('uniform float x;', 'shader options'),
      ('void helper(inout float x){}', 'unqualified'),
      ('layout(location=1) out vec4 x;', 'layout'),
      ('vec2 p=gl_FragCoord.xy;', 'reserved'),
      ('sampler2D tex;', 'sampleSource'),
    ]) {
      await expectLater(
        ComposeJsSession.open(script("gpu.fragment('$code');", '')),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.details?['line'], 'line', 1)
              .having((e) => e.details?['message'], 'hint', contains(hint))
              .having(
                (e) => e.message.contains('for(int'),
                'loop hint',
                code.startsWith('while'),
              ),
        ),
      );
    }
  });

  test('shader handles cannot cross roles or omit declared values', () async {
    final session = await ComposeJsSession.open(
      script(
        r"""
      const bg=gpu.fragment({uniforms:{tint:'vec3'},fragment:'vec4 mainImage(vec2 uv){return vec4(tint,1.);}'});
      const fx=gpu.fragment({input:true,fragment:'vec4 mainImage(vec2 uv){return sampleSource(uv);}'});
    """,
        r"""
      const p={params:{tint:[0,1,0]}};
      const cases=[
        ()=>ctx.drawMesh(bg,p),
        ()=>ctx.drawShader(fx),
        ()=>ctx.drawShader(bg),
        ()=>ctx.drawShader(bg,{params:{other:1}}),
        ()=>ctx.drawShader(bg,{params:{tint:[1,0]}}),
        ()=>ctx.drawVideo('x',0,{effects:[{type:bg}]}),
        ()=>gpu.fragment('bad'),
        ()=>{for(let i=0;i<33;i++){ctx.drawShader(bg,p);}},
        ()=>ctx._ops.push({op:'drawMesh',program:99,values:[]})
      ];
      cases[f]();
    """,
      ),
    );
    addTearDown(session.close);
    for (final (i, field) in [
      'drawMesh',
      'drawShader',
      'drawShader.params.tint',
      'drawShader.params.other',
      'drawShader.params.tint',
      'effect',
      'fragment',
      null,
      'program',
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

  test('only lexically nested loop bounds multiply, up to 256', () async {
    final source = script(r"""
      const s=gpu.fragment(`
        float ripple(float x) {
          for(int k=0;k<20;k++){ x+=0.01*sin(x); }
          return x;
        }
        vec4 mainImage(vec2 uv) {
          float x=uv.x;
          for(int i=0;i<20;i++){ x=ripple(x); }
          for(int j=0;j<20;++j){ x+=0.01*cos(x); }
          for(int i=0;i<16;i++){
            if(x>0.0){
              for(int j=0;j<16;j++){ x*=0.99; }
            }else{
              for(int j=0;j<16;j++){ x+=0.01; }
            }
          }
          return vec4(uv,x,1.0);
        }
      `);
    """, 'ctx.drawShader(s);');
    await ComposeRenderOrchestrator().validate(source);
  });

  test(
    'nested bound violations point to the offending loop across blocks',
    () async {
      final source = script(r"""
      gpu.fragment(`vec4 mainImage(vec2 uv){
        for(int i=0;i<2;i++){
          if(uv.x>0.0){ uv.x*=0.5; } // }
          for(int j=0;j<8;j++){
            /* } */ for(int k=0;k<17;k++){ uv.y*=0.99; }
          }
        }
        return vec4(uv,0.,1.);
      }`);
    """, '');
      await expectLater(
        ComposeRenderOrchestrator().validate(source),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'shader_compile_error')
              .having((e) => e.details?['line'], 'line', 5)
              .having((e) => e.message, 'budget', contains('256')),
        ),
      );
    },
  );

  test(
    'reject unsafe directives, unbounded loops and oversized meshes',
    () async {
      for (final code in [
        '#include "input"',
        'while(true){}',
        'for(int i=0;i<257;++i){}',
        'for(int i=0;i<32;i++){for(int j=0;j<32;j++){}}',
        'layout(location=4) out vec4 x;',
        'uniform sampler2D unknown;',
      ]) {
        await expectLater(
          ComposeJsSession.open(script("gpu.fragment('$code');", '')),
          throwsA(
            isA<ComposeException>().having(
              (e) => e.code,
              'code',
              'shader_compile_error',
            ),
          ),
        );
      }
      await expectLater(
        ComposeJsSession.open(script("gpu.mesh({grid:[256,256]});", '')),
        throwsA(
          isA<ComposeException>().having(
            (e) => e.message,
            'message',
            contains('mesh.grid'),
          ),
        ),
      );
      expect(
        await root.list(recursive: true).where((e) => e is File).isEmpty,
        true,
      );
    },
  );

  test(
    'documented dual-input transition compiles and plans both timeline inputs',
    () async {
      final spec = composeSpec('shaders')['spec'] as String;
      final source = spec.split('```js')[2].split('```').first;
      final session = await ComposeJsSession.open(source);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([0, 12, 24]);
      expect(session.programs.single.dualInput, isTrue);
      expect(
        plans[1].ops
            .where((o) => o.containsKey('editingInput'))
            .map((o) => o['editingInput']),
        ['from', 'to'],
      );
      expect(
        plans[1].ops.singleWhere((o) => o['op'] == 'drawShader')['values'][2],
        .5,
      );
    },
  );

  for (final topic in ['shaders', 'mesh']) {
    test('documented $topic script compiles and seeks', () async {
      final spec = composeSpec(topic)['spec'] as String;
      final script = spec.split('```js')[1].split('```').first;
      final session = await ComposeJsSession.open(script);
      addTearDown(session.close);
      final plans = await session.evaluateFrames([24, 0, 24]);
      expect(plans.first.hasSameDrawingAs(plans.last), isTrue);
      expect(plans.first.hasSameDrawingAs(plans[1]), isFalse);
      expect(plans.first.ops.any((op) => op['program'] != null), isTrue);
    });
  }

  test('validate reports user lines and stage for failed builds', () async {
    for (final stage in ['fragment', 'vertex']) {
      final init = stage == 'fragment'
          ? r"""const s=gpu.fragment({name:'test',fragment:'vec4 mainImage(vec2 p){\nreturn vec4(p,missing,1.);}' });"""
          : r"""const s=gpu.mesh({name:'test',grid:[1,1],vertex:'vec2 mainVertex(vec2 p,vec4 a){\nreturn p+missing;}',fragment:'vec4 mainImage(vec2 uv){return vec4(1.);}' });""";
      await expectLater(
        ComposeRenderOrchestrator().validate(script(init, '')),
        throwsA(
          isA<ComposeException>()
              .having((e) => e.code, 'code', 'shader_compile_error')
              .having((e) => e.details?['stage'], 'stage', stage)
              .having((e) => e.details?['line'], 'line', 2)
              .having((e) => e.details?['shader'], 'shader', 'test')
              .having((e) => e.message, 'reason', contains('missing')),
        ),
      );
    }
  });
}
