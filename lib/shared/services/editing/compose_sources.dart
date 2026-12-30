// 职责: 按作品解析剪辑引用的脚本版本、可调参数及授权素材。
// 关联文件:
//   lib/shared/services/compose/library.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/models/editing/document.dart

import 'dart:convert';
import 'package:crypto/crypto.dart';

import '../../models/editing/document.dart';
import '../compose/draw_list.dart';
import '../compose/parameters.dart';
import '../compose/library.dart';

typedef EditingParameterSchemas = Map<EditingComposeRef, ComposeParameters>;

Future<EditingParameterSchemas> editingParameterSchemas(
  EditingClip clip,
  Future<EditingScript> Function(EditingComposeRef) read, {
  bool replacing = false,
  EditingComposeRef? replacement,
}) async {
  final content = clip.content;
  final source = replacing
      ? replacement
      : content is EditingVideoContent
      ? content.compose
      : null;
  return {
    for (final ref in [...clip.effects, ?source])
      if (ref.keyframes.isNotEmpty) ref: (await read(ref)).config.parameters,
  };
}

extension ComposeReferences on EditingDocument {
  Iterable<(EditingComposeRef, String)> get scripts sync* {
    for (final clip in clips) {
      if (clip.content case EditingVideoContent(:final compose?)) {
        yield (compose, 'clip');
      }
      for (final ref in clip.effects) {
        yield (ref, 'effect');
      }
    }
    for (final range in effects) {
      yield (range.compose, 'effect');
    }
    for (final join in transitions) {
      if (join.compose case final ref?) {
        yield (ref, 'transition');
      }
    }
  }

  Future<EditingDocument> pinned(ComposeLibrary Function() library) async {
    final ids = {
      for (final (ref, _) in scripts)
        if (ref.revision == null) ref.composeId,
    };
    if (ids.isEmpty) {
      return this;
    }
    final versions = await library().latestSummaries(ids);
    return mapComposeReferences(
      this,
      (ref) => ref.revision == null
          ? ref.copyWith(revision: versions[ref.composeId]!['revision'] as int)
          : ref,
      latest: versions,
    )..validate();
  }
}

EditingDocument mapComposeReferences(
  EditingDocument doc,
  EditingComposeRef Function(EditingComposeRef) map, {
  Map<String, Map<String, dynamic>> latest = const {},
}) {
  return doc.copyWith(
    clips: [
      for (final clip in doc.clips)
        clip.copyWith(
          effects: clip.effects.map(map).toList(),
          content: switch (clip.content) {
            EditingVideoContent v when v.compose != null => _mapVideo(
              v,
              map(v.compose!),
              v.compose!.revision == null ? latest[v.compose!.composeId] : null,
            ),
            _ => clip.content,
          },
        ),
    ],
    effects: [
      for (final e in doc.effects)
        EditingRangeEffect(
          id: e.id,
          startFrame: e.startFrame,
          durationFrames: e.durationFrames,
          compose: map(e.compose),
        ),
    ],
    transitions: [
      for (final t in doc.transitions)
        if (t.compose == null)
          t
        else
          EditingTransition.fromJson({
            ...t.toJson(),
            'compose': map(t.compose!).toJson(),
          }),
    ],
  );
}

EditingVideoContent _mapVideo(
  EditingVideoContent video,
  EditingComposeRef mapped,
  Map<String, dynamic>? latest,
) => video.copyWith(
  compose: mapped,
  source: EditingSource(
    assetId: mapped.composeId,
    mediaType: 'compose',
    durationUs: latest == null
        ? video.source.durationUs
        : ((latest['duration_seconds'] as num) * 1000000).ceil(),
    hasAudio: latest?['has_audio'] as bool? ?? video.source.hasAudio,
  ),
);

class EditingScript {
  EditingScript(
    this.id,
    this.revision,
    this.name,
    this.source,
    this.config,
    this.hasAudio, {
    this.assetBindings = const {},
  });
  final Map<String, String> assetBindings;
  final String id, name, source;
  final int revision;
  final ComposeConfig config;
  final bool hasAudio;

  String get key => '$id.$revision';
  String get fingerprint => sha256.convert(utf8.encode(source)).toString();
  Iterable<String> get assets => config.sources.values.map((s) => s.assetId!);

  EditingSource validate(EditingComposeRef ref, String role) {
    if (config.role != role) {
      throw ComposeException(
        'invalid_argument',
        '$key has role ${config.role}, expected $role.',
      );
    }
    config.parameters.resolve(ref.params);
    for (final entry in ref.keyframes.entries) {
      if (config.parameters.schema[entry.key]?['type'] != 'number') {
        throw ComposeException(
          'invalid_argument',
          'Only numeric params can be animated: ${entry.key}',
        );
      }
      for (final point in entry.value) {
        config.parameters.resolve({entry.key: point.value});
      }
    }
    return EditingSource(
      assetId: id,
      mediaType: 'compose',
      durationUs: (config.durationSeconds * 1000000).ceil(),
      hasAudio: hasAudio,
    );
  }
}

/// 单次命令或渲染使用同一快照，同脚本的多个实例复用元数据。
class EditingScripts {
  EditingScripts(this.library);
  final ComposeLibrary library;
  final _scripts = <(String, int?), Future<EditingScript>>{};

  Future<EditingScript> read(EditingComposeRef ref) =>
      _scripts.putIfAbsent((ref.composeId, ref.revision), () => _load(ref));

  Future<EditingSource> resolve(EditingComposeRef ref, String role) async =>
      (await read(ref)).validate(ref, role);

  Future<EditingScript> _load(EditingComposeRef ref) async {
    final record = await library.read(ref.composeId, revision: ref.revision);
    final source = record['source'] as String;
    final raw = record['config'] as Map<String, dynamic>;
    final config = ComposeConfig.fromJson({
      ...raw,
      'durationFrames': raw['duration_frames'],
    });
    if (config.sources.values.any((s) => s.assetId == null)) {
      throw const ComposeException(
        'invalid_argument',
        'Timeline scripts require asset_id sources. Import path sources into this work first.',
      );
    }
    return EditingScript(
      ref.composeId,
      record['revision'] as int,
      record['name'] as String,
      source,
      config,
      ((record['diagnostics'] as Map)['audio_event_count'] as int? ?? 0) > 0,
      assetBindings: ComposeLibrary.assetBindings(record),
    );
  }
}
