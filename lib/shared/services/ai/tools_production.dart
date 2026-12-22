// 职责: 执行制作画布、剧本制作设置、视觉风格和素材工具，保留事务与变更历史。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_production_schema.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/asset_commands.dart
part of 'tools.dart';

extension _ProductionStyleAccess on _AiToolManagerBase {
  Future<ProductionCanvasService> _productionStyleService() async {
    final build =
        _currentResourceCallContext?.productionStyleServiceBuilder ??
        productionStyleServiceBuilder;
    if (build == null) {
      throw const ToolOperationException(
        'unavailable',
        'Visual styles require a work session.',
      );
    }
    final service = await build();
    if (!identical(service.db, _contentService.database)) {
      throw const ToolPermissionException(
        'permission_denied',
        'Cross-work style access is unavailable.',
      );
    }
    return service;
  }
}

extension _ProductionTools on _AiToolManagerScreenplayMixin {
  Future<Map<String, dynamic>> _executeScreenplayStyle(
    ParsedPath parsed,
    _ResourceOperation operation,
    Map<String, dynamic> fields,
    ({String oldText, String newText, bool replaceAll})? edit,
  ) async {
    try {
      final settingsPath = _targetContentKind == contentKindCanvas
          ? 'production/settings'
          : 'screenplay';
      return await _withWorkingChangeTransaction(() async {
        final root = await _screenplayQueries.getRoot(_work);
        if (root == null) {
          return _notFound(parsed, 'screenplay');
        }
        if (operation.tool == _ResourceTool.read) {
          final data = {
            'id': root.id,
            'path': settingsPath,
            'style_id': root.styleId,
            'ratio': root.ratio,
            'resolution': root.resolution,
          };
          return parsed.hasField ? {'value': data[parsed.field]} : data;
        }
        final settings = <String, dynamic>{
          for (final key in ['ratio', 'resolution'])
            if (fields.containsKey(key)) key: fields[key],
        };
        final editsStyle = edit != null && operation.field == 'style_id';
        var next = fields.containsKey('style_id')
            ? fields['style_id'] as String?
            : root.styleId;
        var matches = 0;
        if (edit != null) {
          final replaced = AiToolManager._replaceExactText(
            switch (operation.field) {
              'ratio' => root.ratio,
              'resolution' => root.resolution,
              _ => root.styleId ?? '',
            },
            edit.oldText,
            edit.newText,
            path: parsed.displayPath,
            replaceAll: edit.replaceAll,
          );
          if (replaced.error != null) {
            return AiToolManager._replaceTextErrorResult(replaced);
          }
          if (editsStyle) {
            next = replaced.value;
          } else {
            settings[operation.field!] = replaced.value;
          }
          matches = replaced.matchCount;
        }
        if (next == 'none') {
          next = null;
        }
        ProductionSettings.validate(
          settings['ratio'] as String? ?? root.ratio,
          settings['resolution'] as String? ?? root.resolution,
        );
        if (next != null && (fields.containsKey('style_id') || editsStyle)) {
          final styles = LocalStoryboardStyleQueries(
            await _productionStyleService(),
          );
          await styles.requireStyle(_work, next);
        }
        if (next != root.styleId) {
          final change = await workingOverlayService.stageTextChange(
            resourcePath: '$settingsPath/style_id',
            resourceType: 'screenplays',
            resourceId: root.id,
            field: 'style_id',
            oldText: jsonEncode(root.styleId),
            newText: jsonEncode(next),
            expectedCurrentText: jsonEncode(root.styleId),
            source: workingChangeSourceAi,
            sourceSessionId: _resolvedScreenplaySessionId(),
            sourceTurnId: _currentToolExecutionContext?.sourceTurnId,
            toolName: operation.tool.name,
          );
          _reportWorkingChange(change);
        }
        final saved = settings.isEmpty
            ? root
            : await _screenplayCommands.updateSettings(
                _work,
                ratio: Optional.ofNullable(settings['ratio'] as String?),
                resolution: Optional.ofNullable(
                  settings['resolution'] as String?,
                ),
              );
        final updated =
            next != root.styleId ||
            saved.ratio != root.ratio ||
            saved.resolution != root.resolution;
        return {
          'ok': true,
          'id': root.id,
          'path': settingsPath,
          'style_id': next,
          'ratio': saved.ratio,
          'resolution': saved.resolution,
          'updated': updated,
          if (edit != null) ...{'edited': updated, 'match_count': matches},
        };
      });
    } on FormatException catch (error) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        error.message,
      );
    } on ToolOperationException catch (error) {
      return {'ok': false, 'error_code': error.code, 'error': error.message};
    } on StoryboardException {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        'Style is unavailable. Query Run styles for available styles.',
      );
    } on WorkingOverlayConflictException catch (error) {
      return _workingChangeConflict(error);
    }
  }

  Future<Map<String, dynamic>> _executeProductionMetadata(
    ParsedPath parsed,
  ) async {
    final build =
        _currentResourceCallContext?.production ?? operationHost?.production;
    if (build == null) {
      throw const ToolOperationException(
        'unavailable',
        'Production services are unavailable.',
      );
    }
    final host = await build();
    if (host.canvas.novelId != _work.workId ||
        !identical(host.canvas.db, _contentService.database)) {
      throw const ToolPermissionException(
        'permission_denied',
        'Cross-work media queries are unavailable.',
      );
    }
    final entries = <Map<String, dynamic>>[];
    final clipId = parsed.locator('clip_id')!;
    await host.nodeForClip(clipId);
    final tasks = await host.canvas.generationTasks.watchSource(clipId).first;
    final taskId = parsed.locator('task_id');
    for (final task in tasks) {
      if (!parsed.isResourceListing && task.id != taskId) {
        continue;
      }
      entries.add({
        ...await host.summary(task),
        'path':
            '${_targetContentKind == contentKindCanvas ? 'production/' : ''}clips/$clipId/generations/${task.id}',
        'model_id': task.modelId,
        'created_at': task.createdAt.toUtc().toIso8601String(),
        'run_id': operationHost?.operations.state.runs
            .where((run) => run.taskId == task.id && !run.terminal)
            .firstOrNull
            ?.runId,
        if (!parsed.isResourceListing) 'request': task.requestJson.toJson(),
      });
    }
    if (parsed.isResourceListing) {
      return {'type': 'listing', 'entries': entries};
    }
    final entry = entries.firstOrNull;
    if (entry == null) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.not_found,
        'Media resource not found.',
      );
    }
    return parsed.hasField ? {'value': entry[parsed.field]} : entry;
  }

  Future<Map<String, dynamic>> _executeProduction(
    ParsedPath parsed,
    _ResourceOperation operation, {
    Map<String, dynamic> fields = const {},
    ({String oldText, String newText, bool replaceAll})? edit,
  }) async {
    final db = _contentService.database;
    final shots = StoryboardService(db, contentKind: _targetContentKind);
    final work = _work;
    final content = _contentService.forNovel(work.workId);
    final queries = LocalProductionCanvasQueries(work, shots);
    final graph = LocalProductionGraphCommands(content, shots);
    final canvasWork = _targetContentKind == contentKindCanvas;
    final episodeId = canvasWork ? '' : parsed.locator('episode_id')!;
    final episode = (work: work, episodeId: episodeId);
    final base = canvasWork
        ? 'production/canvas'
        : 'episodes/$episodeId/production/canvas';
    final segment = parsed.resourceSegment;
    final tool = operation.tool;
    Map<String, dynamic> nodeData(CanvasNode node) {
      return {
        'id': node.id,
        'type': node.type,
        'ref_type': node.refType,
        'ref_id': node.refId,
        'title': node.title,
        if (node.type == canvasNodeTypeText) 'content': node.content,
        'x': node.x,
        'y': node.y,
        'width': node.width,
        'height': node.height,
        'parent_id': node.parentId,
        'panorama': PanoramaView.fromStyle(node.style)?.toJson(),
        'image_method': (node.style?['imageGeneration'] as Map?)?['method'],
        if (node.type == canvasNodeTypeGroup)
          'group': ProductionGroupLayout.fromStyle(node.style).toJson(),
        'path': '$base/nodes/${node.id}',
      };
    }

    Map<String, dynamic> edgeData(ProductionConnection edge) => {
      'id': edge.id,
      'source_node_id': edge.sourceNodeId,
      'target_node_id': edge.targetNodeId,
      'type': edge.type,
      'role': edge.role,
      'path': '$base/edges/${edge.id}',
    };
    try {
      await shots.requireEpisode(episodeId);
      if (segment == 'production') {
        final data = <String, dynamic>{
          'id': canvasWork ? (await shots.requireSettings()).id : episodeId,
          'path': canvasWork ? 'production' : 'episodes/$episodeId/production',
          if (canvasWork) 'settings_path': 'production/settings',
          if (canvasWork) 'clips_path': 'production/clips',
          'canvas_path': base,
        };
        return parsed.hasField ? {'value': data[parsed.field]} : data;
      }
      if (tool == _ResourceTool.read) {
        final canvas = canvasWork
            ? await graph.ensureCanvas(episode)
            : await queries.forEpisode(episode);
        if (canvas == null) {
          return _resourceError(
            parsed.displayPath,
            ToolErrorCode.not_found,
            'Production canvas has not been created. Use Create on this canvas path.',
          );
        }
        final snapshot = await queries.snapshot((
          work: work,
          canvasId: canvas.id,
        ));
        final nodes = snapshot.nodes;
        final edges = snapshot.edges;
        if (segment == 'canvas') {
          final data = {
            'id': canvas.id,
            'path': base,
            if (!canvasWork) 'episode_id': episodeId,
            'nodes': nodes.map(nodeData).toList(),
            'edges': edges.map(edgeData).toList(),
          };
          return parsed.hasField ? {'value': data[parsed.field]} : data;
        }
        final values = segment == 'nodes'
            ? nodes.map(nodeData).toList()
            : edges.map(edgeData).toList();
        if (parsed.isResourceListing) {
          return {'type': 'listing', 'entries': values};
        }
        final id = parsed.locator(segment == 'nodes' ? 'node_id' : 'edge_id');
        final value = values.where((v) => v['id'] == id).firstOrNull;
        if (value == null) {
          throw const StoryboardException('source_missing');
        }
        return parsed.hasField
            ? {'value': parsed.field == 'data' ? value : value[parsed.field]}
            : value;
      }
      final newNodeType = segment == 'nodes' && tool == _ResourceTool.create
          ? fields['type']
          : null;
      if (newNodeType != null &&
          newNodeType != canvasNodeTypeText &&
          fields.containsKey('content')) {
        throw const StoryboardException('invalid_config');
      }
      ({ProductionCanvasService canvas, String assetId})? media;
      if (newNodeType == canvasNodeTypeMedia) {
        final assetId = fields['asset_id'] as String?;
        final path = fields['path'] as String?;
        if ((assetId == null) == (path == null) ||
            fields['ref_id'] != null ||
            fields['ref_type'] != null) {
          throw const StoryboardException('invalid_reference');
        }
        final build =
            _currentResourceCallContext?.production ??
            operationHost?.production;
        if (build == null) {
          throw const ToolOperationException(
            'unavailable',
            'Production services are unavailable.',
          );
        }
        final host = await build();
        if (!identical(host.canvas.db, db) ||
            host.canvas.novelId != work.workId) {
          throw const ToolPermissionException(
            'permission_denied',
            'Cross-work media writes are unavailable.',
          );
        }
        // 文件审批期间允许其他操作继续写入作品库。
        Future<String> importMedia(String path) async {
          if (_currentResourceCallContext?.production != null) {
            return (await host.permanentAsset(
              path,
              allowAbsolutePath: true,
            )).id;
          }
          return (await host.importPath(
            path,
            _currentToolExecutionContext ??
                (throw const ToolOperationException(
                  'unavailable',
                  'Media import requires a chat session.',
                )),
            operationHost?.operations ??
                (throw const ToolOperationException(
                  'unavailable',
                  'Media import requires session operations.',
                )),
            _activeRunCallId ?? '',
          )).id;
        }

        media = (
          canvas: host.canvas,
          assetId: assetId ?? await importMedia(path!),
        );
      }
      return await shots.write('AI_PRODUCTION', episodeId, () async {
        final canvas = await graph.ensureCanvas(episode);
        final target = (work: work, canvasId: canvas.id);
        Future<CanvasNode> requireNode(String id) async =>
            await queries.node(target, id) ??
            (throw const StoryboardException('source_missing'));

        // Mutation results leave out text the caller just wrote.
        Future<Map<String, dynamic>> nodeSummary(String id) async =>
            nodeData(await requireNode(id))..remove('content');

        Optional<double> coordinate(Object? value) {
          if (value == null) {
            return const Optional.absent();
          }
          if (value is! num || !value.isFinite) {
            throw const StoryboardException('invalid_config');
          }
          return Optional.present(value.toDouble());
        }

        Future<void> position(String id, Map values) => graph.updateNode(
          target,
          id,
          x: coordinate(values['x']),
          y: coordinate(values['y']),
        );

        if (segment == 'canvas') {
          final positions = fields['positions'] as List? ?? const [];
          final ids = <String>{};
          for (final item in positions) {
            if (item is! Map ||
                item['id'] is! String ||
                !ids.add(item['id'] as String)) {
              throw const StoryboardException('invalid_config');
            }
            await position(item['id'] as String, item);
          }
          final types = (fields['remove_types'] as List? ?? const [])
              .cast<String>()
              .toSet();
          if (types.isNotEmpty) {
            for (final node in (await queries.snapshot(target)).nodes) {
              if (types.contains(node.type)) {
                await graph.removeNode(target, node.id);
              }
            }
          }
          return {'ok': true, 'updated': true, 'id': canvas.id, 'path': base};
        }
        if (segment != 'nodes') {
          throw const StoryboardException('invalid_config');
        }
        if (tool == _ResourceTool.create) {
          final type = newNodeType;
          String? refId = fields['ref_id'] as String?;
          final expectedRefType = {'video', 'image', 'audio'}.contains(type)
              ? canvasNodeRefTypeProductionClip
              : canvasNodeRefTypeStaging;
          if (fields['ref_type'] != null &&
              fields['ref_type'] != expectedRefType) {
            throw const StoryboardException('invalid_reference');
          }
          CanvasNode node;
          if ({'video', 'image', 'audio'}.contains(type)) {
            if (refId == null) {
              final clip =
                  await LocalStoryboardCommands(
                    content,
                    shots,
                    workingOverlayService,
                  ).create(
                    work,
                    episode: episode,
                    kind: type as String,
                    changes: ClipChanges(
                      title: Optional.present(fields['title'] as String? ?? ''),
                      durationMs: type == 'video'
                          ? const Optional.present(
                              ProductionCanvasService.defaultDurationMs,
                            )
                          : const Optional.absent(),
                    ),
                    origin: ShotEditOrigin.agent(
                      sessionId: _resolvedScreenplaySessionId(),
                      tool: 'Create',
                      turnId: _currentToolExecutionContext?.sourceTurnId,
                    ),
                  );
              refId = clip.id;
            }
            node = await graph.attachClip(episode, refId, type as String);
          } else if (type == canvasNodeTypeMedia) {
            node = await LocalProductionCanvasCommands(
              media!.canvas,
              target,
            ).addMedia(media.assetId);
          } else if (type == canvasNodeTypeText ||
              type == canvasNodeTypeEditing) {
            if (refId != null || fields['ref_type'] != null) {
              throw const StoryboardException('invalid_reference');
            }
            final commands = LocalProductionCanvasCommands(
              await _productionStyleService(),
              target,
            );
            node = type == canvasNodeTypeText
                ? await commands.addText(
                    title: fields['title'] as String? ?? '',
                    content: fields['content'] as String? ?? '',
                  )
                : await commands.addEditing(fields['title'] as String? ?? '');
          } else if (type == canvasNodeTypeStaging) {
            final stagings = _contentService.stagingEditService;
            final staging = refId == null
                ? await stagings.create(fields['title'] as String? ?? 'Staging')
                : await stagings.require(refId);
            node = await graph.attachStaging(target, staging.id);
          } else {
            throw const StoryboardException('invalid_config');
          }
          await position(node.id, fields);
          return {'ok': true, 'created': true, ...await nodeSummary(node.id)};
        }
        final node = await requireNode(parsed.locator('node_id')!);
        if (edit != null) {
          if (node.type != canvasNodeTypeText || operation.field != 'content') {
            throw const StoryboardException('invalid_config');
          }
          final replaced = AiToolManager._replaceExactText(
            node.content,
            edit.oldText,
            edit.newText,
            path: parsed.displayPath,
            replaceAll: edit.replaceAll,
          );
          if (replaced.error != null) {
            return AiToolManager._replaceTextErrorResult(replaced);
          }
          if (replaced.changed) {
            await LocalProductionCanvasCommands(
              await _productionStyleService(),
              target,
            ).editText(node.id, content: Optional.present(replaced.value!));
          }
          return {
            'ok': true,
            'updated': replaced.changed,
            'edited': replaced.changed,
            'match_count': replaced.matchCount,
            ...await nodeSummary(node.id),
          };
        }
        if (tool == _ResourceTool.remove) {
          await graph.removeNode(target, node.id);
          return {
            'ok': true,
            'removed': true,
            'path': '$base/nodes/${node.id}',
          };
        }
        if (fields.containsKey('content')) {
          if (node.type != canvasNodeTypeText) {
            throw const StoryboardException('invalid_config');
          }
          await LocalProductionCanvasCommands(
            await _productionStyleService(),
            target,
          ).editText(
            node.id,
            content: Optional.present(fields['content'] as String),
          );
        }
        await graph.updateNode(
          target,
          node.id,
          x: coordinate(fields['x']),
          y: coordinate(fields['y']),
          title: Optional.ofNullable(fields['title'] as String?),
        );
        return {'ok': true, 'updated': true, ...await nodeSummary(node.id)};
      });
    } on ToolOperationException catch (error) {
      return {'ok': false, 'error_code': error.code, 'error': error.message};
    } on StoryboardException catch (error) {
      return _resourceError(
        parsed.displayPath,
        error.code == 'source_missing'
            ? ToolErrorCode.not_found
            : ToolErrorCode.invalid_argument,
        'Invalid production canvas operation: ${error.reason}',
      );
    } on DocumentError catch (error) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        'Invalid staging reference: ${error.reason}',
      );
    }
  }
}

