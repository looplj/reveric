// 职责: 只在打开报告时跨库读取年度快照，在 SQLite 聚合，不加载正文或消息内容。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/annual_report.dart
//   lib/shared/services/ai/usage_service.dart
// 遵循的 Rules:
//   .agents/rules/db-query-aggregation.md
//   .agents/rules/db-transactions.md
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:drift/drift.dart';
import '../app_database.dart';
import '../novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/annual_report.dart';
import '../../models/content_kind.dart';
import '../../models/novel_type.dart';
import '../../services/ai/usage_service.dart';
import '../../utils/storage_paths.dart';

final _log = AppLogger.forModule('AnnualReport');

class AnnualReportQuery {
  AnnualReportQuery(this.year);
  final int year;
  DateTime get start => DateTime(year);
  DateTime get end => DateTime(year + 1);
  List<Variable<int>> get _range => [
    Variable.withInt(start.millisecondsSinceEpoch ~/ 1000),
    Variable.withInt(end.millisecondsSinceEpoch ~/ 1000),
  ];
  static const _during = 'created_at >= ?1 AND created_at < ?2';
  static const _active = 'deleted_at = 0 AND $_during';

  Future<AnnualReport> read(
    AppDatabase app,
    UsageService usage, {
    bool Function()? cancelled,
  }) async {
    try {
      final report = AnnualReport(year);
      await app.transaction(() => _readActivity(app, usage, report));
      // 示例小说、剧本和首页共用 demo 标签。首年与作品清单使用同一组筛选条件。
      final rows = await app
          .customSelect(
            '''
        SELECT id,title,content_kind,content_database_path,cover_asset_id,created_at,
          ($_during) AS created
        FROM novels WHERE deleted_at=0 AND draft=0
          AND type != ?3 AND content_kind IN (?4,?5)
          AND NOT EXISTS (SELECT 1 FROM json_each(novels.tags) WHERE value='demo')
        ORDER BY created_at,id''',
            variables: [
              ..._range,
              Variable(novelTypeMaterial),
              Variable(contentKindNovel),
              Variable(contentKindScreenplay),
            ],
          )
          .get();
      if (rows.isNotEmpty) {
        final first = DateTime.fromMillisecondsSinceEpoch(
          rows.first.read<int>('created_at') * 1000,
        );
        if (first.year < report.firstYear) {
          report.firstYear = first.year;
        }
      }
      for (final row in rows) {
        if (cancelled?.call() ?? false) {
          break;
        }
        final id = row.read<String>('id');
        final path = row.readNullable<String>('content_database_path');
        final work = ReportWork(
          id: id,
          title: row.read<String>('title'),
          coverAssetId: row.readNullable<String>('cover_asset_id'),
          created: row.read<int>('created') == 1,
          screenplay: row.read<String>('content_kind') == contentKindScreenplay,
        );
        if (path == null || path.isEmpty) {
          if (work.created) {
            report.add(work);
          }
          continue;
        }
        try {
          if (!await File(RevericPaths.resolveDatabasePath(path)).exists()) {
            throw StateError('Missing registered content database');
          }
          final db = NovelContentDatabase(path);
          try {
            report.add(await readWork(db, app, work));
          } finally {
            await db.close();
          }
        } catch (error, stack) {
          _log.error(
            'load work id=$id failed',
            error: error,
            stackTrace: stack,
          );
          report.missing++;
        }
      }
      report.works.sort((a, b) {
        final count = (b.chapters + b.scenes).compareTo(a.chapters + a.scenes);
        return count != 0 ? count : a.id.compareTo(b.id);
      });
      return report;
    } catch (error, stack) {
      _log.error('load year=$year failed', error: error, stackTrace: stack);
      rethrow;
    }
  }

  Future<void> _readActivity(
    AppDatabase db,
    UsageService usage,
    AnnualReport report,
  ) async {
    final filter = UsageFilter(
      startDate: start,
      endDate: end.subtract(const Duration(seconds: 1)),
    );
    final daily = await usage.getDailyUsage(filter);
    report.aiDays = daily.length;
    for (final row in daily) {
      report.requests += row.requestCount;
      report.input += row.inputTokens;
      report.output += row.outputTokens;
    }
    for (final source in await usage.getSourceUsage(filter)) {
      final key = UsageSources.canonicalize(source.source);
      report.sources[key] = (report.sources[key] ?? 0) + source.totalTokens;
    }
    final models = await db.customSelect('''
      SELECT model,COUNT(*) AS n FROM ai_usages WHERE $_during AND trim(model)!=''
      GROUP BY model ORDER BY n DESC,model''', variables: _range).get();
    for (final row in models) {
      report.models[row.read<String>('model')] = row.read<int>('n');
    }
    final first = await db
        .customSelect('SELECT MIN(created_at) AS first_time FROM ai_usages')
        .getSingle();
    final time = first.readNullable<int>('first_time');
    if (time != null) {
      report.firstYear = DateTime.fromMillisecondsSinceEpoch(time * 1000).year;
    }
  }

