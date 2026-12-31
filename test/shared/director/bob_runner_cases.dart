// 职责: 验证 Bob 文件隔离、子进程契约、诊断和取消后清理。
// 关联文件:
//   lib/shared/services/director/bob_runner.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';

void main() {
  Matcher fails(String code) =>
      throwsA(isA<BobException>().having((e) => e.code, 'code', code));

  test('rejects external file input before starting Bob', () async {
    const runner = BobRunner(executable: 'missing-bob');
    for (final source in [
      'x = load("x.glb")',
      'x = import ("x.glb")',
      'def f(x)=load(x); y=f("a"+"b")',
      'x=box(1) | mat("wood", texture="path")',
      'x=box(1) | material("plastic", normal_tex=p)',
      'x=box(1) | mat("wood", # comment\n clearcoat_tex="a.png")',
      'x=box(1) | mat("#fff", bump_tex="a.png")',
      'x=box(1) | mat("a#b", rough_tex=str(1))',
      'x=box(1) | mat("wood",roughness=1e1texture="x.png")',
      'world(strength=1E2hdri="x.hdr")',
      'world(hdri="x.hdr")',
      'x = "a.glb" | import',
      'x = "unterminated',
      '测' * (BobRunner.maxSourceBytes ~/ 2),
      ' ',
    ]) {
      await expectLater(
        runner.build(source),
        fails('invalid_argument'),
        reason: source.substring(0, source.length.clamp(0, 96)),
      );
    }
    for (final topic in ['', '--help', 'gear()', 'gear drop', '../gear']) {
      await expectLater(runner.spec(topic), fails('invalid_argument'));
    }
    for (final valid in [
      'a=box(1)',
      'a=box(0.2) | move(0,0,1)\ndrop("a")',
      'a = [box(1) | move(i,0,0) for i in range(3) if not (i == 1) and (i >= 0 or (i < 0))]',
      'a = box(1) | color(1, 0, 0) | rot(0, 0, rad(45)); print(a)',
    ]) {
      await expectLater(runner.build(valid), fails('unavailable'));
    }
  });

  test('reserved names ignore comments and quoted strings', () {
    void check(String source) => BobRunner.validateSource(
      source,
      forbiddenNames: const {'fast', 'threads', 'transparent'},
    );
    check('print("threads=32") # transparent=true\nframe_fast = box(1)');
    expect(() => check('render(fast=true)'), fails('invalid_argument'));
    expect(
      () => check('render(bounces=1e1threads=8)'),
      fails('invalid_argument'),
    );
  });

  if (Platform.isWindows) {
    return;
  }
  late Directory dir;
  late File marker;
  late File binary;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('bob runner 测试');
    binary = File('${dir.path}/bob');
    marker = File('${binary.path}.workspace');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<BobRunner> fixture(
    String body, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await binary.writeAsString(
      '#!/bin/sh\nset -eu\npwd > "\$0.workspace"\n$body',
    );
    final mode = await Process.run('chmod', ['+x', binary.path]);
    expect(mode.exitCode, 0);
    return BobRunner(executable: binary.path, timeout: timeout);
  }

  Future<void> checkCleanup() async {
    final path = (await marker.readAsString()).trim();
    expect(path, contains('reveric_bob_'));
    expect(await Directory(path).exists(), isFalse);
  }

  test('spec requests one name and rejects fuzzy or absent results', () async {
    final runner = await fixture(r'''
test "$1" = spec
test "$#" = 2
case "$2" in
  gear|gea) echo 'gear(teeth,module=1,h=1)' ;;
  *) echo 'error: no spec topic' >&2; exit 1 ;;
esac
''');
    expect(await runner.spec('gear'), startsWith('gear('));
    await expectLater(runner.spec('gea'), fails('invalid_argument'));
    await expectLater(runner.spec('missing'), fails('invalid_argument'));
  });

  test(
    'passes a single source file and collects preview, GLB and parts',
    () async {
      final runner = await fixture(r'''
if [ "$1" = spec ]; then echo "$*";exit;fi
test -s model.pipe
case "$*" in
 'eval --json --full --scene --frames 1 --out model.glb --preview --render preview.png model.pipe')
   printf '\211PNG\r\n\032\n' > preview.png;;
 'eval --json --full --scene --frames 1 --out model.glb model.pipe') ;;
 *) exit 1;;
esac
printf 'glTF' > model.glb
echo '{"ok":true,"parts":{"ring":{"tris":56}},"warnings":[]}'
''');
      expect(await runner.spec('core'), 'spec');
      expect(await runner.spec('sculta'), 'spec sculta');
      const source = '''# load("example.glb") is a comment
def wheel(n) = gear(n, module=0.01, h=0.03, bore=0.01)
ring = wheel(20) | mat("brass", color="#ffcc55")
''';
      for (final preview in [true, false]) {
        final result = await runner.build(source, preview: preview);
        expect(ascii.decode(result.glb), 'glTF');
        expect(result.preview != null, preview);
        expect(result.diagnostics['parts']['ring']['tris'], 56);
        expect(jsonEncode(result.diagnostics), contains('engine_version'));
        await checkCleanup();
      }
    },
  );
  test('reports line diagnostics and rejects incomplete CLI output', () async {
    final runner = await fixture(
      '''echo '{"ok":false,"error":"line 5 col 2: malformed profile"}'
exit 1''',
    );
    await expectLater(
      runner.build('a=box(1)'),
      throwsA(
        isA<BobException>().having(
          (e) => e.message,
          'message',
          contains('line 5 col 2'),
        ),
      ),
    );
    await checkCleanup();
    final missing = await fixture('''echo '{"ok":true,"parts":{"x":{}}}' ''');
    await expectLater(missing.build('a=box(1)'), fails('bob_failed'));
    await checkCleanup();
  });
  test('still validates PNG size and stops a cancelled process', () async {
    final stop = Completer<void>();
    final runner = await fixture(r'''
test "$*" = 'eval -q --scene --render frame.png scene.pipe'
printf '\211PNG\r\n\032\n\000\000\000\015IHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\000\000\000\000' > frame.png
''');
    await expectLater(
      runner.renderStill(
        dir,
        width: 1920,
        height: 1080,
        cancelled: stop.future,
      ),
      fails('bob_failed'),
    );
    expect(await File('${dir.path}/frame.png').length(), 33);
    final slow = await fixture('exec sleep 30');
    final pending = slow.renderStill(
      dir,
      width: 1920,
      height: 1080,
      cancelled: stop.future,
    );
    stop.complete();
    await expectLater(pending, fails('cancelled'));
  });
  test('fast still requests rasterization and validates dimensions', () async {
    final runner = await fixture(r'''
test "$*" = 'eval -q --scene --fast --render frame.png scene.pipe'
printf '\211PNG\r\n\032\n\000\000\000\015IHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\000\000\000\000' > frame.png
''');
    final result = await runner.renderStill(
      dir,
      width: 1,
      height: 1,
      cancelled: Completer<void>().future,
      fast: true,
    );
    expect(result, hasLength(33));
  });

  test('malformed JSON and oversized diagnostics are rejected', () async {
    for (final script in ['echo "{bad"', 'exec yes invalid']) {
      final runner = await fixture(script);
      await expectLater(runner.build('a=box(1)'), fails('bob_failed'));
      await checkCleanup();
    }
  });
  test(
    'termination waits for the process then removes its workspace',
    () async {
      final runner = await fixture(
        'exec sleep 15',
        timeout: const Duration(seconds: 1),
      );
      await expectLater(runner.build('a=box(1)'), fails('timeout'));
      await checkCleanup();
      await expectLater(
        runner.build(
          'a=box(1)',
          cancelled: Future<void>.delayed(const Duration(milliseconds: 300)),
        ),
        fails('cancelled'),
      );
      await checkCleanup();
    },
  );

  test('already-cancelled build does not start Bob', () async {
    final runner = await fixture('echo should-not-run; exit 1');
    await expectLater(
      runner.build('a=box(1)', cancelled: Future<void>.value()),
      fails('cancelled'),
    );
    expect(await marker.exists(), isFalse);
  });
}
