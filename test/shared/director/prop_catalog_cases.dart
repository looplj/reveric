// 职责: 校验预设查询契约、道具规格与实际 GLB 顶点及默认摆放一致。
// 关联文件:
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/models/director/schema.dart
//   lib/shared/services/director/commands.dart
//   lib/shared/services/director/prop_models.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/local_prop.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/director/schema.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/prop_models.dart';

int _triangleCount(Json gltf) {
  var total = 0;
  for (final mesh in gltf['meshes']) {
    for (final primitive in mesh['primitives']) {
      expect(primitive['mode'] ?? 4, 4);
      final index = primitive['indices'] ?? primitive['attributes']['POSITION'];
      final count = gltf['accessors'][index]['count'] as int;
      expect(count % 3, 0);
      total += count ~/ 3;
    }
  }
  return total;
}

void main() {
  test('preset catalogs contain only IDs and details retain source values', () {
    final catalog = directorPresets();
    final expected = {
      'props': propPresets.map((p) => p.geometry).toList(),
      'poses': poseIds,
      'cameras': cameraPresets,
      'moves': moveKinds,
    };
    expect(catalog.keys, unorderedEquals(expected.keys));
    for (final entry in expected.entries) {
      expect(catalog[entry.key], [
        for (final id in entry.value) {'id': id},
      ]);
      expect(directorPresets(options: {'catalog': entry.key}), {
        entry.key: catalog[entry.key],
      });
    }
    final poses =
        directorPresets(options: {'catalog': 'poses', 'ids': poseIds})['poses']
            as List;
    for (final entry in poses) {
      expect(entry['variants'], [
        for (final geometry in actorGeometries)
          {
            'geometry_key': geometry,
            'pose': posePreset(entry['id'], geometry).toJson(),
          },
      ]);
    }
    expect(directorPresets(options: {'catalog': 'moves', 'ids': moveKinds}), {
      'moves': [
        for (final move in movePresets)
          {
            'id': move.id,
            'group': move.group,
            'subject_required': move.subject,
          },
      ],
    });
    expect(
      directorPresets(options: {'catalog': 'cameras', 'ids': cameraPresets}),
      {'cameras': catalog['cameras']},
    );
  });

  test('preset detail selection preserves order and rejects invalid input', () {
    expect(
      (directorPresets(
                options: {
                  'catalog': 'props',
                  'ids': ['prop.table.v1', 'prop.chair.v1'],
                },
              )['props']
              as List)
          .map((p) => p['id']),
      ['prop.table.v1', 'prop.chair.v1'],
    );
    for (final options in <Json>[
      {'catalog': null},
      {'catalog': 'unknown'},
      {
        'catalog': ['props'],
      },
      {
        'ids': ['sit'],
      },
      {'catalog': 'poses', 'ids': null},
      {'catalog': 'poses', 'ids': []},
      {'catalog': 'poses', 'ids': 'sit'},
      {
        'catalog': 'poses',
        'ids': [1],
      },
      {
        'catalog': 'poses',
        'ids': ['sit', 'unknown'],
      },
      {
        'catalog': 'props',
        'ids': ['sit'],
      },
    ]) {
      expect(
        () => directorPresets(options: options),
        throwsA(isA<DocumentError>()),
        reason: '$options',
      );
    }
  });

  test(
    'asset alternatives are ranked, interleaved and deduplicated before paging',
    () {
      Json search(String query, {int offset = 0, int limit = 50}) =>
          directorPresets(
            options: {
              'catalog': 'assets',
              'query': query,
              'offset': offset,
              'limit': limit,
            },
          );
      List<String> ids(Json page) => [
        for (final item in page['assets']) item['id'] as String,
      ];
      const request = '武器 | 反应炉 | 科幻 栈桥 | 大剑 | 厚盾 | 双刃 | 大剑';
      final first = search(request, limit: 6);
      expect(ids(first), [
        'prop.dagger.v1',
        'prop.fantasy_power_core.v1',
        'prop.fantasy_gantry.v1',
        'prop.sword.v1',
        'prop.shield.v1',
        'prop.saber.v1',
      ]);
      final all = ids(search(request));
      expect(all.toSet(), hasLength(all.length));
      expect([
        ...ids(first),
        ...ids(search(request, offset: first['next_offset'])),
      ], all);
      expect(ids(search('悬空栈桥 | 绝不匹配的词 | catwalk')), [
        'prop.fantasy_gantry.v1',
      ]);
      expect(
        ids(search('SMARTPHONE | 咖啡杯 | fridge')),
        containsAll(['prop.phone.v1', 'prop.cup.v1', 'prop.refrigerator.v1']),
      );
      expect(
        ids(search('树 cherry | 厚盾')),
        containsAll(['cherry', 'prop.shield.v1']),
      );
      expect(ids(search('武器 栈桥')), isEmpty);
      expect(ids(search('||')), isEmpty);
      expect(ids(search('PHONE')).first, 'prop.phone.v1');
    },
  );

  test('only a missed branch permits one typo in a sufficiently long term', () {
    final custom = LocalProp(
      geometry: 'prop.local.${'b' * 64}.v1',
      name: '青瓷茶杯',
      size: [.2, .2, .2],
    );
    List<String> ids(String query, {String? group}) => [
      for (final item in directorPresets(
        options: {'catalog': 'assets', 'query': query, 'group': ?group},
        localProps: [custom],
      )['assets'])
        item['id'] as String,
    ];
    expect(
      ids('shield | 反应卢'),
      containsAll(['prop.shield.v1', 'prop.fantasy_power_core.v1']),
    );
    expect(ids('武器 shild'), ['prop.shield.v1']);
    expect(ids('shieeld'), contains('prop.shield.v1'));
    expect(ids('青瓷荼杯', group: 'local'), [custom.geometry]);
    expect(ids('青瓷茶杯 | 大剑').first, custom.geometry);
    expect(ids('shil', group: 'weapons'), isEmpty);
    expect(ids('厚顿', group: 'weapons'), isEmpty);
    expect(ids('青瓷茶杯', group: 'weapons'), isEmpty);
    expect(ids('青稵荼杯', group: 'local'), isEmpty);
  });

  test('basic solids expose their actual profiles and axes for assembly', () {
    final matches = directorPresets(
      options: {
        'catalog': 'assets',
        'group': 'basic',
        'query': '三角柱 | 翼板 | ramp | 扇形 | slanted box | 翅膀',
      },
    );
    final ids = [
      for (final item in matches['assets']) item['geometry_key'] as String,
    ];
    expect(ids, [
      'prop.triangular_prism.v1',
      'prop.trapezoid.v1',
      'prop.wedge.v1',
      'prop.sector.v1',
      'prop.slanted_box.v1',
      'prop.wings.v1',
    ]);
    final details =
        directorPresets(options: {'catalog': 'assets', 'ids': ids})['assets']
            as List;
    expect(details[1]['dimensions_m'], [1, 1, .1]);
    expect(details[1]['direction'], contains('0.45 m'));
    expect(details[2]['direction'], contains('toward +X'));
    expect(details[3]['direction'], contains('60 degree'));
    expect(details.last['direction'], contains('back attachment'));
    for (final item in details) {
      expect(item['origin'], 'bottom_center');
      expect(item['direction'], startsWith('+Z'));
    }
  });

  test('unified assets paginate GLBs, world kinds and local imports', () {
    final imported = LocalProp(
      geometry: 'prop.local.${'a' * 64}.v1',
      name: '定制茶壶',
      size: [.2, .25, .19],
    );
    Json search(Json fields) => directorPresets(
      options: {'catalog': 'assets', ...fields},
      localProps: [imported],
    );
    final expected = [...propGeometries, ...worldKinds, imported.geometry];
    final page = search({});
    expect(page['total'], expected.length);
    expect(page['groups'], [...propGroups, 'world', 'local']);
    expect(page['assets'], hasLength(20));
    final all = <String>[];
    int? offset = 0;
    while (offset != null) {
      final result = search({'offset': offset, 'limit': 41});
      all.addAll(
        (result['assets'] as List).map((item) => item['id'] as String),
      );
      final next = result['next_offset'] as int?;
      if (next != null) {
        expect(next, offset + 41);
      }
      offset = next;
    }
    expect(all, expected);
    expect(search({'offset': expected.length})['assets'], isEmpty);
    final local = search({'group': 'local', 'query': '茶壶'});
    expect(local['assets'].single['local_size_m'], imported.size);
    expect(local['assets'].single['geometry_key'], imported.geometry);
    final world = search({'group': 'world', 'query': '树 CHERRY'});
    expect(world['assets'].single['kind'], 'cherry');
    expect(world['assets'].single['placement'], 'point');
    expect(search({'group': 'world', 'query': '茶壶'})['assets'], isEmpty);
    final hits = search({'group': 'heritage', 'query': '旅店 inn'});
    final hit = hits['assets'].single;
    expect(hit['name'], '古镇客栈');
    final details = search({
      'ids': [imported.geometry, 'road', hit['id'], 'prop.table.v1'],
    });
    final assets = jsonDecode(jsonEncode(details))['assets'];
    expect(assets[0]['local_size_m'], imported.size);
    expect(assets[1]['placement'], 'path');
    expect(assets[1]['default_width_m'], worldWidths['road']);
    final model = propPresets.singleWhere((p) => p.geometry == hit['id']);
    expect(assets[2]['dimensions_m'], model.size);
    expect(assets[2]['triangles'], model.triangles);
    expect(assets[3]['support_heights_m'], [.75]);
    final fields = directorSchema()['object']['properties'];
    expect(
      fields['geometry_key']['local_prop_pattern'],
      LocalProp.geometryPattern,
    );
    expect(fields['local_size_m']['length'], 3);
  });

  test(
    'asset search rejects unknown IDs, invalid filters and ambiguous paging',
    () {
      for (final fields in <Json>[
        {'query': ''},
        {'query': 1},
        {'group': 'unknown'},
        {'offset': -1},
        {'limit': 51},
        {'limit': 0},
        {'limit': 1.5},
        {
          'ids': ['road', 'missing'],
        },
        {
          'ids': ['tree'],
          'group': 'world',
        },
        {'ids': []},
        {
          'ids': [1],
        },
      ]) {
        expect(
          () => directorPresets(options: {'catalog': 'assets', ...fields}),
          throwsA(isA<DocumentError>()),
          reason: '$fields',
        );
      }
    },
  );

  test('all packaged props match their measured dimensions and origins', () {
    final paths = Directory(
      'assets/director/models/props',
    ).listSync().whereType<File>().where((f) => f.path.endsWith('.glb'));
    expect(paths.map((f) => f.path).toSet(), propModelAssets.values.toSet());
    expect(propModelAssets.length, propPresets.length);
    final queried =
        directorPresets(
              options: {
                'catalog': 'props',
                'ids': propModelAssets.keys.toList(),
              },
            )['props']
            as List;
    expect(queried.map((p) => p['id']).toSet(), propModelAssets.keys.toSet());
    for (final prop in propPresets) {
      expect(queried.singleWhere((p) => p['id'] == prop.geometry), {
        'id': prop.geometry,
        'group': prop.group,
        'dimensions_m': prop.size,
        'bbox_min_m': prop.minimum,
        'bbox_max_m': prop.maximum,
        'origin': prop.origin,
        'direction': prop.direction,
        'default_scale': [1, 1, 1],
        'default_position': prop.defaultPosition,
        'support_heights_m': prop.supportHeights,
      });
      final bytes = File(prop.asset).readAsBytesSync();
      validatePropGlb(bytes);
      final data = ByteData.sublistView(bytes);
      final jsonLength = data.getUint32(12, Endian.little);
      final gltf = jsonDecode(utf8.decode(bytes.sublist(20, 20 + jsonLength)));
      if (prop.name == 'wings') {
        final paint = gltf['materials'].single['pbrMetallicRoughness'];
        expect(paint['baseColorFactor'] ?? [1, 1, 1, 1], [1, 1, 1, 1]);
        expect(paint, isNot(contains('baseColorTexture')));
        for (final part in gltf['meshes'].single['primitives']) {
          expect(part['attributes'], isNot(contains('COLOR_0')));
        }
      }
      expect(_triangleCount(gltf), prop.triangles, reason: prop.name);
      expect(prop.triangles, greaterThan(0), reason: prop.name);
      final lod = File('${prop.asset}.lod');
      expect(lod.existsSync(), prop.lodTriangles > 0, reason: prop.name);
      if (prop.lodTriangles > 0) {
        final reduced = lod.readAsBytesSync();
        validatePropGlb(reduced);
        final length = ByteData.sublistView(
          reduced,
        ).getUint32(12, Endian.little);
        final scene = jsonDecode(utf8.decode(reduced.sublist(20, 20 + length)));
        expect(_triangleCount(scene), prop.lodTriangles, reason: prop.name);
        expect(prop.lodTriangles, lessThan(prop.triangles), reason: prop.name);
      }
      expect(prop.zh, isNotEmpty, reason: prop.name);
      expect(prop.en, isNotEmpty, reason: prop.name);
      if (prop.thumbnail != null) {
        expect(prop.alternateThumbnail, isNotNull, reason: prop.name);
        for (final path in [prop.thumbnail!, prop.alternateThumbnail!]) {
          final image = img.PngDecoder().startDecode(
            File(path).readAsBytesSync(),
          );
          expect(image, isNotNull, reason: path);
          expect(image!.width, greaterThan(0));
          expect(image.height, greaterThan(0));
        }
      }
      final binary = 20 + jsonLength + 8;
      final min = List.filled(3, double.infinity);
      final max = List.filled(3, double.negativeInfinity);
      for (final mesh in gltf['meshes']) {
        for (final primitive in mesh['primitives']) {
          final accessor =
              gltf['accessors'][primitive['attributes']['POSITION']];
          final view = gltf['bufferViews'][accessor['bufferView']];
          expect(accessor['componentType'], 5126);
          final offset =
              binary +
              (view['byteOffset'] as int? ?? 0) +
              (accessor['byteOffset'] as int? ?? 0);
          final stride = view['byteStride'] as int? ?? 12;
          for (var i = 0; i < accessor['count']; i++) {
            for (var axis = 0; axis < 3; axis++) {
              final value = data.getFloat32(
                offset + i * stride + axis * 4,
                Endian.little,
              );
              min[axis] = math.min(min[axis], value);
              max[axis] = math.max(max[axis], value);
            }
          }
        }
      }
      for (var axis = 0; axis < 3; axis++) {
        expect(min[axis], closeTo(prop.minimum[axis], 1e-5), reason: prop.name);
        expect(
          max[axis] - min[axis],
          closeTo(prop.size[axis], 1e-5),
          reason: prop.name,
        );
      }
      final history = CommandHistory(DirectorDocument.blank(prop.name));
      try {
        history.addObject(prop.geometry, prop.name);
        final object = history.document.objects.single;
        expect(object['scale'], [1, 1, 1]);
        expect((object['position'][1] as num) + min[1], closeTo(0, 1e-5));
        expect(
          DirectorDocument.parse(history.document.encode()).objects.single,
          object,
        );
        for (final height in prop.supportHeights) {
          expect(height, inInclusiveRange(min[1] - 1e-5, max[1] + 1e-5));
        }
      } finally {
        history.dispose();
      }
    }
  });
}
