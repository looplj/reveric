// 职责: 把单段 Express 或 Run 传入的 JSON 组件树校验为独立的只读聊天界面。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/chat_surface.dart
//   lib/shared/widgets/a2ui/session.dart
//   lib/shared/services/ai/tools_run.dart

import 'dart:convert';

import 'package:a2ui_agent/a2ui_agent.dart' show ExpressParser;
import 'package:a2ui_core/a2ui_core.dart' show CreateSurfaceMessage;

import 'chat_catalog.dart';
import 'components/chart.dart';
import 'components/heatmap.dart';
import 'components/stat.dart';
import 'components/timeline.dart';
import 'session.dart';

const _limits = A2uiLimits(
  maxComponents: 64,
  maxDepth: 8,
  maxPayloadBytes: 32 * 1024,
);
final _parser = ExpressParser([chatA2uiCatalog]);

/// [source] 为不带标签的完整 Express 块。每块只声明一个界面，调用方负责释放。
A2uiSurfaceSession loadChatExpress(String source) {
  if (source.length > _limits.maxPayloadBytes ||
      utf8.encode(source).length > _limits.maxPayloadBytes) {
    throw const FormatException('Express exceeds 32 KiB.');
  }
  final CreateSurfaceMessage surface;
  try {
    final messages = _parser.compile(source);
    if (messages.length != 1 || messages.single is! CreateSurfaceMessage) {
      throw const FormatException('Expected one new surface.');
    }
    surface = messages.single as CreateSurfaceMessage;
  } on Object catch (error) {
    throw FormatException('Invalid chat Express: $error');
  }
  if (surface.sendDataModel ||
      surface.dataModel != null ||
      surface.metadata != null ||
      surface.catalogId != chatA2uiCatalog.id) {
    throw const FormatException('Use static components only.');
  }
  return loadChatComponents(surface.components);
}

/// JSON 工具调用及历史回放共用此入口；非法输入抛 FormatException。
/// 每个 session 拥有独立的 processor，模型不能指定界面身份或更新其他消息。
A2uiSurfaceSession loadChatComponents(Object? components) {
  if (components is! List ||
      components.isEmpty ||
      components.length > _limits.maxComponents) {
    throw const FormatException('Provide 1–64 components.');
  }
  final tree = <String, List<String>>{};
  for (final item in components) {
    if (item is! Map<String, Object?>) {
      throw const FormatException('Expected a component object.');
    }
    final id = item['id'];
    final type = item['component'];
    if (id is! String || id.trim().isEmpty || tree.containsKey(id)) {
      throw const FormatException('Each component needs a unique id.');
    }
    if (type is! String || type.length > 64) {
      throw const FormatException('Expected a component name.');
    }
    if (!chatA2uiCatalog.components.containsKey(type)) {
      throw FormatException('Unsupported chat component: $type');
    }
    // 此目录只接受静态字面量与一维数组；仅 Chart.series 与 Heatmap.values 放开受控的静态数据表，
    // 排除动态模板、绑定、表达式与动作。
    for (final entry in item.entries) {
      final value = entry.value;
      if (entry.key.startsWith('@') ||
          !_isAllowedStaticProperty(type, entry.key, value)) {
        throw FormatException('Invalid static property: ${entry.key}');
      }
    }
    switch (type) {
      case 'Chart':
        validateChatChart(item);
      case 'Stat':
        validateChatStat(item);
      case 'Timeline':
        validateChatTimeline(item);
      case 'Heatmap':
        validateChatHeatmap(item);
    }
    final refs = switch (type) {
      'Card' => [item['child']],
      'Row' || 'Column' => item['children'],
      _ => const <String>[],
    };
    if (refs is! List || refs.any((ref) => ref is! String)) {
      throw FormatException('Invalid children for $type.');
    }
    tree[id] = refs.cast<String>();
  }
  // 每个节点只展开一次，避免多层重复引用把有限数量的声明展开为巨大的 Widget 树。
  void visit(String id, int depth) {
    if (depth > _limits.maxDepth) {
      throw const FormatException('Chat tree exceeds 8 levels.');
    }
    final children = tree.remove(id);
    if (children == null) {
      throw FormatException('Missing or repeated component: $id');
    }
    for (final child in children) {
      visit(child, depth + 1);
    }
  }

  visit('root', 1);
  if (tree.isNotEmpty) {
    throw FormatException('Unreachable component: ${tree.keys.first}');
  }
  final session = A2uiSurfaceSession.load(
    surfaceId: 'chat',
    catalog: chatA2uiCatalog,
    limits: _limits,
    messages: {
      'version': a2uiProtocolVersion,
      'createSurface': {'components': components},
    },
  );
  if (session.error.value case final error?) {
    session.dispose();
    throw FormatException(error.message);
  }
  return session;
}

bool _isAllowedStaticProperty(String type, String key, Object? value) {
  if (_literal(value)) {
    return true;
  }
  if (value is List &&
      value.length <= _limits.maxComponents &&
      value.every(_literal)) {
    return true;
  }
  if (type == 'Chart' && key == 'series' && value is List && value.length <= 5) {
    return value.every(
      (entry) =>
          entry is Map<String, Object?> &&
          entry.length == 2 &&
          entry['name'] is String &&
          entry['values'] is List &&
          (entry['values'] as List).length <= _limits.maxComponents &&
          (entry['values'] as List).every((v) => v is num && v.isFinite),
    );
  }
  if (type == 'Heatmap' &&
      key == 'values' &&
      value is List &&
      value.length <= 10) {
    return value.every(
      (row) =>
          row is List &&
          row.length <= 12 &&
          row.every((v) => v is num && v.isFinite),
    );
  }
  return false;
}

bool _literal(Object? value) =>
    value is String || value is bool || (value is num && value.isFinite);
