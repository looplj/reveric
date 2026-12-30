// 职责: 通过回环 WebSocket 观察只读剪辑和导演场景，验证帧、成片分段播放及退出清理。
// 关联文件:
//   lib/shared/services/remote_access/previews.dart
//   lib/shared/providers/remote_previews.dart
//   lib/shared/services/production/canvas_queries.dart
//   lib/shared/services/editing/render_service.dart

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/async_read.dart';
import 'package:reveric/shared/providers/editing.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/remote_previews.dart';
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/services/director/renderer.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/editing/service.dart';
import '../../../helpers/host_editing_renderer.dart';
import 'package:reveric/shared/services/production/editing_output_orchestrator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/host.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/services/remote_access/previews.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';
import 'package:reveric/shared/services/remote_access/subscriptions.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';

const _bin = String.fromEnvironment('FFMPEG_TEST_BIN');

class _Http extends HttpOverrides {}

class _HostEditing extends Fake implements CanvasEditing {
  _HostEditing(this.projects, this.runner);
  @override
  final EditingService projects;
  final FfmpegRunner runner;

  @override
  HostEditingRenderer openRenderer(EditingRef target) {
    expect(target.work, projects.work);
    return HostEditingRenderer(projects, runner);
  }
}

class _Renderer implements FrameRenderer {
  String? camera;
  bool disposed = false;
  @override
  Future<Uint8List> capture(
    DirectorDocument doc,
    int frame,
    String cameraId,
  ) async {
    camera = cameraId;
    return Uint8List.fromList([frame]);
  }

  @override
  void dispose() {
    disposed = true;
  }
}

