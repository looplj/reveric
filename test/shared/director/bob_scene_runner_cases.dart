// 职责: 验证独立 Bob 场景脚本隔离、渲染预算、单进程动画以及输出帧契约。
// 关联文件:
//   lib/shared/services/director/bob_scene_runner.dart
//   lib/shared/services/director/bob_runner.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/bob_scene_runner.dart';

class _Bob extends BobRunner {
  _Bob(this.write);
  final Future<void> Function(Directory directory) write;
  final calls = <List<String>>[];

  @override
  Future<({int exit, String out, String err})> run(
    List<String> args, {
    Directory? directory,
    Future<void>? cancelled,
  }) async {
    calls.add(args);
    await write(directory!);
    final video = args[args.indexOf('--frames') + 1] == '2';
    final report = {
      'ok': true,
      'written': video ? ['frame_0000.png', 'frame_0001.png'] : ['frame.png'],
      'warnings': ['--fast draws no motion blur'],
    };
    return (exit: 0, out: jsonEncode(report), err: '');
  }
}

BobSceneSettings _settings({
  int width = 128,
  int height = 64,
  int frames = 2,
  bool transparent = false,
}) => (
  width: width,
  height: height,
  frames: frames,
  fps: 24,
  samples: 4,
  fast: true,
  transparent: transparent,
);

void main() {
  Matcher fails(String code) =>
      throwsA(isA<BobException>().having((e) => e.code, 'code', code));
  const source = 'a = box(1) | move(t,0,0)\nrender(frames=120, spp=32)';

  test('rejects external files and host-controlled settings', () {
    for (final script in [
      'a = load("file.glb")',
      'world(hdri="file.hdr")',
      'photo(threads=900)',
      'render(transparent=true)',
      'render(fast=true)',
    ]) {
      expect(
        () => BobSceneRunner.validate(source: script, settings: _settings()),
        fails('invalid_argument'),
      );
    }
    BobSceneRunner.validate(
      source: '# fast transparent threads load\n$source',
      settings: _settings(),
    );
    const mist = 'world(fog=0.01)\na=box(1)';
    BobSceneRunner.validate(source: mist, settings: _settings());
    expect(
      () => BobSceneRunner.validate(
        source: mist,
        settings: _settings(frames: 1, transparent: true),
      ),
      fails('invalid_argument'),
    );
  });

  test('rejects incompatible H.264 and oversized render requests', () {
    for (final settings in [
      _settings(width: 127),
      _settings(height: 4098),
      _settings(transparent: true),
      _settings(frames: 0),
      _settings(frames: 901),
      _settings(width: 1920, height: 1080, frames: 310),
    ]) {
      expect(
        () => BobSceneRunner.validate(source: source, settings: settings),
        fails('invalid_argument'),
      );
    }
  });

  late Directory workspace;
  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('bob_scene_');
  });
  tearDown(() async {
    await workspace.delete(recursive: true);
  });

  final rgb = img.encodePng(img.Image(width: 128, height: 64));
  final rgba = img.encodePng(img.Image(width: 128, height: 64, numChannels: 4));
  Future<Map<String, dynamic>> render(
    _Bob bob, {
    BobSceneSettings? settings,
    Future<void>? cancelled,
  }) => BobSceneRunner(runner: bob).render(
    workspace,
    source: source,
    settings: settings ?? _settings(),
    cancelled: cancelled ?? Completer<void>().future,
  );

  test(
    'renders a sequence once with host timing and preserves warnings',
    () async {
      final bob = _Bob((dir) async {
        expect(
          await File(p.join(dir.path, 'scene.pipe')).readAsString(),
          '$source\nrender(frames=2,fps=24,transparent=false)\n',
        );
        for (final name in ['frame_0000.png', 'frame_0001.png']) {
          await File(p.join(dir.path, name)).writeAsBytes(rgb);
        }
      });
      final result = await render(bob);
      final args = bob.calls.single;
      expect(args, contains('--fast'));
      for (final option in {
        '--fps': '24',
        '--frames': '2',
        '--size': '128x64',
        '--spp': '4',
        '--render': 'frame.png',
      }.entries) {
        expect(args[args.indexOf(option.key) + 1], option.value);
      }
      expect(result['warnings'], ['--fast draws no motion blur']);
    },
  );

  test('requests alpha and accepts an RGBA still', () async {
    final bob = _Bob((dir) async {
      final text = await File(p.join(dir.path, 'scene.pipe')).readAsString();
      expect(text.trim(), endsWith('render(frames=1,fps=24,transparent=true)'));
      await File(p.join(dir.path, 'frame.png')).writeAsBytes(rgba);
    });
    await render(bob, settings: _settings(frames: 1, transparent: true));
  });

  test('rejects a truncated last frame despite a successful report', () async {
    final bob = _Bob((dir) async {
      await File(p.join(dir.path, 'frame_0000.png')).writeAsBytes(rgb);
      await File(
        p.join(dir.path, 'frame_0001.png'),
      ).writeAsBytes(rgb.sublist(0, rgb.length - 1));
    });
    await expectLater(render(bob), fails('bob_failed'));
  });

  test('rejects RGB output without the requested alpha channel', () async {
    final bob = _Bob((dir) async {
      await File(p.join(dir.path, 'frame.png')).writeAsBytes(rgb);
    });
    await expectLater(
      render(bob, settings: _settings(frames: 1, transparent: true)),
      fails('bob_failed'),
    );
  });

  test('does not start in a reused workspace or after cancellation', () async {
    final bob = _Bob((dir) async => fail('must not start'));
    await expectLater(
      render(bob, cancelled: Future<void>.value()),
      fails('cancelled'),
    );
    expect(await workspace.list().isEmpty, isTrue);
    await File(p.join(workspace.path, 'frame.png')).writeAsBytes(rgb);
    await expectLater(render(bob), fails('bob_failed'));
    expect(bob.calls, isEmpty);
  });
}
