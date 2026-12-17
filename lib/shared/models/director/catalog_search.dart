// 职责: 为导演台和 Agent 共用素材与场景检索、错字匹配和分支轮转排序。
// 关联文件:
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/models/director/schema.dart
//   lib/shared/widgets/director/panels/props.dart
//   lib/shared/widgets/director/panels/local_props.dart
//   lib/shared/widgets/director/panels/locations.dart
import 'local_prop.dart';
import 'prop_catalog.dart';

// 导入工具重建 stock.dart 时保留通用称呼。分组词也用于跨语言检索。
const _groups = {
  'basic': '基础几何 basic shapes',
  'furniture': '家具陈设',
  'architecture': '建筑环境',
  'story': '剧情道具 story props',
  'weapons': '武器道具 兵器 arms',
  'transit': '交通工具 vehicles',
  'buildings': '现代建筑 modern buildings',
  'interiors': '室内构件',
  'furnishings': '现代家具 modern furniture',
  'urban': '城市设施 street furniture',
  'heritage': '古代建筑 traditional buildings',
  'period': '古代家具 traditional furniture',
  'nature': '自然环境',
  'daily': '生活用品 everyday objects',
  'venues': '场所陈设 venue equipment',
  'fantasy': '特殊环境 fantasy and sci-fi',
};
const _aliases = {
  'sword': '大剑 巨剑 长剑 重剑 双刃 双剑 光剑 greatsword broadsword longsword blade',
  'saber': '长刀 弯刀 军刀 双刀 双刃 sabre dual blades twin blades katana',
  'dagger': '短刀 短剑 小刀 knife',
  'shield': '厚盾 大盾 圆盾 盾板 护盾 heavy shield buckler',
  'spear': '长枪 枪矛 lance',
  'staff': '木棍 棍棒 法杖 rod',
  'axe': '斧头 战斧 hatchet',
  'hammer': '锤子 战锤 sledgehammer',
  'bow': '弓箭 longbow',
  'pistol': '短枪 handgun gun',
  'rifle': '长枪 自动步枪 gun',
  'fantasy_power_core': '反应炉 能量炉 反应堆 动力核心 sci-fi power core',
  'fantasy_gantry': '悬空栈桥 空中栈桥 高架走道 科幻 sci-fi suspended catwalk',
  'fantasy_airlock': '科幻 舰舱 舱门 sci-fi air lock',
  'fantasy_cryo_pod': '科幻 冰冻舱 sci-fi cryopod',
  'platform': '甲板 台面 舞台 deck stage',
  'column': '柱子 立柱 支柱 pillar',
  'phone': '移动电话 智能手机 电话 smartphone mobile cellphone',
  'cup': '水杯 马克杯 咖啡杯 茶杯 mug',
  'documents': '合同 纸张 文书 文档 contract paperwork papers',
  'refrigerator': '电冰箱 fridge',
  'sofa': '沙发椅 couch',
  'suitcase': '拉杆箱 旅行箱 luggage',
  'television': '电视机 tv',
  'daily_laptop': '手提电脑 笔电 notebook pc',
  'daily_umbrella': '折叠伞 遮阳伞',
  'daily_ring_case': '戒指盒 婚戒盒 ring case',
};

final _spaces = RegExp(r'\s+');
final _words = RegExp(r'[a-z]+|[\u3400-\u9fff]+');
final _correctable = RegExp(r'^(?:[a-z]{5,}|[\u3400-\u9fff]{3,})$');

class CatalogEntry {
  CatalogEntry(this.id, Iterable<String> names, String terms)
    : _names = names.map(_normalize).toList(),
      _terms = _normalize('$id $terms');

  factory CatalogEntry.local(LocalProp prop) =>
      CatalogEntry(prop.geometry, [prop.name], 'local 本机 glb');

  final String id;
  final List<String> _names;
  final String _terms;
  late final _text = [..._names, _terms].join(' ');
  late final _tokens = _words.allMatches(_text).map((m) => m[0]!).toSet();

  static String _normalize(String text) =>
      text.toLowerCase().replaceAll('·', '').replaceAll(_spaces, ' ').trim();

  bool _near(List<String> terms) {
    String? missing;
    for (final term in terms) {
      if (!_text.contains(term)) {
        if (missing != null || !_correctable.hasMatch(term)) {
          return false;
        }
        missing = term;
      }
    }
    return missing != null && _tokens.any((word) => _oneEdit(missing!, word));
  }
}

final builtinSearchEntries = Map<String, CatalogEntry>.unmodifiable({
  for (final prop in propPresets)
    prop.geometry: CatalogEntry(
      prop.geometry,
      [prop.zh, prop.en],
      "${prop.group} ${prop.keywords} ${_groups[prop.group] ?? ''} ${_aliases[prop.name] ?? ''}",
    ),
  for (final MapEntry(key: id, value: titles) in worldTitles.entries)
    id: CatalogEntry(id, [titles.$1, titles.$2], 'world 布景画笔 scene brush'),
});

// 只比较相差一次插入、删除或替换的词，不构建编辑距离矩阵。
bool _oneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1) {
    return false;
  }
  var edits = 0;
  for (int i = 0, j = 0; i < a.length && j < b.length;) {
    if (a.codeUnitAt(i) == b.codeUnitAt(j)) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) {
      return false;
    }
    if (a.length >= b.length) {
      i++;
    }
    if (b.length >= a.length) {
      j++;
    }
  }
  return true;
}

Iterable<String> _rank(List<CatalogEntry> items, String branch) sync* {
  final terms = branch.split(' ');
  final exact = <String>[], names = <String>[], other = <String>[];
  for (final item in items) {
    if (item.id == branch || item._names.contains(branch)) {
      exact.add(item.id);
    } else if (item._names.any((name) => terms.every(name.contains))) {
      names.add(item.id);
    } else if (terms.every(item._text.contains)) {
      other.add(item.id);
    }
  }
  if (exact.isEmpty &&
      names.isEmpty &&
      other.isEmpty &&
      terms.any(_correctable.hasMatch)) {
    for (final item in items) {
      if (item._near(terms)) {
        yield item.id;
      }
    }
  }
  yield* exact;
  yield* names;
  yield* other;
}

/// 调用方先按分组过滤，轮转去重完成后再分页，避免宽泛的首个分支占满首页。
List<String> searchCatalog(String query, Iterable<CatalogEntry> entries) {
  if (query.trim().isEmpty) {
    return [for (final item in entries) item.id];
  }
  final items = entries.toList();
  final branches = query
      .split('|')
      .map(CatalogEntry._normalize)
      .where((v) => v.isNotEmpty)
      .toSet();
  final queues = [for (final branch in branches) _rank(items, branch).iterator];
  final seen = <String>{};
  while (queues.isNotEmpty) {
    queues.removeWhere((queue) {
      while (queue.moveNext()) {
        if (seen.add(queue.current)) {
          return false;
        }
      }
      return true;
    });
  }
  return seen.toList();
}
