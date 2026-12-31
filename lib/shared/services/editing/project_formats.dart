// 职责: 按帧边界把共享剪辑计划编码为剪映、CapCut、OpenTimelineIO 及两种 Final Cut XML。
// 关联文件:
//   lib/shared/services/editing/project_export.dart
//   lib/shared/models/editing/document.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import 'auto_mix.dart';

typedef ProjectFile = ({String path, MediaInfo info});
typedef _Lane = ({EditingTrack track, List<EditingClip> clips});

class ProjectFormats {
  ProjectFormats(this.document, this.files, this.size, this.title, this.folder);
  final EditingDocument document;
  final Map<String, ProjectFile> files;
  final (int, int) size;
  final String title;
  final String? folder;
  int get fps => document.fps;
  int us(int frames) => editingMicroseconds(frames, fps);
  int duration(EditingClip c) => us(c.endFrame) - us(c.startFrame);
  String _id() => const Uuid().v4().toUpperCase();

  // 目标软件同一轨道不能有交叉，转场重叠区的两段分别放在可编辑的相邻轨。
  late final _lanes = _buildLanes().toList(growable: false);
  Iterable<_Lane> _buildLanes() sync* {
    final tracks = document.tracks.toList();
    const rank = {'video': 0, 'text': 1, 'audio': 2};
    tracks.sort(
      (a, b) => a.kind == b.kind
          ? a.order.compareTo(b.order)
          : rank[a.kind]!.compareTo(rank[b.kind]!),
    );
    for (final track in tracks) {
      final clips = document.clips.where((c) => c.trackId == track.id).toList()
        ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
      final rows = <List<EditingClip>>[];
      for (final c in clips) {
        final i = rows.indexWhere((l) => l.last.endFrame <= c.startFrame);
        if (i < 0) {
          rows.add([c]);
        } else {
          rows[i].add(c);
        }
      }
      for (final row in rows) {
        yield (track: track, clips: row);
      }
    }
  }

  Map<String, String> encode(String format) {
    if (format == 'jianying' || format == 'capcut') {
      return _draft(format);
    }
    final output = switch (format) {
      'xml' => {'timeline.xml': _xml()},
      'fcpxml' => {'timeline.fcpxml': _finalCut()},
      'otio' => {'timeline.otio': jsonEncode(_otio())},
      _ => throw ArgumentError.value(format),
    };
    String time(int frame) {
      final ms = (frame * 1000 / fps).round();
      String pad(int i) => i.toString().padLeft(2, '0');
      return '${pad(ms ~/ 3600000)}:${pad(ms ~/ 60000 % 60)}:${pad(ms ~/ 1000 % 60)},${(ms % 1000).toString().padLeft(3, '0')}';
    }

    var n = 0;
    for (final lane in _lanes.where((l) => l.track.kind == 'text')) {
      output['text-${++n}.srt'] = [
        for (final (i, c) in lane.clips.indexed)
          '${i + 1}\n${time(c.startFrame)} --> ${time(c.endFrame)}\n${(c.content as EditingTextContent).text}\n',
      ].join('\n');
    }
    return output;
  }

