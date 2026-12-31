// 职责: 在独立目录交付可编辑工程、原始媒体、兼容报告和需要的预渲染结果。
// 关联文件:
//   lib/shared/services/editing/project_formats.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/widgets/editing/project_delivery.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/service-naming.md
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../../models/production/settings.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_file.dart';
import 'project_formats.dart';
import 'render_service.dart';

const editingProjectFormats = ['jianying', 'capcut', 'otio', 'xml', 'fcpxml'];

class EditingProjectPlan {
  EditingProjectPlan(EditingDocument doc, String format) {
    if (!editingProjectFormats.contains(format)) {
      throw ArgumentError.value(format, 'format');
    }
    final draft = format == 'jianying' || format == 'capcut';
    void warn(String code, [EditingClip? clip]) {
      warnings.add({'code': code, if (clip != null) 'clip_id': clip.id});
    }

    if (format == 'capcut' || format == 'xml') {
      warn('may_require_relink_after_move');
    }
    if (doc.transitions.isNotEmpty) {
      warn('transitions_in_reference');
    }
    if (doc.effects.isNotEmpty || doc.colorGrade.isNotEmpty) {
      warn('global_effects_in_reference');
    }
    if (!draft && doc.autoMix != null) {
      warn('automatic_mix_in_reference');
    }
    if (doc.markers.isNotEmpty) {
      warn('markers_in_manifest');
    }
    for (final c in doc.clips) {
      final v = c.content;
      if (v is EditingVideoContent && v.compose != null) {
        rendered.add(c.id);
        warn('compose_rendered', c);
      } else if (c.origin?.type == 'timeline') {
        rendered.add(c.id);
        warn('nested_timeline_rendered', c);
      }
      if (v is EditingTextContent && !draft) {
        warn('text_in_srt', c);
        textOnly++;
      }
      if (v is EditingTextContent &&
          (v.appearance.isNotEmpty || c.keyframes.isNotEmpty)) {
        warn('text_style_approximated', c);
      }
      if (c.colorGrade.isNotEmpty ||
          c.effects.isNotEmpty ||
          c.blendMode != 'srcOver') {
        warn('clip_effects_in_reference', c);
      }
      if (v is EditingVideoContent) {
        if (v.subject != null) {
          warn('subject_in_reference', c);
        }
        final t = v.transform;
        if (t.anchorX != .5 ||
            t.anchorY != .5 ||
            (!draft &&
                (t.x != .5 ||
                    t.y != .5 ||
                    t.scale != 1 ||
                    t.rotationDeg != 0 ||
                    t.flipX ||
                    t.flipY ||
                    t.crop != null ||
                    v.opacity != 1))) {
          warn('transform_approximated', c);
        }
      }
      if (c.keyframes.isNotEmpty &&
          (!draft ||
              c.keyframes.values
                  .expand((x) => x)
                  .any((k) => k.easing != 'linear'))) {
        warn('keyframes_approximated', c);
      }
      final m = c.media;
      if (!draft &&
          m != null &&
          (m.fadeInFrames > 0 ||
              m.fadeOutFrames > 0 ||
              m.gainDb != 0 ||
              m.speed != 1)) {
        warn('playback_parameters_in_reference', c);
      }
      if (v is EditingVideoContent &&
          (v.fadeInFrames > 0 || v.fadeOutFrames > 0)) {
        warn('visual_fades_in_reference', c);
      }
    }
    editable = doc.clips.length - rendered.length - textOnly;
  }
  final warnings = <Map<String, String>>[];
  final rendered = <String>{};
  int textOnly = 0;
  late final int editable;
  bool get needsReference => warnings.any(
    (w) =>
        w['code']!.endsWith('_in_reference') ||
        w['code']!.endsWith('_approximated'),
  );
}

