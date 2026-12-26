// 职责: 验证建模源码的作品隔离、版本并发保护与失败后的发布边界。
// 关联文件:
//   lib/shared/services/director/model_library.dart
//   lib/shared/services/director/model_build_orchestrator.dart
//   lib/shared/services/director/prop_library.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/model_build_orchestrator.dart';
import 'package:reveric/shared/services/director/model_library.dart';
import 'package:reveric/shared/services/director/prop_library.dart';

Matcher _throws(String code) =>
    throwsA(isA<BobException>().having((e) => e.code, 'code', code));

void main() {
  late Directory support;
  late ModelLibrary library;
  late ModelBuildOrchestrator models;
  setUp(() async {
    support = await Directory.systemTemp.createTemp('director_models_');
    library = ModelLibrary('work', support: support);
    models = ModelBuildOrchestrator('work', support: support);
  });
  tearDown(() async {
    await support.delete(recursive: true);
  });

  final prop = LocalProp(
    geometry: 'prop.local.${'a' * 64}.v1',
    name: '铜环',
    size: [1, 2, 3],
  );
  Future<Map<String, dynamic>> save({
    String? id,
    int? base,
    String source = 'ring = torus(1,0.1)',
    Future<LocalProp> Function()? insert,
  }) => library.publish(
    modelId: id,
    expectedRevision: base,
    name: prop.name,
    source: source,
    diagnostics: {
      'engine': 'bob',
      'parts': {
        'ring': {'tris': 500},
      },
    },
    importProp: insert ?? () async => prop,
  );

  test(
    'identical GLB can belong to separate models and immutable revisions',
    () async {
      final first = await save();
      final id = first['model_id'] as String;
      final second = await save(
        id: id,
        base: 1,
        source: '# new source\nring = torus(1,0.1)',
      );
      expect(second['revision'], 2);
      expect(second['geometry_key'], first['geometry_key']);
      final reopened = ModelBuildOrchestrator('work', support: support);
      expect(
        (await reopened.read(id, revision: 1))['source'],
        'ring = torus(1,0.1)',
      );
      final latest = await reopened.read(id);
      expect(latest['source'], startsWith('# new source'));
      expect(latest['diagnostics'], second['diagnostics']);
      expect(jsonDecode(jsonEncode(latest)), latest);
      expect((await save())['model_id'], isNot(id));
      final page = await models.list(limit: 1);
      expect(page['total'], 2);
      expect(page['next_offset'], 1);
      final end = await models.list(offset: 1, limit: 1);
      expect(end.containsKey('next_offset'), isFalse);
      final summaries = [...page['entries'] as List, ...end['entries'] as List];
      expect(summaries.map((e) => e['model_id']).toSet(), hasLength(2));
      for (final item in summaries) {
        expect(item.containsKey('source'), isFalse);
        expect(item.containsKey('diagnostics'), isFalse);
        expect(item['revision'], item['model_id'] == id ? 2 : 1);
      }
      final other = ModelBuildOrchestrator('Work', support: support);
      expect((await other.list())['entries'], isEmpty);
      await expectLater(other.read(id), _throws('not_found'));
      await expectLater(
        other.build(
          name: 'test',
          source: 'x',
          modelId: id,
          expectedRevision: 2,
        ),
        _throws('not_found'),
      );
    },
  );

  test('two writers at the same base cannot replace each other', () async {
    final id = (await save())['model_id'] as String;
    final entered = Completer<void>();
    final finish = Completer<LocalProp>();
    final pending = save(
      id: id,
      base: 1,
      insert: () {
        entered.complete();
        return finish.future;
      },
    );
    await entered.future;
    expect((await models.read(id))['revision'], 1);
    await expectLater(save(id: id, base: 1), _throws('conflict'));
    finish.complete(prop);
    expect((await pending)['revision'], 2);
    await expectLater(
      models.build(name: 'test', source: 'x', modelId: id, expectedRevision: 1),
      _throws('conflict'),
    );
    expect((await models.read(id))['revision'], 2);
  });

  test(
    'failed imports leave no revision or pending copy and allow retry',
    () async {
      final id = (await save())['model_id'] as String;
      await expectLater(
        save(
          id: id,
          base: 1,
          insert: () async => throw const FormatException('GLB'),
        ),
        throwsFormatException,
      );
      expect((await models.read(id))['revision'], 1);
      await expectLater(models.read(id, revision: 2), _throws('not_found'));
      final files = await support.list(recursive: true).toList();
      expect(
        files.where((e) => p.basename(e.path).startsWith('.pending-')),
        isEmpty,
      );
      expect((await save(id: id, base: 1))['revision'], 2);
    },
  );

  test('preflight rejects malformed and incomplete edit addresses', () async {
    await expectLater(models.read('../model_bad'), _throws('invalid_argument'));
    await expectLater(models.list(limit: 51), _throws('invalid_argument'));
    await expectLater(models.list(offset: -1), _throws('invalid_argument'));
    await expectLater(
      models.build(name: '../unsafe', source: 'a'),
      _throws('invalid_argument'),
    );
    await expectLater(
      models.build(name: 'ok', source: 'a', expectedRevision: 1),
      _throws('invalid_argument'),
    );
    await expectLater(
      models.build(name: 'ok', source: 'a', modelId: 'missing'),
      _throws('invalid_argument'),
    );
    expect(await support.list().toList(), isEmpty);
  });

  test('injectable BobRunner honors already-cancelled builds', () async {
    final orchestrator = ModelBuildOrchestrator(
      'work',
      support: support,
      runner: const BobRunner(executable: 'missing-bob'),
    );
    await expectLater(
      orchestrator.build(
        name: 'cube',
        source: 'a = box(1)',
        cancelled: Future<void>.value(),
      ),
      _throws('cancelled'),
    );
  });

  if (!Platform.isWindows) {
    test('does not follow a linked source or a linked shelf', () async {
      final id = (await save())['model_id'] as String;
      final source =
          (await support
                  .list(recursive: true)
                  .where((e) => p.basename(e.path) == 'source.pipe')
                  .single)
              as File;
      final private = await source.rename(p.join(support.path, 'private'));
      await Link(source.path).create(private.path);
      await expectLater(models.read(id), _throws('storage_error'));
      expect((await models.list())['total'], 1);
      final old = await Directory(
        p.join(support.path, 'director_models'),
      ).rename(p.join(support.path, 'elsewhere'));
      await Link(p.join(support.path, 'director_models')).create(old.path);
      await expectLater(models.list(), _throws('storage_error'));
    });
  }
}
