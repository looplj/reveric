// 职责: 执行 Run stagings 的文档查询、原子编辑、历史恢复、画面检查与渲染导出。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/screenplay/staging_edit.dart
//   lib/shared/services/director/contact_sheet.dart
//   lib/shared/services/director/model_build_orchestrator.dart
part of 'tools.dart';

const _stagingCollections = {
  'objects',
  'cameras',
  'tracks',
  'motion_paths',
  'camera_cuts',
  'camera_moves',
};
void _productionCommandKeys(Map<String, dynamic> options, Set<String> allowed) {
  final unknown = options.keys.where((key) => !allowed.contains(key)).toList();
  if (unknown.isNotEmpty) {
    throw FormatException(
      'Unknown command options: ${unknown.join(', ')}. '
      'Allowed: ${allowed.isEmpty ? 'none' : allowed.join(', ')}.',
    );
  }
}

String _stagingId(Map<String, dynamic> options) {
  final value = options['staging_id'];
  if (value is! String || value.trim().isEmpty) {
    throw const ToolOperationException(
      'invalid_argument',
      'staging_id is required. Use the staging_id from the current workspace context, the ref_id of a director node on the production canvas, or an id from Run stagings list.',
    );
  }
  return value;
}

ToolOperationException _stagingNotFound(String id) => ToolOperationException(
  'not_found',
  'Staging $id not found. Use the staging_id from the current workspace context or an id from Run stagings list; character, episode and canvas node ids are not staging ids.',
);

String _productionCommandText(Map<String, dynamic> options, String key) {
  final value = options[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be a nonempty string.');
  }
  return value;
}

int _productionCommandInteger(Map<String, dynamic> options, String key) {
  final value = options[key];
  if (value is! int || value < 0) {
    throw FormatException('$key must be a nonnegative integer.');
  }
  return value;
}

bool _fullStagingView(Map<String, dynamic> options) {
  if (!options.containsKey('view') || options['view'] == 'summary') {
    return false;
  }
  if (options['view'] != 'full') {
    throw const FormatException('view must be summary or full.');
  }
  return true;
}

bool _bobFlag(Map<String, dynamic> options, String key) {
  if (!options.containsKey(key)) {
    return false;
  }
  final value = options[key];
  if (value is! bool) {
    throw FormatException('$key must be a boolean.');
  }
  return value;
}

ToolOperationException _bobRenderError(BobException error) =>
    ToolOperationException(switch (error.code) {
      'busy' || 'timeout' => 'resource_exhausted',
      'bob_failed' || 'unsupported' => 'failed_precondition',
      'storage_error' => 'internal',
      _ => error.code,
    }, error.message);

List<Map<String, dynamic>> _stagingEntries(
  Map<String, dynamic> document,
  String collection,
) {
  if (!_stagingCollections.contains(collection)) {
    throw FormatException(
      'Expected collection: ${_stagingCollections.join(', ')}.',
    );
  }
  return (document[collection] as List).cast<Map<String, dynamic>>();
}

Map<String, dynamic> _stagingItemSummary(
  String collection,
  Map<String, dynamic> item,
) {
  final fields = switch (collection) {
    'objects' => const ['name', 'kind', 'set_dressing'],
    'cameras' => const ['name'],
    'tracks' => const ['target_id', 'property'],
    'motion_paths' => const ['target_id', 'kind', 'start_frame', 'end_frame'],
    'camera_moves' => const ['camera_id', 'kind', 'start_frame', 'end_frame'],
    'camera_cuts' => const ['camera_id', 'frame', 'caption'],
    _ => throw FormatException('Unknown staging collection: $collection.'),
  };
  return {
    'id': item['id'],
    for (final key in fields)
      if (item.containsKey(key)) key: item[key],
    if (collection == 'tracks') 'key_count': (item['keys'] as List).length,
  };
}

Map<String, dynamic> _stagingSummary(Map<String, dynamic>? document) {
  if (document == null) {
    return {'initialized': false};
  }
  final fps = document['fps'] as int;
  final frames = document['duration_frames'] as int;
  return {
    'initialized': true,
    'document_id': document['id'],
    'default_camera_id': document['default_camera_id'],
    'fps': fps,
    'duration_frames': frames,
    'duration_seconds': frames / fps,
    'output': document['output'],
    'has_world': document['world'] != null,
    'collection_counts': {
      for (final name in _stagingCollections)
        name: (document[name] as List).length,
    },
    for (final name in _stagingCollections)
      name: [
        for (final item in _stagingEntries(
          document,
          name,
        ).take(_defaultReadListLimit))
          _stagingItemSummary(name, item),
      ],
  };
}