  Map<String, String> _draft(String format) {
    final capcut = format == 'capcut';
    final mix = EditingMixEnvelope(document);
    final id = _id();
    final now = DateTime.now().microsecondsSinceEpoch;
    final platform = {
      'app_id': capcut ? 359289 : 3704,
      'app_source': capcut ? 'cc' : 'lv',
      'app_version': '5.9.0',
      'os': Platform.isWindows ? 'windows' : 'mac',
    };
    final materials = <String, List<Map<String, dynamic>>>{
      for (final name in [
        'videos',
        'audios',
        'texts',
        'speeds',
        'audio_fades',
        'canvases',
        'transitions',
        'stickers',
        'effects',
        'material_animations',
      ])
        name: [],
    };
    final library = <String, Map<String, dynamic>>{};
    final tracks = <Map<String, dynamic>>[];
    final tasks = <Map<String, dynamic>>[];
    for (final (:track, :clips) in _lanes) {
      final subtitle = track.role == EditingRole.subtitle;
      final task = subtitle ? _id() : null;
      if (task != null) {
        tasks.add({'id': task, 'type': 10, 'language': 'zh-CN', 'content': ''});
      }
      final segments = <Map<String, dynamic>>[];
      for (final c in clips) {
        final m = c.media;
        final content = c.content;
        final material = _id();
        final refs = <String>[];
        if (m != null) {
          final file = files[c.id]!;
          final image = m.source.mediaType == 'image';
          final audio = track.kind == 'audio';
          final name = p.basename(file.path);
          final path = capcut && folder != null
              ? p.join(folder!, p.fromUri(file.path))
              : '##_draftpath_placeholder_0E685133-18CE-45ED-8CB8-2904A212EC80_##/${file.path}';
          final kind = image
              ? 'photo'
              : file.info.hasVideo
              ? 'video'
              : 'music';
          final span = image
              ? math.max(duration(c), 10800000000)
              : m.source.durationUs;
          final entry = library.putIfAbsent(
            file.path,
            () => {
              'id': _id(),
              'file_Path': capcut ? path : './${file.path}',
              'type': 0,
              'metetype': kind,
              'extra_info': name,
              'duration': span,
              'width': file.info.width ?? 0,
              'height': file.info.height ?? 0,
              'item_source': 1,
              'import_time': -1,
              'create_time': -1,
            },
          );
          final crop = content is EditingVideoContent
              ? content.transform.crop
              : null;
          final rect = crop ?? const [0.0, 0.0, 1.0, 1.0];
          materials[audio ? 'audios' : 'videos']!.add({
            'id': material,
            'type': audio ? 'extract_music' : kind,
            'path': path,
            'duration': span,
            'category_name': 'local',
            'category_id': '',
            'check_flag': audio ? 3 : 63487,
            'local_material_id': entry['id'],
            if (audio) ...{
              'name': name,
              'music_id': material,
              'wave_points': <int>[],
            } else ...{
              'material_id': material,
              'material_name': name,
              'width': file.info.width ?? size.$1,
              'height': file.info.height ?? size.$2,
              'crop_ratio': 'free',
              'crop_scale': 1,
              'crop': {
                for (final (j, pos) in [
                  'upper_left',
                  'upper_right',
                  'lower_left',
                  'lower_right',
                ].indexed) ...{
                  '${pos}_x': rect[j.isEven ? 0 : 2],
                  '${pos}_y': rect[j < 2 ? 1 : 3],
                },
              },
            },
          });
          refs.add(_id());
          materials['speeds']!.add({
            'id': refs.last,
            'type': 'speed',
            'mode': 0,
            'speed': m.speed,
            'curve_speed': null,
          });
          if (m.fadeInFrames > 0 || m.fadeOutFrames > 0) {
            refs.add(_id());
            materials['audio_fades']!.add({
              'id': refs.last,
              'type': 'audio_fade',
              'fade_type': 0,
              'fade_in_duration': us(m.fadeInFrames),
              'fade_out_duration': us(m.fadeOutFrames),
            });
          }
        } else if (content is EditingTextContent) {
          final text = content.text;
          materials['texts']!.add({
            'id': material,
            'type': subtitle ? 'subtitle' : 'text',
            if (subtitle) ...{
              'recognize_task_id': task,
              'recognize_text': text,
              'language': 'zh-CN',
              'group_id': task,
              'add_type': 1,
            },
            'font_size': content.style == 'title' ? 12 : 8,
            'text_color': '#FFFFFF',
            'alignment': 1,
            'global_alpha': 1,
            'typesetting': 0,
            'line_max_width': .9,
            'line_feed': 1,
            'content': jsonEncode({
              'text': text,
              'styles': [
                {
                  'range': [0, text.runes.length],
                  'size': content.style == 'title' ? 12 : 8,
                  'fill': {
                    'content': {
                      'solid': {
                        'color': [1, 1, 1],
                        'alpha': 1,
                      },
                    },
                  },
                },
              ],
            }),
          });
        }
        final t = switch (content) {
          EditingTextContent() => content.transform,
          EditingVideoContent() => content.transform,
          EditingAudioContent() => null,
        };
        final muted =
            track.muted ||
            content is EditingVideoContent &&
                (content.audioDetached || !content.source.hasAudio);
        final mixed =
            !muted &&
            m is EditingAudioContent &&
            document.autoMix?.sources.containsKey(m.source.assetId) == true;
        final extra = mixed ? mix.gainDb(c, c.startFrame) : 0.0;
        final gain = muted ? 0 : math.pow(10, ((m?.gainDb ?? 0) + extra) / 20);
        final keys = mixed ? _mixKeys(c, mix) : c;
        final image = m?.source.mediaType == 'image';
        segments.add({
          'id': _id(),
          'material_id': material,
          'extra_material_refs': refs,
          'target_timerange': {
            'start': us(c.startFrame),
            'duration': duration(c),
          },
          'source_timerange': m == null
              ? null
              : {
                  'start': image ? 0 : m.sourceInUs,
                  'duration': image
                      ? duration(c)
                      : m.sourceUsAt(c.durationFrames, fps) - m.sourceInUs,
                },
          'speed': m?.speed ?? 1,
          'visible': !track.hidden,
          'volume': gain,
          'last_nonzero_volume': gain == 0 ? 1 : gain,
          'reverse': false,
          'render_index': tracks.length,
          'track_render_index': 0,
          'track_attribute': 0,
          'keyframe_refs': <String>[],
          'common_keyframes': _keys(keys, muted),
          'clip': t == null
              ? null
              : {
                  'alpha': content is EditingVideoContent
                      ? content.opacity
                      : (content as EditingTextContent).opacity,
                  'scale': {'x': t.scale, 'y': t.scale},
                  'rotation': t.rotationDeg,
                  'transform': {'x': 2 * t.x - 1, 'y': 1 - 2 * t.y},
                  'flip': {'horizontal': t.flipX, 'vertical': t.flipY},
                },
          if (t != null) 'uniform_scale': {'on': true, 'value': 1},
        });
      }
      tracks.add({
        'id': _id(),
        'name': _name(track),
        'type': track.kind,
        'is_default_name': false,
        'flag': subtitle ? 1 : 0,
        'attribute': track.muted ? 1 : 0,
        'segments': segments,
      });
    }
    final length = us(document.totalFrames);
    final head = {
      'id': id,
      'name': title,
      'version': 360000,
      'new_version': '110.0.0',
      'fps': fps,
      'duration': length,
      'canvas_config': {
        'width': size.$1,
        'height': size.$2,
        'ratio': 'original',
      },
      'platform': platform,
      'last_modified_platform': platform,
      'materials': materials,
      'tracks': tracks,
      'color_space': 0,
      'source': 'default',
      'relationships': <String>[],
      'config': {
        'maintrack_adsorb': false,
        'subtitle_taskinfo': tasks,
        'subtitle_sync': tasks.length < 2,
      },
      'keyframes': {
        for (final key in [
          'adjusts',
          'audios',
          'effects',
          'filters',
          'handwrites',
          'stickers',
          'texts',
          'videos',
        ])
          key: <String>[],
      },
    };
    final meta = {
      'draft_id': id,
      'draft_name': title,
      'draft_fold_path': folder ?? '',
      'draft_root_path': folder == null ? '' : p.dirname(folder!),
      'tm_draft_create': now,
      'tm_draft_modified': now,
      'tm_draft_removed': 0,
      'tm_duration': length,
      'draft_materials': [
        for (final type in [0, 1, 2, 3, 6, 7, 8])
          {'type': type, 'value': type == 0 ? library.values.toList() : []},
      ],
    };
    final info = jsonEncode(head);
    return {
      if (!Platform.isWindows || folder == null) 'draft_info.json': info,
      if (Platform.isWindows || folder == null) 'draft_content.json': info,
      'draft_meta_info.json': jsonEncode(meta),
    };
  }