const _assetsHelp =
    'assets list: optional type, search (name substring), offset (zero-based, '
    'default 0) and limit (default $_defaultReadListLimit, maximum $_maxReadListLimit). '
    'Returns entries, total, limit and has_more. If has_more, pass next_offset '
    'as offset with the same filters. '
    'assets read: id required. Returns id, name, type, file_path, specifications and certifications. '
    'assets resolve-path: asset_id required. Returns absolute_path for an existing local asset file. '
    'read and resolve-path accept an optional work_id to scope the lookup. '
    'Inspect other works by asset ID. Share a private asset before referencing it in another work. '
    'assets share: id required. Makes an asset in a work\'s asset library '
    'available to all works, keeping its id and references. '
    'assets certify: id and provider_id required; image assets only. '
    'Registers the asset into the provider\'s private asset library; '
    'the provider must have asset_certification=true. '
    'Returns status processing; assets read returns certifications '
    '(processing, active, or failed with error_code). '
    'Video generation on that provider then references the certified asset '
    'instead of uploading the file. '
    'assets transcribe: id, provider_id, and model_id required; audio or video. '
    'Returns a run_id and delivers a transcript JSON file. '
    'assets separate-audio: id required; video with an audio track. Returns a run_id '
    'and delivers an independent M4A asset. '
    'list accepts an optional work_id from Read /works and lists assets from '
    'that work plus shared assets (including built-in voices with '
    'source="bundled" and shared=true, ready to reference directly by id). '
    'The default is the current work. '
    'Queries include assets whether or not they are in the asset library. '
    'in_library is true only for assets the user added to the asset library; '
    'pickers in the app list only those, while references by asset id work either way.';

