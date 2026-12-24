// 职责: 执行制片片段根集合的静态资源工具读写。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/storyboard/queries.dart
//   lib/shared/services/storyboard/commands.dart
//   lib/shared/services/storyboard/edit_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md
//   .agents/rules/tools_path.md
part of 'tools.dart';

extension _StoryboardTools on _AiToolManagerScreenplayMixin {
  Future<Map<String, dynamic>> _executeStoryboard(
    ParsedPath parsed,
    _ResourceOperation operation, {
    Map<String, dynamic> fields = const {},
    ({String oldText, String newText, bool replaceAll})? edit,
  }) async {
    final service = StoryboardService(
      _contentService.database,
      contentKind: _targetContentKind,
    );
    final work = _work;
    final queries = LocalStoryboardQueries(work, service);
    late final commands = LocalStoryboardCommands(
      _contentService.forNovel(work.workId),
      service,
      workingOverlayService,
    );
    ProductionClipRef clipRef(String id) => (work: work, clipId: id);
    final canvasWork = _targetContentKind == contentKindCanvas;
    try {
      Map<String, dynamic> data(ProductionClipRow row) => {
        'id': row.id,
        'path': '${canvasWork ? 'production/' : ''}clips/${row.id}',
        for (final entry in service.snapshot(row).entries)
          if (!canvasWork ||
              !const {
                'episode_id',
                'scene_id',
                'sort_order',
                'location_id',
                'item_id',
              }.contains(entry.key))
            entry.key: entry.value,
        if (!canvasWork) 'is_storyboard': row.sceneId != null,
        'adopted_asset_id': row.adoptedAssetId,
      };

      // Mutations name what changed instead of echoing the written record;
      // short placement fields always return because the service may derive
      // them, other values return only when stored differently from the request.
      const placement = {
        'kind',
        'episode_id',
        'scene_id',
        'sort_order',
        'is_storyboard',
      };
      Map<String, dynamic> changeSummary(
        ProductionClipRow row,
        String change,
        Map<String, dynamic> requested, {
        int? matchCount,
      }) {
        final stored = data(row);
        final adjusted = {
          for (final entry in requested.entries)
            if (entry.key != 'prompt' &&
                entry.key != 'inputs' &&
                !placement.contains(entry.key) &&
                stored.containsKey(entry.key) &&
                !const DeepCollectionEquality().equals(
                  stored[entry.key],
                  entry.value,
                ))
              entry.key: stored[entry.key],
        };
        return {
          'ok': true,
          change: true,
          'id': row.id,
          'path': stored['path'],
          for (final key in placement)
            if (stored.containsKey(key)) key: stored[key],
          'fields': requested.keys.toList(),
          'match_count': ?matchCount,
          if (adjusted.isNotEmpty) 'adjusted': adjusted,
          if (requested.containsKey('inputs'))
            'input_ids': [for (final input in row.inputs) input.id],
        };
      }

      if (operation.tool == _ResourceTool.read && parsed._resource!.listing) {
        final sceneId = parsed.queryParameters['scene_id'];
        final episodeId = parsed.queryParameters['episode_id'];
        final rows = <ProductionClipRow>[];
        if (canvasWork) {
          rows.addAll(await queries.episodeClips(_episodeRef('')));
        } else if (sceneId != null) {
          rows.addAll(
            await queries.sceneShots(_sceneRef(sceneId), episodeId: episodeId),
          );
        } else if (episodeId != null) {
          rows.addAll(await queries.episodeClips(_episodeRef(episodeId)));
        } else {
          final root = await _screenplayQueries.getRoot(_work);
          if (root == null) {
            throw const StoryboardException('source_missing');
          }
          for (final episode
              in await _screenplayQueries.getEpisodesOfScreenplay(
                _screenplayRef(root.id),
              )) {
            rows.addAll(await queries.episodeClips(_episodeRef(episode.id)));
          }
        }
        final filtered = _applyListingFilters(
          {
            'type': 'listing',
            'entries': [for (final row in rows) data(row)],
          },
          {
            for (final entry in parsed.queryParameters.entries)
              if (entry.key != 'view') entry.key: entry.value,
          },
        );
        if (parsed.queryParameters['view'] != 'summary') {
          return filtered;
        }
        return {
          ...filtered,
          'entries': [
            for (final entry
                in (filtered['entries'] as List).cast<Map<String, dynamic>>())
              Map<String, dynamic>.from(entry)..remove('prompt'),
          ],
        };
      }
      final origin = operation.tool == _ResourceTool.read
          ? const ShotEditOrigin.manual()
          : ShotEditOrigin.agent(
              sessionId: _resolvedScreenplaySessionId(),
              turnId: _currentToolExecutionContext?.sourceTurnId,
              tool: operation.tool.name,
            );
      Optional<T> field<T>(Map<String, dynamic> values, String key) =>
          values.containsKey(key)
          ? Optional.present(values[key] as T)
          : const Optional.absent();
      ClipChanges changes(Map<String, dynamic> values) => ClipChanges(
        title: field(values, 'title'),
        prompt: field(values, 'prompt'),
        styleSelection: field(values, 'style_selection'),
        providerId: field(values, 'provider_id'),
        modelId: field(values, 'model_id'),
        referenceMode: field(values, 'reference_mode'),
        durationMs: field(values, 'duration_ms'),
        generateAudio: field(values, 'generate_audio'),
        ratio: field(values, 'ratio'),
        resolution: field(values, 'resolution'),
      );

      Future<void> validateStyle(String kind) async {
        if (!fields.containsKey('style_selection')) {
          return;
        }
        if (kind != 'image' && kind != 'video') {
          throw const FormatException(
            'Visual styles require an image or video clip.',
          );
        }
        final choice = ProductionStyleChoice.fromStored(
          fields['style_selection'] as String?,
        );
        if (choice case PresetProductionStyle() || CustomProductionStyle()) {
          final styles = LocalStoryboardStyleQueries(
            await _productionStyleService(),
          );
          await styles.requireStyle(work, choice.stored!);
        }
      }

      Future<ProductionToolHost> productionHost() async {
        final build =
            _currentResourceCallContext?.production ??
            operationHost?.production;
        if (build == null) {
          throw const ToolOperationException(
            'unavailable',
            'Production media services are unavailable.',
          );
        }
        final host = await build();
        if (host.canvas.novelId != work.workId ||
            !identical(host.canvas.db, service.database)) {
          throw const ToolPermissionException(
            'permission_denied',
            'Cross-work production editing is unavailable.',
          );
        }
        return host;
      }

      if (operation.tool == _ResourceTool.create) {
        await validateStyle(fields['kind'] as String? ?? 'video');
        final sceneId = fields['scene_id'] as String?;
        final episodeId = canvasWork ? '' : fields['episode_id'] as String?;
        if (sceneId == null && episodeId == null) {
          throw const StoryboardException('invalid_config');
        }
        final values = Map<String, dynamic>.from(fields)..remove('scene_id');
        // 只有图片片段绑定主体，音视频的参考素材通过 inputs 传入。
        if (values['kind'] != 'image') {
          values
            ..remove('location_id')
            ..remove('character_id')
            ..remove('item_id');
        }
        final inputs = ((values.remove('inputs') as List?) ?? const [])
            .map(
              (value) => ProductionInput.fromJson(
                Map<String, dynamic>.from(value as Map),
              ),
            )
            .toList();
        if (inputs.isNotEmpty) {
          final host = await productionHost();
          final row = await host.canvas
              .inputCommands(workingOverlayService)
              .createClipWithInputs(
                sceneId: sceneId,
                episodeId: episodeId,
                values: values,
                inputs: inputs,
                origin: origin,
              );
          return changeSummary(row, 'created', fields);
        }
        final row = await commands.create(
          work,
          scene: sceneId == null ? null : _sceneRef(sceneId),
          episode: episodeId == null ? null : _episodeRef(episodeId),
          kind: values['kind'] as String? ?? 'video',
          characterId: values['character_id'] as String?,
          locationId: values['location_id'] as String?,
          itemId: values['item_id'] as String?,
          changes: changes(values),
          origin: origin,
        );
        return changeSummary(row, 'created', fields);
      }
      final target = clipRef(parsed.locator('clip_id')!);
      final row = await queries.getClip(target);
      if (row == null) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.not_found,
          'Clip not found.',
        );
      }
      if (operation.tool == _ResourceTool.read) {
        final detail = {
          ...data(row),
          'inputs': [for (final input in row.inputs) input.toJson()],
        };
        return parsed.hasField ? {'value': detail[parsed.field]} : detail;
      }
      await validateStyle(row.kind);
      final changed = operation.tool == _ResourceTool.edit
          ? 'edited'
          : 'updated';
      final values = Map<String, dynamic>.from(fields);
      int? matchCount;
      if (edit != null) {
        final current = service.snapshot(row)[parsed.field] as String;
        matchCount = edit.oldText.isEmpty
            ? 0
            : edit.oldText.allMatches(current).length;
        if (edit.oldText.isEmpty || matchCount == 0) {
          return _resourceError(
            parsed.displayPath,
            ToolErrorCode.invalid_argument,
            edit.oldText.isEmpty
                ? 'old_text must not be empty.'
                : 'old_text was not found in ${parsed.field}; read the field again.',
          );
        }
        if (!edit.replaceAll && matchCount != 1) {
          return _resourceError(
            parsed.displayPath,
            ToolErrorCode.invalid_argument,
            'old_text matches $matchCount times in ${parsed.field}; include more surrounding text or set all=true.',
          );
        }
        values[parsed.field!] = edit.replaceAll
            ? current.replaceAll(edit.oldText, edit.newText)
            : current.replaceFirst(edit.oldText, edit.newText);
      }
      if (values.containsKey('prompt') && !values.containsKey('inputs')) {
        final prompt = StoryboardPrompt.parse(values['prompt'] as String);
        prompt.requireValidReferences(row.inputs.map((input) => input.id));
        if (prompt.references.isNotEmpty) {
          final host = await productionHost();
          final referencedIds = prompt.references
              .map((ref) => ref.inputId)
              .toSet();
          await host.canvas
              .inputCommands(workingOverlayService)
              .validate(
                host.canvas.inputTarget(await host.nodeForClip(row.id)),
                values: {...service.snapshot(row), ...values},
                inputs: row.inputs
                    .where((input) => referencedIds.contains(input.id))
                    .toList(),
                origin: origin,
              );
        }
      }
      Future<ProductionClipRow> update() {
        final sceneId = values['scene_id'] as String?;
        return commands.update(
          target,
          changes: changes(values),
          scene: values.containsKey('scene_id')
              ? Optional.present(sceneId == null ? null : _sceneRef(sceneId))
              : const Optional.absent(),
          sortOrder: field(values, 'sort_order'),
          origin: origin,
        );
      }