  // 草稿按线性音量插值。每个样本约束从上个保留点出发的斜率，
  // 超过 0.1 dB 时在前一帧结束线段，手动关键帧始终保留。
  EditingClip _mixKeys(EditingClip c, EditingMixEnvelope mix) {
    final original = c.media!.gainDb;
    final manual = c.keyframes['gain_db']?.map((k) => k.frame).toSet();
    final tolerance = math.pow(10, .1 / 20).toDouble();
    double sample(int i) =>
        c.valueAt('gain_db', i, original) + mix.gainDb(c, c.startFrame + i);
    double volume(double db) => math.pow(10, db / 20).toDouble();
    var previous = sample(0);
    final points = [EditingKeyframe(frame: 0, value: previous)];
    var start = volume(previous);
    var lower = double.negativeInfinity, upper = double.infinity;
    var constant = true;
    for (var i = 1; i < c.durationFrames; i++) {
      final db = sample(i);
      constant = constant && db == previous;
      final value = volume(db);
      final slope = (value - start) / (i - points.last.frame);
      if (slope < lower || slope > upper || manual?.contains(i - 1) == true) {
        if (points.last.frame != i - 1) {
          points.add(EditingKeyframe(frame: i - 1, value: previous));
          start = volume(previous);
          lower = double.negativeInfinity;
          upper = double.infinity;
        }
      }
      final distance = i - points.last.frame;
      lower = math.max(lower, (value / tolerance - start) / distance);
      upper = math.min(upper, (value * tolerance - start) / distance);
      previous = db;
    }
    if (constant && manual == null) {
      return c;
    }
    if (c.durationFrames > 1) {
      points.add(EditingKeyframe(frame: c.durationFrames - 1, value: previous));
    }
    return c.copyWith(keyframes: {...c.keyframes, 'gain_db': points});
  }

