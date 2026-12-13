// 职责: 验证远程 Assistant 的作品列表和编辑回调。
// 关联文件:
//   lib/shared/providers/remote_bridge_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/database/daos/novel_dao.dart
//   lib/shared/models/novel.dart

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/novel_queries.dart';
import 'package:reveric/shared/providers/remote_bridge_providers.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('list_novels excludes quick-start drafts', () async {
    final database = AppDatabase.forTest(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        novelQueriesProvider(
          localSource,
        ).overrideWithValue(LocalNovelQueries(database)),
        appDatabaseProvider.overrideWith(
          (ref) => throw StateError('unexpected local read'),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    await database.novelDao.create(
      id: 'shelf-novel',
      title: 'Shelf Novel',
      description: '',
    );
    await database.novelDao.create(
      id: 'quick-start-draft',
      title: 'Quick Start Draft',
      description: '',
      draft: true,
    );

    final listNovels = container.read(assistantNovelListCallbackProvider);
    final result = await listNovels();

    expect(result.map((novel) => novel['id']), ['shelf-novel']);
  });

  test('edit_novel updates only supplied fields', () async {
    await PromptTemplateService.loadAll();
    final database = AppDatabase.forTest(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    await database.novelDao.create(
      id: 'work',
      title: 'Original title',
      description: 'Original description',
      authorName: 'Original author',
      tags: ['Original tag'],
      coverAssetId: 'cover',
    );
    final edit = container.read(assistantCoordinatorProvider).editNovel;

    expect(await edit('work', {'authorName': 'Updated author', 'tags': []}), {
      'ok': true,
      'novel_id': 'work',
    });
    final stored = (await database.novelDao.get('work'))!;
    expect(stored.authorName, 'Updated author');
    expect(stored.tags, isEmpty);
    expect(stored.title, 'Original title');
    expect(stored.description, 'Original description');
    expect(stored.coverAssetId, 'cover');

    expect(await edit('missing', {'title': 'Updated title'}), {
      'ok': false,
      'error': 'novel not found: missing',
    });
  });
}
