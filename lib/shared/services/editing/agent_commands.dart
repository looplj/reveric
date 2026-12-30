// 职责: 严格解析 Agent 剪辑命令组，复用已有命令逐步校验并返回实际影响范围。
// 关联文件:
//   lib/shared/services/editing/commands.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/models/editing/document.dart
import 'dart:convert';
import 'package:collection/collection.dart';
import 'package:uuid/uuid.dart';
import '../../models/editing/document.dart';
import '../../models/tool_permission.dart';
import 'commands.dart';
import 'compose_sources.dart';

class EditingAgentCommands {
  EditingAgentCommands(this.resolveSource, {this.readScript});
  final Future<EditingScript> Function(EditingComposeRef ref)? readScript;

  Future<EditingScript> _read(EditingComposeRef ref) {
    final read = readScript;
    if (read == null) {
      throw const FormatException('No Compose library available');
    }
    return read(ref);
  }

  Future<EditingSource> _resolve(EditingComposeRef ref, String role) async =>
      (await _read(ref)).validate(ref, role);

  static Map<String, double> _grade(Object? value) =>
      Map<String, double>.unmodifiable(
        (value as Map).map(
          (k, v) => MapEntry(k as String, (v as num).toDouble()),
        ),
      );

  static EditingClip _preset(EditingClip clip, String preset) {
    if (clip.durationFrames < 2 || clip.content is EditingAudioContent) {
      throw const FormatException(
        'A motion preset needs a visual clip of at least 2 frames',
      );
    }
    final end = clip.durationFrames - 1;
    List<EditingKeyframe> curve(List<double> values) {
      final points = <int, EditingKeyframe>{};
      for (final (i, v) in values.indexed) {
        final frame = (end * i / (values.length - 1)).round();
        points[frame] = EditingKeyframe(
          frame: frame,
          value: v,
          easing: 'smooth',
        );
      }
      return points.values.toList();
    }

    return clip.copyWith(
      keyframes: {
        ...clip.keyframes,
        ...switch (preset) {
          'push_in' => {
            'scale': curve([1, 1.2]),
          },
          'pull_out' => {
            'scale': curve([1.2, 1]),
          },
          'pan' => {
            'scale': curve([1.2, 1.2]),
            'x': curve([.4, .6]),
          },
          'beat_bounce' => {
            'scale': curve([1, 1.18, 1]),
          },
          'impact_shake' => {
            'scale': curve([1.12, 1]),
            'x': curve([.45, .54, .47, .52, .5]),
            'y': curve([.54, .48, .51, .495, .5]),
          },
          _ => throw FormatException('Invalid motion preset: $preset'),
        },
      },
    );
  }

