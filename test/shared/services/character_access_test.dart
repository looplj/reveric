// 职责: 验证人物按来源和作品隔离、部分写入、审阅及跨入口更新。
// 关联文件:
//   lib/shared/providers/character_providers.dart
//   lib/shared/services/character_queries.dart
//   lib/shared/services/character_commands.dart
//   lib/shared/services/working_overlay.dart

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/character_patch.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/character_queries.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'other'), workId: 'work');
  late AppDatabase app;
  late NovelContentDatabase db;
  late NovelContentDatabase otherDb;
  late ProviderContainer container;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    otherDb = NovelContentDatabase.forTest(NativeDatabase.memory());
    await app.novelDao.create(
      id: work.workId,
      title: 'work',
      description: '',
      contentDatabasePath: 'test',
    );
    container = ProviderContainer.test(
      overrides: [
        characterQueriesProvider(remote).overrideWith(
          (ref) async => LocalCharacterQueries(
            work,
            NovelContentService(otherDb, novelId: work.workId),
          ),
        ),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteProfiles.name: (_) => LocalCharacterQueries(
                work,
                NovelContentService(otherDb, novelId: work.workId),
              ).watchProfiles(),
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
    await otherDb.close();
    await app.close();
  });

  test('identical IDs stay isolated when switching query sources', () async {
    final commands = await container.read(
      characterCommandsProvider(work).future,
    );
    final id = await commands.createCharacterProfile(name: '甲');
    final profile = (await db.characterProfileDao.getById(id))!;
    await otherDb.characterProfileDao.upsert(profile.copyWith(name: '乙'));
    final localList = characterProfilesProvider(work);
    final otherList = characterProfilesProvider(remote);
    container.listen(localList, (_, _) {});
    container.listen(otherList, (_, _) {});
    expect((await container.read(localList.future)).single.name, '甲');
    expect((await container.read(otherList.future)).single.name, '乙');
    await expectLater(
      container.read(characterCommandsProvider(remote).future),
      throwsA(anything),
    );
    expect(
      () => commands.saveChanges((
        work: remote,
        characterId: id,
      ), const CharacterPatch(name: Optional.present('不应写入'))),
      throwsStateError,
    );
    await commands.deleteCharacterProfile(id);
    expect(await db.characterProfileDao.getById(id), isNull);
    expect((await container.read(otherList.future)).single.name, '乙');
    await expectLater(
      commands.updateCharacterProfile(
        entryId: id,
        patch: const CharacterPatch(name: Optional.present('不能更新已删除人物')),
      ),
      throwsStateError,
    );
  });

  test(
    'manual and Agent changes keep unrelated edits, photos and references',
    () async {
      final commands = await container.read(
        characterCommandsProvider(work).future,
      );
      final queries = await container.read(
        characterQueriesProvider(work).future,
      );
      final id = await commands.createCharacterProfile(
        name: '甲',
        biography: '旧小传',
      );
      final target = (work: work, characterId: id);
      await commands.addCharacterPhotos(id, ['a', 'b']);
      final changes = await commands.saveChanges(
        target,
        const CharacterPatch(biography: Optional.present('新小传')),
        agent: (sessionId: 'session', turnId: 'turn', toolName: 'Write'),
      );
      expect(changes.single.sourceTurnId, 'turn');
      expect(changes.single.oldText, '旧小传');
      await commands.saveChanges(
        target,
        const CharacterPatch(name: Optional.present('乙')),
      );
      await commands.updateCharacterProfile(
        entryId: id,
        patch: const CharacterPatch(
          tags: Optional.present(['标签']),
          avatarAssetId: Optional.present('a'),
        ),
      );
      await commands.removeCharacterPhoto(id, 'b');
      await expectLater(
        commands.updateCharacterProfile(
          entryId: id,
          patch: const CharacterPatch(
            firstAppearChapterId: Optional.present('foreign'),
            name: Optional.present('失败的改名'),
          ),
        ),
        throwsArgumentError,
      );
      final saved = (await queries.getProfile(id))!;
      expect(
        (saved.name, saved.biography, saved.avatarAssetId),
        ('乙', '新小传', 'a'),
      );
      expect(saved.tags, ['标签']);
      expect(saved.photos!.single.assetId, 'a');
      await commands.updateCharacterProfile(
        entryId: id,
        patch: const CharacterPatch(avatarAssetId: Optional.present(null)),
      );
      expect((await queries.getProfile(id))!.avatarAssetId, isNull);
    },
  );
}
