// 职责: 将 Run editing 接到共享剪辑会话、原子命令、画面检查、后台预览及预览文件清理。
// 关联文件:
//   lib/shared/services/editing/session.dart
//   lib/shared/services/editing/agent_commands.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/ai/tool_operations.dart
import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../../agent/agent_tool_dispatcher.dart';
import '../../../logger/app_logger.dart';
import '../../../database/novel_content_database.dart'
    show ProductionCanvasNodeRef;
import '../../../models/editing/document.dart';
import '../../../models/tool_permission.dart';
import '../../../models/production/media.dart';
import '../../../models/production/settings.dart';
import '../../editing/service.dart';
import '../../editing/auto_mix.dart';
import '../../editing/nesting.dart';
import '../../editing/project_export.dart';
import '../../tracking/effect.dart';
import '../../../utils/random_id.dart';
import '../../editing/compose_sources.dart';
import '../../compose/library.dart';
import '../../compose/draw_list.dart';

import '../../editing/agent_commands.dart';
import '../../editing/render_service.dart';
import '../../production/ffmpeg_runner.dart';
import '../files/session_files.dart';
import '../files/command_paths.dart';
import '../files/attachments.dart';
import '../tool_operations.dart';
import 'production.dart';
import 'audio.dart';
import 'frames.dart';
import '../../production/contact_sheet.dart';
import '../../storyboard/service.dart' show StoryboardException;
import 'nodes.dart' show outputSummary, productionNodePath;

final _log = AppLogger.forModule('EditingPreview');

// 两条导出命令共用同一组编码选项，在创建后台任务前拒绝无效值。
String parseExportVideoCodec(Map<String, dynamic> options) {
  if (!options.containsKey('video_codec')) {
    return 'h264';
  }
  return switch (options['video_codec']) {
    'h264' => 'h264',
    'hevc' => 'hevc',
    _ => throw const FormatException('video_codec must be h264 or hevc.'),
  };
}

class EditingToolHost {
  EditingToolHost(this.production);
  final ProductionToolHost production;
  Future<Map<String, dynamic>> run(
    String action,
    Map<String, dynamic> options,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) async {
    try {
      return await _run(action, options, context, operations, callId);
    } on ComposeException catch (error) {
      throw ToolOperationException(error.code, error.message);
    } on EditingConflict {
      throw const ToolOperationException(
        'conflict',
        'The editing revision changed or is busy. Read it again.',
      );
    } on EditingSourceProblem {
      throw const ToolOperationException(
        'failed_precondition',
        'One or more editing sources are unavailable or exceed their media range.',
      );
    } on MediaException {
      throw const ToolOperationException(
        'failed_precondition',
        'The media cannot be imported or rendered.',
      );
    } on TypeError {
      throw const FormatException('Editing parameter has an invalid type.');
    } on StoryboardException catch (error) {
      throw ToolOperationException(
        error.code == 'source_missing' ? 'not_found' : 'failed_precondition',
        error.reason,
      );
    } on StateError catch (error) {
      throw ToolOperationException('failed_precondition', error.message);
    } on RangeError {
      throw const FormatException(
        'Editing position is outside the valid range.',
      );
    }
  }

