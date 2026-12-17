// 职责: 在最新导演调度文档上原子编辑子资源，并按 AI 回合保留修改前快照。
// 关联文件:
//   lib/shared/services/screenplay/staging.dart
//   lib/shared/models/director/document.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/director/prop_library.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:uuid/uuid.dart';
import '../../database/novel_content_database.dart';
import '../../models/director/document.dart';
import '../../models/production/settings.dart';
import '../storyboard/service.dart';
import '../director/commands.dart';
import '../director/batch_commands.dart';
import '../director/file_output.dart';
import '../director/prop_library.dart';
import '../director/renderer.dart';
import '../director/storage.dart';
import 'staging.dart';

class StagingEditService {
  StagingEditService(
    this.database, {
    this.previewRenderer = DirectorRenderer.new,
    this.previewWorkspace = DirectorFileOutput.workspace,
  });
  final FrameRenderer Function() previewRenderer;
  final Future<DirectorStorage> Function(String, {required String novelId})
  previewWorkspace;
  final NovelContentDatabase database;
  static const collections = {
    'objects',
    'cameras',
    'tracks',
    'motion_paths',
    'camera_cuts',
    'camera_moves',
  };

  Future<VideoStagingRow> require(String id) async {
    final row = await database.screenplayDao.getStaging(id);
    if (row == null) {
      throw const DocumentError('staging', 'not_found');
    }
    return row;
  }

  /// 显式生成最新已保存文档的预览，不修改文档或历史。
  Future<void> preview(String id, {required String novelId}) async {
    final storage = await previewWorkspace(id, novelId: novelId);
    final document = await database.screenplayDao.serializeStaging(
      id,
      () async {
        final row = await require(id);
        if (row.document == null) {
          throw const DocumentError('document', 'not_initialized');
        }
        return DirectorDocument.fromJson(row.document!);
      },
    );
    await DirectorFileOutput.renderPreview(
      document,
      storage,
      renderer: previewRenderer(),
    );
  }

  Future<VideoStagingRow> create(String title, {Json? document}) async {
    final supplied = document == null
        ? null
        : DirectorDocument.fromJson(document);
    final objects = supplied?.objects ?? const <Json>[];
    // 本机模型需要读取文件并复核摘要，不能占用作品库写事务。
    await _validateAssetChanges(objects);
    final storyboard = StoryboardService(database);
    return storyboard.write('CREATE_STAGING', title, () async {
      final settings = await storyboard.requireSettings();
      final validated =
          supplied ??
          DirectorDocument.blank(title).mutate((json) {
            (json['output'] as Map).remove('aspect_mode');
            json['output']['width'] = settings.width;
            json['output']['height'] = settings.height;
          });
      await _validateCharacters(objects);
      final id = const Uuid().v4();
      await database.screenplayDao.createStaging(id, validated.title);
      await database.screenplayDao.saveStaging(
        id,
        validated.toJson(),
        title: validated.title,
        savedAt: DateTime.now(),
      );
      return require(id);
    });
  }

  Future<VideoStagingRow> duplicate(
    String id, {
    String? title,
    int? expectedVersion,
  }) async {
    await VideoStagingBinding.openFor(database.screenplayDao, id)?.flush();
    return database.screenplayDao.serializeStaging(id, () async {
      final source = await require(id);
      if (expectedVersion != null && source.version != expectedVersion) {
        throw const DocumentError('version', 'conflict');
      }
      if (source.document == null) {
        throw const DocumentError('document', 'not_initialized');
      }
      final parsed = DirectorDocument.fromJson(source.document!);
      final nextTitle = title ?? _defaultCopyTitle(parsed.title);
      final duplicated = parsed.instantiate().mutate(
        (j) => j['title'] = nextTitle,
      );
      await validateReferences(duplicated);
      return StoryboardService(database).write(
        'CREATE_STAGING',
        duplicated.title,
        () async {
          final newId = const Uuid().v4();
          await database.screenplayDao.createStaging(newId, duplicated.title);
          await database.screenplayDao.saveStaging(
            newId,
            duplicated.toJson(),
            title: duplicated.title,
            savedAt: DateTime.now(),
          );
          return require(newId);
        },
      );
    });
  }

  static String _defaultCopyTitle(String base) {
    const suffix = ' Copy';
    final trimmed = base.trim();
    if (trimmed.isEmpty) {
      return 'Staging Copy';
    }
    final candidate = '$trimmed$suffix';
    if (candidate.runes.length <= 80) {
      return candidate;
    }
    final prefix = String.fromCharCodes(
      trimmed.runes.take(80 - suffix.length),
    ).trimRight();
    return prefix.isEmpty ? 'Staging Copy' : '$prefix$suffix';
  }

