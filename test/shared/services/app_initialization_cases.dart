// 职责: App initialization helpers 回归测试 — 验证 onboarding 与 feature usage 记录清理。
// 关联文件:
//   lib/shared/services/app_initialization.dart
//   lib/shared/database/app_database.dart
// 遵循的 Rules:
//   .agents/rules/db-migration.md
import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/services/app_initialization.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTest(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'director props migrate once to the configured shared workspace',
    () async {
      final support = await Directory.systemTemp.createTemp('props-startup-');
      addTearDown(() => support.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => support.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final external = await support.createTemp('external-');
      await RevericPaths.initialize(fileWorkspaceParent: external.path);
      final old = await Directory(
        p.join(support.path, 'director_props'),
      ).create();
      final bytes = await File(
        'assets/director/models/props/cube.glb',
      ).readAsBytes();
      final digest = sha256.convert(bytes).toString();
      final file = await File(
        p.join(old.path, '$digest.glb'),
      ).writeAsBytes(bytes);
      await File(p.join(old.path, '$digest.json')).writeAsString(
        jsonEncode({
          'name': 'Cube',
          'size': [1, 1, 1],
        }),
      );
      final task = defaultAppInitializationTasks().singleWhere(
        (task) => task.id == 'director_props_v1',
      );
      await ensureAppInitializationTasks(database: db, tasks: [task]);
      expect(
        await db.appStateDao.has('app_initialization.director_props_v1'),
        isTrue,
      );
      final row = await db.select(db.directorProps).getSingle();
      final copy = File(p.join(external.path, row.path));
      expect(await copy.readAsBytes(), bytes);
      expect(await file.readAsBytes(), bytes);
      final modified = DateTime.utc(2020);
      await copy.setLastModified(modified);
      await ensureAppInitializationTasks(database: db, tasks: [task]);
      expect((await copy.lastModified()).toUtc(), modified);
    },
  );

  test(
    'restores bundled voice files when startup uses a different workspace',
    () async {
      final support = await Directory.systemTemp.createTemp('reveric-support-');
      final external = await Directory.systemTemp.createTemp(
        'reveric-workspace-',
      );
      addTearDown(() async {
        await support.delete(recursive: true);
        await external.delete(recursive: true);
      });
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => support.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

      const taskId = 'default_builtin_voices_v1';
      final task = defaultAppInitializationTasks().singleWhere(
        (task) => task.id == taskId,
      );
      await RevericPaths.initialize(fileWorkspaceParent: external.path);
      await ensureAppInitializationTasks(database: db, tasks: [task]);

      final voice = productionBuiltinVoices.first;
      final asset = (await db.assetDao.getAsset(voice.assetId))!;
      final path = asset.path!;
      final original = File(p.join(external.path, path));
      final restored = File(p.join(support.path, path));
      expect(await original.exists(), isTrue);
      expect(await restored.exists(), isFalse);
      await db.appStateDao.set(
        key: 'app_initialization.$taskId',
        value: DateTime(2026).toIso8601String(),
      );

      await RevericPaths.initialize();
      await ensureAppInitializationTasks(database: db, tasks: [task]);

      expect(await restored.exists(), isTrue);
      expect(await restored.readAsBytes(), await original.readAsBytes());
      final restoredAsset = (await db.assetDao.getAsset(voice.assetId))!;
      expect(restoredAsset.path, path);
      expect(restoredAsset.createdAt, asset.createdAt);
      expect(
        await db.select(db.assets).get(),
        hasLength(productionBuiltinVoices.length),
      );
    },
  );

  test('clears onboarding app states and all feature usage rows', () async {
    await markOnboardingCompleted(db);
    await db.appStateDao.set(
      key: appStateKeyChatOnboardingShown,
      value: DateTime.now().toIso8601String(),
    );
    await db.appStateDao.set(key: 'unrelated_state', value: 'keep');
    final now = DateTime.now();
    await db
        .into(db.featureUsages)
        .insert(
          FeatureUsagesCompanion.insert(
            featureId: 'feature_onboarding.cover_studio',
            firstUsedAt: now,
            lastUsedAt: now,
          ),
        );

    await clearOnboardingAndFeatureUsageRecords(db);

    expect(await db.appStateDao.has(appStateKeyOnboardingCompleted), isFalse);
    expect(await db.appStateDao.has(appStateKeyChatOnboardingShown), isFalse);
    expect(await db.appStateDao.get('unrelated_state'), 'keep');
    expect(await db.select(db.featureUsages).get(), isEmpty);
  });

  test('adds general once to previously initialized installations', () async {
    await db.appStateDao.set(
      key: 'app_initialization.default_global_agents_v1',
      value: DateTime(2026).toIso8601String(),
    );
    final tasks = defaultAppInitializationTasks()
        .where(
          (task) => const {
            'default_global_agents_v1',
            'default_general_subagent_v1',
          }.contains(task.id),
        )
        .toList();
    await ensureAppInitializationTasks(database: db, tasks: tasks);
    final agent = (await db.globalAgentDao.getByScope(agentScopeGlobal)).single;
    expect(agent.slug, 'general');
    expect(agent.name, '通用助手');
    expect(agent.category, 'subagent');
    expect(agent.mode, 'chat');
    expect(agent.enabled, isTrue);
    expect(agent.useCustomPrompt, isFalse);

    await ensureAppInitializationTasks(database: db, tasks: tasks);
    final afterRerun = await db.globalAgentDao.getByScope(agentScopeGlobal);
    expect(afterRerun.single.id, agent.id);
  });

  test(
    'seeds production_review for existing users who already ran default_global_agents_v1',
    () async {
      await db.appStateDao.set(
        key: 'app_initialization.default_global_agents_v1',
        value: DateTime(2026).toIso8601String(),
      );
      final agentTasks = defaultAppInitializationTasks()
          .where(
            (task) =>
                task.id == 'default_global_agents_v1' ||
                task.id == 'default_production_review_subagent_v1',
          )
          .toList();

      await ensureAppInitializationTasks(database: db, tasks: agentTasks);

      final agents = await db.globalAgentDao.getByScope(agentScopeGlobal);
      expect(agents.map((agent) => agent.slug), ['production_review']);
      expect(agents.single.name, '制片审查');
      expect(agents.single.category, 'subagent');
      expect(agents.single.useCustomPrompt, isFalse);

      // 再次运行保持幂等，不重复写入。
      await ensureAppInitializationTasks(database: db, tasks: agentTasks);
      final afterRerun = await db.globalAgentDao.getByScope(agentScopeGlobal);
      expect(afterRerun, hasLength(1));
    },
  );
}