  Future<Map<String, dynamic>> _run(
    String action,
    Map<String, dynamic> options,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) async {
    final canvas = production.canvas;
    final editing = production.editing;
    final service = editing.projects;
    final sessions = production.editingSessions;
    if (sessions == null) {
      throw const ToolOperationException(
        'unavailable',
        'Shared editing sessions are unavailable.',
      );
    }
    final keys = EditingAgentCommands.keys,
        text = EditingAgentCommands.text,
        number = EditingAgentCommands.integer;
    if (action == 'cleanup') {
      keys(options, {'run_id'});
      return _cleanupPreview(text(options, 'run_id'), context, operations);
    }
    if (action == 'list') {
      keys(options, {'offset', 'limit'});
      final offset = options.containsKey('offset')
          ? number(options, 'offset')
          : 0;
      final limit = options.containsKey('limit')
          ? number(options, 'limit')
          : 50;
      if (limit < 1 || limit > 200) {
        throw const FormatException('limit must be 1..200.');
      }
      final rows = await service.list(offset: offset, limit: limit);
      return {
        'ok': true,
        'entries': [
          for (final row in rows)
            {
              'id': row.id,
              'title': row.title,
              'revision': row.revision,
              'ratio': row.ratio,
              'updated_at': row.updatedAt,
            },
        ],
        'offset': offset,
        'limit': limit,
      };
    }
    if (action == 'create') {
      keys(options, {'title', 'ratio', 'episode_id', 'fps'});
      final title = text(options, 'title');
      final doc = EditingDocument.empty(
        text(options, 'ratio'),
        fps: options.containsKey('fps') ? number(options, 'fps') : editingFps,
      )..validate();
      final canvasWork = await canvas.shots.isCanvasWork;
      final String episodeId;
      if (canvasWork) {
        if (options.containsKey('episode_id')) {
          throw const FormatException(
            'Standalone canvas works have no episode_id.',
          );
        }
        episodeId = '';
      } else {
        episodeId = text(options, 'episode_id');
      }
      final node = await canvas.addEditing(
        (await canvas.ensureCanvas(episodeId)).id,
        title: title,
        ratio: doc.ratio,
        document: doc,
      );
      final id = node.editingId!;
      return {
        'ok': true,
        'id': id,
        'editing_id': id,
        'node_id': node.id,
        'node_path': productionNodePath(episodeId, node.id),
        'revision': (await service.read(id)).revision,
        'fps': doc.fps,
        'ratio': doc.ratio,
        'total_frames': doc.totalFrames,
        'track_ids': [for (final track in doc.tracks) track.id],
      };
    }
    if (!{
      'read',
      'duplicate',
      'analyze_mix',
      'auto_mix',
      'clear_auto_mix',
      'export_project',
      'add_timeline',
      'apply_subject_effect',
      'apply',
      'undo',
      'redo',
      'preview',
      'export',
      'frames',
      'inspect_audio',
      'analyze_beats',
      'visualize_audio',
      'listen_audio',
    }.contains(action)) {
      throw const ToolOperationException(
        'unsupported',
        'Unsupported editing action.',
      );
    }
    keys(options, switch (action) {
      'analyze_mix' || 'auto_mix' => {
        'editing_id',
        'expected_revision',
        'target_lufs',
        'duck_db',
      },
      'add_timeline' => {
        'editing_id',
        'expected_revision',
        'child_id',
        'index',
        'follow',
      },
      'apply_subject_effect' => {
        'editing_id',
        'expected_revision',
        'clip_id',
        'track_id',
        'effect',
      },
      'export_project' => {
        'editing_id',
        'expected_revision',
        'format',
        'resolution',
        'include_media',
      },
      'read' => {'editing_id', 'track_id', 'start_frame', 'end_frame'},
      'duplicate' => {'editing_id', 'title', 'expected_revision'},
      'inspect_audio' ||
      'analyze_beats' ||
      'visualize_audio' ||
      'listen_audio' => {
        'editing_id',
        'expected_revision',
        'start_frame',
        'end_frame',
        if (action == 'inspect_audio') 'clip_id' else 'solo_clip_id',
      },
      'frames' => {'editing_id', 'expected_revision', 'frames'},
      'apply' => {'editing_id', 'expected_revision', 'commands'},
      'export' => {
        'editing_id',
        'expected_revision',
        'resolution',
        'video_codec',
      },
      _ => {'editing_id', 'expected_revision'},
    });
    final videoCodec = parseExportVideoCodec(options);
    final id = text(options, 'editing_id');
    final current = await service.read(id);
    final sourceNode =
        action == 'export' ||
            action == 'duplicate' ||
            await canvas.shots.isCanvasWork
        ? await service.nodeForEditing(id)
        : null;
    final session = sessions.get(service, id);
    final release = session.retain();
    try {
      await session.flush();
      await session.load(current);
      Map<String, dynamic> data() => {
        'ok': true,
        'id': id,
        'editing_id': id,
        'title': session.title,
        'revision': session.revision,
        ...(session.document!.toJson()
          ..remove('format')
          ..remove('version')),
        'total_frames': session.document!.totalFrames,
      };
      // Mutations report what changed; Read returns the whole timeline.
      Map<String, dynamic> summary() => {
        'ok': true,
        'id': id,
        'editing_id': id,
        'revision': session.revision,
        'total_frames': session.document!.totalFrames,
      };
      if (action == 'read') {
        if (options.containsKey('track_id') &&
            (options.containsKey('start_frame') ||
                options.containsKey('end_frame'))) {
          throw const FormatException('Choose a track or a frame interval.');
        }
        if (options.containsKey('start_frame') !=
            options.containsKey('end_frame')) {
          throw const FormatException(
            'Provide both start_frame and end_frame.',
          );
        }
        final result = data();
        var clips = session.document!.clips;
        if (options.containsKey('track_id')) {
          final track = text(options, 'track_id');
          if (!session.document!.tracks.any((t) => t.id == track)) {
            throw const ToolOperationException(
              'not_found',
              'Editing track not found.',
            );
          }
          clips = clips.where((c) => c.trackId == track).toList();
          result['tracks'] = session.document!.tracks
              .where((t) => t.id == track)
              .map((t) => t.toJson())
              .toList();
        }
        if (options.containsKey('start_frame')) {
          final start = number(options, 'start_frame'),
              end = number(options, 'end_frame');
          if (start >= end) {
            throw const FormatException(
              'start_frame must be before end_frame.',
            );
          }
          clips = clips
              .where((c) => c.startFrame < end && c.endFrame > start)
              .toList();
        }
        return {...result, 'clips': clips.map((c) => c.toJson()).toList()};
      }
      if (action == 'duplicate') {
        if (options.containsKey('expected_revision')) {
          final expected = number(options, 'expected_revision');
          if (session.revision != expected) {
            throw const EditingConflict();
          }
        }
        final copyDoc = EditingDocument.fromJson(session.document!.toJson());
        final baseTitle = session.title.trim();
        final nextTitle = options.containsKey('title')
            ? text(options, 'title')
            : (baseTitle.isEmpty ? 'Editing Copy' : '$baseTitle Copy');
        final episodeId = await canvas.episodeForCanvas(sourceNode!.canvasId);
        final node = await canvas.addEditing(
          sourceNode.canvasId,
          title: nextTitle,
          ratio: copyDoc.ratio,
          document: copyDoc,
          x: sourceNode.x,
          y: sourceNode.y + (sourceNode.height ?? 220) + 40,
        );
        final newId = node.editingId!;
        return {
          'ok': true,
          'id': newId,
          'editing_id': newId,
          'source_editing_id': id,
          'title': nextTitle,
          'node_id': node.id,
          'node_path': productionNodePath(episodeId, node.id),
          'revision': (await service.read(newId)).revision,
          'fps': copyDoc.fps,
          'ratio': copyDoc.ratio,
          'total_frames': copyDoc.totalFrames,
        };
      }
      final expected = number(options, 'expected_revision');
      if (session.revision != expected) {
        throw const EditingConflict();
      }
      if (action == 'clear_auto_mix') {
        if (session.document!.autoMix != null) {
          await session.transact<void>(
            expected,
            (doc, name) async => (
              document: doc.copyWith(clearAutoMix: true),
              title: name,
              result: null,
            ),
          );
        }
        return summary();
      }
      if (action == 'apply') {
        final commands = EditingAgentCommands.parse(options['commands']);
        final before = session.document!;
        late final scripts = EditingScripts(
          ComposeLibrary(service.work.workId),
        );
        final engine = EditingAgentCommands((command) async {
          if ((command['path'] == null) ==
              (command['production_clip_id'] == null)) {
            throw const FormatException('Provide path or production_clip_id.');
          }
          String assetId;
          if (command['production_clip_id'] != null) {
            final clipId = text(command, 'production_clip_id');
            final clip = await canvas.shots.getShot(clipId);
            if (clip == null || clip.adoptedAssetId == null) {
              throw const ToolOperationException(
                'failed_precondition',
                'The production clip has no adopted file.',
              );
            }
            await canvas.shots.requireEpisode(clip.episodeId);
            assetId = clip.adoptedAssetId!;
          } else {
            assetId = (await production.importPath(
              text(command, 'path'),
              context,
              operations,
              callId,
            )).id;
          }
          return service.source(assetId);
        }, readScript: (ref) => scripts.read(ref));
        final results = await session.transact(expected, (doc, title) async {
          final result = await engine.apply(doc, title, commands);
          if (service is EditingService && result.document.scripts.isNotEmpty) {
            await service.verifyWithScripts(
              result.document,
              MediaCancellation(),
              scripts: scripts,
            );
          } else {
            await service.verify(result.document, MediaCancellation());
          }
          if (context.cancellationToken?.isCancellationRequested == true) {
            throw const ToolOperationException(
              'cancelled',
              'Editing was cancelled before saving.',
            );
          }
          return result;
        });
        return {
          ...summary(),
          'command_results': results,
          'changes': EditingAgentCommands.changes(before, session.document!),
        };
      }
      if (action == 'undo' || action == 'redo') {
        final before = session.document!;
        await session.travel(expected, redo: action == 'redo');
        return {
          ...summary(),
          'changes': EditingAgentCommands.changes(before, session.document!),
        };
      }
      final target = (work: service.work, editingId: id);
      final frozen = await session.document!.pinned(
        () => ComposeLibrary(service.work.workId),
      );
      final exporting = action == 'export';
      final mixAction = action == 'analyze_mix' || action == 'auto_mix';
      final targetLufs = (options['target_lufs'] as num?)?.toDouble() ?? -16.0;
      final duckDb = (options['duck_db'] as num?)?.toDouble() ?? 10.0;
      if (mixAction) {
        EditingAutoMix.checkTargets(targetLufs, duckDb);
      }
      if (action == 'export_project' &&
          (!editingProjectFormats.contains(options['format']) ||
              (options.containsKey('include_media') &&
                  options['include_media'] != true))) {
        throw const FormatException(
          'Use jianying, capcut, otio, fcpxml or xml with included media.',
        );
      }
      if (action == 'add_timeline') {
        text(options, 'child_id');
        if (options.containsKey('follow') && options['follow'] is! bool) {
          throw const FormatException('follow must be boolean.');
        }
        if (options.containsKey('index')) {
          number(options, 'index');
        }
      }
      if (action == 'apply_subject_effect') {
        for (final key in [
          if (options['effect'] != 'clear') 'track_id',
          'clip_id',
          'effect',
        ]) {
          text(options, key);
        }
      }
      final requested =
          options['resolution'] ?? ProductionSettings.defaultResolution;
      final resolution = ProductionSettings.resolutions.firstWhere(
        (value) =>
            requested == value ||
            (requested is String &&
                requested.toUpperCase() ==
                    ProductionSettings.resolutionLabel(value)),
        orElse: () => throw FormatException(
          'resolution must be one of ${ProductionSettings.resolutions.join(', ')}.',
        ),
      );
      if (exporting && frozen.totalFrames == 0) {
        throw const ToolOperationException(
          'failed_precondition',
          'The editing timeline is empty.',
        );
      }
      final title = session.title;
      final positions = action == 'frames'
          ? contactSheetPositions(
              options['frames'],
              'frames',
              end: frozen.totalFrames,
            )
          : null;
      final files = SessionFiles(
        root: canvas.library.root.path,
        novelId: canvas.novelId,
      );
      return await operations.start(
        context: context,
        callId: callId,
        workId: canvas.novelId,
        kind: 'editing.$action',
        targetPath: '/editings/$id',
        toolName: 'Run',
        targetLabel: title,
        // 预览要渲染整条时间线，固定后台；抽帧很快且结果要立即查看。
        background:
            action == 'preview' ||
            exporting ||
            mixAction ||
            {
              'export_project',
              'add_timeline',
              'apply_subject_effect',
            }.contains(action),
        input: options,
        verifyTarget: () async {
          if (exporting) {
            try {
              final current = await service.nodeForEditing(id);
              if (current.id != sourceNode!.id ||
                  current.canvasId != sourceNode.canvasId) {
                throw StateError('editing.project_mismatch');
              }
            } on StateError catch (error) {
              throw ToolOperationException(
                'failed_precondition',
                error.message,
              );
            }
          }
        },
        execute: (operation) async {
          final renderer = editing.openRenderer(target);
          final token = MediaCancellation();
          final unlink = operation.cancellation.onCancel(
            () => unawaited(token.cancel()),
          );
          try {
            operation.checkCancelled();
            void progress(String stage, double value) =>
                operation.report(progress: {'stage': stage, 'progress': value});
            if (action == 'export_project') {
              final directory = Directory(
                p.join(
                  (await files.directory(context.sessionId!)).path,
                  buildRandomId('project'),
                ),
              );
              final doc = service is EditingService
                  ? await service.pinCompose(
                      frozen,
                      cancellation: token,
                      resolution: resolution,
                    )
                  : frozen;
              final report = await EditingProjectExportOrchestrator().export(
                document: doc,
                renderer: renderer,
                directory: directory,
                title: title,
                format: text(options, 'format'),
                resolution: resolution,
                cancellation: token,
                progress: progress,
              );
              final file = File(
                p.join(directory.path, report['project_file'] as String),
              );
              return commandFileResult({
                'ok': true,
                'editing_id': id,
                'revision': expected,
                ...report,
                'files': [
                  {
                    'delivered': true,
                    'file_path': files.reference(file),
                    'bytes': await file.length(),
                  },
                ],
              }, files);
            }
            if (mixAction ||
                action == 'add_timeline' ||
                action == 'apply_subject_effect') {
              final active = sessions.get(service, id);
              final done = active.retain();
              try {
                await active.ensureLoaded();
                if (active.revision != expected || active.dirty) {
                  throw const EditingConflict();
                }
                final before = active.document!;
                final report = <String, dynamic>{};
                EditingDocument? next;
                if (mixAction) {
                  final mix = await analyzeEditingMix(
                    service,
                    before,
                    cancellation: token,
                    targetLufs: targetLufs,
                    duckDb: duckDb,
                  );
                  report['mix'] = mix.toJson();
                  if (action == 'auto_mix') {
                    if (!mix.hasDialogue) {
                      throw const ToolOperationException(
                        'failed_precondition',
                        'No audible dialogue on dialogue tracks.',
                      );
                    }
                    next = before.copyWith(autoMix: mix);
                  }
                } else if (service is EditingService) {
                  if (action == 'add_timeline') {
                    next =
                        await NestedTimelineOrchestrator(
                          service,
                          token,
                          progress: progress,
                        ).insert(
                          before,
                          parentId: id,
                          childId: text(options, 'child_id'),
                          follow: options['follow'] as bool? ?? true,
                          index: options['index'] as int?,
                        );
                    report['clip_id'] = next
                        .mainClips[options['index'] as int? ??
                            before.mainClips.length]
                        .id;
                  } else {
                    next = await applySubjectEffect(
                      service,
                      before,
                      text(options, 'clip_id'),
                      text(options, 'effect'),
                      token,
                      trackId: options['effect'] == 'clear'
                          ? null
                          : text(options, 'track_id'),
                    );
                  }
                } else {
                  throw UnsupportedError('Local editor required');
                }
                operation.checkCancelled();
                if (next != null) {
                  final result = next;
                  await active.transact<void>(expected, (doc, name) async {
                    operation.checkCancelled();
                    if (!identical(doc, before)) {
                      throw const EditingConflict();
                    }
                    return (document: result, title: name, result: null);
                  });
                  report['changes'] = EditingAgentCommands.changes(
                    before,
                    result,
                  );
                }
                return {
                  'ok': true,
                  'editing_id': id,
                  'revision': active.revision,
                  ...report,
                };
              } on EditingConflict {
                throw const ToolOperationException(
                  'conflict',
                  'Timeline changed. Read it again.',
                );
              } finally {
                done();
                sessions.prune();
              }
            }
            if (action == 'analyze_beats') {
              final start = number(options, 'start_frame'),
                  end = number(options, 'end_frame');
              final pcm = await renderer.previewAudio(
                frozen,
                start,
                end,
                cancellation: token,
                soloClipId: options.containsKey('solo_clip_id')
                    ? text(options, 'solo_clip_id')
                    : null,
              );
              return {
                'ok': true,
                'editing_id': id,
                'revision': expected,
                'fps': frozen.fps,
                'start_frame': start,
                'end_frame': end,
                'beats': editingBeatMarkers(pcm, start, frozen.fps),
              };
            }
            if (action == 'visualize_audio' || action == 'listen_audio') {
              final result = await editingAudioContent(
                files,
                context.sessionId!,
                renderer,
                frozen,
                number(options, 'start_frame'),
                number(options, 'end_frame'),
                token,
                listen: action == 'listen_audio',
                soloClipId: options.containsKey('solo_clip_id')
                    ? text(options, 'solo_clip_id')
                    : null,
              );
              return commandFileResult({
                ...result,
                'editing_id': id,
                'revision': expected,
              }, files);
            }
            if (action == 'inspect_audio') {
              final first = number(options, 'start_frame');
              final end = number(options, 'end_frame');
              final clipId = options.containsKey('clip_id')
                  ? text(options, 'clip_id')
                  : null;
              final audio = await renderer.inspectAudio(
                frozen,
                first,
                end,
                clipId: clipId,
                cancellation: token,
              );
              return {
                'ok': true,
                'editing_id': id,
                'revision': expected,
                'fps': frozen.fps,
                'start_frame': first,
                'end_frame': end,
                'clips': audio.clips,
                'mix': audio.mix.levels(
                  origin: first,
                  samplesPerUnit: editingSampleRate ~/ frozen.fps,
                  window: 1,
                  unit: 'frame',
                ),
              };
            }
            if (positions != null) {
              final sheet = await renderer.frames(
                frozen,
                positions,
                cancellation: token,
                progress: (stage, progress) => operation.report(
                  progress: {'stage': stage, 'progress': progress},
                ),
              );
              return commandFileResult({
                ...await deliverFrameSheet(
                  files,
                  context.sessionId!,
                  sheet,
                  token,
                ),
                'editing_id': id,
                'revision': expected,
                'fps': frozen.fps,
              }, files);
            }
            final encoded = await renderer.render(
              frozen,
              cancellation: token,
              progress: (stage, progress) => operation.report(
                progress: {'stage': stage, 'progress': progress},
              ),
              resolution: resolution,
              videoCodec: videoCodec,
              preview: !exporting,
            );
            try {
              if (exporting) {
                operation.checkCancelled();
                operation.report(progress: {'stage': 'add_to_canvas'});
                final node = await editing.addOutput(
                  target,
                  sourceNode!,
                  encoded.file,
                  '$title.mp4',
                  token,
                );
                return {
                  'ok': true,
                  'editing_id': id,
                  'revision': expected,
                  'video_codec': videoCodec,
                  if (frozen.scripts.isNotEmpty)
                    'compose_bindings': [
                      for (final (ref, role) in frozen.scripts)
                        {'role': role, ...ref.toJson()},
                    ],
                  'output': await outputSummary(
                    canvas,
                    node,
                    await canvas.episodeForCanvas(node.canvasId),
                  ),
                };
              }
              final snapshot = await files.copy(
                context.sessionId!,
                encoded.file,
                cancelled: () => operation.cancellation.isCancellationRequested,
              );
              if (operation.cancellation.isCancellationRequested) {
                await snapshot.delete();
                operation.checkCancelled();
              }
              return commandFileResult({
                'ok': true,
                'editing_id': id,
                'revision': expected,
                'files': [
                  {
                    'delivered': true,
                    'file_path': files.reference(snapshot),
                    'snapshot_path': files.reference(snapshot),
                    'bytes': await snapshot.length(),
                  },
                ],
                'width': encoded.info.width,
                'height': encoded.info.height,
                'fps': encoded.info.frameRate,
                'duration_ms': encoded.info.duration.inMilliseconds,
              }, files);
            } finally {
              await encoded.dispose();
            }
          } on EditingSourceProblem catch (error) {
            throw ToolOperationException(
              'failed_precondition',
              'Unavailable or out-of-range editing sources: ${error.ids.join(', ')}.',
            );
          } on EditingInsufficientSpace {
            throw const ToolOperationException(
              'storage_full',
              'There is not enough disk space to render the editing project.',
            );
          } on StoryboardException catch (error) {
            throw ToolOperationException('failed_precondition', error.reason);
          } on StateError catch (error) {
            throw ToolOperationException('failed_precondition', error.message);
          } on FormatException catch (error) {
            throw ToolOperationException('invalid_argument', error.message);
          } on UnsupportedError {
            throw const ToolOperationException(
              'unsupported',
              'This editing operation is unavailable on this device.',
            );
          } finally {
            unlink();
            await renderer.dispose();
          }
        },
      );
    } finally {
      release();
      sessions.prune();
    }
  }