  Future<VideoStagingRow> save(
    String id, {
    required String turnId,
    Json? document,
    String? title,
    List<Json> edits = const [],
    List<Json> commands = const [],
    List<Json>? commandResults,
  }) => database.screenplayDao.serializeStaging(id, () async {
    final row = await require(id);
    final current = row.document == null
        ? DirectorDocument.blank(row.title)
        : DirectorDocument.fromJson(row.document!);
    var json = document == null ? current.toJson() : cloneJson(document);
    if (json['id'] != current.id) {
      throw const DocumentError('id', 'immutable');
    }
    if (title != null) {
      json['title'] = title;
    }
    final additions = <String, int>{};
    for (final (index, edit) in edits.indexed) {
      applyEdit(json, edit, editIndex: index);
      if (edit['op'] == 'create' && !edit.containsKey('frame')) {
        additions[(edit['id'] as String).toLowerCase()] = index;
      }
    }
    // 跨集合重用 ID 时，批内可先创建再移除旧资源。只检查最终仍存在的冲突。
    if (additions.isNotEmpty) {
      void check(String collection, String path, Json item) {
        final key = (item['id'] as String).toLowerCase();
        final index = additions[key];
        if (index == null) {
          return;
        }
        final edit = edits[index];
        if (edit['collection'] != collection &&
            (json[edit['collection']] as List).any(
              (e) => e['id'] == edit['id'],
            )) {
          _duplicateId(index, edit['id'], path, item);
        }
      }

      check('document', 'document', json);
      for (final collection in {...collections, 'world.items'}) {
        final List items = collection == 'world.items'
            ? (json['world']?['items'] ?? const [])
            : json[collection];
        for (final (index, item) in items.indexed) {
          check(collection, '$collection[$index]', item);
        }
      }
    }
    if (commands.isNotEmpty) {
      final history = CommandHistory(DirectorDocument.fromJson(json));
      try {
        final results = applyDirectorCommands(history, commands);
        json = history.document.toJson();
        commandResults?.addAll(results);
      } finally {
        history.dispose();
      }
    }
    json['revision'] = current.revision + 1;
    final next = DirectorDocument.fromJson(json);
    await validateReferences(next, previous: current);
    if (next.businessContent == current.businessContent) {
      return row;
    }
    await database.screenplayDao.saveStaging(
      id,
      next.toJson(),
      title: next.title,
      savedAt: DateTime.now(),
      checkpointId: const Uuid().v5(
        Namespace.url.value,
        'staging/$id/turn/$turnId',
      ),
      initialDocument: current.toJson(),
    );
    final saved = await require(id);
    VideoStagingBinding.openFor(database.screenplayDao, id)?.receive(saved);
    return saved;
  });

  Future<void> remove(String id) => database.screenplayDao.serializeStaging(
    id,
    () => StoryboardService(database).write(
      'UPDATE video_stagings',
      id,
      () async {
        await require(id);
        final refs =
            await (database.select(database.canvasNodes)..where(
                  (t) =>
                      t.refType.equals(canvasNodeRefTypeStaging) &
                      t.refId.equals(id) &
                      t.deletedAt.equals(notDeletedSentinel),
                ))
                .get();
        if (refs.isNotEmpty) {
          throw const DocumentError('staging', 'referenced');
        }
        await (database.update(database.videoStagings)
              ..where((t) => t.id.equals(id)))
            .write(VideoStagingsCompanion(deletedAt: Value(DateTime.now())));
      },
    ),
  );

  Future<void> validateReferences(
    DirectorDocument document, {
    DirectorDocument? previous,
  }) async {
    final objects = document.objects;
    await _validateAssetChanges(objects, previous: previous);
    await _validateCharacters(objects);
  }

