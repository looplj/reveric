// 职责: 按可核实的记录选择分屏，生成本地化叙述和年度称号。
// 关联文件:
//   lib/shared/models/annual_report.dart
//   lib/shared/widgets/annual_report/story.dart
//   lib/shared/widgets/annual_report/illustration.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/annual_report.dart';

enum ReportPart {
  cover,
  opening,
  shelf,
  volume,
  calendar,
  peak,
  people,
  world,
  clue,
  chat,
  partner,
  usage,
  feature,
  badge,
  end,
}

class ReportPage {
  const ReportPage(
    this.part,
    this.label,
    this.title, {
    this.body = '',
    this.note = '',
  });
  final ReportPart part;
  final String label, title, body, note;
}

String reportBadge(AnnualReport r) {
  if (r.places + r.items + r.factions > 0) {
    return LocaleKeys.homeAnnualArchitect;
  }
  if (r.resolved > 0) {
    return LocaleKeys.homeAnnualPlanner;
  }
  if (r.characters > 0) {
    return LocaleKeys.homeAnnualCollector;
  }
  if (r.works.isNotEmpty && r.works.first.screenplay) {
    return LocaleKeys.homeAnnualDirector;
  }
  if (r.chapters > 0) {
    return LocaleKeys.homeAnnualAuthor;
  }
  return LocaleKeys.homeAnnualExplorer;
}

String reportCitation(String badge) => switch (badge) {
  LocaleKeys.homeAnnualArchitect => LocaleKeys.homeAnnualCiteArchitect,
  LocaleKeys.homeAnnualPlanner => LocaleKeys.homeAnnualCitePlanner,
  LocaleKeys.homeAnnualCollector => LocaleKeys.homeAnnualCiteCollector,
  LocaleKeys.homeAnnualDirector => LocaleKeys.homeAnnualCiteDirector,
  LocaleKeys.homeAnnualAuthor => LocaleKeys.homeAnnualCiteAuthor,
  _ => LocaleKeys.homeAnnualCiteExplorer,
};

String reportDate(BuildContext context, DateTime date) => context.t(
  LocaleKeys.homeAnnualDate,
  namedArgs: {'month': '${date.month}', 'day': '${date.day}'},
);

