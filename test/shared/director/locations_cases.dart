// 职责: 验证场景目录、换景保护、工程往返和预设内调度。
// 关联文件:
//   lib/shared/services/director/locations.dart
//   lib/shared/services/director/script.dart
//   lib/shared/services/director/batch_commands.dart
//   lib/shared/models/director/schema.dart
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/schema.dart';
import 'package:reveric/shared/services/director/batch_commands.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/locations.dart';
import 'package:reveric/shared/services/director/navigation.dart';

void main() {
  test('location pages return every translated title and cue exactly once', () {
    Json labels(String locale) => jsonDecode(
      File('assets/translations/$locale/director.json').readAsStringSync(),
    );
    final translations = (zh: labels('zh-CN'), en: labels('en'));
    Json search(Json options) => directorPresets(
      options: {'catalog': 'locations', ...options},
      locationLabels: translations,
    );
    final all = <String>[];
    var page = search({});
    expect(page['total'], locationPresets.length);
    expect(page['locations'], hasLength(8));
    expect(page['groups'], locationSettings.keys.toList());
    while (true) {
      for (final item in page['locations']) {
        final id = item['id'] as String;
        final key = 'director.world_$id';
        expect(item['name'], translations.zh[key]);
        expect(item['description'], translations.zh['${key}_hint']);
        expect(item['en'], translations.en[key]);
        expect(locationSettings[item['group']], contains(id));
        expect(search({'query': item['name']})['locations'].single['id'], id);
        all.add(id);
      }
      if (!page.containsKey('next_offset')) {
        break;
      }
      expect(page['next_offset'], all.length);
      expect(all.length, lessThan(locationPresets.length));
      page = search({'offset': page['next_offset']});
    }
    expect(all, locationPresets);
    expect(search({'query': '不存在的模板'})['locations'], isEmpty);
    expect(search({'query': 'WINDWARD INN'})['total'], 2);
    expect(search({'query': '客栈前堂'})['locations'].single['id'], 'inn_hall');
    expect(search({'query': '客栈上房'})['locations'].single['id'], 'inn_room');
    expect(
      (search({'query': '客栈前唐 | WINDWARD Guest | 客栈前堂'})['locations'] as List)
          .map((item) => item['id']),
      ['inn_hall', 'inn_room'],
    );
    expect(
      search({
        'query': '雨夜 感情戏',
        'group': 'transport',
      })['locations'].single['id'],
      'last_bus',
    );
  });

  test(
    'every location has a translated cue, preview and a distinct layout',
    () {
      final input = directorSchema()['command_inputs']['load_location'];
      expect(input['preset']['enum'], locationPresets);
      expect(input['categories'], locationCategories);
      expect(
        locationTypes.keys,
        unorderedEquals(['action', 'dialogue', 'romance']),
      );
      expect(locationPresets, hasLength(72));
      expect(locationSearchTerms.keys, unorderedEquals(locationPresets));
      expect(locationPresets.toSet(), hasLength(locationPresets.length));
      expect(
        locationTypes.values.expand((ids) => ids).toSet(),
        locationPresets.toSet(),
      );
      expect(
        locationSettings['transport'],
        containsAll(['last_bus', 'dock_ambush']),
      );
      expect(
        locationSettings['rural'],
        containsAll(['factory_gate', 'village_feast']),
      );
      expect(locationSettings['martial'], contains('bamboo_duel'));
      expect(locationSettings['fantasy'], contains('sky_altar'));
      final languages = [
        for (final lang in ['en', 'zh-CN'])
          jsonDecode(
            File('assets/translations/$lang/director.json').readAsStringSync(),
          ),
      ];
      for (final lang in languages) {
        final titles = locationPresets.map((id) => lang['director.world_$id']);
        expect(titles.toSet(), hasLength(locationPresets.length));
        for (final setting in ['all', ...locationSettings.keys]) {
          expect(lang['director.world_setting_$setting'], isNotEmpty);
        }
      }
      final layouts = <String>{};
      for (final id in locationPresets) {
        for (final lang in languages) {
          expect(lang['director.world_$id'], isNotEmpty, reason: id);
          expect(lang['director.world_${id}_hint'], isNotEmpty, reason: id);
        }
        expect(
          File('assets/director/locations/$id.webp').lengthSync(),
          greaterThan(0),
        );
        final j = DirectorDocument.blank(id).toJson();
        loadLocation(j, id, chinese: false);
        final signature = jsonEncode([
          for (final o in j['objects']) [o['geometry_key'], o['position']],
          for (final w in j['world']['items']) [w['kind'], w['points']],
        ]);
        expect(layouts.add(signature), isTrue, reason: id);
      }
    },
  );
  for (final id in locationPresets) {
    test('$id reopens, leaves the camera lane clear and supports dialogue', () {
      final h = CommandHistory(DirectorDocument.blank(id));
      addTearDown(h.dispose);
      applyDirectorCommands(h, [
        {'op': 'load_location', 'preset': id},
      ]);
      final doc = DirectorDocument.parse(h.document.encode());
      expect(doc.world, isNot(contains('template')));
      expect(doc.world!['items'], isNotEmpty);
      if (!landscapePresets.contains(id)) {
        expect(doc.objects, isNotEmpty);
      }
      expect(doc.objects.every((o) => o['set_dressing'] == true), isTrue);
      expect(
        StageNavigation(doc.world, doc.objects).clear((0, 0), (0, 5)),
        isTrue,
        reason: id,
      );
      expect(
        () => applyDirectorCommands(h, [
          {'op': 'load_location', 'preset': id},
        ]),
        throwsA(isA<DocumentError>()),
      );
      h.replace(doc);
      applyDirectorCommands(h, [
        {
          'op': 'stage_script',
          'cast': [
            {'name': 'A', 'geometry_key': 'actor.male.v1'},
            {'name': 'B', 'geometry_key': 'actor.female.v1'},
          ],
          'beats': [
            {'actor': 'A', 'line': 'Hello'},
            {'actor': 'B', 'line': 'Wait'},
          ],
        },
      ]);
      expect(h.document.cuts, isNotEmpty);
      expect(
        h.document.objects.take(doc.objects.length).map((o) => o['id']),
        doc.objects.map((o) => o['id']),
      );
      expect(
        h.document.objects.where((o) => o['kind'] == 'actor'),
        hasLength(2),
      );
      h.undo();
      expect(h.document.businessContent, doc.businessContent);
    });
  }

  for (final id in locationCategories['action']!) {
    test('$id supports a run into the fight area', () {
      final h = CommandHistory(DirectorDocument.blank(id));
      addTearDown(h.dispose);
      applyDirectorCommands(h, [
        {'op': 'load_location', 'preset': id},
        {
          'op': 'stage_script',
          'cast': [
            {
              'name': 'A',
              'geometry_key': 'actor.female.v1',
              'position': [0, 0, 3],
            },
          ],
          'beats': [
            {
              'actor': 'A',
              'action': 'run',
              'destination': [0, 0, 0],
            },
            {'actor': 'A', 'action': 'fight'},
          ],
        },
      ]);
      expect(h.document.paths, hasLength(1));
      expect(h.document.tracks.any((t) => t['property'] == 'pose'), isTrue);
      expect(h.document.cuts.length, greaterThanOrEqualTo(3));
    });
  }
  test(
    'changing sets keeps actors, manual props, tracks and camera references',
    () {
      final h = CommandHistory(DirectorDocument.blank('Change'));
      addTearDown(h.dispose);
      h.addObject('actor.male.v1', 'A');
      h.addObject('prop.chair.v1', 'B');
      h.execute((j) => loadLocation(j, 'last_bus'));
      final scene = h.document;
      expect(scene.world!['weather'], 'rain');
      final focus = scene.objects[2]['id'], moving = scene.objects[3]['id'];
      h.execute((j) {
        j['cameras'][0]['camera_target'] = {
          'type': 'object',
          'object_id': focus,
          'offset': [0, 1, 0],
        };
      });
      h.upsertKey(moving, 'visible', 10, false);
      final before = h.document;
      h.execute((j) {
        clearLocation(j);
        loadLocation(j, 'temple');
      });
      expect(
        h.document.objects.map((o) => o['id']),
        before.objects.take(4).map((o) => o['id']),
      );
      expect(h.document.objects.any((o) => o['set_dressing'] == true), isFalse);
      expect(h.document.tracks, before.tracks);
      expect(h.document.cameras, before.cameras);
      h.undo();
      expect(h.document.businessContent, before.businessContent);
      h.redo();
      expect(h.document.objects, hasLength(4));
      expect(
        () => h.document.mutate((j) => j['objects'][0]['set_dressing'] = true),
        throwsA(isA<DocumentError>()),
      );
    },
  );
}
