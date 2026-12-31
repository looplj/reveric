// 职责: 从各作品的年度统计合并本地日历、创作里程碑与对话记录。
// 关联文件:
//   lib/shared/database/queries/annual_report.dart
//   lib/shared/widgets/annual_report/story.dart

import 'dart:math';

typedef ReportChat = ({String title, int sent, int messages});
typedef ReportThread = ({String title, int setup, int payoff});
typedef ReportDay = ({int chapters, int words});

class ReportWork {
  const ReportWork({
    required this.id,
    required this.title,
    required this.created,
    required this.screenplay,
    this.coverAssetId,
    this.days = const {},
    this.chapterTitles = const [],
    this.episodes = 0,
    this.scenes = 0,
    this.characters = 0,
    this.names = const [],
    this.places = 0,
    this.factions = 0,
    this.items = 0,
    this.hints = 0,
    this.resolved = 0,
    this.thread,
    this.chats = const [],
  });
  final String id, title;
  final String? coverAssetId;
  final bool created, screenplay;
  // UTC 日期只表示当地年月日，避免夏令时使相邻两日相差 23 或 25 小时。
  final Map<DateTime, ReportDay> days;
  final int episodes,
      scenes,
      characters,
      places,
      factions,
      items,
      hints,
      resolved;
  final List<String> names, chapterTitles;
  final ReportThread? thread;
  final List<ReportChat> chats;

  int get chapters => days.values.fold(0, (n, d) => n + d.chapters);
  int get words => days.values.fold(0, (n, d) => n + d.words);
  bool get hasCreation =>
      created ||
      days.isNotEmpty ||
      episodes + scenes + characters + places + factions + items + hints > 0;
}

class AnnualReport {
  AnnualReport(this.year);
  final int year;
  late int firstYear = year;
  final works = <ReportWork>[];
  final months = List.filled(12, 0);
  late final days = List.filled(
    DateTime.utc(year + 1).difference(DateTime.utc(year)).inDays,
    0,
  );
  int missing = 0;
  int requests = 0, input = 0, output = 0, aiDays = 0;
  final models = <String, int>{}, sources = <String, int>{};
  int get tokens => input + output;

  int conversations = 0, sent = 0;
  ReportChat? longestChat;
  ReportWork? firstWork;
  DateTime? firstDate;
  ReportThread? thread;
  String? threadWork;
  int chapters = 0,
      words = 0,
      characters = 0,
      places = 0,
      factions = 0,
      items = 0,
      hints = 0,
      resolved = 0;
  final names = <String>[];

  void add(ReportWork work) {
    if (work.hasCreation) {
      works.add(work);
    }
    chapters += work.chapters;
    words += work.words;
    characters += work.characters;
    names.addAll(work.names.take(7 - names.length));
    places += work.places;
    items += work.items;
    factions += work.factions;
    hints += work.hints;
    resolved += work.resolved;
    final link = work.thread;
    if (link != null &&
        (thread == null ||
            link.payoff - link.setup > thread!.payoff - thread!.setup)) {
      thread = link;
      threadWork = work.title;
    }
    for (final entry in work.days.entries) {
      final day = entry.key;
      days[day.difference(DateTime.utc(year)).inDays] += entry.value.chapters;
      months[day.month - 1] += entry.value.chapters;
      if (firstDate == null || day.isBefore(firstDate!)) {
        firstDate = day;
        firstWork = work;
      }
    }
    for (final chat in work.chats) {
      conversations++;
      sent += chat.sent;
      if (chat.messages > (longestChat?.messages ?? 0)) {
        longestChat = chat;
      }
    }
  }

  int get writingDays => days.where((n) => n > 0).length;
  DateTime get peak =>
      DateTime.utc(year, 1, 1 + days.indexOf(days.reduce(max)));
  int get streak {
    int run = 0, best = 0;
    for (final n in days) {
      run = n == 0 ? 0 : run + 1;
      best = max(run, best);
    }
    return best;
  }

  bool get isEmpty => works.isEmpty && requests + conversations == 0;
}