  List<Map<String, dynamic>> _keys(EditingClip clip, bool muted) {
    const names = {
      'x': 'PositionX',
      'y': 'PositionY',
      'scale': 'ScaleX',
      'rotation_deg': 'Rotation',
      'gain_db': 'Volume',
      'opacity': 'Alpha',
    };
    final m = clip.media;
    return [
      for (final entry in clip.keyframes.entries)
        if (!(muted && entry.key == 'gain_db'))
          {
            'id': _id(),
            'material_id': '',
            'property_type': 'KFType${names[entry.key]}',
            'keyframe_list': [
              for (final k in entry.value)
                {
                  'id': _id(),
                  'curveType': 'Line',
                  'graphID': '',
                  'left_control': {'x': 0, 'y': 0},
                  'right_control': {'x': 0, 'y': 0},
                  'time_offset': m == null || m.source.mediaType == 'image'
                      ? us(k.frame)
                      : m.sourceUsAt(k.frame, fps),
                  'values': [
                    switch (entry.key) {
                      'x' => k.value * 2 - 1,
                      'y' => 1 - k.value * 2,
                      'gain_db' => math.pow(10, k.value / 20),
                      _ => k.value,
                    },
                  ],
                },
            ],
          },
    ];
  }

  String _name(EditingTrack track) =>
      track.name.isEmpty ? track.role : track.name;

  // XML / OTIO 把视频的原声作为独立音轨。已经分离的原声只从新的音轨交付。
  Iterable<_Lane> _rows(bool audio) sync* {
    for (final (:track, :clips) in _lanes) {
      if (track.kind == (audio ? 'audio' : 'video')) {
        yield (track: track, clips: clips);
      } else if (audio && track.kind == 'video') {
        final original = clips.where((c) {
          final v = c.content as EditingVideoContent;
          return v.source.hasAudio && !v.audioDetached;
        }).toList();
        if (original.isNotEmpty) {
          yield (track: track, clips: original);
        }
      }
    }
  }

  Map<String, dynamic> _otio() {
    Map<String, dynamic> time(num value) => {
      'OTIO_SCHEMA': 'RationalTime.1',
      'rate': fps.toDouble(),
      'value': value.toDouble(),
    };
    Map<String, dynamic> span(num at, num duration) => {
      'OTIO_SCHEMA': 'TimeRange.1',
      'start_time': time(at),
      'duration': time(duration),
    };
    final tracks = <Map<String, dynamic>>[];
    for (final audio in [false, true]) {
      for (final (:track, :clips) in _rows(audio)) {
        var cursor = 0;
        final children = <Map<String, dynamic>>[];
        for (final c in clips) {
          if (c.startFrame > cursor) {
            children.add({
              'OTIO_SCHEMA': 'Gap.1',
              'source_range': span(0, c.startFrame - cursor),
            });
          }
          final m = c.media!;
          final path = files[c.id]!.path;
          children.add({
            'OTIO_SCHEMA': 'Clip.2',
            'name': c.name.isEmpty ? p.basename(path) : c.name,
            'enabled': !track.muted && !track.hidden,
            'metadata': {'reveric': c.toJson()},
            'source_range': span(m.sourceInUs * fps / 1e6, c.durationFrames),
            'media_references': {
              'DEFAULT_MEDIA': {
                'OTIO_SCHEMA': 'ExternalReference.1',
                'target_url': path,
                'available_range': span(
                  0,
                  m.source.mediaType == 'image'
                      ? c.durationFrames
                      : m.source.durationUs * fps / 1e6,
                ),
              },
            },
            'active_media_reference_key': 'DEFAULT_MEDIA',
            'effects': [
              if (m.speed != 1)
                {
                  'OTIO_SCHEMA': 'LinearTimeWarp.1',
                  'effect_name': 'LinearTimeWarp',
                  'time_scalar': m.speed,
                },
            ],
          });
          cursor = c.endFrame;
        }
        if (cursor < document.totalFrames) {
          children.add({
            'OTIO_SCHEMA': 'Gap.1',
            'source_range': span(0, document.totalFrames - cursor),
          });
        }
        tracks.add({
          'OTIO_SCHEMA': 'Track.1',
          'name': _name(track),
          'kind': audio ? 'Audio' : 'Video',
          'children': children,
          'metadata': {'reveric': track.toJson()},
        });
      }
    }
    return {
      'OTIO_SCHEMA': 'Timeline.1',
      'name': title,
      'global_start_time': time(0),
      'tracks': {'OTIO_SCHEMA': 'Stack.1', 'children': tracks},
      'metadata': {
        'reveric': {'fps': fps, 'width': size.$1, 'height': size.$2},
      },
    };
  }

