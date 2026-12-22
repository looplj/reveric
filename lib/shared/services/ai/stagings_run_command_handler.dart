// 职责: 执行 Run stagings 的文档查询、原子编辑、历史恢复与画面检查。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/screenplay/staging_edit.dart
//   lib/shared/services/director/contact_sheet.dart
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
    return {'data': document[collection == 'light' ? 'lighting' : collection]};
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
    return {'object_id': id, 'data': item};
  }
  final frame = _productionCommandInteger(options, 'frame');
  final key = (item['keys'] as List)
      .cast<Map>()
      .where((key) => key['frame'] == frame)
      .firstOrNull;
  if (key == null) {
    throw const DocumentError('frame', 'not_found');
  }
  return {'object_id': id, 'frame': frame, 'data': key};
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
    if (action == 'export') {
      return _exportStagingNode(options);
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
    final service = _contentService.stagingEditService;
    final db = _contentService.database;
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
        return {
          'ok': true,
          ...director.directorPresets(
            options: options,
            locationLabels: options['catalog'] == 'locations'
                ? await director.loadLocationLabels()
                : null,
            localProps: needsLibrary
                ? await DirectorPropLibrary.list()
                : const [],
          ),
        };
      }
      if (action == 'list') {
        final rows = await (db.select(
          db.videoStagings,
        )..where((t) => t.deletedAt.equals(notDeletedSentinel))).get();
        return {'ok': true, 'entries': rows.map(summary).toList()};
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
        final row = await db.screenplayDao.getStaging(id);
        if (row == null) {
          throw _stagingNotFound(id);
        }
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
      final row = await db.screenplayDao.getStaging(id);
      if (row == null) {
        throw _stagingNotFound(id);
      }
      if (action == 'sample' || action == 'inspect') {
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
        return await _stagingFrames(row, options, service.previewRenderer);
      }
      if (action == 'read') {
        final result = {'ok': true, ...summary(row)};
        if (_fullStagingView(options)) {
          return {...result, 'document': row.document};
        }
        return {...result, ..._stagingSummary(row.document)};
      }
      if (action == 'read-collection' || action == 'read-object') {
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
        final novelId = workId;
        if (novelId == null || novelId.isEmpty) {
          throw const ToolOperationException(
            'unavailable',
            'Staging preview requires a work context.',
          );
        }
        try {
          await service.preview(id, novelId: novelId);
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
      Map<String, dynamic>? replacement =
          options['document'] as Map<String, dynamic>?;
      final edits = <Map<String, dynamic>>[];
      if (action == 'restore') {
        final version = _productionCommandInteger(options, 'version');
        final revision = await db.screenplayDao.getStagingRevision(id, version);
        if (revision == null) {
          throw const DocumentError('version', 'not_found');
        }
        replacement = revision.value;
      } else if (action == 'apply') {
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
        document: replacement,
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

  Future<Map<String, dynamic>> _exportStagingNode(
    Map<String, dynamic> options,
  ) async {
    if (options.containsKey('staging_id') == options.containsKey('node_id')) {
      throw const FormatException(
        'Provide exactly one of staging_id or node_id.',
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
      final String nodeId;
      if (options.containsKey('node_id')) {
        nodeId = _productionCommandText(options, 'node_id');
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
        nodeId = matches.single.id;
      }
      final node = await canvas.requireNode(nodeId);
      final stagingId = node.stagingId;
      if (node.type != canvasNodeTypeStaging || stagingId == null) {
        throw const ToolOperationException(
          'invalid_argument',
          'node_id must identify a director node.',
        );
      }
      final dao = db.screenplayDao;
      await VideoStagingBinding.openFor(dao, stagingId)?.flush();
      final row = await dao.getStaging(stagingId);
      if (row?.document == null) {
        throw const ToolOperationException(
          'failed_precondition',
          'The staging has no saved document.',
        );
      }
      final version = row!.version;
      if (options.containsKey('expected_version') &&
          _productionCommandInteger(options, 'expected_version') != version) {
        throw const ToolOperationException(
          'conflict',
          'The staging version changed. Read it again before exporting.',
        );
      }
      final document = DirectorDocument.fromJson(row.document!);
      final episodeId = await canvas.episodeForCanvas(node.canvasId);
      final renderer = _contentService.stagingEditService.previewRenderer;
      return await operations.start(
        context: context,
        callId: _activeRunCallId ?? '',
        workId: canvas.novelId,
        kind: 'stagings.export',
        targetPath: production_nodes.productionNodePath(episodeId, nodeId),
        toolName: 'Run',
        targetLabel: row.title,
        background: true,
        input: options,
        verifyTarget: () async {
          try {
            await canvas.requireNode(nodeId);
          } on StoryboardException catch (error) {
            throw ToolOperationException('failed_precondition', error.reason);
          }
        },
        execute: (operation) async {
          final task = ExportTaskOrchestrator();
          final unlink = operation.cancellation.onCancel(task.cancel);
          (String, int)? lastProgress;
          void report() {
            if (operation.cancellation.isCancellationRequested &&
                task.active &&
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
            final asset = await StagingExportOrchestrator().render(
              canvas: canvas,
              stagingId: stagingId,
              document: document,
              task: task,
              savedRevisionId: '$version',
              renderer: renderer(),
            );
            operation.checkCancelled();
            operation.report(
              progress: {'stage': 'add_to_canvas', 'asset_id': asset.id},
            );
            final output = await canvas.addStagingOutput(nodeId, asset.id);
            return {
              'ok': true,
              'staging_id': stagingId,
              'version': version,
              'source_node_id': nodeId,
              'output': await production_nodes.outputSummary(
                canvas,
                output,
                episodeId,
              ),
            };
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
    } on StoryboardException catch (error) {
      throw ToolOperationException('failed_precondition', error.reason);
    }
  }

  Future<Map<String, dynamic>> _stagingFrames(
    VideoStagingRow row,
    Map<String, dynamic> options,
    FrameRenderer Function() renderer,
  ) async {
    if (row.document == null) {
      throw const DocumentError('document', 'not_initialized');
    }
    final frozen = DirectorDocument.fromJson(row.document!);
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
      sheet = await director.renderContactSheet(
        frozen,
        frames,
        cameraId: cameraId as String?,
        renderer: renderer(),
      );
    } on DocumentError {
      rethrow;
    } catch (error, stack) {
      _log.error(
        '[Staging] frames render failed id=${row.id}',
        error: error,
        stackTrace: stack,
      );
      throw const ToolOperationException(
        'internal',
        'Failed to render staging frames.',
      );
    }
    final files = SessionFiles(novelId: workId);
    final file = await files.allocate(session, '.jpg');
    await file.writeAsBytes(sheet.jpeg, flush: true);
    final path = files.reference(file);
    return commandFileResult({
      'ok': true,
      'staging_id': row.id,
      'version': row.version,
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
}
