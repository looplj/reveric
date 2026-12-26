// 职责: 验证世界观与素材的来源隔离、目录变更、字段更新与历史。
// 关联文件:
//   lib/shared/providers/document_providers.dart
//   lib/shared/services/document_commands.dart
//   lib/shared/services/document_queries.dart
//   lib/shared/services/working_overlay.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/document_queries.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'remote'), workId: 'work');
  late AppDatabase app;
  late NovelContentDatabase db;
  late NovelContentDatabase other;
  late ProviderContainer container;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    other = NovelContentDatabase.forTest(NativeDatabase.memory());
    await app.novelDao.create(
      id: work.workId,
      title: 'work',
      description: '',
      contentDatabasePath: 'test',
    );
    container = ProviderContainer.test(
      overrides: [
        documentQueriesProvider(remote).overrideWith(
          (ref) async => _OtherDocuments(
            LocalDocumentQueries(
              NovelContentService(other, novelId: work.workId),
            ),
          ),
        ),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteDocuments.name: (args) => LocalDocumentQueries(
                NovelContentService(other, novelId: work.workId),
              ).watchDocuments(work, args['type'] as String),
            },
          ),
        ),
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('test').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await other.close();
    await app.close();
  });

  test(
    'same name in different folders remains addressable by ID and path after move and reorder',
    () async {
      final commands = await container
          .read(documentCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      final queries = await container.read(
        documentQueriesProvider(work).future,
      );
      for (final type in [documentTypeLore, documentTypeMaterial]) {
        final left = await commands.createFolder(work, type: type, title: '甲');
        final right = await commands.createFolder(work, type: type, title: '乙');
        final nested = await commands.createFolder(
          work,
          type: type,
          title: '子',
          parentId: right,
        );
        final a = await commands.createDocument(
          work,
          type: type,
          title: '同名',
          parentId: left,
        );
        final b = await commands.createDocument(
          work,
          type: type,
          title: '同名',
          parentId: right,
        );
        final c = await commands.createDocument(
          work,
          type: type,
          title: '其他',
          parentId: nested,
        );
        final target = (work: work, documentId: a);
        Future<String?> find(List<String> names) async =>
            (await queries.findByNamePath(
              work,
              type: type,
              namePath: names,
            ))?.id;
        expect(await find(['甲', '同名']), a);
        expect(await find(['乙', '同名']), b);
        await expectLater(
          commands.moveDocument(target, newParentId: right),
          throwsArgumentError,
        );
        await expectLater(
          commands.moveDocument((
            work: work,
            documentId: right,
          ), newParentId: nested),
          throwsStateError,
        );
        await expectLater(
          commands.moveDocument(target, newParentId: b),
          throwsStateError,
        );
        await commands.moveDocument(target, newParentId: nested);
        expect(await find(['甲', '同名']), isNull);
        expect(await find(['乙', '子', '同名']), a);
        expect((await queries.getDocument(target))!.parentId, nested);
        await commands.reorderChildren(
          work,
          type: type,
          parentId: nested,
          ids: [a, c],
        );
        await expectLater(
          commands.reorderChildren(
            work,
            type: type,
            parentId: nested,
            ids: [c, b],
          ),
          throwsStateError,
        );
        expect((await queries.getChildren(work, nested)).map((doc) => doc.id), [
          a,
          c,
        ]);
        await commands.deleteDocument((
          work: work,
          documentId: right,
        ), recursive: true);
        expect(await queries.getDocument(target), isNull);
        expect(await queries.getDocuments(work, type), hasLength(1));
        await expectLater(
          commands.updateDocument(
            target,
            title: const Optional.present('late'),
          ),
          throwsStateError,
        );
      }
    },
  );

  test(
    'same ID from a substituted source stays isolated during live writes',
    () async {
      final commands = await container.read(
        documentCommandsProvider(work).future,
      );
      final queries = await container.read(
        documentQueriesProvider(work).future,
      );
      final id = await commands.createDocument(
        work,
        type: documentTypeLore,
        title: '本机',
      );
      final target = (work: work, documentId: id);
      final row = (await queries.getDocument(target))!;
      await other.documentDao.upsert(row.copyWith(title: '远端'));
      final local = documentsProvider((work: work, type: documentTypeLore));
      final remoteList = documentsProvider((
        work: remote,
        type: documentTypeLore,
      ));
      final emitted = Completer<void>();
      container.listen(local, (_, value) {
        if (!emitted.isCompleted && value.value?.firstOrNull?.title == '新名') {
          emitted.complete();
        }
      });
      container.listen(remoteList, (_, _) {});
      expect((await container.read(local.future)).single.title, '本机');
      expect((await container.read(remoteList.future)).single.title, '远端');
      for (final owner in [remote, localWorkRef('other')]) {
        final foreign = (work: owner, documentId: id);
        expect(() => queries.getDocument(foreign), throwsStateError);
        expect(() => commands.deleteDocument(foreign), throwsStateError);
      }
      await expectLater(
        container.read(documentCommandsProvider(remote).future),
        throwsStateError,
      );
      await expectLater(
        container.read(localDocumentImportProvider(remote).future),
        throwsStateError,
      );
      await commands.updateDocument(
        target,
        title: const Optional.present('新名'),
      );
      await emitted.future.timeout(const Duration(seconds: 5));
      expect((await container.read(remoteList.future)).single.title, '远端');
    },
  );

  test(
    'manual and agent edits use the current field as rollback baseline',
    () async {
      final commands = await container.read(
        documentCommandsProvider(work).future,
      );
      final id = await commands.createDocument(
        work,
        type: documentTypeMaterial,
        title: '初稿',
        content: '正文',
      );
      final target = (work: work, documentId: id);
      const agent = (sessionId: 's', turnId: 't', toolName: 'Write');
      final changes = await commands.saveDocumentChanges(
        target,
        title: const Optional.present('改名'),
        agent: agent,
      );
      expect(changes.single.oldText, '初稿');
      expect(changes.single.sourceTurnId, 't');
      await commands.updateDocument(target, tags: const Optional.present('标签'));
      await commands.saveDocumentChanges(
        target,
        content: const Optional.present('手动修改'),
      );
      await expectLater(
        commands.saveDocumentChanges(
          target,
          content: const Optional.present('覆盖'),
          agent: agent,
          expectedText: '正文',
        ),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      final row = (await db.documentDao.getById(id))!;
      expect((row.title, row.content, row.tags), ('改名', '手动修改', '标签'));
    },
  );
}

final class _OtherDocuments implements DocumentQueries {
  const _OtherDocuments(this.local);
  final DocumentQueries local;

  @override
  Stream<List<Document>> watchDocuments(WorkRef work, String type) =>
      local.watchDocuments(localWorkRef(work.workId), type);

  @override
  Future<List<Document>> getDocuments(WorkRef work, String type) =>
      local.getDocuments(localWorkRef(work.workId), type);

  @override
  Future<Document?> getDocument(DocumentRef target) => local.getDocument((
    work: localWorkRef(target.work.workId),
    documentId: target.documentId,
  ));

  @override
  Future<Document?> findByNamePath(
    WorkRef work, {
    required String type,
    required List<String> namePath,
  }) => local.findByNamePath(
    localWorkRef(work.workId),
    type: type,
    namePath: namePath,
  );

  @override
  Future<List<Document>> getChildren(WorkRef work, String? parentId) =>
      local.getChildren(localWorkRef(work.workId), parentId);

  @override
  Future<bool> isTitleAvailable(
    WorkRef work, {
    required String type,
    required String title,
    String? parentId,
    String? excludeId,
  }) => local.isTitleAvailable(
    localWorkRef(work.workId),
    type: type,
    title: title,
    parentId: parentId,
    excludeId: excludeId,
  );
}
