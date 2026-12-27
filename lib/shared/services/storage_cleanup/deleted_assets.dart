// 职责: 按过期素材记录回收独占的工作区文件与本地关联记录。
// 关联文件:
//   lib/shared/services/storage_cleanup/soft_deleted.dart
//   lib/shared/services/storage_cleanup/deleted_works.dart
//   lib/shared/utils/storage_paths.dart
// 遵循的 Rules:
//   .agents/rules/data-deletion.md
//   .agents/rules/file-access.md
//   .agents/rules/db-transactions.md

part of '../storage_cleanup_service.dart';

typedef _AssetReferences = ({Set<String> ids, Set<String> paths});

extension on StorageCleanupService {
  /// 仅在有到期素材时读取结构化引用。共享素材检查所有登记作品。
  /// 在主库事务前完成内容库读取，避免跨库持锁。
  Future<_AssetReferences> _assetReferences(
    Iterable<String> owners,
    Map<String, String?> registry,
    Map<String, NovelContentDatabase> contents,
  ) async {
    final ids = <String>{};
    final paths = <String>{};
    for (final owner in owners) {
      final content = contents[owner];
      if (content == null) {
        if (registry[owner]?.isNotEmpty == true) {
          throw StateError('Cannot verify asset references for work $owner');
        }
        continue;
      }
      final rows = await content.customSelect('''
        SELECT avatar_asset_id AS id FROM character_profiles
        UNION SELECT ref_id FROM canvas_nodes WHERE ref_type = 'asset'
        UNION SELECT adopted_asset_id FROM production_clips
        UNION SELECT j.atom FROM production_clips c, json_tree(c.inputs) j
          WHERE j.key IN ('ref_id', 'voice_asset_id')
        UNION SELECT j.atom FROM character_profiles c, json_tree(c.photos) j WHERE j.key = 'asset_id'
        UNION SELECT j.atom FROM character_profiles c, json_tree(c.voices) j WHERE j.key = 'asset_id'
        UNION SELECT j.atom FROM items i, json_tree(i.photos) j WHERE j.key = 'asset_id'
        UNION SELECT j.atom FROM locations l, json_tree(l.photos) j WHERE j.key = 'asset_id'
        UNION SELECT j.atom FROM video_editings e, json_tree(e.document) j WHERE j.key = 'asset_id'
        UNION SELECT j.atom FROM video_stagings s, json_tree(s.document) j WHERE j.key = 'asset_id'
      ''').get();
      ids.addAll(
        rows.map((r) => r.readNullable<String>('id')).whereType<String>(),
      );
      final files = await content.customSelect(r'''
        SELECT json_extract(settings, '$.image') AS path FROM novel_maps
        UNION SELECT j.atom FROM ai_chat_messages m, json_tree(m.blocks) j
          WHERE instr(m.blocks, 'file_workspaces') > 0 AND j.key = 'path' AND j.type = 'text'
      ''').get();
      for (final row in files) {
        final path = row.readNullable<String>('path');
        if (path != null) {
          paths.add(_assetPathKey(path));
        }
      }
    }
    return (ids: ids, paths: paths);
  }

  Future<void> _includePendingAssetReferences(
    _AssetReferences references,
  ) async {
    final pending = await _appDatabase.customSelect('''
      WITH pending AS (
        SELECT path, image_outputs, request_json FROM generation_tasks
        WHERE status NOT IN ('completed', 'failed', 'cancelled', 'expired')
      )
      SELECT 'path' AS kind, path AS value FROM pending WHERE path IS NOT NULL
      UNION SELECT j.key, j.atom FROM pending t, json_tree(t.image_outputs) j
        WHERE j.key IN ('path', 'asset_id') AND j.type = 'text'
      UNION SELECT j.key, j.atom FROM pending t, json_tree(t.request_json) j
        WHERE j.key = 'asset_id' AND j.type = 'text'
    ''').get();
    for (final row in pending) {
      final value = row.read<String>('value');
      if (row.read<String>('kind') == 'path') {
        references.paths.add(_assetPathKey(value));
      } else {
        references.ids.add(value);
      }
    }
  }