Map<String, dynamic> _stagingPage(
  Map<String, dynamic> document,
  String collection,
  Map<String, dynamic> options,
) {
  final full = _fullStagingView(options);
  final offset = options.containsKey('offset')
      ? _productionCommandInteger(options, 'offset')
      : 0;
  final requested = options.containsKey('limit')
      ? _productionCommandInteger(options, 'limit')
      : _defaultReadListLimit;
  if (requested < 1) {
    throw const FormatException('limit must be a positive integer.');
  }
  final limit = requested.clamp(1, _maxReadListLimit);
  final items = _stagingEntries(document, collection);
  final entries = [
    for (final item in items.skip(offset).take(limit))
      full ? item : _stagingItemSummary(collection, item),
  ];
  final end = offset + entries.length;
  return {
    'entries': entries,
    'total': items.length,
    'limit': limit,
    if (limit != requested) 'requested_limit': requested,
    'has_more': end < items.length,
    if (end < items.length) 'next_offset': end,
  };
}

Map<String, dynamic> _stagingObject(
  Map<String, dynamic> document,
  String collection,
  Map<String, dynamic> options,
) {
  if (collection == 'world' ||
      collection == 'lighting' ||
      collection == 'light') {
    if (options.containsKey('object_id') || options.containsKey('frame')) {
      throw const FormatException(
        'World and lighting do not accept object_id or frame.',
      );
    }
    return {'value': document[collection == 'light' ? 'lighting' : collection]};
  }
  final items = _stagingEntries(document, collection);
  final id = _productionCommandText(options, 'object_id');
  if (options.containsKey('frame') && collection != 'tracks') {
    throw const FormatException('frame requires collection=tracks.');
  }
  final item = items.where((item) => item['id'] == id).firstOrNull;
  if (item == null) {
    throw const DocumentError('object_id', 'not_found');
  }
  if (!options.containsKey('frame')) {
    return item;
  }
  final frame = _productionCommandInteger(options, 'frame');
  final key = (item['keys'] as List)
      .cast<Map>()
      .where((key) => key['frame'] == frame)
      .firstOrNull;
  if (key == null) {
    throw const DocumentError('frame', 'not_found');
  }
  return {'object_id': id, ...key.cast<String, dynamic>()};
}

