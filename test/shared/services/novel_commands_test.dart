// 职责: 验证作品命令按来源与作品身份写入本机、按字段部分更新，并拒绝其他来源。
// 关联文件:
//   lib/shared/services/novel_commands.dart
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/novel_write.dart

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/workspace_capabilities.dart';
import 'package:reveric/shared/services/novel_write.dart';

import '../../helpers/novel_write_fixture.dart';

const SourceRef _remote = (sourceId: 'remote_pc');

void main() {
  final work = localWorkRef('work');
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTest(NativeDatabase.memory());
    await db.novelDao.create(
      id: 'work',
      title: 'Draft',
      description: '',
      draft: true,
    );
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(buildNovelWriteService(db)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('commands keep metadata and publication validation', () async {
    final commands = container.read(novelCommandsProvider(localSource));
    final queries = container.read(novelQueriesProvider(localSource));

    await commands.updateNovel(
      work: work,
      title: const Optional.present('Edited'),
      description: const Optional.present('Description'),
    );
    expect((await queries.getWork(work))!.title, 'Edited');
    expect(await queries.findWorkByTitle(localSource, 'Edited'), isNull);

    await commands.clearNovelDraft(work);
    expect((await queries.findWorkByTitle(localSource, 'Edited'))!.id, 'work');

    await db.novelDao.create(id: 'other', title: 'Taken', description: '');
    await expectLater(
      commands.updateNovel(work: work, title: const Optional.present('Taken')),
      throwsA(isA<NovelTitleConflictException>()),
    );
    expect((await queries.getWork(work))!.title, 'Edited');

    await commands.updateNovelStatus(work: work, status: 'completed');
    expect((await queries.getWork(work))!.status, 'completed');

    await commands.deleteNovel(work);
    expect(await queries.getWork(work), isNull);
    await expectLater(
      commands.updateNovel(work: work, title: const Optional.present('Gone')),
      throwsStateError,
    );
    await expectLater(() => commands.deleteNovel(work), throwsStateError);
  });

  test('updateNovel writes only the provided fields', () async {
    final commands = container.read(novelCommandsProvider(localSource));
    final partial = localWorkRef('partial');

    await db.novelDao.create(
      id: 'partial',
      title: 'Partial',
      description: '旧简介',
      authorName: '旧作者',
      category: '旧分类',
      coverAssetId: 'covers/old.png',
    );

    await commands.updateNovel(
      work: partial,
      title: const Optional.present('新标题'),
    );
    var stored = (await db.novelDao.get('partial'))!;
    expect(stored.title, '新标题');
    expect(stored.description, '旧简介');
    expect(stored.authorName, '旧作者');
    expect(stored.category, '旧分类');
    expect(stored.coverAssetId, 'covers/old.png');

    await commands.updateNovel(
      work: partial,
      cover: const Optional.present(null),
    );
    stored = (await db.novelDao.get('partial'))!;
    expect(stored.coverAssetId, isNull);
    expect(stored.title, '新标题');
  });

  test(
    'the same work ID from another source cannot change local data',
    () async {
      final commands = container.read(novelCommandsProvider(localSource));
      final foreign = (source: _remote, workId: 'work');

      await expectLater(
        () => commands.clearNovelDraft(foreign),
        throwsStateError,
      );
      await expectLater(() => commands.deleteNovel(foreign), throwsStateError);
      await expectLater(
        () => commands.updateNovelStatus(work: foreign, status: 'completed'),
        throwsStateError,
      );
      await expectLater(
        () => commands.updateNovel(
          work: foreign,
          title: const Optional.present('Hijacked'),
        ),
        throwsStateError,
      );

      final stored = (await db.novelDao.get('work'))!;
      expect(stored.draft, isTrue);
      expect(stored.title, 'Draft');
      expect(stored.status, isNot('completed'));
    },
  );

  test('a denied edit cannot acquire commands even outside the shelf', () {
    final readOnly = ProviderContainer.test(
      overrides: [
        workspaceCapabilitiesProvider(
          localSource,
        ).overrideWithValue(const WorkspaceCapabilities(canReadModels: true)),
      ],
    );
    expect(
      () => readOnly.read(novelCommandsProvider(localSource)),
      throwsA(
        predicate((error) => error.toString().contains('workspace.read_only')),
      ),
    );
  });

  test('a non-local source has no write entry', () {
    expect(
      () => container.read(novelCommandsProvider(_remote)),
      throwsA(
        predicate((error) => error.toString().contains('workspace.read_only')),
      ),
    );
  });
}