  Future<ReportWork> readWork(
    NovelContentDatabase db,
    AppDatabase app,
    ReportWork work,
  ) async {
    final days = <DateTime, ReportDay>{};
    if (!work.screenplay) {
      final rows = await db
          .customSelect(
            '''
        SELECT date(created_at,'unixepoch','localtime') AS day,COUNT(*) AS n,SUM(word_count) AS words
        FROM chapter_nodes WHERE $_active AND type IN (?3,?4) GROUP BY day''',
            variables: [
              ..._range,
              Variable(nodeTypeChapter),
              Variable(nodeTypeExtra),
            ],
          )
          .get();
      for (final row in rows) {
        days[DateTime.parse("${row.read<String>('day')}T00:00:00Z")] = (
          chapters: row.read<int>('n'),
          words: row.read<int>('words'),
        );
      }
    }
    final chapterTitles = days.isEmpty
        ? <String>[]
        : await (db
                  .customSelect(
                    '''SELECT title FROM chapter_nodes WHERE $_active AND type IN (?3,?4)
         AND trim(title)!='' ORDER BY created_at, sibling_order, id LIMIT 4''',
                    variables: [
                      ..._range,
                      Variable(nodeTypeChapter),
                      Variable(nodeTypeExtra),
                    ],
                  )
                  .map((row) => row.read<String>('title')))
              .get();
    final stats = await db
        .customSelect(
          '''
      SELECT
        (SELECT COUNT(*) FROM character_profiles WHERE $_active) AS characters,
        (SELECT COUNT(*) FROM locations WHERE $_active) AS places,
        (SELECT COUNT(*) FROM items WHERE $_active AND type='faction') AS factions,
        (SELECT COUNT(*) FROM items WHERE $_active AND type='item') AS items,
        (SELECT COUNT(*) FROM screenplay_episodes WHERE $_active) AS episodes,
        (SELECT COUNT(*) FROM screenplay_scenes WHERE $_active) AS scenes,
        (SELECT COUNT(*) FROM foreshadowings WHERE $_active) AS hints,
        (SELECT COUNT(*) FROM foreshadowings WHERE $_active AND status=?3) AS resolved
    ''',
          variables: [..._range, Variable(foreshadowingStatusPayoff)],
        )
        .getSingle();
    final names = await db.customSelect(
      '''
      SELECT name FROM character_profiles WHERE $_active AND trim(name)!='' ORDER BY created_at,id LIMIT 7''',
      variables: _range,
    ).get();
    ReportThread? thread;
    if (!work.screenplay && stats.read<int>('resolved') > 0) {
      final row = await db
          .customSelect(
            '''
        SELECT f.title,a.chapter_num AS setup,b.chapter_num AS payoff
        FROM (SELECT title,setup_chapter_id,payoff_chapter_id FROM foreshadowings
          WHERE $_active AND status=?3) f
        JOIN chapters a ON a.id=f.setup_chapter_id
        JOIN chapters b ON b.id=f.payoff_chapter_id
        WHERE b.chapter_num>a.chapter_num ORDER BY b.chapter_num-a.chapter_num DESC,f.title LIMIT 1
      ''',
            variables: [..._range, Variable(foreshadowingStatusPayoff)],
          )
          .getSingleOrNull();
      if (row != null) {
        thread = (
          title: row.read<String>('title'),
          setup: row.read<int>('setup'),
          payoff: row.read<int>('payoff'),
        );
      }
    }
    final chats = <ReportChat>[];
    final messages = await db.customSelect(
      '''
      SELECT session_id,COUNT(*) AS messages,SUM(role='user') AS sent FROM ai_chat_messages
      WHERE $_during AND role IN ('user','assistant')
        AND type NOT IN ('system_remind','tool_result','compact_summary')
      GROUP BY session_id HAVING SUM(role='user')>0 ORDER BY session_id''',
      variables: _range,
    ).get();
    if (messages.isNotEmpty) {
      final sessions = await app
          .customSelect(
            '''
        SELECT id,title FROM ai_chat_sessions WHERE novel_id=? AND parent_id IS NULL
        AND deleted_at=0 AND mode='chat' ''',
            variables: [Variable(work.id)],
          )
          .get();
      final titles = {
        for (final row in sessions)
          row.read<String>('id'): row.read<String>('title'),
      };
      for (final row in messages) {
        final title = titles[row.read<String>('session_id')];
        if (title != null) {
          chats.add((
            title: title,
            sent: row.read<int>('sent'),
            messages: row.read<int>('messages'),
          ));
        }
      }
    }
    return ReportWork(
      id: work.id,
      title: work.title,
      coverAssetId: work.coverAssetId,
      created: work.created,
      screenplay: work.screenplay,
      days: days,
      chapterTitles: chapterTitles,
      episodes: stats.read<int>('episodes'),
      scenes: stats.read<int>('scenes'),
      characters: stats.read<int>('characters'),
      names: names.map((row) => row.read<String>('name')).toList(),
      places: stats.read<int>('places'),
      factions: stats.read<int>('factions'),
      items: stats.read<int>('items'),
      hints: stats.read<int>('hints'),
      resolved: stats.read<int>('resolved'),
      thread: thread,
      chats: chats,
    );
  }
}
