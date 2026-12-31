// 职责: 在指定作品内查询和原子追加合成与建模脚本的不可变版本。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/services/director/model_library.dart
import 'package:drift/drift.dart';

import '../../logger/app_logger.dart';
import '../novel_content_database.dart';
import '../type_converters.dart';

final _log = AppLogger.forModule('ScriptRevisions');

class ScriptRevisionStore {
  ScriptRevisionStore.compose(this.db, this.workId)
    : _table = db.videoCompositions.actualTableName;
  ScriptRevisionStore.model(this.db, this.workId)
    : _table = db.directorModels.actualTableName;

  final NovelContentDatabase db;
  final String workId;
  final String _table;
  static const _json = JsonMapConverter();

  Future<int?> latest(String id) async {
    final row = await db
        .customSelect(
          'SELECT MAX(revision) AS revision FROM $_table WHERE work_id = ? AND id = ?',
          variables: [Variable(workId), Variable(id)],
        )
        .getSingle();
    return row.readNullable<int>('revision');
  }

  Future<Map<String, dynamic>?> read(String id, int? revision) async {
    final row = await db
        .customSelect(
          'SELECT summary, source, diagnostics FROM $_table WHERE work_id = ? AND id = ? '
          '${revision == null ? '' : 'AND revision = ? '}ORDER BY revision DESC LIMIT 1',
          variables: [
            Variable(workId),
            Variable(id),
            if (revision != null) Variable(revision),
          ],
        )
        .getSingleOrNull();
    if (row == null) {
      return null;
    }
    return {
      ..._json.fromSql(row.read<String>('summary')),
      'source': row.read<String>('source'),
      'diagnostics': _json.fromSql(row.read<String>('diagnostics')),
    };
  }

  // 先用复合主键定位每个脚本的最新版本，只读取本页或所需 ID 的摘要。
  Future<Map<String, Map<String, dynamic>>> summaries({
    Set<String>? ids,
    int? limit,
    int offset = 0,
  }) async {
    if (ids != null && ids.isEmpty) {
      return {};
    }
    final filter = ids == null
        ? ''
        : 'AND id IN (${List.filled(ids.length, '?').join(',')})';
    final rows = await db
        .customSelect(
          'SELECT s.id, s.summary FROM $_table s JOIN ('
          'SELECT work_id, id, MAX(revision) AS revision FROM $_table '
          'WHERE work_id = ? $filter GROUP BY work_id, id ORDER BY id '
          '${limit == null ? '' : 'LIMIT ? OFFSET ?'}'
          ') latest USING (work_id, id, revision) ORDER BY s.id',
          variables: [
            Variable(workId),
            if (ids != null)
              for (final id in ids) Variable(id),
            if (limit != null) ...[Variable(limit), Variable(offset)],
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('id'): _json.fromSql(row.read<String>('summary')),
    };
  }

  Future<Map<String, dynamic>> list(int offset, int limit) => db.transaction(
    () async {
      final count = await db
          .customSelect(
            'SELECT COUNT(DISTINCT id) AS total FROM $_table WHERE work_id = ?',
            variables: [Variable(workId)],
          )
          .getSingle();
      final total = count.read<int>('total');
      final entries = (await summaries(
        limit: limit,
        offset: offset,
      )).values.toList();
      return {
        'entries': entries,
        'total': total,
        if (offset + entries.length < total)
          'next_offset': offset + entries.length,
      };
    },
  );

  /// 同一条 SQL 完成版本比较与写入，避免并发发布覆盖已提交的版本。
  Future<bool> append(
    String id,
    int revision,
    Map<String, dynamic> summary,
    String source,
    Map<String, dynamic> diagnostics,
  ) async {
    try {
      final changed = await db.customUpdate(
        'INSERT INTO $_table (work_id, id, revision, summary, source, diagnostics) '
        'SELECT ?, ?, ?, ?, ?, ? WHERE (SELECT COALESCE(MAX(revision), 0) '
        'FROM $_table WHERE work_id = ? AND id = ?) = ?',
        variables: [
          Variable(workId),
          Variable(id),
          Variable(revision),
          Variable(_json.toSql(summary)),
          Variable(source),
          Variable(_json.toSql(diagnostics)),
          Variable(workId),
          Variable(id),
          Variable(revision - 1),
        ],
      );
      return changed == 1;
    } catch (error, stack) {
      _log.error(
        '[DB] table=$_table op=INSERT id=$id revision=$revision',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }
}
