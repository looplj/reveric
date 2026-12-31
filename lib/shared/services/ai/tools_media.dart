// 职责: 统一图片、音频和视频读取的来源校验、素材授权与结果交付。
// 关联文件:
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/ai/tools_production.dart
//   lib/shared/services/ai/ffmpeg/command.dart
//   lib/shared/services/ai/files/reader.dart
//   lib/shared/services/ai/media/video.dart
part of 'tools.dart';

extension _MediaCommands on _AiToolManagerRunMixin {
  Future<Map<String, dynamic>> _runMediaCommand(
    RunCommandSpec spec,
    Map<String, dynamic> options,
  ) async {
    final action = spec.subcommand;
    final image = spec.command == 'images';
    final audio = spec.command == 'audios';
    final tracking =
        spec.command == 'videos' &&
        {'track', 'correct_track', 'inspect_track'}.contains(action);
    final fileRead = image || action == 'metadata';
    _productionCommandKeys(options, {
      'asset_id',
      if (tracking) ...{
        if (action != 'track') 'track_id',
        if (action != 'inspect_track') 'keys',
        'offset',
        'limit',
      } else ...{
        'work_id',
        'path',
        if (action == 'frames')
          'timestamps_ms'
        else if (!fileRead) ...{
          'start_ms',
          'end_ms',
          if (action == 'watch') 'offset',
          if (audio && action == 'inspect') 'window_ms',
        },
      },
    });
    if (tracking) {
      if (action != 'track') {
        _productionCommandText(options, 'track_id');
      }
      if (action != 'inspect_track' &&
          (options['keys'] is! List ||
              (options['keys'] as List).any(
                (e) => e is! Map<String, dynamic>,
              ))) {
        throw const FormatException('Provide frame selection keys.');
      }
      final start = options['offset'] ?? 0, count = options['limit'] ?? 16;
      if (start is! int ||
          start < 0 ||
          count is! int ||
          count < 1 ||
          count > 200) {
        throw const FormatException(
          'Expected offset >= 0 and limit in 1..200.',
        );
      }
    }
    final assetInput = options.containsKey('asset_id');
    if (tracking && !assetInput) {
      throw const FormatException('Tracking requires asset_id.');
    }
    if (assetInput == options.containsKey('path')) {
      throw const FormatException('Specify exactly one of asset_id or path.');
    }
    if (action == 'frames') {
      contactSheetPositions(options['timestamps_ms'], 'timestamps_ms');
    }
    if (!assetInput) {
      if (options.containsKey('work_id')) {
        throw const FormatException(
          'work_id requires an asset_id, not a path.',
        );
      }
      final path = _productionCommandText(options, 'path');
      if (operationHost?.restrictFfmpegToWork == true &&
          CommandPaths.isAbsolute(path)) {
        throw const ToolPermissionException(
          'permission_denied',
          'Use a work-relative path on mobile.',
        );
      }
      return fileRead
          ? _runFilesCommand(spec, options)
          : _runFfmpegCommand(spec, options);
    }
    final id = _productionCommandText(options, 'asset_id');
    final build = operationHost?.production;
    final session = _currentToolExecutionContext?.sessionId ?? sessionId;
    if (build == null || session == null) {
      throw const ToolOperationException(
        'unavailable',
        'Reading assets requires an active work session.',
      );
    }
    final host = await build();
    if (!identical(host.canvas.db, _contentService.database) ||
        host.canvas.novelId != workId) {
      throw const ToolPermissionException(
        'permission_denied',
        'The asset host does not match the active work session.',
      );
    }
    final kind = image
        ? 'image'
        : audio
        ? 'audio'
        : 'video';
    final (:file, :asset) = await _resolveMediaAsset(
      host,
      id,
      options,
      kind: kind,
    );
    if (tracking) {
      final context = _currentToolExecutionContext;
      if (context == null) {
        throw const ToolOperationException(
          'unavailable',
          'Tracking requires a session.',
        );
      }
      return operationHost!.operations.start(
        context: context,
        callId: _activeRunCallId ?? '',
        workId: host.canvas.novelId,
        kind: spec.operation,
        targetPath: '/assets/$id',
        toolName: 'Run',
        background: action != 'inspect_track',
        input: options,
        verifyTarget: () async {
          final current = await _resolveMediaAsset(
            host,
            id,
            options,
            kind: 'video',
          );
          if (current.file.path != file.path) {
            throw const ToolOperationException('conflict', 'Video changed.');
          }
        },
        execute: (op) =>
            runTrackingAction(action, options, file, op, pages: _trackingPages),
      );
    }
    final files = SessionFiles(
      root: host.canvas.library.root.path,
      novelId: host.canvas.novelId,
    );
    final cancellation = MediaCancellation();
    final unlink = _currentToolExecutionContext?.cancellationToken?.onCancel(
      () => unawaited(cancellation.cancel()),
    );
    try {
      final runner = FfmpegRunner();
      final result = fileRead
          ? await FileReader(files, runner)
                .read(
                  session,
                  {'path': file.path, 'mode': kind},
                  cancellation,
                  imageInfoOnly: image && action == 'inspect',
                )
                .timeout(
                  const Duration(seconds: 30),
                  onTimeout: () async {
                    await cancellation.cancel();
                    throw const ToolOperationException(
                      'timeout',
                      'Reading the asset exceeded 30 seconds.',
                    );
                  },
                )
          : await _decodeMedia(
              FfmpegCommand(files, runner),
              spec,
              session,
              asset.path!,
              options,
              cancellation,
              assetFile: file,
            );
      return commandFileResult({
        ...result,
        'id': id,
        'asset_id': id,
        'source_file_path': asset.path,
      }, files);
    } on MediaException catch (error) {
      return {
        'ok': false,
        'error_code': error.reason.name,
        'error': error.message ?? 'Cannot read this media asset.',
        if (error.nativeLog != null) ...{
          'exit_code': error.nativeExitCode,
          'log': error.nativeLog,
        },
      };
    } on UnsupportedError {
      throw const ToolOperationException(
        'unsupported',
        'Media inspection is unavailable on this device.',
      );
    } finally {
      unlink?.call();
    }
  }
}

Future<Map<String, dynamic>> _decodeMedia(
  FfmpegCommand command,
  RunCommandSpec spec,
  String session,
  String path,
  Map<String, dynamic> options,
  MediaCancellation cancellation, {
  File? assetFile,
}) async {
  final action = spec.subcommand;
  if (spec.command == 'audios') {
    return action == 'inspect'
        ? command.inspectAudio(
            path,
            options,
            cancellation,
            assetFile: assetFile,
          )
        : command.audioContent(
            session,
            path,
            options,
            cancellation,
            listen: action == 'listen',
            assetFile: assetFile,
          );
  }
  if (action == 'frames') {
    return command.frames(
      session,
      path,
      (options['timestamps_ms'] as List).cast<int>(),
      cancellation,
      assetFile: assetFile,
    );
  }
  final file = assetFile ?? await CommandPaths(command.files).resolve(path);
  final execution = readVideoInterval(
    command.runner,
    command.files,
    session,
    file,
    action,
    options,
    cancellation,
  );
  final result = await execution.timeout(
    const Duration(minutes: 5),
    onTimeout: () async {
      await cancellation.cancel();
      try {
        await execution;
      } on Object {
        // Native execution must finish cleaning up before the timeout is delivered.
      }
      throw const MediaException(MediaFailure.timeout);
    },
  );
  return {...result, 'source_file_path': path};
}
