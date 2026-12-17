// 职责: 将导演文档一次已提交的字段改动应用到最新文档，保留其他编辑者的改动。
// 关联文件:
//   lib/shared/services/screenplay/staging.dart
//   lib/shared/models/director/document.dart
import 'package:collection/collection.dart';
import '../../models/director/document.dart';

const _equality = DeepCollectionEquality();
const _collections = {
  'objects',
  'cameras',
  'tracks',
  'motion_paths',
  'camera_cuts',
  'camera_moves',
};

DirectorDocument applyStagingChanges(
  DirectorDocument current,
  DirectorDocument before,
  DirectorDocument after,
) {
  final json = current.toJson();
  final old = before.toJson(), next = after.toJson();
  for (final key in {...old.keys, ...next.keys}) {
    if (key == 'id' ||
        key == 'revision' ||
        _equality.equals(old[key], next[key])) {
      continue;
    }
    if (key == 'world') {
      final world = _world(json[key], old[key], next[key]);
      if (world == null) {
        json.remove(key);
      } else {
        json[key] = world;
      }
    } else if (_collections.contains(key)) {
      final merged = _items(
        json[key] as List,
        old[key] as List,
        next[key] as List,
        'id',
      );
      if (key == 'camera_cuts') {
        merged.sort((a, b) => (a['frame'] as int).compareTo(b['frame'] as int));
      }
      json[key] = merged;
    } else if (next[key] is Map && old[key] is Map && json[key] is Map) {
      json[key] = _fields(json[key] as Map, old[key] as Map, next[key] as Map);
    } else if (!next.containsKey(key)) {
      json.remove(key);
    } else {
      json[key] = next[key];
    }
  }
  json['revision'] = current.revision + 1;
  return DirectorDocument.fromJson(json);
}

Json? _world(Json? current, Json? before, Json? after) {
  if (_equality.equals(current, before) || _equality.equals(current, after)) {
    return after;
  }
  // 整个环境已清空，不能通过局部更新复活；反过来也不清掉尚未看到的新修改。
  if (current == null) {
    throw const DocumentError('world', 'not_found');
  }
  if (after == null) {
    throw const DocumentError('world', 'conflict');
  }
  // 双方从旧工程首次建景时，补齐的缺省值不代表编辑者修改了这些字段。
  final base = before ?? newWorld();
  final merged = _fields(current, base, after);
  merged['terrain'] = _fields(
    current['terrain'],
    base['terrain'],
    after['terrain'],
  );
  final old = base['items'] as List;
  final latest = current['items'] as List;
  final next = after['items'] as List;
  if (!_equality.equals(old, next) &&
      !_equality.equals(latest, old) &&
      !_equality.equals(latest, next)) {
    merged['items'] = _items(latest, old, next, 'id', world: true);
  }
  return merged;
}

Map<String, dynamic> _fields(Map current, Map before, Map after) {
  final result = Map<String, dynamic>.from(current);
  for (final key in {...before.keys, ...after.keys}) {
    if (_equality.equals(before[key], after[key])) {
      continue;
    }
    if (!after.containsKey(key)) {
      result.remove(key);
    } else if (key == 'keys' &&
        before[key] is List &&
        after[key] is List &&
        current[key] is List) {
      result[key as String] = _items(
        current[key] as List,
        before[key] as List,
        after[key] as List,
        'frame',
      );
    } else {
      result[key as String] = after[key];
    }
  }
  return result;
}

List<dynamic> _items(
  List current,
  List before,
  List after,
  String identity, {
  bool world = false,
}) {
  final result = {
    for (final item in current)
      item[identity]: Map<String, dynamic>.from(item as Map),
  };
  final old = {for (final item in before) item[identity]: item as Map};
  final next = {for (final item in after) item[identity]: item as Map};
  // 布景双方都有未同步的物体修改时，不能用空白或另一套预设整体覆盖。
  if (world && old.isNotEmpty && !old.keys.any(next.containsKey)) {
    throw const DocumentError('world.items', 'conflict');
  }
  for (final id in {...old.keys, ...next.keys}) {
    if (_equality.equals(old[id], next[id])) {
      continue;
    }
    final latest = result[id];
    if (!next.containsKey(id)) {
      if (world && latest != null && !_equality.equals(latest, old[id])) {
        throw DocumentError('world.items.$id', 'conflict');
      }
      result.remove(id);
    } else if (latest == null) {
      // 已被另一编辑者删除的元素不能被旧的字段修改重新创建。
      if (old.containsKey(id)) {
        throw DocumentError('$identity.$id', 'not_found');
      }
      result[id] = Map<String, dynamic>.from(next[id]!);
    } else {
      if (world &&
          !old.containsKey(id) &&
          !_equality.equals(latest, next[id])) {
        throw DocumentError('world.items.$id', 'conflict');
      }
      result[id] = _fields(latest, old[id] ?? {}, next[id]!);
    }
  }
  final items = result.values.toList();
  if (identity == 'frame') {
    items.sort((a, b) => (a['frame'] as int).compareTo(b['frame'] as int));
  }
  return items;
}