class EditingProjectExportOrchestrator {
  Future<Map<String, dynamic>> export({
    required EditingDocument document,
    required EditingRenderer renderer,
    required Directory directory,
    required String title,
    required String format,
    required MediaCancellation cancellation,
    required EditingProgress progress,
    String resolution = '1080p',
    bool portable = false,
  }) async {
    void check() {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
    }

    check();
    document.validate();
    if (document.totalFrames == 0) {
      throw const FormatException('Empty timeline');
    }
    ProductionSettings.validate(document.ratio, resolution);
    if (portable && format == 'capcut') {
      throw const FormatException('CapCut requires a permanent folder');
    }
    final plan = EditingProjectPlan(document, format);
    final size = ProductionSettings.dimensions(document.ratio, resolution);
    final folder = directory.absolute;
    Future<void> ensureNew() async {
      if (await FileSystemEntity.type(folder.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FileSystemException('Export folder already exists');
      }
    }

    await ensureNew();
    progress('verify', 0);
    final staging = await folder.parent.createTemp('.reveric-project-');
    var committed = false;
    try {
      File file(String name) => File(p.join(staging.path, name));
      await Directory(p.join(staging.path, 'media')).create();
      final copied = <String, ProjectFile>{};
      final media = <String, ProjectFile>{};
      final clips = <EditingClip>[];
      Future<void> copy(File source, String destination) async {
        check();
        final bytes = await source.length();
        if (bytes == 0) {
          throw const MediaException(MediaFailure.invalid_media);
        }
        final target = file(destination);
        await source
            .openRead()
            .map((chunk) {
              check();
              return chunk;
            })
            .pipe(target.openWrite());
        if (await target.length() != bytes) {
          throw const FileSystemException('Incomplete media copy');
        }
      }

      Future<ProjectFile> sourceFile(EditingSource source) async {
        if (renderer is! EditingRenderService) {
          throw UnsupportedError('Source library required');
        }
        final projects = renderer.projects;
        final path = await projects.sourcePath(source.assetId);
        final info = await projects.library.probePath(path);
        final extension = p.extension(path).toLowerCase();
        if (productionMediaFormats[extension]?.$1 != source.mediaType ||
            (source.mediaType == 'video' && !info.hasVideo) ||
            (source.mediaType == 'audio' && !info.hasAudio)) {
          throw const MediaException(MediaFailure.invalid_media);
        }
        final dest = 'media/source-${copied.length + 1}$extension';
        await copy(File(projects.library.resolvePath(path)), dest);
        return (path: dest, info: info);
      }

      for (final (i, c) in document.clips.indexed) {
        check();
        progress('render', .7 * i / document.clips.length);
        final m = c.media;
        if (m is EditingVideoContent && m.compose != null) {
          // 脚本在自己的源时间上执行；仅烘焙时段和变速，变换和音量保留给目标编辑器。
          final one = EditingDocument.empty(document.ratio, fps: document.fps);
          final clip = c.copyWith(
            trackId: one.mainTrack.id,
            startFrame: 0,
            content: EditingVideoContent(
              source: m.source,
              sourceInUs: m.sourceInUs,
              speed: m.speed,
              compose: m.compose,
            ),
            keyframes: const {},
            effects: const [],
            colorGrade: const {},
            blendMode: 'srcOver',
            origin: null,
          );
          final result = await renderer.render(
            one.copyWith(clips: [clip]),
            cancellation: cancellation,
            resolution: resolution,
            progress: (_, v) =>
                progress('render', .7 * (i + v) / document.clips.length),
          );
          try {
            final path = 'media/compose-${i + 1}.mp4';
            await copy(result.file, path);
            media[c.id] = (path: path, info: result.info);
            final source = EditingSource(
              assetId: path,
              mediaType: 'video',
              durationUs: editingMicroseconds(c.durationFrames, document.fps),
              hasAudio: m.source.hasAudio,
            );
            clips.add(
              c.copyWith(
                content: m.copyWith(
                  source: source,
                  compose: null,
                  sourceInUs: 0,
                  speed: 1,
                ),
              ),
            );
          } finally {
            await result.dispose();
          }
        } else {
          if (m != null) {
            final id = m.source.assetId;
            media[c.id] = copied[id] ??= await sourceFile(m.source);
          }
          clips.add(c);
        }
      }
      if (plan.needsReference) {
        final result = await renderer.render(
          document,
          cancellation: cancellation,
          resolution: resolution,
          progress: (_, v) => progress('render', .7 + v * .25),
        );
        try {
          await copy(result.file, 'reference.mp4');
        } finally {
          await result.dispose();
        }
      }
      check();
      progress('assemble', .95);
      final output = ProjectFormats(
        document.copyWith(clips: clips),
        media,
        size,
        title,
        portable ? null : folder.path,
      );
      final files = output.encode(format);
      final report = <String, dynamic>{
        'format': format,
        'project_file': files.keys.first,
        'report_file': 'report.json',
        'companions': files.keys.skip(1).toList(),
        'editable_clips': plan.editable,
        'rendered_clips': plan.rendered.length,
        'warnings': plan.warnings,
        if (plan.needsReference) 'reference': 'reference.mp4',
      };
      for (final entry in files.entries) {
        await file(entry.key).writeAsString(entry.value, flush: true);
      }
      await file('report.json').writeAsString(
        jsonEncode({
          ...report,
          'timeline': document.toJson(),
          'media': media.map((id, m) => MapEntry(id, m.path)),
        }),
        flush: true,
      );
      progress('validate', .99);
      await ensureNew();
      check();
      await staging.rename(folder.path);
      committed = true;
      progress('done', 1);
      return report;
    } finally {
      if (!committed) {
        await staging.delete(recursive: true);
      }
    }
  }
}