      if (values.containsKey('inputs') ||
          values.containsKey('adopted_asset_id')) {
        final host = await productionHost();
        final node = await host.nodeForClip(row.id);
        return await _withWorkingChangeTransaction(() async {
          if (values.containsKey('inputs')) {
            final inputs = <ProductionInput>[];
            for (final value in values.remove('inputs') as List) {
              inputs.add(
                ProductionInput.fromJson(
                  Map<String, dynamic>.from(value as Map),
                ),
              );
            }
            final selected = values.remove('adopted_asset_id');
            final hasSelected = fields.containsKey('adopted_asset_id');
            await host.canvas
                .inputCommands(workingOverlayService)
                .saveDraft(
                  host.canvas.inputTarget(node),
                  values: values,
                  inputs: inputs,
                  origin: origin,
                );
            if (hasSelected) {
              await host.adopt(row.id, selected as String?);
            }
          } else {
            final selected = values.remove('adopted_asset_id') as String?;
            if (values.isNotEmpty) {
              await update();
            }
            await host.adopt(row.id, selected);
          }
          final current = (await queries.getClip(target))!;
          return changeSummary(
            current,
            changed,
            edit == null ? fields : {parsed.field!: values[parsed.field]},
            matchCount: matchCount,
          );
        });
      }
      final saved = edit == null
          ? await update()
          : await _withWorkingChangeTransaction(() async {
              final latest = await queries.getClip(target);
              if (latest == null ||
                  service.snapshot(latest)[parsed.field] !=
                      service.snapshot(row)[parsed.field]) {
                throw WorkingOverlayConflictException(
                  resourcePath: parsed.displayPath,
                  resourceId: row.id,
                );
              }
              return update();
            });
      return changeSummary(
        saved,
        changed,
        edit == null ? fields : {parsed.field!: values[parsed.field]},
        matchCount: matchCount,
      );
    } on ToolOperationException catch (error) {
      return {'ok': false, 'error_code': error.code, 'error': error.message};
    } on AudioException catch (e) {
      final field = switch (e.code) {
        'audio_reference_count' || 'audio_reference_mixed' => 'inputs',
        'invalid_config' => 'model_id',
        _ => null,
      };
      if (field == null) {
        rethrow;
      }
      return _resourceValidationResult(
        parsed,
        operation.tool,
        [_ResourceInputIssue(e.code, field: field)],
        error: _resourceError(
          parsed.displayPath,
          ToolErrorCode.invalid_argument,
          e.detail ??
              'Choose an audio model supported by the selected provider.',
        ),
      );
    } on AssetAdoptionException catch (e) {
      const field = 'adopted_asset_id';
      final error = _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        e.detail!,
        hint:
            'Use Run assets list/read to find an id matching the clip kind. '
            'If you only have a file, use Create on the current canvas nodes '
            'with type=media and path, then use its ref_id as adopted_asset_id. '
            'Do not write a path, node ID or clip ID.',
      );
      // Codemode 保留 recovery，不转发完整的字段校验列表。
      error['recovery'] = {
        'field': field,
        'reason': e.issue,
        'tool': 'Run',
        'input': {'command': 'assets', 'subcommand': 'list'},
      };
      return _resourceValidationResult(parsed, operation.tool, [
        _ResourceInputIssue(e.issue, field: field),
      ], error: error);
    } on StoryboardException catch (e) {
      final (field, message) = switch ((e.code, e.field)) {
        ('invalid_config', 'model') => (
          'model_id',
          'Set provider_id and model_id together, or clear both.',
        ),
        ('invalid_config', 'ratio') => (
          'ratio',
          'Use a width:height ratio such as 16:9, or adaptive. '
              'Image clips also accept auto.',
        ),
        ('invalid_config', 'resolution') => (
          'resolution',
          'resolution must be a non-empty value supported by the model.',
        ),
        ('invalid_config', 'duration') => (
          'duration_ms',
          'duration_ms must be a positive number of milliseconds.',
        ),
        ('invalid_config', 'reference_mode') => (
          'reference_mode',
          'Use reference or first_last_frame. Video clips also accept video_edit and video_extend when supported by the model.',
        ),
        ('invalid_config', 'duplicate') => (
          'inputs',
          'Use a unique id for each entry in inputs.',
        ),
        ('invalid_reference', 'cycle') => (
          'inputs',
          'Use a source that does not depend on this clip.',
        ),
        ('invalid_reference', 'image_only') => (
          'inputs',
          'Image clips accept reference_image and prompt inputs.',
        ),
        ('audio_reference_format', _) => (
          'inputs',
          'Audio clips accept reference_audio, reference_image, and prompt inputs.',
        ),
        (final code, final field) => (
          field,
          switch (code) {
            'source_missing' => 'The source scene or episode is unavailable.',
            'invalid_asset' =>
              'The referenced asset is missing or unavailable.',
            'invalid_reference' =>
              'The referenced input source is missing or invalid.',
            'cross_episode_move' =>
              'Moving a clip across episodes is not supported. Create a copy in the destination scene.',
            _ => 'Invalid production settings.',
          },
        ),
      };
      final error = _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        e.detail ?? message,
      );
      if (field == null) {
        return error;
      }
      // Prompt-only edits validate a subset of stored inputs. Its indices do not
      // correspond to the clip's complete inputs array.
      final reportedField =
          field.startsWith('inputs[') && !fields.containsKey('inputs')
          ? 'inputs'
          : field;
      return _resourceValidationResult(parsed, operation.tool, [
        _ResourceInputIssue(e.code, field: reportedField),
      ], error: error);
    } on FormatException catch (e) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        e.message,
      );
    } on ScreenplayServiceException catch (e) {
      return _screenplayException(parsed.displayPath, e);
    } on WorkingOverlayConflictException catch (e) {
      return _workingChangeConflict(e);
    }
  }
}