List<ReportPage> reportPages(
  BuildContext context,
  AnnualReport r,
  ReportWork? chosen,
) {
  final number = NumberFormat.decimalPattern(
    Localizations.localeOf(context).languageCode,
  );
  String n(int v) => number.format(v);
  String t(String key, [Map<String, String>? args]) =>
      context.t(key, namedArgs: args);
  final added = r.works.where((w) => w.created);
  final scripts = added.where((w) => w.screenplay).length;
  final thread = r.thread;
  final chat = r.longestChat;
  final days = t(LocaleKeys.homeAnnualDays, {'n': n(r.writingDays)});
  final hints = t(LocaleKeys.homeAnnualHints, {
    'n': n(r.hints),
    'done': n(r.resolved),
  });
  final messages = t(LocaleKeys.homeAnnualMessages, {'n': n(r.sent)});
  final cast = t(LocaleKeys.homeAnnualCharacters, {'n': n(r.characters)});
  final badge = reportBadge(r);
  final detail = switch (badge) {
    LocaleKeys.homeAnnualArchitect when r.places > 0 => t(
      LocaleKeys.homeAnnualBadgeWorld,
      {'n': n(r.places)},
    ),
    LocaleKeys.homeAnnualArchitect => t(LocaleKeys.homeAnnualItems, {
      'factions': n(r.factions),
      'items': n(r.items),
    }),
    LocaleKeys.homeAnnualCollector => cast,
    LocaleKeys.homeAnnualPlanner => hints,
    LocaleKeys.homeAnnualDirector => t(LocaleKeys.homeAnnualScriptStats, {
      'episodes': n(r.works.first.episodes),
      'scenes': n(r.works.first.scenes),
    }),
    _ when r.chapters > 0 => days,
    _ when r.sent > 0 => messages,
    _ when r.requests > 0 => t(LocaleKeys.homeAnnualRequests, {
      'days': n(r.aiDays),
      'n': n(r.requests),
    }),
    _ => t(LocaleKeys.homeAnnualBooks, {'n': n(added.length)}),
  };
  return [
    ReportPage(
      ReportPart.cover,
      t(LocaleKeys.homeAnnualTitle),
      t(LocaleKeys.homeAnnualCover),
    ),
    if (r.firstDate != null)
      ReportPage(
        ReportPart.opening,
        t(LocaleKeys.homeAnnualOpening),
        reportDate(context, r.firstDate!),
        body: t(LocaleKeys.homeAnnualFirst, {'title': r.firstWork!.title}),
      ),
    if (added.isNotEmpty)
      ReportPage(
        ReportPart.shelf,
        t(LocaleKeys.homeAnnualShelf),
        t(LocaleKeys.homeAnnualBooks, {'n': n(added.length)}),
        body: t(LocaleKeys.homeAnnualBooksDetail, {
          'novels': n(added.length - scripts),
          'scripts': n(scripts),
        }),
      ),
    if (r.chapters > 0) ...[
      ReportPage(
        ReportPart.volume,
        t(LocaleKeys.homeAnnualVolume),
        t(LocaleKeys.homeAnnualWords, {'n': n(r.words)}),
        body: t(LocaleKeys.homeAnnualVolumeDetail, {'n': n(r.chapters)}),
        note: r.words > 0
            ? t(LocaleKeys.homeAnnualPaper, {'n': n((r.words / 500).ceil())})
            : '',
      ),
      ReportPage(
        ReportPart.calendar,
        t(LocaleKeys.homeAnnualCalendar),
        days,
        body: t(LocaleKeys.homeAnnualStreak, {'n': n(r.streak)}),
        note: t(LocaleKeys.homeAnnualMethod),
      ),
      ReportPage(
        ReportPart.peak,
        t(LocaleKeys.homeAnnualPeak),
        t(LocaleKeys.homeAnnualDayCount, {
          'date': reportDate(context, r.peak),
          'n': n(r.days.reduce((a, b) => a > b ? a : b)),
        }),
        body: t(LocaleKeys.homeAnnualMonthly),
      ),
    ],
    if (r.characters > 0)
      ReportPage(
        ReportPart.people,
        t(LocaleKeys.homeAnnualPeople),
        cast,
        body: r.names.isEmpty ? '' : t(LocaleKeys.homeAnnualCast),
      ),
    if (r.places + r.factions + r.items > 0)
      ReportPage(
        ReportPart.world,
        t(LocaleKeys.homeAnnualWorld),
        t(LocaleKeys.homeAnnualPlaces, {'n': n(r.places)}),
        body: t(LocaleKeys.homeAnnualItems, {
          'factions': n(r.factions),
          'items': n(r.items),
        }),
      ),
    if (r.hints > 0)
      ReportPage(
        ReportPart.clue,
        t(LocaleKeys.homeAnnualClue),
        thread?.title ?? t(LocaleKeys.homeAnnualClue),
        body: thread == null
            ? hints
            : t(LocaleKeys.homeAnnualThread, {
                'work': r.threadWork!,
                'from': n(thread.setup),
                'to': n(thread.payoff),
                'gap': n(thread.payoff - thread.setup),
              }),
        note: thread == null ? '' : hints,
      ),
    if (chat != null)
      ReportPage(
        ReportPart.chat,
        t(LocaleKeys.homeAnnualChat),
        t(LocaleKeys.homeAnnualConversations, {'n': n(r.conversations)}),
        body: messages,
        note: t(LocaleKeys.homeAnnualLongest, {'n': n(chat.messages)}),
      ),
    if (r.models.isNotEmpty)
      ReportPage(
        ReportPart.partner,
        t(LocaleKeys.homeAnnualPartner),
        r.models.keys.first,
        body: t(LocaleKeys.homeAnnualModels, {
          'n': n(r.models.length),
          'percent':
              '${(r.models.values.first * 100 / r.requests).toStringAsFixed(1)}%',
        }),
      ),
    if (r.requests > 0)
      ReportPage(
        ReportPart.usage,
        t(LocaleKeys.homeAnnualUsage),
        '${n(r.tokens)} ${t(LocaleKeys.settingsUsageTokens)}',
        body: t(LocaleKeys.homeAnnualRequests, {
          'days': n(r.aiDays),
          'n': n(r.requests),
        }),
        note: t(LocaleKeys.homeAnnualTokens, {
          'input': n(r.input),
          'output': n(r.output),
        }),
      ),
    if (chosen != null)
      ReportPage(
        ReportPart.feature,
        t(LocaleKeys.homeAnnualFeature),
        chosen.title,
        body: chosen.screenplay
            ? t(LocaleKeys.homeAnnualScriptStats, {
                'episodes': n(chosen.episodes),
                'scenes': n(chosen.scenes),
              })
            : t(LocaleKeys.homeAnnualNovelStats, {
                'chapters': n(chosen.chapters),
                'words': n(chosen.words),
              }),
        note: t(LocaleKeys.homeAnnualWorkDetail, {
          'characters': n(chosen.characters),
          'hints': n(chosen.hints),
        }),
      ),
    ReportPage(
      ReportPart.badge,
      t(LocaleKeys.homeAnnualBadge),
      t(badge),
      body: detail,
    ),
    ReportPage(
      ReportPart.end,
      t(LocaleKeys.homeAnnualEnd),
      t(LocaleKeys.homeAnnualClosing, {'year': '${r.year + 1}'}),
    ),
  ];
}