  /// 调用方已持有作品维护许可。在主库事务里重新确认归属、删除时间和文件引用。
  /// 文件先删，失败时保留对应行；提交失败后重试允许文件已经不存在。
  Future<void> _purgeAssetBatch(
    List<String> candidates,
    String predicate,
    List<Variable> variables,
    _AssetReferences references,
    _SoftDeletedResult result,
  ) async {
    final db = _appDatabase;
    final counts = await db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT id, novel_id, path FROM assets WHERE $predicate '
            'AND id IN (${List.filled(candidates.length, '?').join(',')}) '
            'AND NOT EXISTS (SELECT 1 FROM novels WHERE cover_asset_id = assets.id)',
            variables: [...variables, ...candidates.map(Variable<String>.new)],
          )
          .get();
      await _includePendingAssetReferences(references);
      final ids = <String>{};
      final files = <String, List<String>>{};
      for (final row in rows) {
        final id = row.read<String>('id');
        if (builtinVoiceByAssetId(id) != null || references.ids.contains(id)) {
          continue;
        }
        final path = _managedAssetPath(
          row.readNullable<String>('path'),
          row.readNullable<String>('novel_id'),
        );
        ids.add(id);
        if (path != null) {
          (files[path] ??= []).add(id);
        }
      }
      if (files.isNotEmpty) {
        // 同一文件可以登记为多种用途。未到期、其他作品和共享记录都拥有保留权。
        final paths = await db
            .customSelect(
              'SELECT DISTINCT path FROM assets WHERE path IS NOT NULL '
              'AND id NOT IN (${List.filled(ids.length, '?').join(',')})',
              variables: ids.map(Variable<String>.new).toList(),
            )
            .get();
        final kept = paths
            .map((row) => _assetPathKey(row.read<String>('path')))
            .toSet();
        var failed = false;
        for (final entry in files.entries) {
          final key = _assetPathKey(entry.key);
          if (references.paths.contains(key)) {
            ids.removeAll(entry.value);
            continue;
          }
          if (kept.contains(key)) {
            continue;
          }
          try {
            await RevericPaths.requireNoLinks(
              Directory(RevericPaths.fileWorkspaceParent),
              entry.key,
            );
            final type = await FileSystemEntity.type(
              entry.key,
              followLinks: false,
            );
            if (type == FileSystemEntityType.notFound) {
              continue;
            }
            if (type != FileSystemEntityType.file) {
              throw const FileSystemException('Expected a regular media file');
            }
            await File(entry.key).delete();
          } on FileSystemException catch (error, stack) {
            failed = true;
            ids.removeAll(entry.value);
            _log.error(
              'cleanup stage=asset_file ids=${entry.value} code=${error.osError?.errorCode}',
              error: error.message,
              stackTrace: stack,
            );
          }
        }
        if (failed) {
          result.failedBatches++;
        }
      }
      return _deleteAssetRows(ids);
    });
    for (final entry in counts.entries) {
      if (entry.value > 0) {
        result.deleted.update(
          entry.key,
          (n) => n + entry.value,
          ifAbsent: () => entry.value,
        );
      }
    }
  }

  /// 只接受受管媒体目录内的相对路径。不碰外部原件、会话目录或其他作品的文件。
  /// 作品被彻底删除后，转为共享的素材仍可留在原作品目录。
  String? _managedAssetPath(String? path, String? owner) {
    if (path == null || path.isEmpty || path.contains(':')) {
      return null;
    }
    final syntax = RevericPaths.contextForStoredPath(path);
    final parts = syntax.split(path);
    if (syntax.isAbsolute(path) ||
        parts.length < 4 ||
        parts.first != 'file_workspaces' ||
        parts.contains('..') ||
        parts.contains('.') ||
        (owner != null && parts[1] != owner && parts[1] != 'shared') ||
        !const {'images', 'videos', 'audio', 'files'}.contains(parts[2])) {
      return null;
    }
    return p.join(RevericPaths.fileWorkspaceParent, p.joinAll(parts));
  }

  String _assetPathKey(String stored) {
    final syntax = RevericPaths.contextForStoredPath(stored);
    final path = p.normalize(
      p.join(RevericPaths.fileWorkspaceParent, p.joinAll(syntax.split(stored))),
    );
    return Platform.isWindows || Platform.isMacOS ? path.toLowerCase() : path;
  }

  /// 由调用方的主库事务统一提交，不删除远端素材、批次或生成任务。
  Future<Map<String, int>> _deleteAssetRows(Iterable<String> ids) async {
    if (ids.isEmpty) {
      return const {};
    }
    final db = _appDatabase;
    return {
      'image_asset_references': await (db.delete(
        db.imageAssetReferences,
      )..where((t) => t.assetId.isIn(ids))).go(),
      'provider_assets': await (db.delete(
        db.providerAssets,
      )..where((t) => t.assetId.isIn(ids))).go(),
      'assets': await (db.delete(db.assets)..where((t) => t.id.isIn(ids))).go(),
    };
  }
}
