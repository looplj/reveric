// 职责: 测试专用多文件 JSON 翻译加载器 — 同步读取真实翻译资产并按 locale 内存缓存，避免每用例重复通过 rootBundle 读盘解析 53 个文件。
// 关联文件:
//   lib/shared/localization/merging_asset_loader.dart
//   assets/translations/en/*.json
//   assets/translations/zh-CN/*.json

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:easy_localization/easy_localization.dart';

/// 仅用于测试环境的内存缓存翻译加载器。
///
/// 不经过 `rootBundle` 缓存 `Future`，每次 [load] 都在当前测试 Zone 返回新的
/// `Future.value`，既避免跨 `testWidgets` 的 FakeAsync Zone 污染，也免去每用例
/// 重复加载与解析 53 个翻译 JSON 文件的开销。
class TestMergingAssetLoader extends AssetLoader {
  const TestMergingAssetLoader();

  static final Map<String, Map<String, dynamic>> _cache = {};

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) {
    final localeDir = '$path/${locale.toStringWithSeparator(separator: "-")}';
    final cached = _cache.putIfAbsent(localeDir, () => _loadSync(localeDir));
    return Future<Map<String, dynamic>?>.value(Map<String, dynamic>.of(cached));
  }

  static Map<String, dynamic> _loadSync(String localeDir) {
    final dir = Directory(localeDir);
    if (!dir.existsSync()) {
      return const {};
    }
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('.json'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final merged = <String, dynamic>{};
    for (final file in files) {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        merged.addAll(decoded);
      }
    }
    return Map<String, dynamic>.unmodifiable(merged);
  }
}
