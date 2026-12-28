// 职责: 验证第三方供应商种子只执行一次，并保留已有配置与删除记录。
// 关联文件:
//   lib/shared/services/initialization/provider_seeds.dart
//   lib/shared/services/app_initialization.dart
//   lib/shared/database/daos/ai_provider_dao.dart
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/services/app_initialization.dart';
import 'package:reveric/shared/services/initialization/provider_seeds.dart';

void main() {
  late AppDatabase database;
  setUp(() => database = AppDatabase.forTest(NativeDatabase.memory()));
  tearDown(() => database.close());

  test(
    'APIBar starts disabled and keeps edits and soft deletion on restart',
    () async {
      final task = defaultAppInitializationTasks().singleWhere(
        (task) => task.id == 'default_apibar_provider_v1',
      );
      await ensureAppInitializationTasks(database: database, tasks: [task]);
      final dao = database.aiProviderDao;
      final provider = (await dao.getById('apibar'))!;
      expect(provider.name, 'APIBar');
      expect(provider.type, 'apibar');
      expect(provider.builtin, isTrue);
      expect(provider.enabled, isFalse);
      expect(provider.apiKey, isEmpty);
      expect(provider.canDelete, isTrue);
      expect(provider.effectiveBaseUrl, 'https://apibar.net/v1');
      await dao.upsert(
        provider.copyWith(
          enabled: true,
          apiKey: 'user-key',
          models: ['glm-5.3'],
        ),
      );
      await seedDefaultApiBarProvider(database);
      final saved = (await dao.getById('apibar'))!;
      expect(saved.apiKey, 'user-key');
      expect(saved.enabled, isTrue);
      expect(saved.models, ['glm-5.3']);
      await dao.softDelete('apibar');
      await seedDefaultApiBarProvider(database);
      await ensureAppInitializationTasks(database: database, tasks: [task]);
      expect(await dao.getById('apibar'), isNull);
      expect(await dao.getAllIncludingDeleted(), hasLength(1));
    },
  );

  test('Default providers start with ModelGo, 88API and APIBar', () async {
    final tasks = defaultAppInitializationTasks()
        .where(
          (task) =>
              task.id.startsWith('default_') &&
              task.id.endsWith('_provider_v1'),
        )
        .toList();
    await ensureAppInitializationTasks(database: database, tasks: tasks);
    final providers = await database.aiProviderDao.getAll();
    final ordered = AiSettings.mergeWithRequiredProviders(providers);
    expect(ordered.map((provider) => provider.id).take(3), [
      'modelgo',
      'api88',
      'apibar',
    ]);
  });

  test('ModelGo upgrade keeps user settings and soft deletions', () async {
    final task = defaultAppInitializationTasks().singleWhere(
      (task) => task.id == 'default_modelgo_provider_v1',
    );
    await ensureAppInitializationTasks(database: database, tasks: [task]);
    final dao = database.aiProviderDao;
    final provider = (await dao.getById('modelgo'))!;
    expect(provider.builtin, isTrue);
    expect(provider.enabled, isFalse);
    expect(provider.apiKey, isEmpty);
    expect(provider.effectiveBaseUrl, 'https://api.modelgo.ai/v1');
    await dao.upsert(
      provider.copyWith(
        enabled: true,
        apiKey: 'user-key',
        videoModels: ['doubao-seedance-2.5'],
      ),
    );
    await seedDefaultModelGoProvider(database);
    final saved = (await dao.getById('modelgo'))!;
    expect(saved.apiKey, 'user-key');
    expect(saved.availableVideoModels, ['doubao-seedance-2.5']);
    expect(saved.enabled, isTrue);
    await dao.softDelete(provider.id);
    await seedDefaultModelGoProvider(database);
    await ensureAppInitializationTasks(database: database, tasks: [task]);
    expect(await dao.getById('modelgo'), isNull);
    expect(await dao.getAllIncludingDeleted(), hasLength(1));
  });

  test(
    'CompShare is seeded on upgrade and preserves edits and deletion',
    () async {
      await database.appStateDao.set(
        key: 'app_initialization.default_bach_provider_v1',
        value: 'done',
      );
      final task = defaultAppInitializationTasks().singleWhere(
        (task) => task.id == 'default_compshare_provider_v1',
      );
      await ensureAppInitializationTasks(database: database, tasks: [task]);
      final provider = (await database.aiProviderDao.getById('compshare'))!;
      expect(provider.builtin, isTrue);
      expect(provider.enabled, isFalse);
      expect(provider.apiKey, isEmpty);
      expect(provider.supportedModelKinds, {
        AiModelKind.image,
        AiModelKind.video,
        AiModelKind.audio,
      });
      expect(provider.videoModels, ['MiniMax-H3']);
      expect(provider.imageModels, ['Qwen-Image-2.1', 'MiniMax-H3-Image']);
      expect(provider.audioModels, ['indextts2', 'indextts2.5']);
      expect(provider.effectiveBaseUrl, 'https://cp.compshare.cn/minimax');

      await database.aiProviderDao.upsert(
        provider.copyWith(
          apiKey: 'configured-key',
          enabled: true,
          imageModels: const [],
          audioModels: const [],
        ),
      );
      await seedDefaultCompshareProvider(database);
      await ensureAppInitializationTasks(
        database: database,
        tasks: defaultAppInitializationTasks()
            .where((task) => task.id.contains('compshare'))
            .toList(),
      );
      final edited = (await database.aiProviderDao.getById(provider.id))!;
      expect(edited.enabled, isTrue);
      expect(edited.apiKey, 'configured-key');
      expect(edited.imageModels, isEmpty);
      expect(edited.audioModels, isEmpty);

      await database.aiProviderDao.softDelete(provider.id);
      await ensureAppInitializationTasks(database: database, tasks: [task]);
      await seedDefaultCompshareProvider(database);
      expect(await database.aiProviderDao.getById(provider.id), isNull);
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(1),
      );
    },
  );

  test(
    'Bach initializes on upgrade and preserves its settings and deletion',
    () async {
      await database.appStateDao.set(
        key: 'app_initialization.default_noonoo_provider_v1',
        value: 'done',
      );
      final tasks = defaultAppInitializationTasks()
          .where((task) => task.id == 'default_bach_provider_v1')
          .toList();
      expect(tasks, hasLength(1));
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      final provider = (await database.aiProviderDao.getById('bach'))!;
      expect(provider.builtin, isTrue);
      expect(provider.enabled, isFalse);
      expect(provider.apiKey, isEmpty);
      expect(provider.effectiveBaseUrl, 'https://api-gen-na.bach.art/api/vdr');
      expect(provider.supportedModelKinds, {AiModelKind.video});
      expect(provider.videoModels, [
        'Bach-1.0-Pro',
        'Bach-1.0-Pro-Ads',
        'Bach-1.0-Pro-Film',
      ]);
      final configured = provider.copyWith(
        apiKey: 'configured-key',
        enabled: true,
        videoModels: ['Bach-1.0-Pro-Ads'],
      );
      await database.aiProviderDao.upsert(configured);
      await seedDefaultBachProvider(database);
      final saved = (await database.aiProviderDao.getById(provider.id))!;
      expect(saved.apiKey, configured.apiKey);
      expect(saved.videoModels, configured.videoModels);
      expect(saved.enabled, isTrue);
      await database.aiProviderDao.softDelete(provider.id);
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      await seedDefaultBachProvider(database);
      expect(await database.aiProviderDao.getById(provider.id), isNull);
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(1),
      );
    },
  );

  test('Infistar has no automatic initialization task', () {
    expect(
      defaultAppInitializationTasks().map((task) => task.id),
      isNot(contains('default_infistar_provider_v1')),
    );
    expect(aiProviderBuiltinById('infistar'), isNull);
  });

  test(
    'seeds only DeepSeek once and never recreates deleted providers',
    () async {
      final tasks = defaultAppInitializationTasks()
          .where((task) => task.id == 'default_third_party_providers_v1')
          .toList();
      expect(tasks, hasLength(1));
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      expect(
        (await database.aiProviderDao.getAll()).map((p) => p.id),
        unorderedEquals(['deepseek']),
      );
      const key = 'app_initialization.default_third_party_providers_v1';
      final completedAt = await database.appStateDao.get(key);
      expect(completedAt, isNotNull);
      await database.aiProviderDao.softDelete('deepseek');
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      expect(await database.appStateDao.get(key), completedAt);
      expect(await database.aiProviderDao.getById('deepseek'), isNull);
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(1),
      );
    },
  );

  test(
    '88API is seeded after DeepSeek initialization and stays deleted',
    () async {
      await database.appStateDao.set(
        key: 'app_initialization.default_third_party_providers_v1',
        value: 'done',
      );
      final tasks = defaultAppInitializationTasks()
          .where((task) => task.id == 'default_api88_provider_v1')
          .toList();
      expect(tasks, hasLength(1));
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      final provider = (await database.aiProviderDao.getById('api88'))!;
      expect(provider.type, 'api88');
      expect(provider.name, '88API');
      expect(provider.effectiveBaseUrl, 'https://api.88api.net/v1');
      expect(provider.enabled, false);
      expect(provider.apiKey, isEmpty);
      expect(provider.models, isEmpty);
      expect(provider.canDelete, true);
      await database.aiProviderDao.softDelete(provider.id);
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      await seedDefaultApi88Provider(database);
      expect(await database.aiProviderDao.getById(provider.id), isNull);
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(1),
      );
    },
  );

  test('91Token seed preserves edits and deletion and precedes Bach', () async {
    final tasks = defaultAppInitializationTasks()
        .where((task) => task.id == 'default_token91_provider_v1')
        .toList();
    expect(tasks, hasLength(1));
    await ensureAppInitializationTasks(database: database, tasks: tasks);
    final provider = (await database.aiProviderDao.getById('token91'))!;
    expect(provider.type, 'token91');
    expect(provider.name, '91Token');
    expect(provider.enabled, false);
    expect(provider.apiKey, isEmpty);
    expect(provider.models, isEmpty);
    expect(provider.canDelete, true);
    expect(provider.supportedModelKinds, {
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
      AiModelKind.audio,
    });
    expect(provider.effectiveBaseUrl, 'https://api.91token.com/v1');
    final ordered = AiSettings.mergeWithRequiredProviders([
      aiProviderBuiltinById('apikey')!,
      aiProviderBuiltinById('deepseek')!,
      provider,
      aiProviderBuiltinById('bach')!,
      aiProviderBuiltinById('compshare')!,
      aiProviderBuiltinById('metaso')!,
      aiProviderBuiltinById('api88')!,
    ]);
    expect(ordered.map((p) => p.id), [
      'api88',
      'metaso',
      'compshare',
      'token91',
      'bach',
      'apikey',
      'deepseek',
    ]);
    await database.aiProviderDao.upsert(
      provider.copyWith(
        apiKey: 'user-key',
        models: ['gpt-6.1-sol'],
        enabled: true,
      ),
    );
    await seedDefaultToken91Provider(database);
    final edited = (await database.aiProviderDao.getById('token91'))!;
    expect(edited.apiKey, 'user-key');
    expect(edited.models, ['gpt-6.1-sol']);
    expect(edited.enabled, true);
    await database.aiProviderDao.softDelete('token91');
    await seedDefaultToken91Provider(database);
    await ensureAppInitializationTasks(database: database, tasks: tasks);
    expect(await database.aiProviderDao.getById('token91'), isNull);
    expect(await database.aiProviderDao.getAllIncludingDeleted(), hasLength(1));
  });

  test('APIKEY seed preserves edits and deletion and follows 88API', () async {
    final tasks = defaultAppInitializationTasks()
        .where((task) => task.id == 'default_apikey_provider_v1')
        .toList();
    expect(tasks, hasLength(1));
    await ensureAppInitializationTasks(database: database, tasks: tasks);
    final provider = (await database.aiProviderDao.getById('apikey'))!;
    expect(provider.enabled, false);
    expect(provider.apiKey, isEmpty);
    expect(provider.models, isEmpty);
    expect(provider.canDelete, true);
    expect(provider.supportedModelKinds, {
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
      AiModelKind.audio,
    });
    expect(provider.effectiveBaseUrl, 'https://api.apikey.fan/v1');
    final ordered = AiSettings.mergeWithRequiredProviders([
      provider,
      aiProviderBuiltinById('deepseek')!,
      aiProviderBuiltinById('metaso')!,
      aiProviderBuiltinById('api88')!,
    ]);
    expect(ordered.map((p) => p.id), ['api88', 'metaso', 'apikey', 'deepseek']);
    await database.aiProviderDao.upsert(
      provider.copyWith(
        apiKey: 'user-key',
        models: ['gpt-6.1-sol'],
        enabled: true,
      ),
    );
    await seedDefaultApikeyProvider(database);
    final edited = (await database.aiProviderDao.getById('apikey'))!;
    expect(edited.apiKey, 'user-key');
    expect(edited.models, ['gpt-6.1-sol']);
    expect(edited.enabled, true);
    await database.aiProviderDao.softDelete('apikey');
    await seedDefaultApikeyProvider(database);
    await ensureAppInitializationTasks(database: database, tasks: tasks);
    expect(await database.aiProviderDao.getById('apikey'), isNull);
    expect(await database.aiProviderDao.getAllIncludingDeleted(), hasLength(1));
  });

  test(
    'noonoo.ai seed preserves edits and deletion and follows APIKEY',
    () async {
      final tasks = defaultAppInitializationTasks()
          .where((task) => task.id == 'default_noonoo_provider_v1')
          .toList();
      expect(tasks, hasLength(1));
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      final provider = (await database.aiProviderDao.getById('noonoo'))!;
      expect(provider.type, 'noonoo');
      expect(provider.name, 'noonoo.ai');
      expect(provider.enabled, false);
      expect(provider.apiKey, isEmpty);
      expect(provider.models, isEmpty);
      expect(provider.canDelete, true);
      expect(provider.supportedModelKinds, {
        AiModelKind.chat,
        AiModelKind.image,
        AiModelKind.video,
        AiModelKind.audio,
      });
      expect(provider.effectiveBaseUrl, 'https://api.noonoo.ai/v1');
      final ordered = AiSettings.mergeWithRequiredProviders([
        provider,
        aiProviderBuiltinById('deepseek')!,
        aiProviderBuiltinById('apikey')!,
        aiProviderBuiltinById('token91')!,
        aiProviderBuiltinById('bach')!,
        aiProviderBuiltinById('metaso')!,
        aiProviderBuiltinById('api88')!,
        provider.copyWith(
          id: 'custom',
          name: 'A Custom Provider',
          builtin: false,
        ),
      ]);
      expect(ordered.map((p) => p.id), [
        'api88',
        'metaso',
        'token91',
        'bach',
        'apikey',
        'noonoo',
        'custom',
        'deepseek',
      ]);
      await database.aiProviderDao.upsert(
        provider.copyWith(
          apiKey: 'user-key',
          models: ['claude-sonnet-4-6'],
          enabled: true,
        ),
      );
      await seedDefaultNoonooProvider(database);
      final edited = (await database.aiProviderDao.getById('noonoo'))!;
      expect(edited.apiKey, 'user-key');
      expect(edited.models, ['claude-sonnet-4-6']);
      expect(edited.enabled, true);
      await database.aiProviderDao.softDelete('noonoo');
      await seedDefaultNoonooProvider(database);
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      expect(await database.aiProviderDao.getById('noonoo'), isNull);
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(1),
      );
    },
  );

  test(
    'METASO seed supplies video models once and preserves user configuration',
    () async {
      final tasks = defaultAppInitializationTasks()
          .where((task) => task.id == 'default_metaso_provider_v1')
          .toList();
      expect(tasks, hasLength(1));
      await ensureAppInitializationTasks(database: database, tasks: tasks);
      final provider = (await database.aiProviderDao.getById('metaso'))!;
      expect(provider.enabled, false);
      expect(provider.apiKey, isEmpty);
      expect(provider.videoModels, [
        'MiniMax-H3',
        'MiniMax-H3-priority',
        'happywan',
        'seedance-2.0',
        'seedance-2.0-mini',
      ]);
      await database.aiProviderDao.upsert(
        provider.copyWith(
          apiKey: 'user-key',
          enabled: true,
          videoModels: ['MiniMax-H3'],
        ),
      );
      await seedDefaultMetasoProvider(database);
      expect(
        (await database.aiProviderDao.getById('metaso'))!.apiKey,
        'user-key',
      );
      expect((await database.aiProviderDao.getById('metaso'))!.videoModels, [
        'MiniMax-H3',
      ]);
      await database.aiProviderDao.softDelete('metaso');
      await seedDefaultMetasoProvider(database);
      expect(await database.aiProviderDao.getById('metaso'), isNull);
    },
  );

  for (final deleted in [false, true]) {
    test(
      '88API seed uses its fixed ID independently of custom providers, deleted=$deleted',
      () async {
        final existing = aiProviderBuiltinById('api88')!.copyWith(
          id: 'custom-api88',
          builtin: false,
          apiKey: 'existing-key',
          baseUrl: 'https://api.88api.ai/v1',
          models: ['selected-model'],
          enabled: true,
        );
        await database.aiProviderDao.upsert(existing);
        if (deleted) {
          await database.aiProviderDao.softDelete(existing.id);
        }
        await seedDefaultApi88Provider(database);
        await seedDefaultApi88Provider(database);
        final providers = await database.aiProviderDao.getAllIncludingDeleted();
        expect(providers, hasLength(2));
        expect(await database.aiProviderDao.getById('api88'), isNotNull);
        final custom = providers.singleWhere(
          (provider) => provider.id == existing.id,
        );
        expect(custom.apiKey, existing.apiKey);
        expect(custom.effectiveBaseUrl, 'https://api.88api.ai/v1');
        expect(custom.models, existing.models);
        expect(custom.enabled, true);
        expect(
          await database.aiProviderDao.getById(existing.id),
          deleted ? isNull : isNotNull,
        );
      },
    );
  }

  test(
    'upgrade and retry preserve edits, custom providers and tombstones',
    () async {
      final configured = aiProviderBuiltinById(
        'deepseek',
      )!.copyWith(apiKey: 'test-key', models: ['my-model']);
      final custom = configured.copyWith(id: 'custom', builtin: false);
      await database.aiProviderDao.upsert(configured);
      await database.aiProviderDao.upsert(custom);
      await database.aiProviderDao.upsert(aiProviderBuiltinById('openai')!);
      await database.aiProviderDao.softDelete('openai');
      await seedDefaultThirdPartyProviders(database);
      await seedDefaultThirdPartyProviders(database);
      expect(
        (await database.aiProviderDao.getById('deepseek'))!.apiKey,
        'test-key',
      );
      expect((await database.aiProviderDao.getById('deepseek'))!.models, [
        'my-model',
      ]);
      expect(await database.aiProviderDao.getById('custom'), isNotNull);
      expect(await database.aiProviderDao.getById('openai'), isNull);
      await database.aiProviderDao.saveAll(
        await database.aiProviderDao.getAll(),
      );
      expect(
        await database.aiProviderDao.getAllIncludingDeleted(),
        hasLength(3),
      );
      expect(await database.aiProviderDao.getById('openai'), isNull);
    },
  );
}
