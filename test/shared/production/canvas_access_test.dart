// 职责: 验证制作画布快照、结构编辑和撤销在不同来源、作品及剧集下相互隔离。
// 关联文件:
//   lib/shared/providers/production_canvas.dart
//   lib/shared/services/production/canvas_queries.dart
//   lib/shared/services/production/canvas_commands.dart
//   lib/shared/services/production/graph_commands.dart

import 'dart:io';
import 'dart:ui';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/providers/production_chat.dart';
import 'package:reveric/shared/providers/production_view.dart';
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/canvas_commands.dart';
import 'package:reveric/shared/services/production/canvas_history.dart';
import 'package:reveric/shared/services/production/canvas_queries.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/graph_commands.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/inputs.dart';
import 'package:reveric/shared/services/storyboard/edit_orchestrator.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase appDb;
  late MediaLibraryService library;
  late ProductionCanvasService service;
  late CanvasRef target;
  late EpisodeRef episode;
  late String seasonId;
  late CanvasHistory history;
  late ProductionCanvasCommands commands;

  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'second'), workId: 'work');

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    appDb = app.AppDatabase.forTest(NativeDatabase.memory());
    library = MediaLibraryService(
      appDb,
      MediaService(FfmpegRunner()),
      Directory.systemTemp,
    );
    final created = await ScreenplayService(db).createInitialStructure();
    seasonId = created.seasonId;
    episode = (work: work, episodeId: created.episodeId);
    service = ProductionCanvasService(
      StoryboardService(db),
      library,
      work.workId,
    );
    target = service.canvasRef(
      (await service.ensureCanvas(episode.episodeId)).id,
    );
    history = CanvasHistory(service.shots, target);
    commands = service.commandsFor(target.canvasId, history: history);
  });

  tearDown(() async {
    history.dispose();
    await db.close();
    await appDb.close();
  });

  test(
    'same canvas ID uses the selected query source, while writes and history stay local',
    () async {
      await commands.addText(title: 'local');
      final snapshot = await service.canvasQueries.snapshot(target);
      final other = (work: remote, canvasId: target.canvasId);
      final container = ProviderContainer.test(
        retry: (_, _) => null,
        overrides: [
          storyboardServiceProvider(
            work,
          ).overrideWith((ref) async => service.shots),
          productionCanvasQueriesProvider(
            remote,
          ).overrideWith((ref) async => _OtherSource(other, snapshot)),
        ],
      );
      final localSubscription = container.listen(
        productionCanvasSnapshotProvider(target),
        (_, _) {},
      );
      final remoteSubscription = container.listen(
        productionCanvasSnapshotProvider(other),
        (_, _) {},
      );
      try {
        final here = await container.read(
          productionCanvasSnapshotProvider(target).future,
        );
        final there = await container.read(
          productionCanvasSnapshotProvider(other).future,
        );
        expect(here.nodes.single.title, 'local');
        expect(there.nodes.single.title, 'remote');
        expect(here.nodes.single.id, there.nodes.single.id);
        await expectLater(
          container.read(productionCanvasCommandsProvider(other).future),
          throwsStateError,
        );
        expect(() => service.canvasQueries.snapshot(other), throwsStateError);
        expect(
          () => LocalProductionCanvasCommands(service, other),
          throwsStateError,
        );
        expect(() => CanvasHistory(service.shots, other), throwsStateError);
        final foreign = ProductionCanvasService(
          service.shots,
          library,
          'different-work',
        );
        expect(
          () => LocalProductionCanvasCommands(foreign, target),
          throwsStateError,
        );
        expect(
          () => foreign.commandsFor(target.canvasId, history: history),
          throwsStateError,
        );
        container
            .read(productionViewProvider(work).notifier)
            .set(ProductionViewMode.grid);
        container.read(productionChatProvider(work).notifier).setOpen(true);
        expect(
          container.read(productionViewProvider(remote)),
          ProductionViewMode.segments,
        );
        expect(container.read(productionChatProvider(remote)).open, isFalse);
      } finally {
        localSubscription.close();
        remoteSubscription.close();
      }
    },
  );

  test(
    'mismatched episode cannot move, attach, rename, or undo nodes on the other canvas',
    () async {
      final next = await ScreenplayService(
        db,
      ).createEpisode(seasonId: seasonId);
      final second = (await service.ensureCanvas(next)).id;
      final outside = await service.addImage(second);
      final inside = await commands.addText(title: 'local');
      final queries = service.canvasQueries;
      expect((await queries.forEpisode(episode))?.id, target.canvasId);
      expect(await queries.node(target, outside.id), isNull);
      expect(
        () => service.commandsFor(second, history: history),
        throwsStateError,
      );
      final bare = service.commandsFor(target.canvasId);
      await expectLater(
        bare.ensureShotNode(outside.clipId!),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        bare.renameNode(outside.id, 'wrong'),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        bare.applyLayout({inside.id: Offset.zero, outside.id: Offset.zero}),
        throwsA(isA<StoryboardException>()),
      );
      expect((await service.requireNode(inside.id)).x, inside.x);
      final graph = LocalProductionGraphCommands(
        NovelContentService(db, novelId: work.workId),
        service.shots,
      );
      await expectLater(
        graph.removeNode(target, outside.id),
        throwsA(isA<StoryboardException>()),
      );
      await history.undo();
      expect(await queries.node(target, inside.id), isNull);
      expect((await service.requireNode(outside.id)).canvasId, second);
    },
  );

  test(
    'standalone canvas works without a fake episode and only writes changed text fields',
    () async {
      final independent = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(independent.close);
      await ScreenplayService(independent).createCanvasStructure();
      final standalone = ProductionCanvasService(
        StoryboardService(independent, contentKind: contentKindCanvas),
        library,
        'standalone',
      );
      final entry = await standalone.ensureCanvas('');
      final binding = standalone.commandsFor(entry.id);
      final queries = standalone.canvasQueries;
      final found = await queries.forEpisode((
        work: binding.target.work,
        episodeId: '',
      ));
      expect(found?.id, entry.id);
      final text = await binding.addText(title: 'old', content: 'draft');
      await standalone.renameNode(text.id, 'renamed');
      await binding.editText(text.id, content: const Optional.present('saved'));
      final row = (await queries.snapshot(binding.target)).nodes.single;
      expect((row.title, row.content), ('renamed', 'saved'));
      expect(await queries.watchTexts(binding.target).first, {
        text.id: 'saved',
      });
      await binding.removeNodes({text.id});
      expect(
        await queries.watchText(binding.target.work, text.id).first,
        isNull,
      );
    },
  );

  test(
    'group layout patches preserve other fields and a drag is one undoable transaction',
    () async {
      final node = await service.addImage(target.canvasId);
      final group = await service.createStoryboardGroup(
        target.canvasId,
        layout: const StoryboardGroupLayout(cols: 2, rows: 2),
        origin: const Offset(50, 80),
        memberIds: [node.id],
      );
      await commands.editStoryboardLayout(
        group.id,
        ratio: const Optional.present('9:16'),
      );
      await commands.editStoryboardLayout(
        group.id,
        numbered: const Optional.present(true),
      );
      final updated = await service.requireNode(group.id);
      final layout =
          ProductionGroupLayout.fromStyle(updated.style)
              as StoryboardGroupLayout;
      expect((layout.ratio, layout.numbered), ('9:16', true));
      final before = await service.requireNode(node.id);
      await commands.applyLayout({group.id: const Offset(360, 450)});
      expect(history.undoCount, 3);
      expect((await service.requireNode(node.id)).x, isNot(before.x));
      await history.undo();
      final restored = await service.requireNode(node.id);
      expect((restored.x, restored.y), (before.x, before.y));
      await expectLater(
        commands.applyLayout(
          {group.id: const Offset(20, 20)},
          groupFrames: {group.id: const Rect.fromLTWH(0, 0, 200, 200)},
        ),
        throwsA(isA<StoryboardException>()),
      );
      expect((await service.requireNode(group.id)).x, updated.x);
      expect(history.undoCount, 2);
    },
  );

  test(
    'only live production canvases expose editing and director references',
    () async {
      final queries = service.canvasQueries;
      final editing = await commands.addEditing('cut');
      final director = await commands.addDirector('stage');
      final id = director.stagingId!;
      expect((await queries.stagingForPreview(work, id))?.id, id);
      final graph = LocalProductionGraphCommands(
        NovelContentService(db, novelId: work.workId),
        service.shots,
      );
      final second = await graph.attachStaging(target, id);
      expect(await queries.stagingForPreview(work, id), isNull);
      expect(
        (await queries.stagingNodes(work, id)).map((node) => node.id),
        unorderedEquals([director.id, second.id]),
      );
      expect(
        (await queries.editingNode(work, editing.editingId!))?.id,
        editing.id,
      );
      expect(() => queries.stagingNodes(remote, id), throwsStateError);
      expect(await queries.watchStaging(target, id).first, isNotNull);
      expect(
        await queries.watchEditing(target, editing.editingId!).first,
        isNotNull,
      );
      await db.canvasDao.softDeleteCanvas(target.canvasId);
      expect(await queries.stagingNodes(work, id), isEmpty);
      expect(await queries.editingNode(work, editing.editingId!), isNull);
      expect(await queries.watchStaging(target, id).first, isNull);
      expect(
        await queries.watchEditing(target, editing.editingId!).first,
        isNull,
      );
    },
  );

  test(
    'a renamed editing project keeps its title in canvas snapshots and mutation receipts',
    () async {
      final editing = await commands.addEditing('old title');
      final row = (await db.editingDao.get(editing.editingId!))!;
      await db.editingDao.save(
        row.id,
        expectedRevision: row.revision,
        title: 'timeline title',
      );
      final graph = LocalProductionGraphCommands(
        NovelContentService(db, novelId: work.workId),
        service.shots,
      );
      await graph.updateNode(
        target,
        editing.id,
        x: const Optional.present(120),
      );
      final receipt = await service.canvasQueries.requireNode(
        target,
        editing.id,
      );
      expect((receipt.title, receipt.x), ('timeline title', 120));
      expect(
        (await service.canvasQueries.snapshot(target)).nodes.single.title,
        'timeline title',
      );
    },
  );

  test(
    'generation drafts reject another source, work, canvas, clip or overlay',
    () async {
      final overlay = WorkingOverlayService(
        db,
        NovelContentService(db, novelId: work.workId),
        novelId: work.workId,
        novelWriteService: buildNovelWriteService(appDb),
        readNovel: appDb.novelDao.get,
      );
      final image = await service.addImage(target.canvasId);
      final original = service.inputTarget(image);
      final queries = service.inputQueries;
      final writes = service.inputCommands(overlay);
      expect(
        () => LocalProductionInputQueries(service, remote),
        throwsStateError,
      );
      expect(
        () => service.inputCommands(overlay.forNovel('other')),
        throwsStateError,
      );
      for (final invalid in [
        (
          canvas: (work: remote, canvasId: target.canvasId),
          nodeId: image.id,
          clipId: original.clipId,
        ),
        (
          canvas: (work: localWorkRef('other'), canvasId: target.canvasId),
          nodeId: image.id,
          clipId: original.clipId,
        ),
        (
          canvas: service.canvasRef('other'),
          nodeId: image.id,
          clipId: original.clipId,
        ),
        (canvas: target, nodeId: image.id, clipId: 'other'),
      ]) {
        final failure = invalid.canvas.work != work
            ? throwsStateError
            : throwsA(isA<StoryboardException>());
        await expectLater(queries.draft(invalid), failure);
        await expectLater(
          writes.saveDraft(
            invalid,
            values: {'prompt': 'wrong'},
            inputs: const [],
            origin: const ShotEditOrigin.manual(),
          ),
          failure,
        );
      }
      final other = await ScreenplayService(
        db,
      ).createEpisode(seasonId: seasonId);
      final outside = await service.addText(
        (await service.ensureCanvas(other)).id,
        content: 'foreign',
      );
      final inputs = [ProductionInput.text(outside.id)];
      await expectLater(
        queries.texts(inputs, canvasId: target.canvasId),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        writes.saveDraft(
          original,
          values: {'prompt': 'wrong'},
          inputs: inputs,
          origin: const ShotEditOrigin.manual(),
        ),
        throwsA(isA<StoryboardException>()),
      );
      final saved = await queries.draft(original);
      expect(saved.prompt, isNot('wrong'));
      expect(saved.inputs, isEmpty);
    },
  );

  test(
    'input commands and the clip share one snapshot and only remove the requested edge',
    () async {
      final overlay = WorkingOverlayService(
        db,
        NovelContentService(db, novelId: work.workId),
        novelId: work.workId,
        novelWriteService: buildNovelWriteService(appDb),
        readNovel: appDb.novelDao.get,
      );
      final links = service.connectionsFor(target, overlay, history: history);
      final first = await service.addText(target.canvasId, content: 'first');
      final next = await service.addText(target.canvasId, content: 'next');
      final image = await service.addImage(target.canvasId);
      await links.connect(first.id, image.id);
      final initial = await service.canvasQueries.snapshot(target);
      final inputId = initial.edges.single.inputId!;
      await links.connect(next.id, image.id);
      final frozen = await service.inputQueries.generation(image.id);
      expect(frozen.inputs.map((input) => input.refId), [first.id, next.id]);
      expect(frozen.texts[inputId], 'first');
      await links.disconnect(image.id, inputId);
      expect(frozen.inputs, hasLength(2));
      expect(
        (await service.inputQueries.generation(image.id)).inputs.single.refId,
        next.id,
      );
      final result = await service.canvasQueries.watchSnapshot(target).first;
      final clip = result.clips[image.clipId]!;
      expect(clip.inputs.single.refId, next.id);
      expect(result.edges.single.inputId, clip.inputs.single.id);
      expect(result.edges.single.sourceNodeId, next.id);
      expect(
        (await service.canvasQueries.clipNode(
          service.clipRef(image.clipId!),
        ))?.id,
        image.id,
      );
      await history.undo();
      expect(
        (await service.canvasQueries.snapshot(target)).edges,
        hasLength(2),
      );
    },
  );
}

class _OtherSource extends Fake implements ProductionCanvasQueries {
  _OtherSource(this.target, this.snapshotValue);
  final CanvasRef target;
  final ProductionCanvasSnapshot snapshotValue;

  @override
  Stream<ProductionCanvasSnapshot> watchSnapshot(CanvasRef actual) {
    expect(actual, target);
    return Stream.value((
      canvas: snapshotValue.canvas,
      nodes: [snapshotValue.nodes.single.copyWith(title: 'remote')],
      clips: snapshotValue.clips,
      edges: snapshotValue.edges,
    ));
  }
}