extension _StagingsCommands on _AiToolManagerBase {
  Future<Map<String, dynamic>> _runStagingsCommand(
    String action,
    Map<String, dynamic> options,
  ) async {
    if (contentKind != contentKindScreenplay &&
        contentKind != contentKindCanvas) {
      throw const ToolOperationException(
        'unavailable',
        'Staging commands require a screenplay or canvas work.',
      );
    }
    final allowed = switch (action) {
      'list' || 'schema' => <String>{},
      'import-texture' => {'asset_id'},
      'model-spec' => {'topic'},
      'model-list' => {'offset', 'limit'},
      'model-read' => {'model_id', 'revision'},
      'model-build' => {
        'name',
        'source',
        'model_id',
        'expected_revision',
        'preview',
      },
      'presets' => {'catalog', 'ids', 'query', 'group', 'limit', 'offset'},
      'sample' => {'staging_id', 'frames'},
      'inspect' => {'staging_id', 'checks'},
      'frames' => {'staging_id', 'frames', 'camera_mode', 'camera_id'},
      'create' => {'title', 'document'},
      'duplicate' => {'staging_id', 'title', 'expected_version'},
      'read' => {'staging_id', 'view'},
      'read-collection' => {
        'staging_id',
        'collection',
        'view',
        'offset',
        'limit',
      },
      'read-object' => {'staging_id', 'collection', 'object_id', 'frame'},
      'apply' => {'staging_id', 'edits', 'commands'},
      'write' => {'staging_id', 'document'},
      'restore' => {'staging_id', 'version'},
      'remove' || 'preview' => {'staging_id'},
      'scene-render' => {
        'source',
        'name',
        'episode_id',
        'width',
        'height',
        'fps',
        'frames',
        'samples',
        'fast',
        'transparent',
      },
      'render' => {
        'staging_id',
        'node_id',
        'expected_version',
        'kind',
        'frame',
        'camera_id',
        'resolution',
        'samples',
        'fast',
        'transparent',
      },
      'export' => {'staging_id', 'node_id', 'expected_version'},
      _ => throw _RunCommandException(
        'Unknown staging action. ${_bundledSkillCommandGuidance('stagings', contentKind: contentKind)}',
      ),
    };
    if (action == 'read' &&
        options.keys.any(const {'collection', 'object_id', 'frame'}.contains)) {
      throw const FormatException(
        'Use stagings read-collection for a list or read-object with object_id for one item.',
      );
    }
    if (allowed.contains('staging_id')) {
      options = _runIdAlias(options, 'staging_id', 'stagings_id');
      options = _runIdAlias(options, 'staging_id', 'id');
    }
    if (action == 'apply' && options.containsKey('document')) {
      throw const FormatException(
        'apply does not accept document. Use stagings write for a complete replacement.',
      );
    }
    if (action == 'apply' && options.containsKey('title')) {
      throw const FormatException(
        'apply does not accept title. Use the set_title command.',
      );
    }
    _productionCommandKeys(options, allowed);
    if (action == 'import-texture') {
      final id = _productionCommandText(options, 'asset_id');
      final host = await operationHost?.production?.call();
      if (host == null) {
        throw const ToolOperationException(
          'unavailable',
          'Texture import requires an active production session.',
        );
      }
      final workId = _work.workId;
      if (!identical(host.canvas.db, _contentService.database) ||
          host.canvas.novelId != workId) {
        throw const ToolOperationException(
          'permission_denied',
          'Texture host does not match this work.',
        );
      }
      final image = await _resolveMediaAsset(host, id, {
        'work_id': workId,
      }, kind: 'image');
      try {
        final digest = await BackgroundImageOrchestrator().importTexture(
          image.file,
        );
        return {'ok': true, 'asset_id': id, 'digest': digest};
      } on Exception catch (error) {
        throw ToolOperationException(
          'failed_precondition',
          'Cannot import texture: $error',
        );
      }
    }
    if (action.startsWith('model-')) {
      return _stagingModel(action, options);
    }
    if (action == 'scene-render') {
      return _renderBobScene(options);
    }
    if (action == 'export' || action == 'render') {
      return _exportStagingNode(options, render: action == 'render');
    }
    if (action == 'write' && !options.containsKey('document')) {
      throw const FormatException('write requires a complete document.');
    }
    if (options.containsKey('title') && options['title'] is! String ||
        options.containsKey('document') &&
            options['document'] is! Map<String, dynamic>) {
      throw const FormatException(
        'title must be a string; document must be an object.',
      );
    }
    Map<String, dynamic> summary(VideoStagingRow row) => {
      'id': row.id,
      'title': row.title,
      'version': row.version,
    };
    Map<String, dynamic> savedDocument(VideoStagingRow row) => {
      'ok': true,
      ...summary(row),
      'document_id': row.document!['id'],
      'default_camera_id': row.document!['default_camera_id'],
    };
    try {
      if (action == 'schema') {
        return {
          'ok': true,
          ...director.directorSchema(),
          'inspect': director.contactSpec,
          'commands': {
            for (final entry in directorCommandFields.entries)
              entry.key: {
                'required': entry.value.$1.split(' '),
                'optional': entry.value.$2
                    .split(' ')
                    .where((s) => s.isNotEmpty)
                    .toList(),
              },
          },
        };
      }
      if (action == 'presets') {
        final ids = options['ids'];
        final needsLibrary =
            options['catalog'] == 'assets' &&
            (options['group'] == null || options['group'] == 'local') &&
            (ids == null || (ids is List && ids.any(LocalProp.matches)));
        final presets = director.directorPresets(
          options: options,
          locationLabels: options['catalog'] == 'locations'
              ? await director.loadLocationLabels()
              : null,
          localProps: needsLibrary
              ? await DirectorPropLibrary.list()
              : const [],
        );
        if (options['catalog'] case final String catalog) {
          final entries = presets.remove(catalog);
          return {'ok': true, ...presets, 'entries': entries};
        }
        return {
          'ok': true,
          'entries': [
            for (final group in presets.entries)
              for (final item
                  in (group.value as List).cast<Map<String, dynamic>>())
                {'catalog': group.key, ...item},
          ],
        };
      }
      final service = _contentService.forNovel(_work.workId).directorScenes;
      if (action == 'list') {
        return {
          'ok': true,
          'entries': [
            for (final row in await service.list())
              {'id': row.id, 'title': row.title, 'version': row.version},
          ],
        };
      }
      if (action == 'create') {
        return savedDocument(
          await service.create(
            options['title'] as String? ?? 'Staging',
            document: options['document'] as Map<String, dynamic>?,
          ),
        );
      }
      final id = _stagingId(options);
      if (action == 'duplicate') {
        final expectedVersion = options.containsKey('expected_version')
            ? _productionCommandInteger(options, 'expected_version')
            : null;
        final duplicated = await service.duplicate(
          id,
          title: options['title'] as String?,
          expectedVersion: expectedVersion,
        );
        return {
          ...savedDocument(duplicated),
          'staging_id': duplicated.id,
          'source_staging_id': id,
        };
      }
      if (action == 'sample' || action == 'inspect') {
        final row = await service.require(id);
        if (row.document == null) {
          throw const DocumentError('document', 'not_initialized');
        }
        final frozen = DirectorDocument.fromJson(row.document!);
        return {
          'ok': true,
          'staging_id': id,
          'version': row.version,
          if (action == 'inspect')
            ...director.inspectContacts(frozen, options['checks'])
          else
            ...director.sampleDirector(frozen, options['frames']),
        };
      }
      if (action == 'frames') {
        return await _stagingFrames(
          (work: _work, stagingId: id),
          await service.freeze(id),
          options,
        );
      }
      if (action == 'read') {
        final row = await service.require(id);
        final result = {'ok': true, ...summary(row)};
        if (_fullStagingView(options)) {
          return {...result, 'document': row.document};
        }
        return {...result, ..._stagingSummary(row.document)};
      }
      if (action == 'read-collection' || action == 'read-object') {
        final row = await service.require(id);
        final document = row.document;
        if (document == null) {
          throw const DocumentError('document', 'not_initialized');
        }
        final collection = _productionCommandText(options, 'collection');
        return {
          'ok': true,
          'staging_id': id,
          'version': row.version,
          'collection': collection,
          if (action == 'read-collection')
            ..._stagingPage(document, collection, options)
          else
            ..._stagingObject(document, collection, options),
        };
      }
      if (action == 'preview') {
        try {
          final snapshot = await service.freeze(id);
          await directorPreviews((
            work: _work,
            stagingId: id,
          )).write(snapshot.document);
        } on DocumentError {
          rethrow;
        } catch (error, stack) {
          _log.error(
            '[Staging] preview failed id=$id',
            error: error,
            stackTrace: stack,
          );
          throw const ToolOperationException(
            'internal',
            'Failed to generate staging preview.',
          );
        }
        return {'ok': true, 'id': id, 'updated': true};
      }
      if (action == 'remove') {
        await service.remove(id);
        return {'ok': true, 'id': id, 'removed': true};
      }
      final turnId = _currentToolExecutionContext?.sourceTurnId;
      if (turnId == null || turnId.isEmpty) {
        throw const ToolOperationException(
          'unavailable',
          'Staging edits require an active conversation turn.',
        );
      }
      final edits = <Map<String, dynamic>>[];
      if (action == 'apply') {
        if (options.keys.every((key) => key == 'staging_id')) {
          throw const FormatException('apply requires edits or commands.');
        }
        if (options.containsKey('edits')) {
          final raw = options['edits'];
          if (raw is! List ||
              raw.isEmpty ||
              raw.any((edit) => edit is! Map<String, dynamic>)) {
            throw const FormatException(
              'edits must be a nonempty array of objects.',
            );
          }
          for (final value in raw) {
            final edit = Map<String, dynamic>.of(value as Map<String, dynamic>);
            final fields = edit['data'];
            if (fields is Map<String, dynamic> &&
                fields.containsKey('id') &&
                !edit.containsKey('frame')) {
              final nestedId = fields['id'];
              if (nestedId is! String || nestedId.trim().isEmpty) {
                throw const FormatException(
                  'data.id must be a nonempty string.',
                );
              }
              if (edit['id'] != null && edit['id'] != nestedId) {
                throw const FormatException('id and data.id must match.');
              }
              // 先提取资源身份，再生成缺省 ID；领域编辑只接收外层身份。
              edit['id'] = nestedId;
              edit['data'] = Map<String, dynamic>.of(fields)..remove('id');
            }
            if (edit['op'] == 'create' && !edit.containsKey('frame')) {
              edit['id'] ??= const Uuid().v4();
            }
            edits.add(edit);
          }
        }
      }
      final commands = <Map<String, dynamic>>[];
      if (options.containsKey('commands')) {
        final raw = options['commands'];
        if (raw is! List ||
            raw.isEmpty ||
            raw.any((v) => v is! Map<String, dynamic>)) {
          throw const FormatException(
            'commands must be a nonempty array of objects.',
          );
        }
        commands.addAll(raw.cast<Map<String, dynamic>>());
      }
      final commandResults = <Map<String, dynamic>>[];
      final saved = await service.save(
        id,
        turnId: turnId,
        document: options['document'] as Map<String, dynamic>?,
        restoreVersion: action == 'restore'
            ? _productionCommandInteger(options, 'version')
            : null,
        edits: edits,
        commands: commands,
        commandResults: commandResults,
      );
      if (action != 'apply') {
        return savedDocument(saved);
      }
      return {
        'ok': true,
        ...summary(saved),
        'command_results': commandResults,
        'edit_results': [
          for (final edit in edits)
            {
              'op': edit['op'],
              'collection': edit['collection'],
              'id': edit['id'],
              if (edit.containsKey('frame')) 'frame': edit['frame'],
            },
        ],
      };
    } on DocumentError catch (error) {
      if (error.path == 'staging' && error.reason == 'not_found') {
        throw _stagingNotFound(_stagingId(options));
      }
      throw ToolOperationException(
        error.reason == 'conflict'
            ? 'conflict'
            : error.reason == 'not_found'
            ? 'not_found'
            : 'invalid_argument',
        'Invalid staging command: ${error.path}: ${error.reason}',
      );
    } on ScreenplayServiceException catch (error) {
      return _screenplayException('stagings/$action', error);
    }
  }