  String _xml() {
    final x = XmlBuilder()..processing('xml', 'version="1.0" encoding="UTF-8"');
    void tag(String key, Object value) =>
        x.element(key, nest: () => x.text('$value'));
    void rate() => x.element(
      'rate',
      nest: () {
        tag('timebase', fps);
        tag('ntsc', 'FALSE');
      },
    );
    var id = 0;
    void trackFor(_Lane lane, bool audio) {
      final type = audio ? 'audio' : 'video';
      x.element(
        'track',
        nest: () {
          tag(
            'enabled',
            lane.track.hidden || lane.track.muted ? 'FALSE' : 'TRUE',
          );
          tag('locked', lane.track.locked ? 'TRUE' : 'FALSE');
          for (final c in lane.clips) {
            final m = c.media!;
            final file = files[c.id]!;
            final start = (m.sourceInUs * fps / 1e6).round();
            final still = m.source.mediaType == 'image';
            final total = still
                ? c.durationFrames
                : (m.source.durationUs * fps / 1e6).round();
            final path = folder == null
                ? file.path
                : Uri.file(p.join(folder!, p.fromUri(file.path))).toString();
            x.element(
              'clipitem',
              attributes: {'id': 'clip-${++id}'},
              nest: () {
                tag('name', c.name.isEmpty ? p.basename(file.path) : c.name);
                tag('duration', total);
                rate();
                tag('start', c.startFrame);
                tag('end', c.endFrame);
                tag('in', start);
                tag('out', start + (m.speed * c.durationFrames).round());
                if (still) {
                  tag('stillframe', 'TRUE');
                }
                x.element(
                  'file',
                  attributes: {'id': 'file-$id'},
                  nest: () {
                    tag('name', p.basename(file.path));
                    tag('pathurl', path);
                    rate();
                    tag('duration', total);
                    x.element(
                      'media',
                      nest: () => x.element(
                        type,
                        nest: () => x.element(
                          'samplecharacteristics',
                          nest: () {
                            if (audio) {
                              tag('samplerate', editingSampleRate);
                            } else {
                              rate();
                              tag('width', file.info.width ?? size.$1);
                              tag('height', file.info.height ?? size.$2);
                            }
                          },
                        ),
                      ),
                    );
                  },
                );
                x.element(
                  'sourcetrack',
                  nest: () {
                    tag('mediatype', type);
                    tag('trackindex', 1);
                  },
                );
                if (m.speed != 1) {
                  x.element(
                    'filter',
                    nest: () => x.element(
                      'effect',
                      nest: () {
                        tag('name', 'Time Remap');
                        tag('effectid', 'timeremap');
                        tag('effectcategory', 'motion');
                        tag('effecttype', 'motion');
                        tag('mediatype', type);
                        x.element(
                          'parameter',
                          nest: () {
                            tag('parameterid', 'speed');
                            tag('value', m.speed * 100);
                          },
                        );
                      },
                    ),
                  );
                }
              },
            );
          }
        },
      );
    }

    x.element(
      'xmeml',
      attributes: {'version': '4'},
      nest: () => x.element(
        'sequence',
        attributes: {'id': 'sequence-1'},
        nest: () {
          tag('name', title);
          tag('duration', document.totalFrames);
          rate();
          x.element(
            'media',
            nest: () {
              x.element(
                'video',
                nest: () {
                  x.element(
                    'format',
                    nest: () => x.element(
                      'samplecharacteristics',
                      nest: () {
                        rate();
                        tag('width', size.$1);
                        tag('height', size.$2);
                        tag('pixelaspectratio', 'square');
                      },
                    ),
                  );
                  for (final row in _rows(false)) {
                    trackFor(row, false);
                  }
                },
              );
              x.element(
                'audio',
                nest: () {
                  for (final row in _rows(true)) {
                    trackFor(row, true);
                  }
                },
              );
            },
          );
        },
      ),
    );
    return x.buildDocument().toXmlString();
  }