  Future<void> _validateAssetChanges(
    List<Json> objects, {
    DirectorDocument? previous,
  }) async {
    bool hasAsset(Json item) =>
        item['asset_id'] != null || item['local_size_m'] != null;
    if (!objects.any(hasAsset)) {
      return;
    }
    final before = {
      for (final item in previous?.objects ?? const <Json>[])
        if (hasAsset(item)) item['id']: item,
    };
    final verified = <(String, num, num, num)>{};
    for (final (index, item) in objects.indexed) {
      final old = before[item['id']];
      if (item['asset_id'] != null && old?['asset_id'] != item['asset_id']) {
        throw const DocumentError('asset_id', 'asset_binding_unavailable');
      }
      if (item['local_size_m'] is! List) {
        continue;
      }
      final geometry = item['geometry_key'] as String;
      final size = (item['local_size_m'] as List).cast<num>();
      // 同一实例沿用原引用时允许继续修改或移除缺失模型，新增实例必须重新校验。
      if (old?['geometry_key'] == geometry &&
          listEquals(old?['local_size_m'] as List?, size)) {
        continue;
      }
      if (!verified.add((geometry, size[0], size[1], size[2]))) {
        continue;
      }
      try {
        await DirectorPropLibrary.verify(geometry, size);
      } on LocalPropUnavailable catch (error) {
        if (error.sizeMismatch) {
          throw DocumentError(
            'objects[$index].local_size_m',
            'local_prop_size_mismatch',
          );
        }
        throw DocumentError(
          'objects[$index].geometry_key',
          'local_prop_unavailable',
        );
      }
    }
  }

  Future<void> _validateCharacters(List<Json> objects) async {
    for (final actor in objects) {
      final id = actor['catalog_id'];
      if (id is String) {
        if (await database.characterProfileDao.getById(id) == null) {
          throw const DocumentError('catalog_id', 'invalid_reference');
        }
      }
    }
  }

  static Never _duplicateId(int? index, String id, String path, Json item) {
    final name = item['name'];
    final owner = name is String && name.runes.length <= 40
        ? ' ${jsonEncode(name)}'
        : '';
    throw DocumentError(
      index == null ? 'id' : 'edits[$index].id',
      'duplicate_id: $id already belongs to $path$owner. '
      'Omit id for automatic generation or use a new UUID for in-batch references.',
    );
  }

  static void applyEdit(Json document, Json edit, {int? editIndex}) {
    final collection = edit['collection'];
    if (!collections.contains(collection)) {
      throw const DocumentError('collection', 'invalid');
    }
    final items = document[collection] as List;
    final op = edit['op'];
    if (!{'create', 'write', 'remove'}.contains(op) ||
        edit.keys.any(
          (key) => !{'op', 'collection', 'id', 'frame', 'data'}.contains(key),
        ) ||
        (edit['data'] != null && edit['data'] is! Map)) {
      throw const DocumentError('edit', 'invalid');
    }
    final data = Map<String, dynamic>.from(edit['data'] as Map? ?? const {});
    final id = edit['id'];
    if (edit.containsKey('frame')) {
      if (collection != 'tracks') {
        throw const DocumentError('frame', 'track_required');
      }
      final track = items
          .cast<Json>()
          .where((item) => item['id'] == id)
          .firstOrNull;
      if (track == null) {
        throw const DocumentError('track', 'not_found');
      }
      final keys = track['keys'] as List;
      final frame = edit['frame'];
      if (frame is! int || frame < 0 || data.containsKey('frame')) {
        throw const DocumentError('frame', 'invalid');
      }
      final index = keys.indexWhere((key) => key['frame'] == frame);
      if (op == 'create') {
        if (index >= 0) {
          throw const DocumentError('frame', 'duplicate');
        }
        keys.add({...data, 'frame': frame});
      } else {
        if (index < 0) {
          throw const DocumentError('frame', 'not_found');
        }
        if (op == 'remove') {
          keys.removeAt(index);
        } else if (op == 'write') {
          keys[index] = {...keys[index] as Map, ...data, 'frame': frame};
        } else {
          throw const DocumentError('op', 'invalid');
        }
      }
      keys.sort((a, b) => (a['frame'] as int).compareTo(b['frame'] as int));
      if (keys.isEmpty) {
        items.remove(track);
      }
      return;
    }
    if (op == 'create') {
      if (data.containsKey('id') || id is! String || id.isEmpty) {
        throw const DocumentError('id', 'invalid');
      }
      final key = id.toLowerCase();
      final index = items.indexWhere(
        (item) => (item['id'] as String).toLowerCase() == key,
      );
      if (index >= 0) {
        _duplicateId(editIndex, id, '$collection[$index]', items[index]);
      }
      items.add({...data, 'id': id});
    } else {
      final index = items.indexWhere((item) => item['id'] == id);
      if (index < 0) {
        throw const DocumentError('id', 'not_found');
      }
      if (data.containsKey('id')) {
        throw const DocumentError('id', 'immutable');
      }
      if (op == 'remove' && {'objects', 'cameras'}.contains(collection)) {
        CommandHistory.removeObject(document, id as String);
      } else if (op == 'remove') {
        items.removeAt(index);
      } else if (op == 'write') {
        items[index] = {...items[index] as Json, ...data};
      } else {
        throw const DocumentError('op', 'invalid');
      }
    }
  }
}
