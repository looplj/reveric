// 职责: 验证更新清单的双语明细解析与语言回退。
// 关联文件:
//   lib/shared/services/update/release_changelogs.dart
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/update.dart';

void main() {
  test(
    'localized text resolves by locale and falls back when one is empty',
    () {
      const both = LocalizedChangelogText(zh: '中文说明', en: 'English note');
      expect(both.resolve(const Locale('zh', 'CN')), '中文说明');
      expect(both.resolve(const Locale('en')), 'English note');

      const enOnly = LocalizedChangelogText(zh: '', en: 'English only');
      expect(enOnly.resolve(const Locale('zh', 'CN')), 'English only');

      const zhOnly = LocalizedChangelogText(zh: '仅中文', en: '');
      expect(zhOnly.resolve(const Locale('en')), '仅中文');
    },
  );

  test('ReleaseChangelog.tryFromJson handles valid and malformed inputs', () {
    expect(ReleaseChangelog.tryFromJson(null), isNull);
    expect(ReleaseChangelog.tryFromJson('raw commit log'), isNull);
    expect(ReleaseChangelog.tryFromJson(<String, dynamic>{}), isNull);

    final parsed = ReleaseChangelog.tryFromJson({
      'summary': {'zh': '摘要', 'en': 'Summary'},
      'added': [
        {'zh': '新增能力', 'en': 'Added feature'},
        {'zh': '', 'en': ''},
      ],
      'fixed': [
        {'zh': '修复问题', 'en': 'Fixed issue'},
      ],
    });
    expect(parsed, isNotNull);
    expect(parsed!.totalCount, 2);
    expect(parsed.summary!.resolve(const Locale('zh', 'CN')), '摘要');
    expect(parsed.added.single.resolve(const Locale('en')), 'Added feature');
    expect(parsed.fixed.single.resolve(const Locale('zh')), '修复问题');
  });
}