  final Future<EditingSource> Function(Map<String, dynamic>) resolveSource;
  static void keys(Map value, Set<String> allowed) {
    final unknown = value.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) {
      throw FormatException(
        'Unknown editing parameter: ${unknown.join(', ')}. '
        'Allowed: ${allowed.join(', ')}.',
      );
    }
  }

  static String text(Map value, String key) {
    final result = value[key];
    if (result is! String || result.isEmpty) {
      throw FormatException('$key must be a nonempty string.');
    }
    return result;
  }

  static int integer(Map value, String key) {
    final result = value[key];
    if (result is! int || result < 0) {
      throw FormatException('$key must be a nonnegative integer.');
    }
    return result;
  }

  static List<Map<String, dynamic>> parse(Object? value) {
    if (value is! List ||
        value.isEmpty ||
        value.length > 100 ||
        utf8.encode(jsonEncode(value)).length > 256 * 1024 ||
        value.any((c) => c is! Map)) {
      throw const FormatException(
        'commands must contain 1..100 objects and fit within 256 KiB.',
      );
    }
    return value.map((c) => Map<String, dynamic>.from(c as Map)).toList();
  }

  static List<Map<String, dynamic>> changes(
    EditingDocument before,
    EditingDocument after,
  ) {
    final ids = {
      ...before.clips.map((c) => c.id),
      ...after.clips.map((c) => c.id),
    };
    return [
      for (final id in ids)
        if (!const DeepCollectionEquality().equals(
          before.clips.where((c) => c.id == id).firstOrNull?.toJson(),
          after.clips.where((c) => c.id == id).firstOrNull?.toJson(),
        ))
          {
            'clip_id': id,
            'before': _range(before, id),
            'after': _range(after, id),
          },
    ];
  }

  static Map<String, dynamic>? _range(EditingDocument doc, String id) {
    final clip = doc.clips.where((c) => c.id == id).firstOrNull;
    return clip == null
        ? null
        : {
            'track_id': clip.trackId,
            'start_frame': clip.startFrame,
            'end_frame': clip.endFrame,
            'source_in_us': clip.media?.sourceInUs ?? 0,
            'duration_frames': clip.durationFrames,
            if (clip.media != null) 'speed': clip.media!.speed,
          };
  }

  Future<
    ({
      EditingDocument document,
      String title,
      List<Map<String, dynamic>> result,
    })
  >
  apply(
    EditingDocument original,
    String title,
    List<Map<String, dynamic>> commands,
  ) async {
    var index = 0;
    String at(String message) {
      final op = commands[index]['op'];
      return 'commands[$index]${op is String ? ' ($op)' : ''}: $message';
    }

    try {
      return await _apply(original, title, commands, (i) => index = i);
    } on ToolOperationException catch (error) {
      throw ToolOperationException(
        error.code,
        at(error.message),
        hint: error.hint,
      );
    } on FormatException catch (error) {
      throw FormatException(at(error.message));
    } on TypeError catch (error) {
      throw FormatException(at('Incorrect parameter type: $error'));
    } on StateError catch (error) {
      throw StateError(at(error.message));
    }
  }

  Future<
    ({
      EditingDocument document,
      String title,
      List<Map<String, dynamic>> result,
    })
  >
  _apply(
    EditingDocument original,
    String title,
    List<Map<String, dynamic>> commands,
    void Function(int index) onCommand,
  ) async {
    var doc = original;
    final results = <Map<String, dynamic>>[];
    final locked = original.tracks
        .where((t) => t.locked)
        .map((t) => t.id)
        .toSet();
    for (final (index, command) in commands.indexed) {
      onCommand(index);
      final before = doc;
      final op = text(command, 'op');
      final clipId = command['clip_id'] as String?;
      final clip = clipId == null
          ? null
          : doc.clips.where((c) => c.id == clipId).firstOrNull;
      if (clipId != null && clip == null) {
        throw ToolOperationException(
          'not_found',
          'Editing clip not found: $clipId.',
        );
      }
      final trackId = command['track_id'] as String? ?? clip?.trackId;
      final track = trackId == null
          ? null
          : doc.tracks.where((t) => t.id == trackId).firstOrNull;
      if (trackId != null && track == null) {
        throw ToolOperationException(
          'not_found',
          'Editing track not found: $trackId.',
        );
      }
      final unlock =
          op == 'update_track' &&
          commands.length == 1 &&
          command['fields'] is Map &&
          (command['fields'] as Map).length == 1 &&
          command['fields']['locked'] == false;
      if (!unlock &&
          (locked.contains(trackId) || locked.contains(clip?.trackId))) {
        throw const ToolOperationException(
          'failed_precondition',
          'The track is locked. Unlock it in a separate command.',
        );
      }
      String id() {
        final value = command.containsKey('id')
            ? text(command, 'id')
            : const Uuid().v4();
        if (doc.clips.any((c) => c.id == value) ||
            doc.tracks.any((t) => t.id == value)) {
          throw const FormatException('The new ID is already in use.');
        }
        return value;
      }

      Map<String, dynamic> fields(Set<String> allowed) {
        final value = command['fields'];
        if (value is! Map || value.isEmpty) {
          throw const FormatException('fields must be a nonempty object.');
        }
        keys(value, allowed);
        return Map<String, dynamic>.from(value);
      }

      switch (op) {
        case 'add_video_track' || 'add_audio_track' || 'add_text_track':
          keys(command, {'op', 'id'});
          final nextId = id();
          final next = op == 'add_video_track'
              ? EditingCommands.addVideoTrack(doc)
              : op == 'add_audio_track'
              ? EditingCommands.addAudioTrack(doc)
              : EditingCommands.addTextTrack(doc);
          final added = next.tracks.last;
          doc = next.copyWith(
            tracks: [
              ...doc.tracks,
              EditingTrack(
                id: nextId,
                kind: added.kind,
                role: added.role,
                order: added.order,
              ),
            ],
          );
        case 'update_track':
          keys(command, {'op', 'track_id', 'fields'});
          text(command, 'track_id');
          final f = fields({'name', 'locked', 'hidden', 'muted'});
          if (f['locked'] == false && (f.length != 1 || commands.length != 1)) {
            throw const FormatException('Unlock must be a separate command.');
          }
          if (f.containsKey('muted') && track!.kind != 'audio') {
            throw const FormatException('Only audio tracks can be muted.');
          }
          doc = EditingCommands.updateTrack(
            doc,
            track!.copyWith(
              name: f['name'] as String?,
              locked: f['locked'] as bool?,
              hidden: f['hidden'] as bool?,
              muted: f['muted'] as bool?,
            ),
          );
        case 'reorder_track':
          keys(command, {'op', 'track_id', 'order'});
          doc = EditingCommands.reorderTrack(
            doc,
            text(command, 'track_id'),
            integer(command, 'order'),
          );
        case 'remove_track':
          keys(command, {'op', 'track_id'});
          doc = EditingCommands.removeTrack(doc, text(command, 'track_id'));
        case 'add_media' || 'add_compose':
          keys(command, {
            'op',
            'id',
            'track_id',
            if (op == 'add_media') ...[
              'path',
              'production_clip_id',
            ] else
              'compose',
            'index',
            'start_frame',
          });
          text(command, 'track_id');
          if (track!.main
              ? command.containsKey('start_frame')
              : command.containsKey('index')) {
            throw const FormatException(
              'Use index for the main track, start_frame for other tracks.',
            );
          }
          final ref = op == 'add_compose'
              ? EditingComposeRef.fromJson(command['compose'])
              : null;
          if (ref != null && track.kind != 'video') {
            throw const FormatException('Use a video track for Compose');
          }
          final source = ref == null
              ? await resolveSource(command)
              : await _resolve(ref, 'clip');
          final media =
              EditingCommands.clipFor(
                source,
                track,
                fps: doc.fps,
                compose: ref,
                origin: command['production_clip_id'] == null
                    ? null
                    : EditingOrigin(
                        type: 'production_clip',
                        id: text(command, 'production_clip_id'),
                      ),
              ).copyWith(
                id: id(),
                startFrame: track.main ? 0 : integer(command, 'start_frame'),
              );
          doc = track.main
              ? EditingCommands.insertMain(
                  doc,
                  media,
                  integer(command, 'index'),
                )
              : EditingCommands.place(
                  doc,
                  media,
                  schemas: await editingParameterSchemas(media, _read),
                );
        case 'add_text':
          keys(command, {'op', 'id', 'track_id', 'start_frame', 'text'});
          final next = EditingCommands.addText(
            doc,
            text(command, 'track_id'),
            integer(command, 'start_frame'),
            text(command, 'text'),
          );
          final added = next.clips.last;
          final nextId = id();
          doc = next.copyWith(
            clips: [
              for (final c in next.clips)
                c.id == added.id ? c.copyWith(id: nextId) : c,
            ],
          );
        case 'reorder_clip':
          keys(command, {'op', 'clip_id', 'index'});
          doc = EditingCommands.reorder(
            doc,
            text(command, 'clip_id'),
            integer(command, 'index'),
          );
        case 'move_clip':
          keys(command, {'op', 'clip_id', 'start_frame', 'track_id'});
          doc = EditingCommands.move(
            doc,
            text(command, 'clip_id'),
            integer(command, 'start_frame'),
            trackId: command['track_id'] as String?,
          );
        case 'trim_clip':
          keys(command, {'op', 'clip_id', 'start_frame', 'end_frame'});
          doc = EditingCommands.trim(
            doc,
            text(command, 'clip_id'),
            integer(command, 'start_frame'),
            integer(command, 'end_frame'),
            schemas: await editingParameterSchemas(clip!, _read),
          );
        case 'split_clip':
          keys(command, {'op', 'clip_id', 'frame'});
          doc = EditingCommands.split(
            doc,
            text(command, 'clip_id'),
            integer(command, 'frame'),
            schemas: await editingParameterSchemas(clip!, _read),
          );
        case 'duplicate_clip':
          keys(command, {'op', 'clip_id', 'id', 'index', 'start_frame'});
          text(command, 'clip_id');
          final copy = clip!.copyWith(
            id: id(),
            startFrame: track!.main ? 0 : integer(command, 'start_frame'),
          );
          if (track.main
              ? command.containsKey('start_frame')
              : command.containsKey('index')) {
            throw const FormatException('Invalid duplicate position.');
          }
          doc = track.main
              ? EditingCommands.insertMain(doc, copy, integer(command, 'index'))
              : EditingCommands.place(
                  doc,
                  copy,
                  schemas: await editingParameterSchemas(copy, _read),
                );
        case 'remove_clip':
          keys(command, {'op', 'clip_id'});
          doc = EditingCommands.remove(doc, text(command, 'clip_id'));
        case 'update_clip':
          keys(command, {'op', 'clip_id', 'fields'});
          text(command, 'clip_id');
          const placement = {
            'scale',
            'opacity',
            'x',
            'y',
            'anchor_x',
            'anchor_y',
            'rotation_deg',
            'flip_x',
            'flip_y',
            'effects',
            'blend_mode',
            'color_grade',
          };
          const source = {
            'gain_db',
            'fade_in_frames',
            'fade_out_frames',
            'speed',
          };
          final f = fields({
            'name',
            'keyframes',
            ...switch (clip!.content) {
              EditingVideoContent(:final compose) => {
                ...placement,
                'crop',
                ...source,
                if (compose != null) 'compose',
              },
              EditingAudioContent() => source,
              EditingTextContent() => {
                ...placement,
                'text',
                'text_style',
                'appearance',
              },
            },
          });
          double? number(String key) {
            final value = f[key];
            if (value != null && (value is! num || !value.isFinite)) {
              throw FormatException('$key must be finite.');
            }
            return (value as num?)?.toDouble();
          }
          EditingTransform place(EditingTransform transform) =>
              transform.copyWith(
                scale: number('scale'),
                x: number('x'),
                y: number('y'),
                anchorX: number('anchor_x'),
                anchorY: number('anchor_y'),
                rotationDeg: number('rotation_deg'),
                flipX: f['flip_x'] as bool?,
                flipY: f['flip_y'] as bool?,
                crop: !f.containsKey('crop')
                    ? transform.crop
                    : (f['crop'] as List?)
                          ?.map((e) => (e as num).toDouble())
                          .toList(),
              );
          // 先按倍速伸缩时长，淡入淡出再按新时长校验。
          final speed = number('speed');
          if (speed != null) {
            doc = EditingCommands.retime(doc, clip.id, speed);
          }
          final current = doc.clips.firstWhere((c) => c.id == clip.id);
          var content = current.content;
          if (content is EditingSourceContent) {
            content = content.copyWith(
              gainDb: number('gain_db'),
              fadeInFrames: f.containsKey('fade_in_frames')
                  ? integer(f, 'fade_in_frames')
                  : null,
              fadeOutFrames: f.containsKey('fade_out_frames')
                  ? integer(f, 'fade_out_frames')
                  : null,
            );
            if (content is EditingVideoContent) {
              if (f.containsKey('compose')) {
                final ref = EditingComposeRef.fromJson(f['compose']);
                final source = await _resolve(ref, 'clip');
                content = content.copyWith(source: source, compose: ref);
              }
              content = content.copyWith(
                opacity: number('opacity'),
                transform: place(content.transform),
              );
            }
          } else if (content is EditingTextContent) {
            content = content.copyWith(
              text: f['text'] as String?,
              style: f['text_style'] as String?,
              appearance: f.containsKey('appearance')
                  ? Map<String, dynamic>.from(f['appearance'] as Map)
                  : null,
              opacity: number('opacity'),
              transform: place(content.transform),
            );
          }
          final effects = f.containsKey('effects')
              ? (f['effects'] as List).map(EditingComposeRef.fromJson).toList()
              : null;
          if (effects != null) {
            for (final ref in effects) {
              await _resolve(ref, 'effect');
            }
          }
          doc = EditingCommands.update(
            doc,
            current.copyWith(
              name: f['name'] as String?,
              content: content,
              effects: effects,
              blendMode: f['blend_mode'] as String?,
              colorGrade: f.containsKey('color_grade')
                  ? _grade(f['color_grade'])
                  : null,
              keyframes: f.containsKey('keyframes')
                  ? EditingKeyframe.decode(f['keyframes'])
                  : null,
            ),
          );
        case 'extract_audio':
          keys(command, {'op', 'clip_id', 'track_id'});
          doc = EditingCommands.extractAudio(
            doc,
            text(command, 'clip_id'),
            trackId: command['track_id'] as String?,
          );
        case 'replace_source':
          keys(command, {'op', 'clip_id', 'path', 'production_clip_id'});
          doc = EditingCommands.replace(
            doc,
            text(command, 'clip_id'),
            await resolveSource(command),
            schemas: await editingParameterSchemas(
              clip!,
              _read,
              replacing: true,
            ),
            origin: command['production_clip_id'] == null
                ? null
                : EditingOrigin(
                    type: 'production_clip',
                    id: text(command, 'production_clip_id'),
                  ),
          );
        case 'apply_motion_preset':
          keys(command, {'op', 'clip_id', 'preset'});
          text(command, 'clip_id');
          doc = EditingCommands.update(
            doc,
            _preset(clip!, text(command, 'preset')),
          );
        case 'replace_with_compose':
          keys(command, {'op', 'clip_id', 'compose'});
          text(command, 'clip_id');
          if (clip!.content is! EditingVideoContent) {
            throw const FormatException('Expected a video track');
          }
          final ref = EditingComposeRef.fromJson(command['compose']);
          doc = EditingCommands.replace(
            doc,
            clip.id,
            await _resolve(ref, 'clip'),
            compose: ref,
            schemas: await editingParameterSchemas(
              clip,
              _read,
              replacing: true,
              replacement: ref,
            ),
          );
        case 'set_effect':
          keys(command, {
            'op',
            'id',
            'start_frame',
            'duration_frames',
            'compose',
          });
          final effect = EditingRangeEffect(
            id: id(),
            startFrame: integer(command, 'start_frame'),
            durationFrames: integer(command, 'duration_frames'),
            compose: EditingComposeRef.fromJson(command['compose']),
          );
          await _resolve(effect.compose, 'effect');
          final exists = doc.effects.any((e) => e.id == effect.id);
          doc = doc.copyWith(
            effects: [
              for (final e in doc.effects) e.id == effect.id ? effect : e,
              if (!exists) effect,
            ],
          );
        case 'remove_effect':
          keys(command, {'op', 'id'});
          final effectId = text(command, 'id');
          final effects = doc.effects.where((e) => e.id != effectId).toList();
          if (effects.length == doc.effects.length) {
            throw FormatException('Unknown range effect: $effectId');
          }
          doc = doc.copyWith(effects: effects);
        case 'set_transition' || 'update_transition':
          final Map<String, dynamic> data;
          if (op == 'set_transition') {
            keys(command, {
              'op',
              'id',
              'track_id',
              'from_clip_id',
              'to_clip_id',
              ...EditingTransition.options,
            });
            data = {...command, 'id': id()};
          } else {
            keys(command, {'op', 'id', 'fields'});
            final transitionId = text(command, 'id');
            final old = doc.transitions.singleWhere(
              (t) => t.id == transitionId,
            );
            data = {...old.toJson(), ...fields(EditingTransition.options)};
          }
          final transition = EditingTransition.fromJson(data);
          if (transition.compose case final ref?) {
            await _resolve(ref, 'transition');
          }
          doc = EditingCommands.setTransition(doc, transition);
        case 'remove_transition':
          keys(command, {'op', 'id'});
          doc = EditingCommands.removeTransition(doc, text(command, 'id'));
        case 'set_fps':
          keys(command, {'op', 'fps'});
          doc = EditingCommands.setFrameRate(doc, integer(command, 'fps'));
        case 'set_global_grade':
          keys(command, {'op', 'color_grade'});
          doc = doc.copyWith(colorGrade: _grade(command['color_grade']));
        case 'set_markers':
          keys(command, {'op', 'markers'});
          doc = doc.copyWith(
            markers: (command['markers'] as List)
                .map(EditingMarker.fromJson)
                .toList(),
          );
        case 'clear_markers':
          keys(command, {'op'});
          doc = doc.copyWith(markers: const []);
        case 'set_ratio':
          keys(command, {'op', 'ratio'});
          doc = EditingCommands.setRatio(doc, text(command, 'ratio'));
        case 'rename':
          keys(command, {'op', 'title'});
          title = text(command, 'title');
        default:
          throw const ToolOperationException(
            'unsupported',
            'Unsupported editing command.',
          );
      }
      doc.validate();
      results.add({
        'op': op,
        if (op == 'set_effect')
          'effect_id': command['id'] ?? doc.effects.last.id,
        if (op == 'set_transition') 'transition_id': doc.transitions.last.id,
        'created_clip_ids': doc.clips
            .where((c) => !before.clips.any((b) => b.id == c.id))
            .map((c) => c.id)
            .toList(),
        'created_track_ids': doc.tracks
            .where((t) => !before.tracks.any((b) => b.id == t.id))
            .map((t) => t.id)
            .toList(),
      });
    }
    return (document: doc, title: title, result: results);
  }
}