class _Runner extends FfmpegRunner {
  File? movie;
  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      movie = File(arguments.last);
    }
    final result = await Process.run(
      probe ? p.join(p.dirname(_bin), 'ffprobe') : _bin,
      arguments,
    );
    if (result.exitCode != 0) {
      throw StateError(result.stderr);
    }
    return result.stdout as String;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = (sourceId: 'pc');
  const remote = (source: source, workId: 'work');
  final work = localWorkRef('work');
  late ProviderContainer phone;
  late RemoteConnection client;
  late ProductionCanvasService service;
  late CanvasRef board;
  late _Runner runner;
  late _Renderer renderer;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('remote_preview_');
    addTearDown(() => root.delete(recursive: true));
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    addTearDown(db.close);
    await ScreenplayService(db).createCanvasStructure();
    runner = _Runner();
    renderer = _Renderer();
    service = ProductionCanvasService(
      StoryboardService(db, contentKind: contentKindCanvas),
      MediaLibraryService(app, MediaService(runner), root),
      'work',
    );
    board = (work: remote, canvasId: (await service.ensureCanvas('')).id);
    final editing = _HostEditing(
      LocalCanvasEditing(service, runner: runner).projects,
      runner,
    );
    final desktop = ProviderContainer(
      overrides: [
        storyboardServiceProvider(
          work,
        ).overrideWith((_) async => service.shots),
        productionCanvasServiceProvider(
          work,
        ).overrideWith((_) async => service),
        canvasEditingProvider(service).overrideWithValue(editing),
        editingRendererProvider.overrideWith((ref, target) async {
          final r = editing.openRenderer(target);
          ref.onDispose(r.dispose);
          return r;
        }),
      ],
    );
    addTearDown(desktop.dispose);
    final router = RemoteRouter();
    registerPreviewRoutes(router, desktop, renderer: () => renderer);
    final host = RemoteHost(
      router: router,
      settings: () => RemoteSettings('pc', hostEnabled: true).withPeer(
        const PairedDevice('phone', 'Test', 'token', platform: 'android'),
      ),
      name: () => 'Desktop',
      authorize: (_) async => fail('already paired'),
      seen: (_, _, _) {},
      changed: () {},
    );
    await host.start(address: InternetAddress.loopbackIPv4);
    addTearDown(host.stop);
    client = RemoteConnection(
      'phone',
      PairedDevice(
        'pc',
        'Test',
        'token',
        platform: 'macos',
        addresses: [Uri.parse('ws://127.0.0.1:${host.port}/remote')],
      ),
      () {},
      name: 'Phone',
    );
    addTearDown(client.close);
    await HttpOverrides.runWithHttpOverrides(client.connect, _Http());
    expect(client.online, isTrue);
    phone = ProviderContainer(
      overrides: [remoteClientProvider(source).overrideWithValue(client)],
    );
    addTearDown(phone.dispose);
  });

  test('camera and frame resolve against the saved desktop scene', () async {
    final node = await service.addDirector(board.canvasId, 'Scene A');
    final key = PreviewTarget(canvas: board, id: node.stagingId!);
    final value = await phone.readFuture(
      directorPreviewDocumentProvider(key).future,
    );
    final camera = value.document!.defaultCameraId;
    expect(value.title, 'Scene A');
    final bytes = await client.read(directorFrame, {
      ...previewArgs(key),
      'version': value.version,
      'frame': 4,
    });
    expect(bytes, [4]);
    expect(renderer.camera, camera);
    expect(renderer.disposed, isTrue);
    expect(
      (await service.db.screenplayDao.getStaging(key.id))!.version,
      value.version,
    );
  });

  test(
    'timeline observes saved changes without writing to the project',
    () async {
      final node = await service.addEditing(board.canvasId, title: 'Timeline');
      final key = PreviewTarget(canvas: board, id: node.editingId!);
      final updates = StreamIterator(
        watchProvider(phone, editingPreviewDocumentProvider(key)),
      );
      addTearDown(updates.cancel);
      expect(await updates.moveNext(), isTrue);
      expect(updates.current.document.clips, isEmpty);
      final revision = await service.db.editingDao.save(
        key.id,
        expectedRevision: updates.current.version,
        document: _timeline,
      );
      expect(await updates.moveNext(), isTrue);
      expect(updates.current.document.clips.single.name, 'Opening');
      expect(updates.current.version, revision);
      expect((await service.db.editingDao.get(key.id))!.revision, revision);
    },
  );

  test(
    'desktop renders the selected frame and releases the playable MP4 on exit',
    () async {
      final node = await service.addEditing(board.canvasId, title: 'Timeline');
      final key = PreviewTarget(canvas: board, id: node.editingId!);
      final row = await service.requireEditingNode(node.id);
      final version = await service.db.editingDao.save(
        key.id,
        expectedRevision: row.revision,
        document: _timeline,
      );
      final frame = await client.read(editingFrame, {
        ...previewArgs(key),
        'version': version,
        'frame': 2,
      });
      expect(frame.take(4), [137, 80, 78, 71]);
      final playback = editingPlaybackProvider((target: key, version: version));
      final lease = phone.listen(playback, (_, _) {});
      final uri = await phone.read(playback.future);
      final file = runner.movie!;
      expect(await file.exists(), isTrue);
      final http = HttpOverrides.runWithHttpOverrides(HttpClient.new, _Http());
      try {
        final request = await http.getUrl(uri);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=4-7');
        final response = await request.close();
        expect(response.statusCode, 206);
        expect(
          String.fromCharCodes(await response.expand((b) => b).toList()),
          'ftyp',
        );
      } finally {
        http.close(force: true);
        lease.close();
      }
      await phone.pump();
      await phone.pump();
      final limit = Stopwatch()..start();
      while (await file.exists() &&
          limit.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await file.exists(), isFalse);
    },
    skip: _bin.isEmpty
        ? 'Set FFMPEG_TEST_BIN to verify native composition.'
        : false,
  );
}

final _timeline = EditingDocument.empty('16:9').copyWith(
  clips: const [
    EditingClip(
      id: 'text',
      trackId: 'T1',
      name: 'Opening',
      startFrame: 0,
      durationFrames: 12,
      content: EditingTextContent(text: 'Scene one'),
    ),
  ],
);