extension _AssetCommands on _AiToolManagerBase {
  Future<Map<String, dynamic>> _runAssetsCommand(
    String action,
    Map<String, dynamic> options,
  ) async {
    final novelQuery =
        contentKind == contentKindNovel &&
        operationHost?.externalAssetAccess == true &&
        const {'list', 'read'}.contains(action);
    if (!novelQuery &&
        contentKind != contentKindScreenplay &&
        contentKind != contentKindCanvas) {
      throw const ToolOperationException(
        'unavailable',
        'This asset action requires a screenplay or canvas work.',
      );
    }
    if (!{
      'list',
      'read',
      'resolve-path',
      'certify',
      'share',
      'transcribe',
      'separate-audio',
    }.contains(action)) {
      throw const FormatException(
        'Unknown assets action. Use Run help assets.',
      );
    }
    _productionCommandKeys(options, switch (action) {
      'list' => {'type', 'search', 'work_id', 'offset', 'limit'},
      'read' => {'id', 'work_id'},
      'resolve-path' => {'asset_id', 'work_id'},
      'certify' => {'id', 'provider_id'},
      'transcribe' => {'id', 'provider_id', 'model_id'},
      _ => {'id'},
    });
    final id = switch (action) {
      'list' => null,
      'resolve-path' => _productionCommandText(options, 'asset_id'),
      _ => _productionCommandText(options, 'id'),
    };
    for (final key in ['type', 'search']) {
      if (options.containsKey(key) && options[key] is! String) {
        throw FormatException('$key must be a string.');
      }
    }
    final build = operationHost?.production;
    if (build == null) {
      throw const ToolOperationException(
        'unavailable',
        'Asset queries require an active work session.',
      );
    }
    final host = await build();
    if (!identical(host.canvas.db, _contentService.database)) {
      throw const ToolOperationException(
        'permission_denied',
        'The asset host does not match the active work session.',
      );
    }
    if (action == 'share') {
      return _shareAsset(host, id!);
    }
    if (action == 'resolve-path') {
      final source = await _resolveMediaAsset(host, id!, options);
      return {'ok': true, 'asset_id': id, 'absolute_path': source.file.path};
    }
    if (action == 'transcribe' || action == 'separate-audio') {
      final manager = operationHost?.operations;
      final context = _currentToolExecutionContext;
      if (manager == null || context == null || id == null) {
        throw const ToolOperationException(
          'unavailable',
          'Asset processing requires an active work session.',
        );
      }
      final callId = _activeRunCallId ?? '';
      return action == 'transcribe'
          ? host.transcribe(
              id,
              context,
              manager,
              callId,
              nodeScope: false,
              options: options,
            )
          : host.separateAudioAsset(id, context, manager, callId);
    }
    if (action == 'list') {
      final owner = await _assetReadScope(host, options);
      final workAssets = host.workAssets(owner ?? host.canvas.novelId);
      final offset = int.tryParse('${options['offset'] ?? 0}');
      final requestedLimit = int.tryParse(
        '${options['limit'] ?? _defaultReadListLimit}',
      );
      if (offset == null || offset < 0) {
        throw const FormatException('offset must be an integer >= 0.');
      }
      if (requestedLimit == null || requestedLimit < 1) {
        throw const FormatException('limit must be an integer >= 1.');
      }
      final limit = requestedLimit.clamp(1, _maxReadListLimit);
      final page = await workAssets.page(
        type: options['type'] as String?,
        search: options['search'] as String?,
        offset: offset,
        limit: limit,
      );
      final end = offset + page.rows.length;
      return {
        'ok': true,
        'entries': await _assetEntries(host, page.rows),
        'total': page.total,
        'limit': limit,
        if (requestedLimit != limit) 'requested_limit': requestedLimit,
        'has_more': end < page.total,
        if (end < page.total) 'next_offset': end,
      };
    }
    if (action == 'certify') {
      final asset = await host.workAssets(host.canvas.novelId).get(id!);
      if (asset == null) {
        throw const ToolOperationException(
          'not_found',
          'Asset not found in this work.',
        );
      }
      return _certifyAsset(
        host,
        asset,
        _productionCommandText(options, 'provider_id'),
      );
    }
    final asset = await _readAsset(host, id!, options);
    return {
      'ok': true,
      ...(await _assetEntries(host, [asset])).single,
    };
  }

