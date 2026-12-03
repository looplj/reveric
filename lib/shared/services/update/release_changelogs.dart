// 职责: 解析更新清单中的双语版本明细，并按界面语言选文案。
// 关联文件:
//   lib/shared/services/update/models.dart
//   lib/shared/services/update/sources/r2_update_source.dart
//   lib/shared/widgets/update/update_card.dart
//   lib/shared/widgets/update/reminder.dart
//   scripts/change_logs.json
import 'dart:ui' show Locale;

/// 中英文双语更新文案，按当前界面语言解析。
class LocalizedChangelogText {
  final String zh;
  final String en;

  const LocalizedChangelogText({required this.zh, required this.en});

  String resolve(Locale locale) {
    final isZh = locale.languageCode.toLowerCase().startsWith('zh');
    final primary = isZh ? zh : en;
    if (primary.isNotEmpty) {
      return primary;
    }
    return isZh ? en : zh;
  }

  static LocalizedChangelogText? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final zh = (raw['zh'] as String?)?.trim() ?? '';
    final en = (raw['en'] as String?)?.trim() ?? '';
    if (zh.isEmpty && en.isEmpty) {
      return null;
    }
    return LocalizedChangelogText(zh: zh, en: en);
  }
}

/// 单个版本的面向用户更新明细（按新增 / 优化 / 修复分类）。
class ReleaseChangelog {
  final LocalizedChangelogText? summary;
  final List<LocalizedChangelogText> added;
  final List<LocalizedChangelogText> improved;
  final List<LocalizedChangelogText> fixed;

  const ReleaseChangelog({
    this.summary,
    this.added = const [],
    this.improved = const [],
    this.fixed = const [],
  });

  int get totalCount => added.length + improved.length + fixed.length;

  bool get isEmpty => totalCount == 0 && summary == null;

  bool get hasItems => totalCount > 0;

  /// 用于轻提示副标题：优先返回精选摘要，其次回退到首条用户可见变更。
  LocalizedChangelogText? get highlight {
    if (summary != null) {
      return summary;
    }
    if (added.isNotEmpty) {
      return added.first;
    }
    if (improved.isNotEmpty) {
      return improved.first;
    }
    if (fixed.isNotEmpty) {
      return fixed.first;
    }
    return null;
  }

  static ReleaseChangelog? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final summary = LocalizedChangelogText.tryFromJson(raw['summary']);
    final added = _parseList(raw['added']);
    final improved = _parseList(raw['improved']);
    final fixed = _parseList(raw['fixed']);
    final changelog = ReleaseChangelog(
      summary: summary,
      added: added,
      improved: improved,
      fixed: fixed,
    );
    return changelog.isEmpty ? null : changelog;
  }

  static List<LocalizedChangelogText> _parseList(Object? raw) {
    if (raw is! List<dynamic>) {
      return const [];
    }
    final items = <LocalizedChangelogText>[];
    for (final entry in raw) {
      final parsed = LocalizedChangelogText.tryFromJson(entry);
      if (parsed != null) {
        items.add(parsed);
      }
    }
    return List.unmodifiable(items);
  }
}
