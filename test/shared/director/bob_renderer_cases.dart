// 职责: 验证离线帧序列和静帧的画幅、俯拍和横滚变换、采样边界及取消。
// 关联文件:
//   lib/shared/services/director/bob_renderer.dart
//   lib/shared/services/director/export_task.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/bob_renderer.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/camera.dart';
import 'package:reveric/shared/services/director/export_task.dart';
import 'package:reveric/shared/services/director/storage.dart';
import 'package:vector_math/vector_math.dart' as v;

void main() {
  final base = DirectorDocument.blank('Offline');
  const settings = (
    resolution: '2160p',
    samples: 10,
    fast: false,
    transparent: false,
  );

  test('preserves aspect, caps the long edge and validates samples', () {
    for (final (w, h, x, y) in [
      (640, 360, 3840, 2160),
      (360, 640, 2160, 3840),
      (640, 640, 2160, 2160),
      (1440, 360, 4096, 1024),
    ]) {
      final doc = base.mutate((j) {
        j['output'] = {
          'width': w,
          'height': h,
          'background': '#eeeeee',
          'aspect_mode': 'auto',
        };
      });
      expect(bobRenderSize(doc, settings), (width: x, height: y));
      expect((doc.width, doc.height), (w, h));
    }
    for (final bad in [
      (resolution: '2160p', samples: 0, fast: false, transparent: false),
      (resolution: '1080p', samples: 65, fast: false, transparent: false),
      (resolution: '360p', samples: 10, fast: false, transparent: false),
    ]) {
      expect(() => bobRenderSize(base, bad), throwsFormatException);
    }
  });

  test('transparent PNG is allowed for stills only', () {
    const cutout = (
      resolution: '1080p',
      samples: 1,
      fast: true,
      transparent: true,
    );
    expect(bobRenderSize(base, cutout), (width: 1080, height: 1920));
    expect(
      () => bobRenderSize(base, cutout, video: true),
      throwsFormatException,
    );
  });

  test(
    'video rounds the projected long edge to even pixels without changing stills',
    () {
      final doc = base.mutate((j) {
        j['output'] = {
          'width': 802,
          'height': 600,
          'aspect_mode': 'auto',
          'background': '#000000',
        };
      });
      expect(bobRenderSize(doc, settings).width, 2887);
      expect(bobRenderSize(doc, settings, video: true), (
        width: 2888,
        height: 2160,
      ));
    },
  );

  test(
    'a video holds Bob between frames and releases its slot when cancelled',
    () async {
      final dir = await Directory.systemTemp.createTemp('bob_slot_');
      addTearDown(() => dir.delete(recursive: true));
      final first = BobRenderer(settings);
      final second = BobRenderer(settings);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await first.beginVideo(dir);
      final script = Object();
      BobRenderLock.release(script);
      expect(
        () => BobRenderLock.acquire(script),
        throwsA(isA<BobException>().having((e) => e.code, 'code', 'busy')),
      );
      await expectLater(
        second.beginVideo(dir),
        throwsA(isA<BobException>().having((e) => e.code, 'code', 'busy')),
      );
      first.cancel();
      await expectLater(
        first.capture(base, 0, base.defaultCameraId),
        throwsA(isA<BobException>().having((e) => e.code, 'code', 'cancelled')),
      );
      first.dispose();
      await second.beginVideo(dir);
    },
  );

  test(
    'rolled and overhead cameras preserve right, up, depth and handedness',
    () {
      for (final (eye, up) in [
        (v.Vector3(0, 10, 0), v.Vector3(0, 0, -1)),
        (v.Vector3(3, 2, 5), v.Vector3(.5, 1, 0)),
      ]) {
        final camera = DirectorCamera(position: eye, target: v.Vector3.zero())
          ..up = up;
        final (:look, :transform) = bobView(camera);
        final forward = (-eye).normalized();
        final right = forward.cross(up).normalized();
        expect(transform.transformed3(eye).length, lessThan(1e-5));
        expect(transform.determinant(), closeTo(1, 1e-5));
        expect(transform.rotate3(forward).distanceTo(look), lessThan(1e-5));
        expect(transform.rotate3(right.clone()).x, closeTo(1, 1e-5));
        expect(
          transform.rotate3(right.cross((-eye).normalized())).z,
          greaterThan(0),
        );
      }
    },
  );

  test(
    'cancels Bob video and still during preflight before GPU setup',
    () async {
      final root = await Directory.systemTemp.createTemp('bob_preflight_');
      addTearDown(() => root.delete(recursive: true));
      final task = ExportTaskOrchestrator();
      addTearDown(task.dispose);
      Future<void> run(int? frame) => task.run(
        workspace: DirectorStorage(root, root),
        document: base,
        renderer: BobRenderer(settings),
        cameraMode: 'sequence',
        singleFrame: frame,
        spaceProbe: (_) async => 1 << 40,
      );
      task.addListener(() {
        if (task.state == OutputState.preparing) {
          task.cancel();
        }
      });
      await run(null);
      expect(task.state, OutputState.cancelled);
      await run(0);
      expect(task.state, OutputState.cancelled);
      expect(task.result, isNull);
      expect(root.listSync(), isEmpty);
    },
  );

  test(
    'standalone scene cleans its workspace and releases Bob on preflight failure or cancellation',
    () async {
      final root = await Directory.systemTemp.createTemp('bob_scene_target_');
      addTearDown(() => root.delete(recursive: true));
      final task = ExportTaskOrchestrator();
      addTearDown(task.dispose);
      final paths = <String>[];
      // 6.4 亿像素的压缩序列能通过 1.5 GiB 预检，按原始 RGBA 估算则会误拒。
      Future<void> run({required bool cancel, int tempMiB = 1536}) =>
          task.runScene<void>(
            root: root,
            source: 'a=box(1)',
            settings: (
              width: 1600,
              height: 1000,
              fps: 24,
              frames: 400,
              samples: 1,
              fast: true,
              transparent: false,
            ),
            spaceProbe: (path) async {
              if (path != root.path) {
                paths.add(path);
                return tempMiB * 1024 * 1024;
              }
              if (cancel) {
                task.cancel();
                return 1 << 40;
              }
              return 0;
            },
            onRendered: (_, _) async => fail('must not publish a scene'),
          );
      await expectLater(
        run(cancel: true, tempMiB: 1024),
        throwsA(
          isA<StateError>().having((e) => e.message, 'code', 'storage_full'),
        ),
      );
      expect(task.errorCode, 'storage_full');
      await expectLater(
        run(cancel: false),
        throwsA(
          isA<StateError>().having((e) => e.message, 'code', 'storage_full'),
        ),
      );
      expect(task.state, OutputState.failed);
      expect(task.errorCode, 'storage_full');
      await expectLater(
        run(cancel: true),
        throwsA(isA<BobException>().having((e) => e.code, 'code', 'cancelled')),
      );
      expect(task.state, OutputState.cancelled);
      expect(task.errorCode, isNull);
      expect(paths.toSet(), hasLength(3));
      for (final path in paths) {
        expect(await Directory(path).exists(), isFalse);
      }
      expect(root.listSync(), isEmpty);
      final renderer = BobRenderer(settings);
      addTearDown(renderer.dispose);
      await renderer.beginVideo(root);
      await renderer.endVideo();
    },
  );

  test(
    'encodeOnly 4K video uses compressed space preflight and cleans bob dir before encoding',
    () async {
      final root = await Directory.systemTemp.createTemp('bob_space_');
      addTearDown(() => root.delete(recursive: true));
      final workspace = DirectorStorage(
        Directory('${root.path}/workspace')..createSync(),
        Directory('${root.path}/temp')..createSync(),
      );
      final doc = base.mutate((j) {
        j['duration_frames'] = 1440;
        j['output'] = {
          'width': 640,
          'height': 360,
          'aspect_mode': 'auto',
          'background': '#000000',
        };
      });
      final renderer = _FakeVideoBobRenderer(settings);
      final task = ExportTaskOrchestrator();
      addTearDown(task.dispose);
      var bobDirDeletedBeforeEncode = false;
      await task.run(
        workspace: workspace,
        document: doc,
        renderer: renderer,
        cameraMode: 'sequence',
        startFrame: 0,
        endFrame: 2,
        spaceProbe: (path) async =>
            path == workspace.root.path ? 100 * 1024 * 1024 : 1 << 32,
        onRendered: (framesDir, _) async {
          bobDirDeletedBeforeEncode = !await Directory(
            '${framesDir.path}/bob',
          ).exists();
        },
      );
      expect(task.state, OutputState.completed);
      expect(bobDirDeletedBeforeEncode, isTrue);

      // 60s 4K 整段视频在 temp=20GiB、workspace=2GiB 时不再误报磁盘满。
      for (final limited in [workspace.root.path, Directory.systemTemp.path]) {
        final insufficient = ExportTaskOrchestrator();
        addTearDown(insufficient.dispose);
        await insufficient.run(
          workspace: workspace,
          document: doc,
          renderer: _FakeVideoBobRenderer(settings),
          cameraMode: 'sequence',
          spaceProbe: (path) async =>
              path == limited ? 100 * 1024 * 1024 : 1 << 40,
          onRendered: (_, _) async => fail('insufficient space'),
        );
        expect(insufficient.errorCode, 'storage_full');
        expect(insufficient.written, 0);
      }
      final fullTask = ExportTaskOrchestrator();
      addTearDown(fullTask.dispose);
      fullTask.addListener(() {
        if (fullTask.state == OutputState.rendering) {
          fullTask.cancel();
        }
      });
      await fullTask.run(
        workspace: workspace,
        document: doc,
        renderer: _FakeVideoBobRenderer(settings),
        cameraMode: 'sequence',
        spaceProbe: (path) async => path == workspace.root.path
            ? 2 * 1024 * 1024 * 1024
            : 20 * 1024 * 1024 * 1024,
        onRendered: (_, _) async {},
      );
      expect(fullTask.errorCode, isNull);
      expect(fullTask.state, OutputState.cancelled);
    },
  );
}

class _FakeVideoBobRenderer extends BobRenderer {
  _FakeVideoBobRenderer(super.settings);

  @override
  Future<Uint8List> capture(
    DirectorDocument document,
    int frame,
    String cameraId,
  ) async => Uint8List.fromList([137, 80, 78, 71, frame]);
}