  // 以空白主故事线承载连接片段，所有轨道共用同一个序列时间原点。
  String _finalCut() {
    final x = XmlBuilder()..processing('xml', 'version="1.0" encoding="UTF-8"');
    String frames(int n) => '$n/${fps}s';
    String micros(int n) => '$n/1000000s';
    final assets = <String, String>{};
    void resources() {
      x.element(
        'format',
        attributes: {
          'id': 'f1',
          'frameDuration': frames(1),
          'width': '${size.$1}',
          'height': '${size.$2}',
        },
      );
      for (final file in files.values) {
        if (assets.containsKey(file.path)) {
          continue;
        }
        final id = assets[file.path] = 'r${assets.length + 1}';
        final info = file.info;
        if (info.hasVideo) {
          x.element(
            'format',
            attributes: {
              'id': 'f$id',
              'frameDuration': frames(1),
              'width': '${info.width ?? size.$1}',
              'height': '${info.height ?? size.$2}',
            },
          );
        }
        x.element(
          'asset',
          attributes: {
            'id': id,
            'name': p.basename(file.path),
            'start': '0s',
            if (info.duration > Duration.zero)
              'duration': micros(info.duration.inMicroseconds),
            if (info.hasVideo) ...{
              'hasVideo': '1',
              'format': 'f$id',
              'videoSources': '1',
            },
            if (info.hasAudio) ...{'hasAudio': '1', 'audioSources': '1'},
          },
          nest: () => x.element(
            'media-rep',
            attributes: {'kind': 'original-media', 'src': './${file.path}'},
          ),
        );
      }
    }

    void clips() {
      var above = 0, below = 0;
      for (final row in _lanes) {
        final track = row.track;
        if (track.kind == 'text') {
          continue;
        }
        final audio = track.kind == 'audio';
        final lane = audio ? --below : ++above;
        for (final c in row.clips) {
          final m = c.media!;
          final file = files[c.id]!;
          x.element(
            'asset-clip',
            attributes: {
              'ref': assets[file.path]!,
              'name': c.name.isEmpty ? p.basename(file.path) : c.name,
              'lane': '$lane',
              'offset': frames(c.startFrame),
              'duration': frames(c.durationFrames),
              'start': micros((m.sourceInUs / m.speed).round()),
              'enabled': track.hidden || track.muted ? '0' : '1',
              if (audio)
                'srcEnable': 'audio'
              else if (m is EditingVideoContent &&
                  (m.audioDetached || !m.source.hasAudio))
                'srcEnable': 'video',
            },
            nest: () {
              if (m.speed != 1) {
                x.element(
                  'timeMap',
                  attributes: {'preservesPitch': '1'},
                  nest: () {
                    x.element(
                      'timept',
                      attributes: {
                        'time': '0s',
                        'value': '0s',
                        'interp': 'linear',
                      },
                    );
                    x.element(
                      'timept',
                      attributes: {
                        'time': micros((m.source.durationUs / m.speed).round()),
                        'value': micros(m.source.durationUs),
                        'interp': 'linear',
                      },
                    );
                  },
                );
              }
              if (m.gainDb != 0) {
                x.element(
                  'adjust-volume',
                  attributes: {'amount': '${m.gainDb}dB'},
                );
              }
            },
          );
        }
      }
    }

    final length = frames(document.totalFrames);
    x.element(
      'fcpxml',
      attributes: {'version': '1.10'},
      nest: () {
        x.element('resources', nest: resources);
        x.element(
          'library',
          nest: () => x.element(
            'event',
            attributes: {'name': title},
            nest: () => x.element(
              'project',
              attributes: {'name': title},
              nest: () => x.element(
                'sequence',
                attributes: {
                  'format': 'f1',
                  'duration': length,
                  'tcStart': '0s',
                  'tcFormat': 'NDF',
                  'audioLayout': 'stereo',
                  'audioRate': '48k',
                },
                nest: () => x.element(
                  'spine',
                  nest: () => x.element(
                    'gap',
                    attributes: {
                      'offset': '0s',
                      'start': '0s',
                      'duration': length,
                    },
                    nest: clips,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return x.buildDocument().toXmlString();
  }
}