  Future<Map<String, dynamic>> _stagingModel(
    String action,
    Map<String, dynamic> options,
  ) async {
    int? number(String key) => options.containsKey(key)
        ? _productionCommandInteger(options, key)
        : null;
    try {
      if (action == 'model-spec') {
        final topic = options.containsKey('topic')
            ? _productionCommandText(options, 'topic')
            : 'core';
        return {
          'ok': true,
          'engine': 'bob',
          'engine_version': BobRunner.version,
          'topic': topic,
          'spec': await const BobRunner().spec(topic),
        };
      }
      final workId = _work.workId;
      final models = ModelBuildOrchestrator(workId, _contentService.database);
      if (action == 'model-list') {
        return {
          'ok': true,
          ...await models.list(
            offset: number('offset') ?? 0,
            limit: number('limit') ?? 20,
          ),
        };
      }
      if (action == 'model-read') {
        return {
          'ok': true,
          ...await models.read(
            _productionCommandText(options, 'model_id'),
            revision: number('revision'),
          ),
        };
      }
      final source = options['source'];
      if (source is! String || source.trim().isEmpty) {
        throw const FormatException('source must be a nonempty string.');
      }
      final context = _currentToolExecutionContext;
      final session = context?.sessionId ?? sessionId;
      // 批量调用通过 JSON 桥返回数据，仅在显式请求时生成供后续查看的文件。
      final batch = context?.parentToolCallId != null;
      final preview = options.containsKey('preview')
          ? options['preview']
          : !batch && supportsImageInput;
      if (preview is! bool) {
        throw const FormatException('preview must be a boolean.');
      }
      if (preview && !batch && !supportsImageInput) {
        throw const ToolOperationException(
          'unsupported',
          'This model cannot receive preview images.',
          hint: 'Use preview=false or select a vision model.',
        );
      }
      if (preview && (session == null || session.isEmpty)) {
        throw const ToolOperationException(
          'unavailable',
          'Model previews require a conversation session.',
        );
      }
      final cancelled = Completer<void>();
      final unlink = context?.cancellationToken?.onCancel(
        () => cancelled.complete(),
      );
      try {
        final built = await models.build(
          name: _productionCommandText(options, 'name'),
          source: source,
          modelId: options.containsKey('model_id')
              ? _productionCommandText(options, 'model_id')
              : null,
          expectedRevision: number('expected_revision'),
          preview: preview,
          cancelled: cancelled.future,
        );
        final result = <String, dynamic>{'ok': true, ...built.result};
        final image = built.preview;
        if (image == null) {
          return result;
        }
        // 模型已发布，附件失败也要交还版本身份，避免 Agent 重复创建模型。
        try {
          final files = SessionFiles(novelId: workId);
          final file = await files.allocate(session!, '.png');
          await file.writeAsBytes(image, flush: true);
          final path = files.reference(file);
          return commandFileResult({
            ...result,
            'file_path': path,
            if (!batch) ...{
              'content_format': 'session_files_v1',
              'attachments': [
                {'type': 'image', 'file_path': path, 'mime_type': 'image/png'},
              ],
            },
          }, files);
        } catch (error, stack) {
          _log.error(
            '[Staging] model preview attachment failed',
            error: error.runtimeType,
            stackTrace: stack,
          );
          return {
            ...result,
            'preview_error':
                'Model saved, but could not attach preview: ${error.runtimeType}.',
          };
        }
      } finally {
        unlink?.call();
      }
    } on BobException catch (error) {
      if (error.code == 'cancelled') {
        return aiCancelledToolResultPayload();
      }
      final code = switch (error.code) {
        'bob_failed' || 'invalid_glb' => 'failed_precondition',
        'storage_error' => 'internal',
        'timeout' || 'busy' => 'resource_exhausted',
        _ => error.code,
      };
      return {
        'ok': false,
        'error_code': code,
        'error': error.message,
        'model_error': error.code,
      };
    }
  }