  Future<String?> _assetReadScope(
    ProductionToolHost host,
    Map<String, dynamic> options,
  ) async {
    final current = host.canvas.novelId;
    final requested = options.containsKey('work_id')
        ? _productionCommandText(options, 'work_id').trim()
        : null;
    // 外部 MCP 已通过顶层 work_id 取得作品租约，不允许 options 改换作品。
    if (operationHost?.externalAssetAccess == true) {
      if (requested != null && requested != current) {
        throw const ToolPermissionException(
          'permission_denied',
          'Use the source work as the top-level work_id.',
        );
      }
      return current;
    }
    if (requested != null &&
        requested != current &&
        await host.workQueries.getWork(localWorkRef(requested)) == null) {
      throw ToolOperationException(
        'not_found',
        'Work not found: $requested.',
        hint: 'Use Read /works to find the source work_id.',
      );
    }
    return requested;
  }

  Future<AssetRow> _readAsset(
    ProductionToolHost host,
    String id,
    Map<String, dynamic> options,
  ) async {
    final scope = await _assetReadScope(host, options);
    final asset = scope == null
        ? await host.assetQueries.getById(localAssetRef(id))
        : await host.workAssets(scope).get(id);
    final owner = asset?.novelId;
    // 未指定作品时按全局唯一素材 ID 查找，仍需排除已移入回收站的来源作品。
    final unavailable =
        scope == null &&
        owner != null &&
        owner != host.canvas.novelId &&
        await host.workQueries.getWork(localWorkRef(owner)) == null;
    if (asset == null || unavailable) {
      throw const ToolOperationException(
        'not_found',
        'Asset not found in the requested scope.',
        hint:
            'Use Run assets list with the source work_id to check the asset id.',
      );
    }
    return asset;
  }

