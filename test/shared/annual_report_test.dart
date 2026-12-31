// 职责: 验证年度报告对跨库写作日、主会话与全局用量的统计口径。
// 关联文件:
//   lib/shared/database/queries/annual_report.dart
//   lib/shared/models/annual_report.dart
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/queries/annual_report.dart';
import 'package:reveric/shared/models/annual_report.dart';
import 'package:reveric/shared/services/ai/usage_service.dart';

void main() {
  late AppDatabase app;
  final query = AnnualReportQuery(2024);
  int at(int m, int d) => DateTime(2024, m, d).millisecondsSinceEpoch ~/ 1000;
  const work = ReportWork(
    id: 'a',
    title: 'A',
    created: false,
    screenplay: false,
  );
  setUp(() {
    app = AppDatabase.forTest(NativeDatabase.memory());
  });
  tearDown(() async {
    await app.close();
  });
  test(
    'local calendar counts chapters across works once per day, including leap day',
    () async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final times = [
        at(1, 1) - 1,
        at(1, 1),
        at(2, 28),
        at(2, 29),
        at(2, 29) + 3,
        at(3, 1),
        at(13, 1) - 1,
        at(13, 1),
        at(5, 9),
        at(7, 10),
      ];
      for (final (i, t) in times.indexed) {
        await db.customStatement(
          'INSERT INTO chapter_nodes (id,type,sibling_order,created_at,updated_at,word_count,deleted_at) VALUES (?,?,?,?,?,?,?)',
          [
            '$i',
            i == 8
                ? 'volume'
                : i == 4
                ? 'extra'
                : 'chapter',
            i,
            t,
            t,
            10,
            i == 9 ? t : 0,
          ],
        );
      }
      await db.customStatement(
        "INSERT INTO foreshadowings (id,title,status,setup_chapter_id,payoff_chapter_id,created_at,updated_at) VALUES ('f','letter','payoff','1','5',?,?)",
        [at(2, 1), at(2, 1)],
      );
      final r = AnnualReport(2024)
        ..add(await query.readWork(db, app, work))
        ..add(
          ReportWork(
            id: 'b',
            title: 'B',
            created: false,
            screenplay: false,
            days: {DateTime.utc(2024, 2, 29): (chapters: 1, words: 4)},
          ),
        );
      expect(r.days.length, 366);
      expect(r.writingDays, 5);
      expect(r.chapters, 7);
      expect(r.words, 64);
      expect(r.streak, 3);
      expect(r.months[1], 4);
      expect(r.peak, DateTime.utc(2024, 2, 29));
      expect(r.thread, (title: 'letter', setup: 2, payoff: 5));
    },
  );
  test(
    'only visible work chats with real user messages count, even when started earlier',
    () async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      for (final id in [
        'root',
        'deleted',
        'child',
        'empty',
        'other',
        'roleplay',
      ]) {
        await app.customStatement(
          'INSERT INTO ai_chat_sessions (id,novel_id,parent_id,title,mode,created_at,updated_at,deleted_at) VALUES (?,?,?,?,?,?,?,?)',
          [
            id,
            id == 'other' ? 'b' : 'a',
            id == 'child' ? 'root' : null,
            id,
            id == 'roleplay' ? 'roleplay' : 'chat',
            at(1, 1) - 1,
            at(1, 1),
            id == 'deleted' ? 1 : 0,
          ],
        );
        for (final role in ['user', 'assistant', 'system']) {
          await db.customStatement(
            'INSERT INTO ai_chat_messages (id,session_id,role,type,created_at) VALUES (?,?,?,?,?)',
            [
              '$id-$role',
              id,
              role,
              id == 'empty' ? 'system_remind' : 'text',
              at(2, 1),
            ],
          );
        }
      }
      final r = AnnualReport(2024)..add(await query.readWork(db, app, work));
      expect(r.conversations, 1);
      expect(r.longestChat, (title: 'root', sent: 1, messages: 2));
    },
  );
  test(
    'usage uses input plus output and counts calls independently of chats',
    () async {
      final dates = [
        at(1, 1) - 1,
        at(1, 1),
        at(1, 1) + 1,
        at(13, 1) - 1,
        at(13, 1),
      ];
      for (final (i, t) in dates.indexed) {
        await app.customStatement(
          "INSERT INTO ai_usages (id,provider_id,model,input_tokens,output_tokens,cache_read_tokens,reasoning_tokens,created_at) VALUES (?,'p',?,10,4,3,2,?)",
          ['$i', i == 3 ? 'B' : 'A', t],
        );
      }
      final r = await query.read(app, UsageService(appDatabase: app));
      expect(r.models, {'A': 2, 'B': 1});
      expect(r.requests, 3);
      expect(r.tokens, 42);
      expect(r.sources, {'chat': 42});
      expect(r.aiDays, 2);
      expect(r.conversations, 0);
    },
  );
  test(
    'excludes demos, drafts, deleted and reference works and reports missing files',
    () async {
      for (final id in [
        'demo',
        'draft',
        'canvas',
        'material',
        'deleted',
        'missing',
        'real',
      ]) {
        await app.customStatement(
          "INSERT INTO novels (id,title,description,created_at,updated_at,tags,draft,type,content_kind,deleted_at,content_database_path,cover_asset_id) VALUES (?,?,'',?,?,?,?,?,?,?,?,?)",
          [
            id,
            id,
            at(1, 3),
            at(1, 3),
            id == 'demo' ? '["奇幻","demo"]' : '[]',
            id == 'draft' ? 1 : 0,
            id == 'material' ? 'material' : 'original',
            id == 'canvas' ? 'canvas' : 'novel',
            id == 'deleted' ? 1 : 0,
            id == 'missing' ? '/no-such-test-path/annual.sqlite' : null,
            'cover-$id',
          ],
        );
      }
      final r = await query.read(app, UsageService(appDatabase: app));
      expect(r.works.single.id, 'real');
      expect(r.works.single.coverAssetId, 'cover-real');
      expect(r.missing, 1);
    },
  );

  test(
    'a registered work is read from disk without closing the editor connection',
    () async {
      final folder = await Directory.systemTemp.createTemp('annual_work_');
      final path = '${folder.path}/作品.sqlite';
      final editor = NovelContentDatabase(path);
      try {
        final t = at(2, 2);
        await editor.customStatement(
          "INSERT INTO chapter_nodes (id,type,sibling_order,title,created_at,updated_at,word_count) VALUES ('c','chapter',1,'Opening',?,?,45)",
          [t, t],
        );
        await app.customStatement(
          "INSERT INTO novels (id,title,description,content_database_path,created_at,updated_at,cover_asset_id) VALUES ('book','Title','',?,?,?,'book-cover')",
          [path, t, t],
        );
        final report = await query.read(app, UsageService(appDatabase: app));
        expect(report.firstWork!.chapterTitles, ['Opening']);
        expect(report.firstWork!.coverAssetId, 'book-cover');
        expect(report.words, 45);
        expect(report.missing, 0);
        expect(await editor.chapterDao.countActiveChapters(), 1);
      } finally {
        await editor.close();
        await folder.delete(recursive: true);
      }
    },
  );
}