  Future<Map<String, dynamic>> _renderBobScene(
    Map<String, dynamic> options,
  ) async {
    final source = _productionCommandText(options, 'source');
    final name = _productionCommandText(options, 'name').trim();
    if (name.length > 60) {
      throw const FormatException('name must be at most 60 characters.');
    }
    int number(String key, int value) => options.containsKey(key)
        ? _productionCommandInteger(options, key)
        : value;
    final settings = (
      width: number('width', 1280),
      height: number('height', 720),
      fps: number('fps', 24),
      frames: number('frames', 1),
      samples: number('samples', 10),
      fast: _bobFlag(options, 'fast'),
      transparent: _bobFlag(options, 'transparent'),
    );
    try {
      BobSceneRunner.validate(source: source, settings: settings);
    } on BobException catch (error) {
      throw _bobRenderError(error);
    }
    final isCanvas = contentKind == contentKindCanvas;
    if (isCanvas && options.containsKey('episode_id')) {
      throw const FormatException('Omit episode_id for a canvas work.');
    }
    final episodeId = isCanvas
        ? ''
        : options.containsKey('episode_id')
        ? _productionCommandText(options, 'episode_id')
        : currentEpisodeId ?? '';
    if (!isCanvas && episodeId.isEmpty) {
      throw const FormatException('Provide episode_id for this screenplay.');
    }
    final build = operationHost?.production;
    final operations = operationHost?.operations;
    final context = _currentToolExecutionContext;
    if (!const BobRunner().supported ||
        build == null ||
        operations == null ||
        context == null) {
      throw const ToolOperationException(
        'unavailable',
        'Bob scene rendering requires a local desktop work session.',
      );
    }
    final canvas = (await build()).canvas;
    if (!identical(canvas.db, _contentService.database) ||
        canvas.novelId != _work.workId) {
      throw const ToolOperationException(
        'permission_denied',
        'Bob output must target the current work.',
      );
    }
    return operations.start(
      context: context,
      callId: _activeRunCallId ?? '',
      workId: canvas.novelId,
      kind: 'stagings.scene-render',
      targetPath: isCanvas
          ? '/production/canvas'
          : '/episodes/$episodeId/production/canvas',
      toolName: 'Run',
      targetLabel: name,
      background: true,
      input: options,
      verifyTarget: () async {
        try {
          await canvas.shots.requireEpisode(episodeId);
        } on StoryboardException catch (error) {
          throw ToolOperationException('failed_precondition', error.reason);
        }
      },
      execute: (operation) async {
        final task = ExportTaskOrchestrator();
        final unlink = operation.cancellation.onCancel(task.cancel);
        task.addListener(() {
          // 渲染结束后还要登记画布节点，最终状态由后台任务统一发布。
          if (task.active) {
            operation.report(progress: {'stage': task.state.name});
          }
        });
        try {
          final asset = await task.runScene(
            root: canvas.library.root,
            source: source,
            settings: settings,
            onRendered: (frames, manifest) => DirectorOutputOrchestrator().run(
              library: canvas.library,
              novelId: canvas.novelId,
              documentTitle: name,
              cameraName: null,
              frames: frames,
              manifest: manifest,
              task: task,
            ),
          );
          operation.checkCancelled();
          operation.report(
            progress: {'stage': 'add_to_canvas', 'asset_id': asset.id},
          );
          final board = await canvas.ensureCanvas(episodeId);
          operation.checkCancelled();
          final node = await canvas.addMedia(board.id, asset.id);
          return {
            'ok': true,
            'engine': 'bob',
            'engine_version': BobRunner.version,
            'kind': settings.frames == 1 ? 'still' : 'video',
            'width': settings.width,
            'height': settings.height,
            'fps': settings.fps,
            'frame_count': settings.frames,
            'samples': settings.samples,
            'fast': settings.fast,
            'transparent': settings.transparent,
            'diagnostics': task.diagnostic,
            'output': await production_nodes.outputSummary(
              canvas,
              node,
              episodeId,
            ),
          };
        } on BobException catch (error) {
          operation.checkCancelled();
          throw _bobRenderError(error);
        } on StoryboardException catch (error) {
          throw ToolOperationException('failed_precondition', error.reason);
        } on StateError catch (error) {
          operation.checkCancelled();
          throw ToolOperationException(
            task.errorCode ?? 'export_failed',
            error.message,
          );
        } finally {
          unlink();
          task.dispose();
        }
      },
    );
  }

