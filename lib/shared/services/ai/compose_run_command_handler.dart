// 职责: 执行 Run compose 的脚本规范查询、版本管理、抽帧检查与后台预览/导出渲染。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/spec.dart
part of 'tools.dart';

extension _ComposeCommands on _AiToolManagerBase {
  Future<Map<String, dynamic>> _runComposeCommand(
    String action,
    Map<String, dynamic> options,
  ) async {
    final allowed = switch (action) {
      'spec' => {'topic'},
      'list' => {'offset', 'limit'},
      'read' => {'compose_id', 'revision'},
      'write' => {'name', 'source', 'compose_id', 'expected_revision'},
      'patch' => {'compose_id', 'expected_revision', 'edits'},
      'validate' => {
        'compose_id',
        'revision',
        'source',
        'frames',
        'all_frames',
      },
      'frames' => {'compose_id', 'revision', 'frames', 'scale'},
      'preview' => {'compose_id', 'revision', 'scale', 'start_sec', 'end_sec'},
      'export' => {'compose_id', 'revision', 'episode_id', 'video_codec'},
      _ => throw _RunCommandException(
        'Unknown compose action. ${_bundledSkillCommandGuidance('compose', contentKind: contentKind)}',
      ),
    };
    _productionCommandKeys(options, allowed);
    final videoCodec = parseExportVideoCodec(options);

    if (action == 'spec') {
      final topic = options['topic'];
      if (topic != null && topic is! String) {
        throw const FormatException('topic must be a string.');
      }
      return composeSpec(topic as String?);
    }

    final requestedId =
        _currentResourceCallContext?.scope.targetWorkId ?? workId;
    if (requestedId == null || requestedId.trim().isEmpty) {
      throw const ToolOperationException(
        'unavailable',
        'Compose commands require an active work.',
      );
    }
    if (_primaryContentService == null && _currentResourceCallContext == null) {
      throw const ToolOperationException(
        'unavailable',
        'Compose commands require a work database.',
      );
    }
    final currentWorkId = _work.workId;
    if (currentWorkId != requestedId) {
      throw const ToolPermissionException(
        'permission_denied',
        'The work database does not match the active work session.',
      );
    }
    final library = ComposeLibrary(currentWorkId, _contentService.database);

    try {
      if (action == 'list') {
        final offset = options.containsKey('offset')
            ? _productionCommandInteger(options, 'offset')
            : 0;
        final limit = options.containsKey('limit')
            ? _productionCommandInteger(options, 'limit')
            : 20;
        return {
          'ok': true,
          ...await library.list(offset: offset, limit: limit),
        };
      }

      if (action == 'read') {
        final id = _productionCommandText(options, 'compose_id');
        final revision = options.containsKey('revision')
            ? _productionCommandInteger(options, 'revision')
            : null;
        return {'ok': true, ...await library.read(id, revision: revision)};
      }

      final files = SessionFiles(novelId: currentWorkId);
      final context = _currentToolExecutionContext;
      final session = context?.sessionId ?? sessionId;
      final operations = operationHost?.operations;
      late final hostFuture = operationHost?.production?.call();
      final resolvedPaths = <String, File>{};

      Future<File> sourcePath(
        String path,
        ToolOperationContext? operation,
      ) async {
        final paths = CommandPaths(files);
        if (!CommandPaths.isAbsolute(path)) {
          return paths.resolve(path);
        }
        if (operationHost?.restrictFfmpegToWork == true) {
          throw const ToolPermissionException(
            'permission_denied',
            'Use a work-relative path on mobile.',
          );
        }
        if (context == null || operations == null || session == null) {
          throw const ToolOperationException(
            'unavailable',
            'Reading external media requires an active session.',
          );
        }
        final file = await paths.resolve(path);
        final before = await file.stat();
        Future<void> verify() async {
          final current = await paths.resolve(path);
          final stat = await current.stat();
          if (current.path != file.path ||
              stat.size != before.size ||
              stat.modified != before.modified ||
              stat.changed != before.changed) {
            throw const ToolOperationException(
              'conflict',
              'The source changed before reading. Try again.',
            );
          }
        }

        final request = ToolActionRequest(
          action: 'files.read',
          targetPath: operation == null
              ? path
              : 'compose/${options['compose_id']}',
          targetLabel: p.basename(path),
          context: ToolPermissionContext(
            workId: currentWorkId,
            sessionId: context.sourceSessionId ?? session,
            episodeId: currentEpisodeId,
          ),
          summary: {'path': path},
        );
        if (operation != null) {
          await operation.authorize(request, verify);
        } else {
          final response = await operations.start(
            context: context,
            callId: _activeRunCallId ?? context.approvalHostCallId ?? '',
            workId: currentWorkId,
            kind: 'compose.source',
            targetPath: path,
            toolName: 'Run',
            background: false,
            permission: request,
            verifyTarget: verify,
            execute: (_) async => {'ok': true},
          );
          if (response['ok'] != true) {
            throw ToolOperationException(
              response['error_code'] as String? ?? 'failed_precondition',
              response['error'] as String? ?? 'Cannot read this source.',
              hint: response['hint'] as String?,
            );
          }
        }
        return file;
      }

      Future<Map<String, File>> resolveSources(
        Map<String, ComposeSourceSpec> specs, {
        ToolOperationContext? operation,
      }) async {
        final resolved = <String, File>{};
        for (final entry in specs.entries) {
          final spec = entry.value;
          if (spec.assetId != null) {
            final host = await hostFuture;
            if (host == null) {
              throw ToolOperationException(
                'unavailable',
                'Resolving asset_id "${spec.assetId}" requires an active production session.',
              );
            }
            if (host.canvas.novelId != currentWorkId ||
                !identical(host.canvas.db, _contentService.database)) {
              throw const ToolPermissionException(
                'permission_denied',
                'The asset host does not match the active work session.',
              );
            }
            final asset = await host.canvas.requireAsset(spec.assetId!);
            final file = File(host.canvas.library.resolve(asset));
            if (!await file.exists()) {
              throw ToolOperationException(
                'not_found',
                'Asset file for "${spec.assetId}" is missing.',
              );
            }
            resolved[entry.key] = file;
          } else if (spec.path != null) {
            final path = spec.path!;
            resolved[entry.key] = resolvedPaths[path] ??= await sourcePath(
              path,
              operation,
            );
          }
        }
        return resolved;
      }

      if (action == 'validate') {
        final inline = options.containsKey('source');
        if (inline == options.containsKey('compose_id') ||
            (inline && options.containsKey('revision'))) {
          throw const FormatException(
            'Specify a source or a compose_id with optional revision.',
          );
        }
        if (options.containsKey('all_frames') &&
            options['all_frames'] is! bool) {
          throw const FormatException('all_frames must be a boolean.');
        }
        final record = inline
            ? null
            : await library.read(
                _productionCommandText(options, 'compose_id'),
                revision: options.containsKey('revision')
                    ? _productionCommandInteger(options, 'revision')
                    : null,
              );
        final source = record == null
            ? _productionCommandText(options, 'source')
            : record['source'] as String;
        final frames = options.containsKey('frames')
            ? _composeFramesOption(options['frames'])
            : null;
        final validation =
            await ComposeRenderOrchestrator(
              assetBindings: record == null
                  ? const {}
                  : ComposeLibrary.assetBindings(record),
            ).validate(
              source,
              frames: frames,
              allFrames: options['all_frames'] == true,
              resolveSources: resolveSources,
            );
        return {
          'ok': true,
          if (record != null) ...{
            'compose_id': record['compose_id'],
            'revision': record['revision'],
          },
          'config': validation.config.toJson(),
          'diagnostics': validation.diagnostics,
        };
      }

      if (action == 'write' || action == 'patch') {
        final patch = action == 'patch';
        final composeId = patch || options.containsKey('compose_id')
            ? _productionCommandText(options, 'compose_id')
            : null;
        final expectedRevision =
            patch || options.containsKey('expected_revision')
            ? _productionCommandInteger(options, 'expected_revision')
            : null;
        final edited = patch
            ? await library.preparePatch(
                composeId!,
                expectedRevision!,
                options['edits'],
              )
            : null;
        final name = edited?.name ?? _productionCommandText(options, 'name');
        final source =
            edited?.source ?? _productionCommandText(options, 'source');
        final bindings = edited?.assetBindings ?? const <String, String>{};
        final validation = await ComposeRenderOrchestrator(
          assetBindings: bindings,
        ).validate(source, resolveSources: resolveSources);
        final saved = await library.publish(
          composeId: composeId,
          expectedRevision: expectedRevision,
          name: name,
          source: source,
          config: validation.config,
          diagnostics: {
            ...validation.diagnostics,
            if (bindings.isNotEmpty) 'asset_bindings': bindings,
          },
        );
        return {'ok': true, ...saved};
      }

      final id = _productionCommandText(options, 'compose_id');
      final revision = options.containsKey('revision')
          ? _productionCommandInteger(options, 'revision')
          : null;
      final record = await library.read(id, revision: revision);
      final source = record['source'] as String;
      final name = record['name'] as String;
      final resolvedRevision = record['revision'] as int;

      if (session == null || session.isEmpty || context == null) {
        throw const ToolOperationException(
          'unavailable',
          'Compose rendering requires an active conversation session.',
        );
      }

      if (action == 'frames') {
        final frameNumbers = _composeFramesOption(options['frames']);
        final scale = options.containsKey('scale')
            ? _composeScaleOption(options['scale'])
            : 1.0;
        final sheet =
            await ComposeRenderOrchestrator(
              assetBindings: ComposeLibrary.assetBindings(record),
            ).renderFrames(
              source: source,
              frameNumbers: frameNumbers,
              resolveSources: resolveSources,
              scale: scale,
            );
        final file = await files.allocate(session, '.jpg');
        await file.writeAsBytes(sheet.jpeg, flush: true);
        final path = files.reference(file);
        return commandFileResult({
          'ok': true,
          'compose_id': id,
          'revision': resolvedRevision,
          'width': sheet.width,
          'height': sheet.height,
          'cells': sheet.cells,
          'content_format': 'session_files_v1',
          'file_path': path,
          'attachments': [
            {'type': 'image', 'file_path': path, 'mime_type': 'image/jpeg'},
          ],
        }, files);
      }

      if (operations == null) {
        throw const ToolOperationException(
          'unavailable',
          'Background compose rendering requires an active session.',
        );
      }

      final exporting = action == 'export';
      final scale = exporting
          ? 1.0
          : (options.containsKey('scale')
                ? _composeScaleOption(options['scale'])
                : 0.5);
      final episodeId = options['episode_id'] as String?;
      final startSec = _composeSeconds(options, 'start_sec');
      final endSec = _composeSeconds(options, 'end_sec');
      final range = composeFrameRange(
        fps: record['fps'] as int,
        durationFrames: record['duration_frames'] as int,
        startSec: startSec,
        endSec: endSec,
      );
      final host = exporting ? await hostFuture : null;

      return await operations.start(
        context: context,
        callId: _activeRunCallId ?? '',
        workId: currentWorkId,
        kind: exporting ? 'compose.export' : 'compose.preview',
        targetPath: 'compose/$id',
        toolName: 'Run',
        targetLabel: name,
        background: true,
        input: options,
        verifyTarget: () async {
          await library.read(id, revision: resolvedRevision);
        },
        execute: (operation) async {
          final token = MediaCancellation();
          final unlink = operation.cancellation.onCancel(
            () => unawaited(token.cancel()),
          );
          final outDir = await Directory.systemTemp.createTemp(
            'reveric_compose_out_',
          );
          final renderedFile = File(p.join(outDir.path, 'compose.mp4'));
          try {
            final result =
                await ComposeRenderOrchestrator(
                  assetBindings: ComposeLibrary.assetBindings(record),
                ).renderVideo(
                  source: source,
                  resolveSources: (specs) =>
                      resolveSources(specs, operation: operation),
                  outputFile: renderedFile,
                  cancellation: token,
                  scale: scale,
                  crf: exporting ? 15 : 22,
                  videoCodec: videoCodec,
                  startSec: startSec,
                  endSec: endSec,
                  onProgress: (stage, progress, done, total) {
                    operation.report(
                      progress: {
                        'stage': stage,
                        'progress': progress,
                        'rendered_frames': done,
                        'total_frames': total,
                      },
                    );
                  },
                );
            operation.checkCancelled();
            if (exporting && host != null) {
              operation.report(progress: {'stage': 'add_to_canvas'});
              final canvas = host.canvas;
              final asset = await canvas.library.importFile(
                result.file,
                name: '$name.mp4',
                novelId: currentWorkId,
                purpose: AssetPurpose.production_output,
                cancellation: token,
              );
              final isCanvasWork = await canvas.shots.isCanvasWork;
              final targetEpisode = isCanvasWork ? '' : (episodeId ?? '');
              final canvasId = (await canvas.ensureCanvas(targetEpisode)).id;
              final node = await canvas.addMedia(canvasId, asset.id);
              return {
                'ok': true,
                'compose_id': id,
                'revision': resolvedRevision,
                'width': result.width,
                'height': result.height,
                'fps': result.fps,
                'video_codec': videoCodec,
                'frame_count': result.frameCount,
                'duration_seconds': result.durationSec,
                'has_audio': result.hasAudio,
                'bytes': result.bytes,
                'output': await production_nodes.outputSummary(
                  canvas,
                  node,
                  targetEpisode,
                ),
              };
            }
            final snapshot = await files.copy(
              session,
              result.file,
              cancelled: () => operation.cancellation.isCancellationRequested,
            );
            if (operation.cancellation.isCancellationRequested) {
              await snapshot.delete();
              operation.checkCancelled();
            }
            return commandFileResult({
              'ok': true,
              'compose_id': id,
              'revision': resolvedRevision,
              'width': result.width,
              'height': result.height,
              'fps': result.fps,
              if (exporting) 'video_codec': videoCodec,
              'frame_count': result.frameCount,
              'duration_seconds': result.durationSec,
              'has_audio': result.hasAudio,
              'bytes': result.bytes,
              if (startSec != null || endSec != null) ...{
                'start_sec': range.start / result.fps,
                'end_sec': range.end / result.fps,
              },
              'files': [
                {
                  'delivered': true,
                  'file_path': files.reference(snapshot),
                  'snapshot_path': files.reference(snapshot),
                  'bytes': result.bytes,
                },
              ],
            }, files);
          } on ComposeException catch (error) {
            return _composeFailure(error);
          } on MediaException catch (error) {
            throw ToolOperationException(
              error.reason == MediaFailure.cancelled
                  ? 'cancelled'
                  : 'failed_precondition',
              error.message ?? 'Compose video rendering failed.',
            );
          } finally {
            unlink();
            if (await outDir.exists()) {
              await outDir.delete(recursive: true);
            }
          }
        },
      );
    } on ComposeException catch (error) {
      return _composeFailure(error);
    }
  }
}

