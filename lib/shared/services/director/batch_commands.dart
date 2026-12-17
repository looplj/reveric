// 职责: 将导演批次命令映射到编辑器共用命令并返回实际资源身份。
// 关联文件:
//   lib/shared/services/director/commands.dart
//   lib/shared/services/screenplay/staging_edit.dart
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/path.dart
import 'package:uuid/uuid.dart';
import '../../models/director/attachments.dart';
import '../../models/director/document.dart';
import '../../models/director/entities.dart';
import '../../models/director/path.dart';
import '../../models/director/presets.dart';
import '../../models/director/properties.dart';
import 'commands.dart';
import 'locations.dart';
import 'performance.dart';
import 'script.dart';

// 必填与可选参数同时供执行边界与能力查询使用。
const directorCommandFields = <String, (String, String)>{
  'set_world': ('world', ''),
  'load_location': ('preset', ''),
  'add_world_item': ('data', ''),
  'edit_world_item': ('id data', ''),
  'remove_world_item': ('id', ''),
  'move_world_group': ('group offset', ''),
  'edit_world_group': ('group data', ''),
  'remove_world_group': ('group', ''),
  'layout_row': ('kind points spacing', 'offset yaw group color scale'),
  'perform_actor': ('target_id action start_frame end_frame', 'destination'),
  'stage_script': ('cast beats', ''),
  'set_title': ('title', ''),
  'set_duration': ('duration_frames', ''),
  'set_output': ('output', ''),
  'set_lights': ('lights', 'key_shadows'),
  'set_key': ('target_id property frame value', 'easing'),
  'remove_key': ('target_id property frame', ''),
  'set_base': ('target_id property value', ''),
  'apply_pose': ('target_id preset', 'frame'),
  'attach_prop': (
    'prop_id actor_id',
    'bone preset start_frame end_frame offset rotation',
  ),
  'detach_prop': ('prop_id frame', ''),
  'upsert_path': ('data', 'replace'),
  'upsert_move': ('data', 'replace'),
  'bake': ('collection id', ''),
  'set_camera_mode': ('camera_id mode frame', ''),
  'add_camera': ('name preset frame', 'subject_id'),
  'set_cut': ('frame camera_id', 'caption'),
  'set_default_camera': ('camera_id', ''),
};