  Future<List<Map<String, dynamic>>> _assetEntries(
    ProductionToolHost host,
    List<AssetRow> assets,
  ) async {
    if (assets.isEmpty) {
      return const [];
    }
    final certifications = <String, List<Map<String, dynamic>>>{};
    for (final row in await host.assetQueries.watchCertifications([
      for (final asset in assets) asset.id,
    ]).first) {
      (certifications[row.assetId] ??= []).add({
        'provider_id': row.providerId,
        'status': row.status.name,
        if (row.errorCode != null) 'error_code': row.errorCode,
      });
    }
    final files = SessionFiles(
      root: host.canvas.library.root.path,
      novelId: host.canvas.novelId,
    );
    return [
      for (final asset in assets)
        {
          'id': asset.id,
          'name': asset.name,
          'type': asset.type,
          'source': asset.source,
          'shared': asset.novelId == null,
          'in_library': asset.inLibrary,
          'file_path': commandFileResult({
            'file_path': asset.path,
          }, files)['file_path'],
          'specifications': {
            'mime_type': asset.mimeType,
            'width': asset.width,
            'height': asset.height,
            'duration_ms': asset.durationMs,
            'bytes': asset.bytes,
          },
          'certifications': certifications[asset.id] ?? const [],
        },
    ];
  }