  Future<Map<String, dynamic>> _exportStagingNode(
    Map<String, dynamic> options, {
    required bool render,
  }) async {
    if (options.containsKey('staging_id') == options.containsKey('node_id')) {
      throw const FormatException(
        'Provide exactly one of staging_id or node_id.',
      );
    }
    if (options.containsKey('kind') &&
        !const {'still', 'video'}.contains(options['kind'])) {
      throw const FormatException('kind must be still or video.');
    }
    final video = options['kind'] == 'video';
    final fast = _bobFlag(options, 'fast');
    final transparent = _bobFlag(options, 'transparent');
    if (video && transparent) {
      throw const FormatException('transparent is supported only for stills.');
    }
    if (video && options.containsKey('frame')) {
      throw const FormatException(
        'kind=video renders the whole staging. Omit frame or use kind=still.',
      );
    }
    final build = operationHost?.production;
    final operations = operationHost?.operations;
    final context = _currentToolExecutionContext;
    if (build == null || operations == null || context == null) {
      throw const ToolOperationException(
        'unavailable',
        'Staging export requires an active work session.',
      );
    }
    final host = await build();
    final canvas = host.canvas;
    final db = _contentService.database;
    final work = _work;
    if (!identical(canvas.db, db) || canvas.novelId != work.workId) {
      throw const ToolOperationException(
        'permission_denied',
        'Staging export must target the current work.',
      );
    }
    try {
      final CanvasNode node;
      final String episodeId;
      if (options.containsKey('node_id')) {
        final scope = await canvas.requireNodeScope(
          _productionCommandText(options, 'node_id'),
        );
        node = scope.node;
        episodeId = scope.episodeId;
      } else {
        final id = _stagingId(options);
        final matches = await host.canvasQueries.stagingNodes(work, id);
        if (matches.length != 1) {
          throw ToolOperationException(
            'failed_precondition',
            matches.isEmpty
                ? 'The staging has no director node on the production canvas.'
                : 'The staging is used by multiple director nodes. Pass the target node_id.',
          );
        }
        node = matches.single;
        episodeId = await canvas.episodeForCanvas(node.canvasId);
      }
      final nodeId = node.id;
      final stagingId = node.stagingId;
      if (node.type != canvasNodeTypeStaging || stagingId == null) {
        throw const ToolOperationException(
          'invalid_argument',
          'node_id must identify a director node.',
        );
      }
      final source = directorSource(work, node);
      final snapshot = await host.director.freeze(source);
      final version = snapshot.version;
      if (options.containsKey('expected_version') &&
          _productionCommandInteger(options, 'expected_version') != version) {
        throw const ToolOperationException(
          'conflict',
          'The staging version changed. Read it again before exporting.',
        );
      }
      final document = snapshot.document;
      final frame = render && !video
          ? (options.containsKey('frame')
                ? _productionCommandInteger(options, 'frame')
                : 0)
          : null;
      final camera = options.containsKey('camera_id')
          ? _productionCommandText(options, 'camera_id')
          : null;
      final BobRenderSettings? bob = render
          ? (
              fast: fast,
              transparent: transparent,
              resolution: options.containsKey('resolution')
                  ? _productionCommandText(options, 'resolution')
                  : '1080p',
              samples: options.containsKey('samples')
                  ? _productionCommandInteger(options, 'samples')
                  : 10,
            )
          : null;
      if (bob != null) {
        if ((frame != null && frame > document.durationFrames) ||
            (camera != null && document.camera(camera) == null)) {
          throw const FormatException(
            'Choose a frame within the staging and an existing camera_id.',
          );
        }
        bobRenderSize(document, bob, video: video);
        if (!const BobRunner().supported) {
          throw const ToolOperationException(
            'unavailable',
            'Bob rendering requires a local desktop.',
          );
        }
      }
      return await operations.start(
        context: context,
        callId: _activeRunCallId ?? '',
        workId: canvas.novelId,
        kind: render ? 'stagings.render' : 'stagings.export',
        targetPath: production_nodes.productionNodePath(episodeId, nodeId),
        toolName: 'Run',
        targetLabel: snapshot.document.title,
        background: true,
        input: options,
        verifyTarget: () async {
          try {
            final current = await canvas.requireNode(nodeId);
            if (current.stagingId != stagingId ||
                current.canvasId != source.canvasId) {
              throw const StoryboardException('source_missing');
            }
          } on StoryboardException catch (error) {
            throw ToolOperationException('failed_precondition', error.reason);
          }
        },
        execute: (operation) async {
          final task = ExportTaskOrchestrator();
          final unlink = operation.cancellation.onCancel(task.cancel);
          (String, int)? lastProgress;
          void report() {
            if (!task.active) {
              return;
            }
            if (operation.cancellation.isCancellationRequested &&
                !task.cancelled) {
              task.cancel();
              return;
            }
            final percent = task.total > 0
                ? 100 * task.written ~/ task.total
                : 0;
            final progress = (task.state.name, percent);
            if (lastProgress != progress) {
              lastProgress = progress;
              operation.report(
                progress: {'stage': progress.$1, 'progress': percent / 100},
              );
            }
          }

          task.addListener(report);
          try {
            final result = await host.director.render(
              source,
              snapshot,
              task,
              frame: frame,
              cameraId: camera,
              bob: bob,
            );
            operation.checkCancelled();
            operation.report(
              progress: {'stage': 'add_to_canvas', 'asset_id': result.asset.id},
            );
            final output = await host.director.addOutput(result);
            return {
              'ok': true,
              'staging_id': stagingId,
              'version': version,
              'source_node_id': nodeId,
              if (bob != null) ...{
                'engine': 'bob',
                'engine_version': BobRunner.version,
                'kind': video ? 'video' : 'still',
                if (frame != null) ...{
                  'frame': frame,
                  'camera_id': camera ?? document.cameraAt(frame),
                } else ...{
                  'camera_mode': camera == null ? 'sequence' : 'fixed',
                  'camera_id': ?camera,
                  'fps': document.fps,
                  'frame_count': document.durationFrames,
                },
                'resolution': bob.resolution,
                'samples': bob.samples,
                'fast': bob.fast,
                'transparent': bob.transparent,
              },
              'output': await production_nodes.outputSummary(
                canvas,
                output,
                episodeId,
              ),
            };
          } on StoryboardException catch (error) {
            throw ToolOperationException('failed_precondition', error.reason);
          } on BobException catch (error) {
            operation.checkCancelled();
            throw _bobRenderError(error);
          } on StateError catch (error) {
            operation.checkCancelled();
            throw ToolOperationException(
              task.errorCode ?? 'export_failed',
              error.message,
            );
          } finally {
            unlink();
            task.dispose();
          }
        },
      );
    } on DocumentError catch (error) {
      throw ToolOperationException(
        'failed_precondition',
        '${error.path}: ${error.reason}',
      );
    } on StoryboardException catch (error) {
      throw ToolOperationException('failed_precondition', error.reason);
    }
  }