List<Json> applyDirectorCommands(CommandHistory history, List<Json> commands) {
  final results = <Json>[];
  for (final command in commands) {
    final op = command['op'];
    final fields = directorCommandFields[op];
    if (fields == null) {
      invalid('command.op', 'unknown_value');
    }
    exactFields(command, 'command', 'op ${fields.$1}', optional: fields.$2);
    String text(String key) {
      label(command[key], 'command.$key', 256);
      return command[key];
    }

    int frame() => number(
      command['frame'],
      'command.frame',
      0,
      history.document.durationFrames,
      integer: true,
    ).toInt();
    String camera() {
      final id = text('camera_id');
      if (!history.document.isCamera(id)) {
        invalid('camera_id', 'camera_required');
      }
      return id;
    }

    String? resultId;
    switch (op) {
      case 'set_world' ||
          'load_location' ||
          'add_world_item' ||
          'edit_world_item' ||
          'remove_world_item' ||
          'move_world_group' ||
          'edit_world_group' ||
          'remove_world_group' ||
          'layout_row':
        results.add(_layoutCommand(history, command));
        continue;
      case 'perform_actor':
        final actorId = text('target_id');
        int at(String key) => number(
          command[key],
          key,
          0,
          history.document.durationFrames,
          integer: true,
        ).toInt();
        performActor(
          history,
          actorId: actorId,
          action: text('action'),
          start: at('start_frame'),
          end: at('end_frame'),
          destination: command.containsKey('destination')
              ? scriptPosition(command['destination'], 'destination')
              : null,
        );
        resultId = actorId;
      case 'stage_script':
        stageScript(history, command);
        resultId = history.document.id;
      case 'set_title':
        history.execute((j) => j['title'] = command['title']);
        resultId = history.document.id;
      case 'set_duration':
        history.execute(
          (j) => j['duration_frames'] = command['duration_frames'],
        );
        resultId = history.document.id;
      case 'set_output':
        if (command['output'] is! Json) {
          invalid('output', 'expected_object');
        }
        history.execute((j) => j['output'] = cloneJson(command['output']));
        resultId = history.document.id;
      case 'set_lights':
        history.execute((j) {
          j['lighting']['lights'] = command['lights'];
          if (command.containsKey('key_shadows')) {
            j['lighting']['key_shadows'] = command['key_shadows'];
          }
        });
        resultId = history.document.id;
      case 'set_key' || 'remove_key' || 'set_base':
        final target = text('target_id'), property = text('property');
        final document = history.document;
        final object = document.objects
            .where((o) => o['id'] == target)
            .firstOrNull;
        final cam = document.camera(target);
        if (object == null && cam == null && target != document.id) {
          invalid('target_id', 'missing_target');
        }
        choice(
          property,
          'property',
          propertiesFor(
            object: object,
            camera: cam,
            lighting: target == document.id,
          ),
        );
        if (op == 'set_key') {
          if (command.containsKey('easing')) {
            choice(
              command['easing'],
              'easing',
              TrackEasing.values.map((e) => e.name).toList(),
            );
          }
          history.upsertKey(
            target,
            property,
            frame(),
            command['value'],
            easing: command['easing'],
          );
        } else if (op == 'remove_key') {
          history.removeKey(target, property, frame());
        } else {
          history.timelineVisible = false;
          history.editProperty(target, property, command['value'], 0);
          history.timelineVisible = true;
        }
        resultId = history.document.tracks
            .where((t) => t['target_id'] == target && t['property'] == property)
            .firstOrNull?['id'];
      case 'attach_prop':
        resultId = text('prop_id');
        if (command.containsKey('preset') == command.containsKey('bone')) {
          invalid('command', 'exactly_one_of_bone_or_preset_required');
        }
        final actorId = text('actor_id');
        final Json defaults;
        if (command.containsKey('preset')) {
          final objects = history.document.objects;
          final actor = objects.where((o) => o['id'] == actorId).firstOrNull;
          final prop = objects.where((o) => o['id'] == resultId).firstOrNull;
          if (actor == null || actor['kind'] != 'actor') {
            invalid('actor_id', 'actor_required');
          }
          if (prop == null || prop['kind'] != 'prop') {
            invalid('prop_id', 'prop_required');
          }
          defaults = resolveAttachmentPreset(
            text('preset'),
            actor: actor,
            prop: prop,
          );
        } else {
          defaults = {
            'bone': command['bone'],
            'offset': [0, 0, 0],
            'rotation': [0, 0, 0, 1],
          };
        }
        history.attachProp(resultId, {
          ...defaults,
          'actor_id': actorId,
          'start_frame': 0,
          for (final field in [
            'start_frame',
            'end_frame',
            'offset',
            'rotation',
          ])
            if (command.containsKey(field)) field: command[field],
        });
      case 'detach_prop':
        resultId = text('prop_id');
        history.detachProp(resultId, frame());
      case 'apply_pose':
        final target = text('target_id'), preset = text('preset');
        final actor = history.document.objects
            .where((o) => o['id'] == target)
            .firstOrNull;
        if (actor == null) {
          invalid('target_id', 'missing_target');
        }
        if (actor['kind'] != 'actor') {
          invalid('target_id', 'actor_required');
        }
        choice(preset, 'preset', poseIds);
        final pose = posePreset(preset, actor['geometry_key']).toJson();
        if (command.containsKey('frame')) {
          history.upsertKey(target, 'pose', frame(), pose);
        } else {
          final timelineVisible = history.timelineVisible;
          try {
            history.timelineVisible = false;
            history.editProperty(target, 'pose', pose, 0);
          } finally {
            history.timelineVisible = timelineVisible;
          }
        }
        resultId = target;
      case 'upsert_path' || 'upsert_move':
        if (command['data'] is! Json) {
          invalid('data', 'expected_object');
        }
        if (command.containsKey('replace') && command['replace'] is! bool) {
          invalid('replace', 'expected_boolean');
        }
        final data = cloneJson(command['data']);
        data['id'] ??= const Uuid().v4();
        if (op == 'upsert_path') {
          MotionPath.fromJson(data);
          if (!history.document.objects.any(
            (o) => o['id'] == data['target_id'] && o['kind'] == 'actor',
          )) {
            invalid('target_id', 'actor_required');
          }
        } else {
          exactFields(data, 'data', CameraMove.requiredFields);
          choice(data['kind'], 'kind', moveKinds);
          if (!history.document.isCamera(data['camera_id'])) {
            invalid('camera_id', 'camera_required');
          }
        }
        for (final key in ['start_frame', 'end_frame']) {
          number(
            data[key],
            key,
            0,
            history.document.durationFrames,
            integer: true,
          );
        }
        if (op == 'upsert_path') {
          history.upsertPath(data, replace: command['replace'] == true);
        } else {
          history.upsertMove(data, replace: command['replace'] == true);
        }
        resultId = data['id'];
      case 'bake':
        final collection = text('collection'), id = text('id');
        choice(collection, 'collection', ['motion_paths', 'camera_moves']);
        if (!(history.document.toJson()[collection] as List).any(
          (v) => v['id'] == id,
        )) {
          invalid('id', 'not_found');
        }
        history.bake(collection, id);
        resultId = id;
      case 'set_camera_mode':
        resultId = camera();
        history.setCameraMode(resultId, text('mode'), frame());
      case 'add_camera':
        final preset = text('preset');
        choice(preset, 'preset', cameraPresets);
        final subject = command.containsKey('subject_id')
            ? text('subject_id')
            : null;
        if (subject != null &&
            !history.document.objects.any(
              (o) => o['id'] == subject && o['kind'] == 'actor',
            )) {
          invalid('subject_id', 'actor_required');
        }
        resultId = history.addCamera(text('name'), preset, subject, frame());
      case 'set_cut':
        final f = frame();
        if (command.containsKey('caption')) {
          label(
            command['caption'],
            'command.caption',
            cameraCutCaptionMaxLength,
          );
        }
        history.setCut(f, camera(), caption: command['caption']);
        resultId = history.document.cuts.firstWhere(
          (c) => c['frame'] == f,
        )['id'];
      case 'set_default_camera':
        resultId = camera();
        history.setDefaultCamera(resultId);
    }
    results.add({'op': op, 'id': resultId});
  }
  return results;
}