  Future<({AssetRow asset, File file})> _resolveMediaAsset(
    ProductionToolHost host,
    String id,
    Map<String, dynamic> options, {
    String? kind,
  }) async {
    final asset = await _readAsset(host, id, options);
    if (asset.path == null) {
      throw const ToolOperationException(
        'not_found',
        'The asset has no local file.',
      );
    }
    if (kind != null &&
        asset.type != kind &&
        !(kind == 'audio' && asset.type == 'video')) {
      throw FormatException('This command requires a $kind asset.');
    }
    final library = host.canvas.library;
    final File file;
    try {
      file = File(library.resolve(asset)).absolute;
    } on MediaException {
      throw const ToolOperationException(
        'failed_precondition',
        'The asset has an invalid stored file path.',
      );
    }
    final shared = RevericPaths.fileWorkspaceDirectory(null);
    final workspace = RevericPaths.fileWorkspaceDirectory(asset.novelId);
    if (!p.isWithin(p.join(library.root.absolute.path, workspace), file.path) &&
        !p.isWithin(p.join(library.root.absolute.path, shared), file.path)) {
      throw const ToolPermissionException(
        'permission_denied',
        'The asset file is outside its registered work directory.',
      );
    }
    await RevericPaths.requireNoLinks(library.root, file.path);
    if (!await file.exists()) {
      throw const ToolOperationException(
        'not_found',
        'The asset file does not exist.',
      );
    }
    return (asset: asset, file: file);
  }

