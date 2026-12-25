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
      'frames' => {'compose_id', 'revision', 'frames', 'scale'},
      'preview' => {'compose_id', 'revision', 'scale'},
      'export' => {'compose_id', 'revision', 'episode_id'},
      _ => throw _RunCommandException(
        'Unknown compose action. ${_bundledSkillCommandGuidance('compose', contentKind: contentKind)}',
      ),
    };
    _productionCommandKeys(options, allowed);

    if (action == 'spec') {
      final topic = options['topic'];
      if (topic != null && topic is! String) {
        throw const FormatException('topic must be a string.');
      }
      return composeSpec(topic as String?);
    }

    final currentWorkId = workId;
    if (currentWorkId == null || currentWorkId.trim().isEmpty) {
      throw const ToolOperationException(
        'unavailable',
        'Compose commands require an active work.',
      );
    }
    final library = ComposeLibrary(currentWorkId);

    try {
      if (action == 'list') {
        final offset = options.containsKey('offset')
            ? _productionCommandInteger(options, 'offset')
            : 0;
        final limit = options.containsKey('limit')
            ? _productionCommandInteger(options, 'limit')
            : 20;
        return {'ok': true, ...await library.list(offset: offset, limit: limit)};
      }

      if (action == 'read') {
        final id = _productionCommandText(options, 'compose_id');
        final revision = options.containsKey('revision')
            ? _productionCommandInteger(options, 'revision')
            : null;
        return {'ok': true, ...await library.read(id, revision: revision)};
      }

      if (action == 'write') {
        final name = _productionCommandText(options, 'name');
        final source = _productionCommandText(options, 'source');
        final composeId = options.containsKey('compose_id')
            ? _productionCommandText(options, 'compose_id')
            : null;
        final expectedRevision = options.containsKey('expected_revision')
            ? _productionCommandInteger(options, 'expected_revision')
            : null;
        final validation = await ComposeRenderOrchestrator().validate(source);
        final saved = await library.publish(
          composeId: composeId,
          expectedRevision: expectedRevision,
          name: name,
          source: source,
          config: validation.config,
          diagnostics: validation.diagnostics,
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

      final context = _currentToolExecutionContext;
      final session = context?.sessionId ?? sessionId;
      if (session == null || session.isEmpty || context == null) {
        throw const ToolOperationException(
          'unavailable',
          'Compose rendering requires an active conversation session.',
        );
      }

      final files = SessionFiles(novelId: currentWorkId);
      final host = await operationHost?.production?.call();

      Future<Map<String, File>> resolveSources(
        Map<String, ComposeSourceSpec> specs,
      ) async {
        final resolved = <String, File>{};
        for (final entry in specs.entries) {
          final spec = entry.value;
          if (spec.assetId != null) {
            if (host == null) {
              throw ToolOperationException(
                'unavailable',
                'Resolving asset_id "${spec.assetId}" requires an active production session.',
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
            resolved[entry.key] = await CommandPaths(files).resolve(spec.path!);
          }
        }
        return resolved;
      }

      if (action == 'frames') {
        final rawFrames = options['frames'];
        if (rawFrames is! List) {
          throw const FormatException('frames must be an array of frame numbers.');
        }
        final frameNumbers = [
          for (final item in rawFrames)
            if (item is int)
              item
            else
              throw const FormatException('frames entries must be integers.'),
        ];
        final scale = options.containsKey('scale')
            ? _composeScaleOption(options['scale'])
            : 1.0;
        final sheet = await ComposeRenderOrchestrator().renderFrames(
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
          'content': [
            {'type': 'image', 'file_path': path, 'mime_type': 'image/jpeg'},
          ],
        }, files);
      }

      final operations = operationHost?.operations;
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
          final outDir = await Directory.systemTemp.createTemp('reveric_compose_out_');
          final renderedFile = File(p.join(outDir.path, 'compose.mp4'));
          try {
            final result = await ComposeRenderOrchestrator().renderVideo(
              source: source,
              resolveSources: resolveSources,
              outputFile: renderedFile,
              cancellation: token,
              scale: scale,
              crf: exporting ? 15 : 22,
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
              'frame_count': result.frameCount,
              'duration_seconds': result.durationSec,
              'has_audio': result.hasAudio,
              'bytes': result.bytes,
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
            throw ToolOperationException(
              switch (error.code) {
                'timeout' || 'memory_limit' || 'resource_limit' =>
                  'resource_exhausted',
                'not_found' || 'source_missing' => 'not_found',
                'conflict' => 'conflict',
                'invalid_argument' || 'invalid_script' => 'invalid_argument',
                _ => 'failed_precondition',
              },
              error.message,
            );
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
      throw ToolOperationException(
        switch (error.code) {
          'not_found' || 'source_missing' => 'not_found',
          'conflict' => 'conflict',
          'timeout' || 'memory_limit' || 'resource_limit' => 'resource_exhausted',
          'invalid_argument' || 'invalid_script' => 'invalid_argument',
          _ => 'failed_precondition',
        },
        error.message,
      );
    }
  }
}

double _composeScaleOption(Object? raw) {
  if (raw is! num || !raw.isFinite || raw < 0.25 || raw > 1.0) {
    throw const FormatException('scale must be a number between 0.25 and 1.0.');
  }
  return raw.toDouble();
}