Json _layoutCommand(CommandHistory history, Json command) {
  final String op = command['op'];
  final ids = <String>[];
  Json data() {
    if (command['data'] is! Json) {
      invalid('data', 'expected_object');
    }
    return cloneJson(command['data']);
  }

  history.execute((j) {
    if (op == 'set_world' && command['world'] == null) {
      j.remove('world');
      return;
    }
    final Json world = j['world'] ??= newWorld();
    final items = world['items'] as List;
    switch (op) {
      case 'set_world':
        if (command['world'] is! Json) {
          invalid('world', 'expected_object');
        }
        final patch = cloneJson(command['world']);
        if (patch['terrain'] is Json) {
          patch['terrain'] = {
            ...world['terrain'] as Json,
            ...patch['terrain'] as Json,
          };
        }
        world.addAll(patch);
      case 'load_location':
        if (items.isNotEmpty ||
            (j['objects'] as List).any((o) => o['set_dressing'] == true)) {
          invalid('world.items', 'empty_layout_required');
        }
        choice(command['preset'], 'preset', locationPresets);
        loadLocation(j, command['preset']);
      case 'add_world_item':
        final item = data();
        if (!item.containsKey('id')) {
          item['id'] = const Uuid().v4();
        }
        items.add(item);
        if (item['id'] is String) {
          ids.add(item['id']);
        }
      case 'layout_row':
        double value(String key, num min, num max) => command.containsKey(key)
            ? number(command[key], key, min, max).toDouble()
            : 0;
        choice(command['kind'], 'kind', worldPointKinds);
        if (command.containsKey('group')) {
          label(command['group'], 'group', 80);
        }
        final row = layoutRow(
          command['kind'],
          worldPoints(command['points'], 'points'),
          spacing: value('spacing', .05, objectPositionLimit * 4),
          offset: value('offset', -objectPositionLimit, objectPositionLimit),
          yaw: value('yaw', -3600, 3600),
          group: command['group'],
        );
        for (final item in row) {
          for (final key in ['scale', 'color']) {
            if (command.containsKey(key)) {
              item[key] = command[key];
            }
          }
          ids.add(item['id']);
        }
        items.addAll(row);
      case 'move_world_group':
        label(command['group'], 'group', 80);
        final offset = worldPoints([command['offset']], 'offset').single;
        world['items'] = moveWorldGroup(
          items,
          command['group'],
          offset[0],
          offset[1],
        );
      case 'edit_world_item' ||
          'remove_world_item' ||
          'edit_world_group' ||
          'remove_world_group':
        final target = op.endsWith('_group') ? 'group' : 'id';
        label(command[target], target, 80);
        final selected = items
            .cast<Json>()
            .where((item) => item[target] == command[target])
            .toList();
        if (selected.isEmpty) {
          invalid(target, 'not_found');
        }
        ids.addAll(selected.map((item) => item['id'] as String));
        if (op.startsWith('remove_')) {
          items.removeWhere((item) => item[target] == command[target]);
          break;
        }
        final patch = data();
        if (patch.isEmpty ||
            patch.keys.any(
              (key) => target == 'group'
                  ? key != 'visible' && key != 'group'
                  : !const {
                      'points',
                      'group',
                      'visible',
                      'color',
                      'yaw',
                      'scale',
                      'width',
                      'count',
                    }.contains(key),
            )) {
          invalid('data', 'invalid_patch');
        }
        for (final item in selected) {
          for (final entry in patch.entries) {
            if (entry.value == null) {
              item.remove(entry.key);
            } else {
              item[entry.key] = entry.value;
            }
          }
        }
    }
  });
  return {
    'op': op,
    'id': ids.length == 1 ? ids.first : history.document.id,
    if (ids.length > 1 || op == 'layout_row') 'ids': ids,
  };
}
