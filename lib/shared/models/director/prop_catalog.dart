// 职责: 定义内置道具的 GLB 资源、米制尺寸、原点和朝向，供界面与能力查询共用。
// 关联文件:
//   lib/shared/models/director/schema.dart
//   lib/shared/services/director/prop_models.dart
//   lib/shared/widgets/director/panels/props.dart

part 'stock.dart';

class PropPreset {
  const PropPreset(
    this.name,
    this.group,
    this.size,
    this.minimum, {
    this.origin = 'bottom_center',
    this.direction = '+Y up; +Z front',
    this.supportHeights = const [],
    this.lodTriangles = 0,
  });
  final String name, group, origin, direction;
  final int lodTriangles;
  int get triangles => _propTitles[name]!.$4;
  String get zh => _propTitles[name]!.$1;
  String get en => _propTitles[name]!.$2;
  String get keywords => _propTitles[name]!.$3;
  String get searchText => '$geometry $group $zh $en $keywords'.toLowerCase();
  bool get hasOriginalColors => _stockGroups.contains(group);
  String? get thumbnail => !_stockGroups.contains(group) ? null : '$asset.png';
  String? get alternateThumbnail =>
      !_stockGroups.contains(group) ? null : '$asset.back.png';
  final List<double> size, minimum, supportHeights;
  String get geometry => 'prop.$name.v1';
  String get asset => 'assets/director/models/props/$name.glb';
  List<double> get defaultPosition => [0, minimum[1] < 0 ? -minimum[1] : 0, 0];
  List<double> get maximum => [
    for (var i = 0; i < 3; i++) minimum[i] + size[i],
  ];
}

