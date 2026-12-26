// 职责: 验证作品查询契约的本机实现、来源校验，以及作品 Provider 通过查询装配读取。
// 关联文件:
//   lib/shared/services/novel_queries.dart
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/database/daos/novel_dao.dart

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/novel_queries.dart';

const SourceRef _remote = (sourceId: 'remote_pc');

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTest(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('LocalNovelQueries', () {
    test(
      'reads active works including drafts and hides deleted ones',
      () async {
        await db.novelDao.create(id: 'shelf', title: '书架作品', description: '');
        await db.novelDao.create(
          id: 'draft',
          title: '草稿',
          description: '',
          draft: true,
        );
        await db.novelDao.create(id: 'gone', title: '已删除', description: '');
        await db.novelDao.softDelete('gone');
        final queries = LocalNovelQueries(db);

        final works = await queries.watchWorks(localSource).first;
        expect(works.map((work) => work.id).toSet(), {'shelf', 'draft'});
        expect((await queries.getWork(localWorkRef('draft')))?.title, '草稿');
        expect(await queries.getWork(localWorkRef('gone')), isNull);
        expect(await queries.watchWork(localWorkRef('gone')).first, isNull);
      },
    );

    test('watchWork follows updates and deletion of the work', () async {
      await db.novelDao.create(id: 'w1', title: '原名', description: '');
      final queries = LocalNovelQueries(db);

      final events = queries.watchWork(localWorkRef('w1'));
      final expectation = expectLater(
        events.map((work) => work?.id),
        emitsInOrder(['w1', null]),
      );
      await Future<void>.delayed(Duration.zero);
      await db.novelDao.softDelete('w1');
      await expectation;
    });

    test('findWorkByTitle only matches shelf works', () async {
      await db.novelDao.create(
        id: 'draft',
        title: '同名',
        description: '',
        draft: true,
      );
      final queries = LocalNovelQueries(db);
      expect(await queries.findWorkByTitle(localSource, '同名'), isNull);

      await db.novelDao.create(id: 'shelf', title: '同名', description: '');
      expect((await queries.findWorkByTitle(localSource, '同名'))?.id, 'shelf');
    });

    test('rejects refs from another source instead of reading local data', () {
      final queries = LocalNovelQueries(db);
      final remoteWork = (source: _remote, workId: 'shelf');

      expect(() => queries.watchWorks(_remote), throwsStateError);
      expect(() => queries.watchWork(remoteWork), throwsStateError);
      expect(() => queries.getWork(remoteWork), throwsStateError);
      expect(() => queries.findWorkByTitle(_remote, '同名'), throwsStateError);
    });
  });

  group('novel providers', () {
    test('read works through the queries bound to the source', () async {
      await db.novelDao.create(id: 'w1', title: '作品', description: '');
      final queries = _RecordingQueries(LocalNovelQueries(db));
      final container = ProviderContainer.test(
        overrides: [
          novelQueriesProvider(localSource).overrideWithValue(queries),
        ],
      );
      final works = novelsProvider(localSource);
      final work = novelProvider(localWorkRef('w1'));
      container.listen(works, (_, _) {});
      container.listen(work, (_, _) {});

      expect((await container.read(works.future)).map((novel) => novel.id), [
        'w1',
      ]);
      expect((await container.read(work.future))?.title, '作品');
      expect(queries.calls, ['watchWorks:local', 'watchWork:local/w1']);
    });

    test('an unknown source has no queries', () {
      final container = ProviderContainer.test(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );

      expect(
        () => container.read(novelQueriesProvider(_remote)),
        throwsA(
          predicate(
            (error) =>
                error.toString().contains('workspace.source_unavailable'),
          ),
        ),
      );
    });
  });
}

final class _RecordingQueries implements NovelQueries {
  _RecordingQueries(this._inner);

  final NovelQueries _inner;
  final calls = <String>[];

  @override
  Stream<List<Novel>> watchWorks(SourceRef source) {
    calls.add('watchWorks:${source.sourceId}');
    return _inner.watchWorks(source);
  }

  @override
  Stream<Novel?> watchWork(WorkRef work) {
    calls.add('watchWork:${work.source.sourceId}/${work.workId}');
    return _inner.watchWork(work);
  }

  @override
  Future<Novel?> getWork(WorkRef work) => _inner.getWork(work);

  @override
  Future<Novel?> findWorkByTitle(SourceRef source, String title) =>
      _inner.findWorkByTitle(source, title);
}