  Future<Map<String, dynamic>> _shareAsset(
    ProductionToolHost host,
    String id,
  ) async {
    final asset = await host.assetQueries.getById(localAssetRef(id));
    if (asset == null ||
        (operationHost?.externalAssetAccess == true &&
            asset.novelId != null &&
            asset.novelId != host.canvas.novelId)) {
      throw const ToolOperationException('not_found', 'Asset not found.');
    }
    final canvas = host.canvas;
    try {
      final shared = await host.assetCommands.shareForHost(
        localAssetRef(asset.id),
        owner: localWorkRef(asset.novelId ?? canvas.novelId),
      );
      return {
        'ok': true,
        'id': shared.id,
        'name': shared.name,
        'shared': true,
        'file_path': shared.path,
      };
    } on MediaException catch (error) {
      throw ToolOperationException(
        'failed_precondition',
        'Sharing requires an asset in the asset library with a valid local '
            'media file. ${error.message ?? error.reason.name}',
      );
    } on FileSystemException catch (error) {
      throw ToolOperationException(
        'failed_precondition',
        'Could not move the asset file to shared storage: $error',
      );
    }
  }

  Future<Map<String, dynamic>> _certifyAsset(
    ProductionToolHost host,
    AssetRow asset,
    String providerId,
  ) async {
    final service = host.assets;
    if (service == null) {
      throw const ToolOperationException(
        'unavailable',
        'Asset certification is unavailable in this session.',
      );
    }
    if (asset.type != 'image' || asset.path == null) {
      throw const FormatException(
        'assets certify requires an image asset with a file.',
      );
    }
    final media = await host.canvas.requireFile(asset.path!, type: 'image');
    try {
      await service.certify(
        assetId: asset.id,
        providerId: providerId,
        file: File(host.canvas.library.resolvePath(media.path)),
        mimeType: media.mimeType,
        name: asset.name,
      );
    } on ProviderAssetException catch (error) {
      throw ToolOperationException(
        error.code,
        error.message.isEmpty
            ? 'Asset certification failed: ${error.code}.'
            : error.message,
      );
    }
    return {
      'ok': true,
      'id': asset.id,
      'provider_id': providerId,
      'status': ProviderAssetStatus.processing.name,
    };
  }
}