const propGroups = [
  'basic',
  'furniture',
  'architecture',
  'story',
  'weapons',
  ..._stockGroups,
];
const propPresets = [
  PropPreset('cube', 'basic', [1.0, 1.0, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset('cylinder', 'basic', [1.0, 1.0, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset('cone', 'basic', [1.0, 1.0, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset('sphere', 'basic', [1.0, 1.0, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset('capsule', 'basic', [0.5, 1.8, 0.5], [-0.25, 0.0, -0.25]),
  PropPreset('torus', 'basic', [1.0, 0.2, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset('tube', 'basic', [1.0, 1.0, 1.0], [-0.5, 0.0, -0.5]),
  PropPreset(
    'plane',
    'basic',
    [2.0, 0.0, 2.0],
    [-1.0, 0.0, -1.0],
    origin: 'plane_center',
    direction: 'XZ plane; double-sided',
    supportHeights: [0.0],
  ),
  ..._basicProps,
  PropPreset(
    'table',
    'furniture',
    [1.6, 0.75, 0.9],
    [-0.8, 0.0, -0.45],
    supportHeights: [0.75],
  ),
  PropPreset(
    'chair',
    'furniture',
    [0.45, 0.9, 0.5],
    [-0.225, 0.0, -0.25],
    supportHeights: [0.45],
  ),
  PropPreset(
    'bench',
    'furniture',
    [1.5, 0.45, 0.4],
    [-0.75, 0.0, -0.2],
    supportHeights: [0.45],
  ),
  PropPreset(
    'bed',
    'furniture',
    [1.8, 0.5, 2.1],
    [-0.9, 0.0, -1.05],
    direction: '+Y up; headboard -Z; foot +Z',
    supportHeights: [0.5],
  ),
  PropPreset(
    'counter',
    'furniture',
    [2.0, 1.0, 0.6],
    [-1.0, 0.0, -0.3],
    supportHeights: [1.0],
  ),
  PropPreset(
    'sofa',
    'furniture',
    [1.8, 0.85, 0.85],
    [-0.9, 0.0, -0.425],
    supportHeights: [0.45],
  ),
  PropPreset(
    'coffee_table',
    'furniture',
    [1.1, 0.42, 0.6],
    [-0.55, 0.0, -0.3],
    supportHeights: [0.42],
  ),
  PropPreset(
    'television',
    'furniture',
    [1.1, 0.75, 0.25],
    [-0.55, 0.0, -0.125],
  ),
  PropPreset(
    'floor_lamp',
    'furniture',
    [0.45, 1.65, 0.45],
    [-0.225, 0.0, -0.225],
  ),
  PropPreset('suitcase', 'furniture', [0.45, 0.68, 0.28], [-0.225, 0.0, -0.14]),
  PropPreset('monitor', 'furniture', [0.55, 0.45, 0.22], [-0.275, 0.0, -0.11]),
  PropPreset(
    'open_shelf',
    'furniture',
    [0.9, 1.8, 0.35],
    [-0.45, 0.0, -0.175],
    supportHeights: [0.05, 0.485, 0.925, 1.365, 1.8],
  ),
  PropPreset(
    'filing_cabinet',
    'furniture',
    [0.8, 1.2, 0.45],
    [-0.4, 0.0, -0.225],
    supportHeights: [1.2],
  ),
  PropPreset('whiteboard', 'furniture', [1.2, 1.8, 0.55], [-0.6, 0.0, -0.275]),
  PropPreset(
    'booth_seat',
    'furniture',
    [1.5, 1.05, 0.65],
    [-0.75, 0.0, -0.325],
    supportHeights: [0.45],
  ),
  PropPreset(
    'wardrobe',
    'furniture',
    [1.2, 2.0, 0.6],
    [-0.6, 0.0, -0.3],
    supportHeights: [2.0],
  ),
  PropPreset(
    'refrigerator',
    'furniture',
    [0.7, 1.75, 0.7],
    [-0.35, 0.0, -0.35],
    supportHeights: [1.75],
  ),
  PropPreset(
    'dining_table',
    'furniture',
    [1.4, 0.75, 0.8],
    [-0.7, 0.0, -0.4],
    supportHeights: [0.75],
  ),
  PropPreset(
    'conference_table',
    'furniture',
    [3.0, 0.75, 1.2],
    [-1.5, 0.0, -0.6],
    supportHeights: [0.75],
  ),
  PropPreset(
    'school_desk',
    'furniture',
    [0.65, 0.75, 0.45],
    [-0.325, 0.0, -0.225],
    supportHeights: [0.5375, 0.75],
  ),
  PropPreset('wall', 'architecture', [3.0, 2.8, 0.15], [-1.5, 0.0, -0.075]),
  PropPreset('column', 'architecture', [0.4, 3.0, 0.4], [-0.2, 0.0, -0.2]),
  PropPreset(
    'platform',
    'architecture',
    [2.0, 0.4, 2.0],
    [-1.0, 0.0, -1.0],
    supportHeights: [0.4],
  ),
  PropPreset(
    'stairs',
    'architecture',
    [1.2, 0.6, 0.9],
    [-0.6, 0.0, -0.45],
    direction: '+Y up; +Z entry; steps rise toward -Z',
    supportHeights: [0.2, 0.4, 0.6],
  ),
  PropPreset('doorframe', 'architecture', [1.2, 2.2, 0.1], [-0.6, 0.0, -0.05]),
  PropPreset(
    'office_partition',
    'architecture',
    [1.6, 1.5, 0.4],
    [-0.8, 0.0, -0.2],
  ),
  PropPreset(
    'folding_screen',
    'architecture',
    [1.8, 1.8, 0.5],
    [-0.9, 0.0, -0.25],
  ),
  PropPreset(
    'window_frame_sill',
    'architecture',
    [1.5, 1.4, 0.3],
    [-0.75, 0.0, -0.15],
  ),
  PropPreset('door_leaf', 'architecture', [0.9, 2.1, 0.1], [-0.45, 0.0, -0.05]),
  PropPreset('railing', 'architecture', [2.0, 1.1, 0.16], [-1.0, 0.0, -0.08]),
  PropPreset(
    'trash_bin',
    'architecture',
    [0.45, 0.65, 0.45],
    [-0.225, 0.0, -0.225],
  ),
  PropPreset(
    'road_barrier',
    'architecture',
    [2.0, 1.0, 0.5],
    [-1.0, 0.0, -0.25],
  ),
  PropPreset(
    'service_trolley',
    'story',
    [0.7, 0.97, 0.49],
    [-0.35, 0.0, -0.245],
    supportHeights: [0.85],
  ),
  PropPreset(
    'wheelchair',
    'story',
    [0.635, 0.935, 0.985],
    [-0.3175, 0.0, -0.4925],
    supportHeights: [0.48],
  ),
  PropPreset(
    'iv_stand',
    'story',
    [0.513435, 1.875, 0.583571],
    [-0.2567175, 0.0, -0.2917855],
  ),
  PropPreset(
    'hospital_bed',
    'story',
    [1.036, 0.925, 2.1],
    [-0.518, 0.0, -1.05],
    direction: '+Y up; headboard -Z; foot +Z',
    supportHeights: [0.65],
  ),
  PropPreset(
    'storage_chest',
    'story',
    [0.948, 0.515, 0.5425],
    [-0.474, 0.0, -0.27125],
  ),
  PropPreset(
    'wooden_rack',
    'story',
    [1.0, 1.7, 0.5],
    [-0.5, 0.0, -0.25],
    supportHeights: [1.6],
  ),
  PropPreset('lantern', 'story', [0.36, 0.632, 0.36], [-0.18, 0.0, -0.18]),
  PropPreset('candlestick', 'story', [0.26, 0.535, 0.26], [-0.13, 0.0, -0.13]),
  PropPreset(
    'phone',
    'story',
    [0.075, 0.0108, 0.155],
    [-0.0375, 0.0, -0.0775],
    direction: 'screen +Y; long axis +Z; laid flat',
  ),
  PropPreset(
    'cup',
    'story',
    [0.134, 0.1, 0.09],
    [-0.067, 0.0, -0.045],
    direction: '+Y up; handle +X',
  ),
  PropPreset(
    'documents',
    'story',
    [0.218, 0.01, 0.305],
    [-0.109, 0.0, -0.1525],
  ),
  PropPreset('book', 'story', [0.16, 0.033, 0.24], [-0.08, 0.0, -0.12]),
  PropPreset('keys', 'story', [0.07, 0.009, 0.1305], [-0.035, 0.0, -0.06525]),
  PropPreset(
    'single_bed',
    'story',
    [1.0, 0.925, 2.1],
    [-0.5, 0.0, -1.05],
    direction: '+Y up; headboard -Z; foot +Z',
    supportHeights: [0.5],
  ),
  PropPreset(
    'double_bed',
    'story',
    [1.8, 0.925, 2.1],
    [-0.9, 0.0, -1.05],
    direction: '+Y up; headboard -Z; foot +Z',
    supportHeights: [0.5],
  ),
  PropPreset(
    'dagger',
    'weapons',
    [0.15000001, 0.45000001, 0.045],
    [-0.075, -0.085, -0.0225],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'sword',
    'weapons',
    [0.23999999, 1.02999997, 0.048],
    [-0.12, -0.125, -0.024],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'saber',
    'weapons',
    [0.31, 1.07000003, 0.05],
    [-0.09, -0.1, -0.025],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'spear',
    'weapons',
    [0.17, 2.25999987, 0.044],
    [-0.085, -0.89999998, -0.022],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'staff',
    'weapons',
    [0.05, 1.79999995, 0.05],
    [-0.025, -0.89999998, -0.025],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'axe',
    'weapons',
    [0.44000001, 0.99000007, 0.09],
    [-0.14, -0.18000001, -0.045],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'hammer',
    'weapons',
    [0.34, 0.77999993, 0.16],
    [-0.17, -0.15999998, -0.08],
    origin: 'grip_center',
    direction: '+Y shaft/blade; blade broad face +Z',
  ),
  PropPreset(
    'shield',
    'weapons',
    [0.68000001, 0.89999998, 0.1195],
    [-0.34, -0.47999999, -0.022],
    origin: 'grip_center',
    direction: '+Z front; +Y vertical',
  ),
  PropPreset(
    'bow',
    'weapons',
    [0.05, 1.57473147, 0.18479426],
    [-0.025, -0.78736573, -0.03350669],
    origin: 'grip_center',
    direction: '+Z aiming; +Y vertical limbs',
  ),
  PropPreset(
    'pistol',
    'weapons',
    [0.055, 0.27, 0.38],
    [-0.0275, -0.09, -0.07249999],
    origin: 'grip_center',
    direction: '+Z muzzle',
  ),
  PropPreset(
    'rifle',
    'weapons',
    [0.075, 0.3, 0.88999999],
    [-0.0375, -0.0775, -0.352],
    origin: 'grip_center',
    direction: '+Z muzzle',
  ),
  ..._stockProps,
];

final _byGeometry = {for (final prop in propPresets) prop.geometry: prop};
PropPreset? propByGeometry(String key) => _byGeometry[key];

final propModelAssets = Map<String, String>.unmodifiable({
  for (final preset in propPresets) preset.geometry: preset.asset,
});
final propGeometries = List<String>.unmodifiable(propModelAssets.keys);