  Future<Map<String, dynamic>> _cleanupPreview(
    String runId,
    ToolExecutionContext context,
    ToolOperationManager operations,
  ) async {
    final run = operations.read(runId, context);
    if (run['kind'] != 'editing.preview' ||
        run['work_id'] != production.canvas.novelId ||
        !{'completed', 'failed'}.contains(run['status'])) {
      throw const ToolOperationException(
        'failed_precondition',
        'Only finished editing previews in this work can be cleaned up.',
      );
    }
    final result = run['result'] as Map?;
    final outputs = result?['files'];
    if (outputs is! List || outputs.isEmpty) {
      throw const ToolOperationException(
        'failed_precondition',
        'This preview has no recorded output files to clean up.',
      );
    }
    final files = SessionFiles(
      root: production.canvas.library.root.path,
      novelId: production.canvas.novelId,
    );
    final sessionId = run['source_session_id'] as String;
    final commandPaths = CommandPaths(files);
    final paths = <String>{};
    for (final output in outputs) {
      if (output is! Map) {
        throw const FormatException('Invalid preview output record.');
      }
      final path = output['snapshot_path'];
      final reference = output['file_path'];
      if (path is! String || reference is! String) {
        throw const FormatException('Invalid preview output path.');
      }
      final parts = p.posix.split(path);
      if (parts.length != 5 ||
          parts[0] != 'file_workspaces' ||
          parts[1] != production.canvas.novelId ||
          parts[2] != 'sessions' ||
          parts[3] != sessionId ||
          path.contains('\\') ||
          p.posix.extension(path).toLowerCase() != '.mp4' ||
          files.reference(
                File(commandPaths.absolute(reference, write: true)),
              ) !=
              path) {
        throw const FormatException('Preview output escaped its session.');
      }
      await commandPaths.checkRelative(reference);
      paths.add(path);
    }
    try {
      // Validate the session directory and every output before removing any file.
      final directory = await files.directory(sessionId);
      final targets = <File>[];
      final missing = <String>[];
      for (final path in paths) {
        final file = File(p.join(directory.path, p.posix.basename(path)));
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          missing.add(commandPaths.reference(file));
        } else if (type == FileSystemEntityType.file) {
          targets.add(file);
        } else {
          throw const FormatException('Preview output must be a regular file.');
        }
      }
      for (final file in targets) {
        await file.delete();
      }
      return {
        'ok': true,
        'run_id': runId,
        'removed': targets.map(commandPaths.reference).toList(),
        'missing': missing,
      };
    } on FileSystemException catch (error, stack) {
      _log.error('cleanup failed run=$runId', error: error, stackTrace: stack);
      throw const ToolOperationException(
        'file_cleanup_failed',
        'Some preview files could not be removed. Retry cleanup for this run.',
      );
    }
  }
}