Map<String, dynamic> _composeFailure(ComposeException error) => {
  'ok': false,
  'error_code': switch (error.code) {
    'not_found' || 'source_missing' => 'not_found',
    'conflict' => 'conflict',
    'cancelled' => 'cancelled',
    'timeout' || 'memory_limit' || 'resource_limit' => 'resource_exhausted',
    'invalid_argument' ||
    'invalid_script' ||
    'shader_compile_error' => 'invalid_argument',
    'unsupported' => 'unsupported',
    _ => 'failed_precondition',
  },
  'error': error.message,
  'details': {...?error.details, 'compose_code': error.code},
  if (error.code == 'cancelled') 'cancelled': true,
};

List<int> _composeFramesOption(Object? raw) {
  if (raw is! List || raw.isEmpty || raw.any((entry) => entry is! int)) {
    throw const FormatException('frames must be a nonempty array of integers.');
  }
  return raw.cast<int>();
}

double? _composeSeconds(Map<String, dynamic> options, String key) {
  if (!options.containsKey(key)) {
    return null;
  }
  final value = options[key];
  if (value is! num || !value.isFinite) {
    throw FormatException('$key must be a finite number of seconds.');
  }
  return value.toDouble();
}

double _composeScaleOption(Object? raw) {
  if (raw is! num || !raw.isFinite || raw < 0.25 || raw > 1.0) {
    throw const FormatException('scale must be a number between 0.25 and 1.0.');
  }
  return raw.toDouble();
}
