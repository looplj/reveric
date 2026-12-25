// 职责: 验证 Bob 导出保留场景可见性、变换、材质和贴图方向，隔离外部命名。
// 关联文件:
//   lib/shared/services/director/bob_geometry.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/services/director/bob_geometry.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/prop_material.dart';
import 'package:vector_math/vector_math.dart' as v;

class _Texture extends Fake implements TextureSource {}

// 测试环境没有 Flutter GPU，只替代上传后的 CPU 网格读回。
class _Triangle extends UnskinnedGeometry {
  _Triangle({this.indexed = true, this.colors});
  final bool indexed;
  final Float32List? colors;
  @override
  bool get isReadable => true;

  @override
  MeshData extractMeshData() => MeshData(
    positions: Float32List.fromList([0, 0, 0, 0, 0, 1, 1, -1, 0]),
    vertexCount: 3,
    normals: Float32List.fromList([1, 1, 0, 1, 1, 0, 1, 1, 0]),
    texCoords: Float32List.fromList([.25, .125, .75, 1, 0, 1]),
    indices: indexed ? [1, 2, 0] : null,
    colors: colors,
  );
}

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bob_geometry_');
    addTearDown(() => directory.delete(recursive: true));
  });

  Future<String> write(Node root, {bool cancel = false}) => BobGeometryWriter(
    directory,
    () => cancel,
  ).write(root, worldToBob: v.Matrix4.rotationX(math.pi / 2));

  test(
    'preserves color and normal bytes, unpacks glTF roughness and metal',
    () {
      final bytes = Uint8List.fromList([10, 100, 0, 40, 128, 200, 255, 255]);
      final (png, _) = encodeBobMap((
        width: 2,
        height: 1,
        bytes: bytes,
        roughness: null,
      ));
      expect(img.decodePng(png)!.getBytes(), bytes);
      final (roughness, metal) = encodeBobMap((
        width: 2,
        height: 1,
        bytes: bytes,
        roughness: .5,
      ));
      expect(img.decodePng(roughness)!.getBytes(), [
        50,
        50,
        50,
        255,
        100,
        100,
        100,
        255,
      ]);
      expect(metal, .5);
    },
  );

  test(
    'exports the visible pose, transformed normals and material once',
    () async {
      const attack = '../injected.obj")\nx=load("other';
      final material = PhysicallyBasedMaterial()
        ..name = attack
        ..baseColorFactor = v.Vector4(.21404114, 0, 0, .75)
        ..alphaMode = AlphaMode.blend
        ..emissiveFactor = v.Vector4(0, .21404114, 0, 1)
        ..emissiveStrength = 2
        ..roughnessFactor = .45
        ..metallicFactor = .8;
      final mesh = Mesh.primitives(
        primitives: [
          MeshPrimitive(_Triangle(), material),
          MeshPrimitive(UnskinnedGeometry(), material)..visible = false,
        ],
      );
      final root = Node(localTransform: v.Matrix4.translationValues(5, 1, 3));
      root.add(
        Node(
          name: attack,
          mesh: mesh,
          localTransform: v.Matrix4.translationValues(2, 1, 1)
            ..scaleByDouble(-2, 1, 1, 1),
        ),
      );
      root.add(
        Node()
          ..visible = false
          ..add(Node(mesh: mesh)),
      );
      final pipe = await write(root);
      expect(pipe, startsWith('g0 = load("g0.obj")'));
      expect(pipe, isNot(contains('injected')));
      expect(pipe, contains('metallic=0.8'));
      expect(pipe, contains('roughness=0.45'));
      expect(pipe, contains('alpha=0.75'));
      expect(pipe, contains('emission=2'));
      final red = RegExp(r'color=\(([^,]+),0,0\)').firstMatch(pipe);
      expect(double.parse(red!.group(1)!), closeTo(.5, 1e-6));
      expect(directory.listSync(), hasLength(1));
      final lines = await File('${directory.path}/g0.obj').readAsLines();
      expect(lines.where((s) => s.startsWith('v ')), [
        'v 7.0 -4.0 2.0',
        'v 7.0 -5.0 2.0',
        'v 5.0 -4.0 1.0',
      ]);
      final normal = lines.firstWhere((s) => s.startsWith('vn ')).split(' ');
      expect(double.parse(normal[1]), closeTo(-1 / math.sqrt(5), 1e-6));
      expect(double.parse(normal[3]), closeTo(2 / math.sqrt(5), 1e-6));
      expect(lines, contains('vt 0.25 0.875'));
      expect(lines.last, 'f 2/2/2 1/1/1 3/3/3');
    },
  );

  test('exports each visible instance of a shared unindexed mesh', () async {
    final mesh = Mesh(_Triangle(indexed: false), UnlitMaterial());
    final root = Node()
      ..add(Node(mesh: mesh))
      ..add(Node(mesh: mesh)..position = v.Vector3(4, 0, 0));
    final pipe = await write(root);
    expect(pipe, contains('g1 = load("g1.obj")'));
    final second = await File('${directory.path}/g1.obj').readAsLines();
    expect(second.first, 'v 4.0 0 0');
    expect(second.last, 'f 1/1/1 2/2/2 3/3/3');
  });

  test(
    'applies uniform vertex colors and respects explicit tint overrides',
    () async {
      final colors = Float32List.fromList([0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1]);
      final material = PhysicallyBasedMaterial()
        ..baseColorFactor = v.Vector4(1, 0, 0, 1);
      final root = Node(mesh: Mesh(_Triangle(colors: colors), material));
      expect(await write(root), contains('color=(0,0,0)'));
      colors[0] = 1;
      await expectLater(write(root), throwsA(isA<BobException>()));
      material.vertexColorWeight = 0;
      expect(await write(root), isNot(contains('color=(0,0,0)')));
    },
  );

  test(
    'cancellation and missing CPU data do not create substitute geometry',
    () async {
      final root = Node(
        mesh: Mesh(UnskinnedGeometry(), PhysicallyBasedMaterial()),
      );
      Matcher fails(String code) =>
          throwsA(isA<BobException>().having((e) => e.code, 'code', code));
      await expectLater(write(root, cancel: true), fails('cancelled'));
      await expectLater(write(root), fails('unsupported'));
      expect(directory.listSync(), isEmpty);
    },
  );

  test('transformBobUv matches glTF KHR_texture_transform rotation sign', () {
    final transform = TextureTransform(
      scale: v.Vector2(2, 3),
      rotation: math.pi / 2,
      offset: v.Vector2(0.1, 0.2),
    );
    final (u, vt) = transformBobUv(0.25, 0.5, transform);
    expect(u, closeTo(1.6, 1e-6));
    expect(vt, closeTo(-0.3, 1e-6));
  });

  test('copyPropMaterial preserves transmission, ior and clearcoat', () async {
    final definition =
        FmatDefinition.unrecorded(PhysicallyBasedMaterial.source, const [
          PhysicallyBasedFeature.normalMap,
          PhysicallyBasedFeature.transmission,
          PhysicallyBasedFeature.clearcoat,
        ]);
    final source = PhysicallyBasedMaterial(definition: definition)
      ..transmission = 0.85
      ..ior = 1.33
      ..clearcoat = 0.6
      ..clearcoatRoughness = 0.15;
    final copied = copyPropMaterial(source);
    expect(copied.definition, source.definition);
    expect(copied.transmission, closeTo(0.85, 1e-6));
    expect(copied.ior, closeTo(1.33, 1e-6));
    expect(copied.clearcoat, closeTo(0.6, 1e-6));
    expect(copied.clearcoatRoughness, closeTo(0.15, 1e-6));
    final root = Node(mesh: Mesh(_Triangle(), copied));
    final pipe = await write(root);
    expect(pipe, contains('transmission=0.85,ior=1.33'));
    expect(pipe, contains('clearcoat=0.6'));
  });

  test('material copies share textures but isolate transforms and vectors', () {
    final mask = _Texture();
    final source =
        PhysicallyBasedMaterial(
            definition: FmatDefinition.unrecorded(
              PhysicallyBasedMaterial.source,
              const [
                PhysicallyBasedFeature.transmission,
                PhysicallyBasedFeature.clearcoat,
                PhysicallyBasedFeature.sheen,
                PhysicallyBasedFeature.iridescence,
                PhysicallyBasedFeature.anisotropy,
              ],
            ),
          )
          ..transmission = .8
          ..transmissionTexture = mask
          ..transmissionTextureTexCoord = 1
          ..transmissionTextureTransform = TextureTransform(
            scale: v.Vector2(2, 3),
            offset: v.Vector2(.5, .25),
            rotation: .3,
          )
          ..clearcoat = .5
          ..clearcoatTexture = mask
          ..clearcoatRoughnessTexture = mask
          ..clearcoatNormalTexture = mask
          ..clearcoatNormalScale = v.Vector2(2, 3)
          ..thickness = .2
          ..attenuationColor = v.Vector4(.5, .6, .7, 1)
          ..sheenColor = v.Vector4.all(.25)
          ..iridescence = .4
          ..anisotropy = .9;
    final copy = copyPropMaterial(source);
    expect(copy.transmissionTexture, same(mask));
    expect(copy.clearcoatTexture, same(mask));
    expect(copy.clearcoatNormalTexture, same(mask));
    expect(copy.clearcoatRoughnessTexture, same(mask));
    expect(copy.transmissionTextureTexCoord, 1);
    final transform = copy.transmissionTextureTransform;
    expect(transform.rotation, .3);
    expect(transform.scale, v.Vector2(2, 3));
    expect(transform.offset, v.Vector2(.5, .25));
    expect(copy.thickness, .2);
    expect(copy.sheenColor, source.sheenColor);
    expect(copy.iridescence, .4);
    expect(copy.anisotropy, .9);
    transform.scale.x = transform.offset.y = transform.rotation = 0;
    copy.clearcoatNormalScale.x = copy.attenuationColor.x = 0;
    expect(source.transmissionTextureTransform.scale.x, 2);
    expect(source.transmissionTextureTransform.offset.y, .25);
    expect(source.transmissionTextureTransform.rotation, .3);
    expect(source.clearcoatNormalScale.x, 2);
    expect(source.attenuationColor.x, .5);
  });

  test('scene3d upgrades must account for every writable PBR property', () {
    // Flutter 不支持 dart:mirrors。检查实际锁定依赖的公开 setter 和字段，
    // 跳过引擎逐次绘制时注入的 @internal 状态。
    final config = File('.dart_tool/package_config.json');
    final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
    final scene = packages.singleWhere((p) => p['name'] == 'scene3d');
    final root = config.absolute.uri
        .resolve("${scene['rootUri']}/")
        .resolve('lib/src/material/');
    final copy = File('lib/shared/services/director/prop_material.dart')
        .readAsStringSync()
        .split('PhysicallyBasedMaterial copyPropMaterial(')
        .last
        .split('} else if (source is UnlitMaterial)')
        .first;
    final writable = RegExp(
      r'^  (?:set (\w+)\(|\w+\?? ([a-z]\w*)\s*(?:;|=))',
      multiLine: true,
    );
    for (final (file, name) in [
      ('material.dart', 'Material'),
      ('physically_based_material.dart', 'PhysicallyBasedMaterial'),
    ]) {
      final body = File.fromUri(root.resolve(file))
          .readAsStringSync()
          .split('class $name ')
          .last
          .split('\n}')
          .first
          .replaceAll(RegExp(r'  @internal\s+(?:@\w+\s+)*[^\n]+'), '');
      final fields = writable
          .allMatches(body)
          .map((m) => m[1] ?? m[2]!)
          .toSet();
      expect(
        fields,
        contains(name == 'Material' ? 'doubleSided' : 'transmission'),
      );
      final covered = RegExp(
        r'source\.(\w+)',
      ).allMatches(copy).map((m) => m[1]!).toSet();
      expect(
        fields.difference(covered),
        isEmpty,
        reason: 'Review copyPropMaterial for new $name properties',
      );
    }
  });
}