  Future<Map<String, dynamic>> _stagingFrames(
    StagingRef target,
    DirectorSnapshot snapshot,
    Map<String, dynamic> options,
  ) async {
    final frozen = snapshot.document;
    final frames = director.directorFrameNumbers(frozen, options['frames']);
    final mode = options['camera_mode'] ?? 'sequence';
    final cameraId = options['camera_id'];
    if (mode == 'fixed'
        ? cameraId is! String || frozen.camera(cameraId) == null
        : mode != 'sequence' || cameraId != null) {
      throw const FormatException(
        'camera_mode must be sequence or fixed; fixed requires an existing camera_id and sequence forbids camera_id.',
      );
    }
    final session = _currentToolExecutionContext?.sessionId ?? sessionId;
    if (session == null || session.isEmpty) {
      throw const ToolOperationException(
        'unavailable',
        'Staging frames require an active conversation session.',
      );
    }
    final director.ContactSheet sheet;
    try {
      sheet = await directorPreviews(
        target,
      ).frames(frozen, frames, cameraId: cameraId as String?);
    } on DocumentError {
      rethrow;
    } catch (error, stack) {
      _log.error(
        '[Staging] frames render failed id=${target.stagingId}',
        error: error,
        stackTrace: stack,
      );
      throw const ToolOperationException(
        'internal',
        'Failed to render staging frames.',
      );
    }
    final files = SessionFiles(novelId: target.work.workId);
    final file = await files.allocate(session, '.jpg');
    await file.writeAsBytes(sheet.jpeg, flush: true);
    final path = files.reference(file);
    return commandFileResult({
      'ok': true,
      'staging_id': target.stagingId,
      'version': snapshot.version,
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
}
