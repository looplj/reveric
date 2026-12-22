// 职责: 小说内容库读写服务，负责章节/条目持久化、字数同步。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/services/novel_import.dart
//   lib/shared/services/ai/chat.dart
//   lib/shared/utils/storage_paths.dart
// 遵循的 Rules:
//   .agents/rules/json.md
import 'screenplay/staging_edit.dart';
import 'screenplay_service.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../database/novel_content_database.dart';
import '../models/chapter_comment.dart';
import '../models/character_patch.dart';
import '../models/content_status.dart';
import '../models/optional.dart';
import '../models/foreshadowing_edit.dart';
import '../models/screenplay.dart';
import '../utils/ai_path_name_check.dart';
import '../utils/chapter_highlight_anchor.dart';
import '../utils/random_id.dart';
import '../utils/short_entity_id.dart';
import '../utils/short_entity_id_allocator.dart';
import '../utils/unique_display_name.dart';
import '../logger/app_logger.dart';
import '../utils/text_unit_count.dart';
import 'novel_write.dart';
import 'image_library_service.dart';
import 'canvas_service.dart';
import 'documents_service.dart';
import 'entity_relations_service.dart';
import 'maps_service.dart';
import 'production/subject_references.dart';
import 'outline_service.dart';

Value<T> _fieldValue<T>(Optional<T> input, [T Function(T)? normalize]) =>
    switch (input) {
      Present(:final value) => Value(
        normalize == null ? value : normalize(value),
      ),
      Absent() => const Value.absent(),
    };

class ImportedChapterNode {
  const ImportedChapterNode({
    required this.title,
    required this.content,
    this.volumeTitle,
  });

  final String title;
  final String content;
  final String? volumeTitle;
}

final _log = AppLogger.forModule('NovelContent');

/// 归一化角色别名：去空白、丢弃与本名相同的别名、去重。
///
/// 别名等于本名不算错误——AI 生成角色档案时经常把本名同时写进 aliases，
/// 用户手动输入时也会重复。这里与去空、去重一样静默丢弃，避免整份角色档案
/// 因为一个冗余别名而写入失败。
List<String> _normalizeCharacterAliases({
  required String name,
  required List<String> aliases,
}) {
  final normalizedName = name.trim();
  final result = <String>[];
  final seen = <String>{};
  for (final alias in aliases) {
    final normalized = alias.trim();
    if (normalized.isEmpty) {
      continue;
    }
    if (normalized == normalizedName) {
      continue;
    }
    if (seen.add(normalized)) {
      result.add(normalized);
    }
  }
  return result;
}

List<String> _normalizeCharacterTags(List<String> tags) {
  final result = <String>[];
  final seen = <String>{};
  for (final rawTag in tags) {
    final tag = rawTag.trim();
    final normalized = tag.toLowerCase();
    if (tag.isEmpty || !seen.add(normalized)) {
      continue;
    }
    result.add(tag);
  }
  return result;
}

List<CharacterBehaviorTag> _normalizeCharacterBehaviorTags(
  List<CharacterBehaviorTag> behaviorTags,
) {
  final result = <CharacterBehaviorTag>[];
  final seen = <String>{};
  for (final behaviorTag in behaviorTags) {
    final normalized = behaviorTag.normalized();
    if (normalized.tag.isEmpty || normalized.context.isEmpty) {
      throw ArgumentError.value(
        behaviorTag.toJson(),
        'behaviorTags',
        'Behavior tag and context are required.',
      );
    }
    final key = '${normalized.tag}\u0000${normalized.context}';
    if (seen.add(key)) {
      result.add(normalized);
    }
  }
  return result;
}

class NovelContentService {
  NovelContentService(
    this._database, {
    this.novelId,
    this.novelWriteService,
    this.imageLibraryService,
    ShortEntityIdBuilder idBuilder = buildShortEntityId,
  }) : _buildEntityId = idBuilder;

  final NovelContentDatabase _database;
  final String? novelId;
  final NovelWriteService? novelWriteService;
  final ImageLibraryService? imageLibraryService;
  final ShortEntityIdBuilder _buildEntityId;

  NovelContentService forNovel(String novelId) => this.novelId == novelId
      ? this
      : NovelContentService(
          _database,
          novelId: novelId,
          novelWriteService: novelWriteService,
          imageLibraryService: imageLibraryService,
          idBuilder: _buildEntityId,
        );

  Future<void> _assertCharacterFirstAppearChapter(
    String? firstAppearChapterId,
  ) async {
    if (firstAppearChapterId == null) {
      return;
    }
    final chapter = await getChapterById(firstAppearChapterId);
    if (chapter == null || !chapter.isChapter) {
      throw ArgumentError.value(
        firstAppearChapterId,
        'firstAppearChapterId',
        'First appearance must reference an existing chapter or extra.',
      );
    }
  }

  /// 只读数据库引用（供 tool 层检索 AI 聊天历史等）。
  NovelContentDatabase get database => _database;

  Future<List<Document>> getDocumentsByType(String type) =>
      _database.documentDao.getByType(type);

  late final screenplayService = ScreenplayService(
    _database,
    novelId: novelId,
    novelWriteService: novelWriteService,
    idBuilder: _buildEntityId,
  );

  late final DocumentsService documentsService = DocumentsService(
    _database,
    idBuilder: _buildEntityId,
  );

  late final LocationsService locationsService = LocationsService(
    _database,
    idBuilder: _buildEntityId,
  );

  late final mapsService = MapsService(_database);
  late final mapLocationsService = MapLocationsService(_database);

  late final outlineReader = OutlineReader(_database);

  late final OutlineService outlineService = OutlineService(
    _database,
    idBuilder: _buildEntityId,
  );

  late final EntityRelationsService entityRelationsService =
      EntityRelationsService(_database, idBuilder: _buildEntityId);

  DirectorScenes get directorScenes => stagingEditService;

  late final StagingEditService stagingEditService = StagingEditService(
    _database,
  );

  late final CanvasService canvasService = CanvasService(
    _database,
    workId: novelId,
    idBuilder: _buildEntityId,
  );

  Future<bool> _idExists(String tableName, String id) async {
    final row = await _database
        .customSelect(
          'SELECT 1 FROM $tableName WHERE id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row != null;
  }

  ShortEntityIdType _itemIdType(String type) {
    return switch (type) {
      entityTypeSkill => ShortEntityIdType.skill,
      entityTypeItem => ShortEntityIdType.item,
      entityTypeFaction => ShortEntityIdType.faction,
      entityTypeCreature => ShortEntityIdType.creature,
      _ => throw ArgumentError.value(
        type,
        'type',
        'Unsupported model-visible item type.',
      ),
    };
  }

  Future<List<Chapter>> getChapters() => _database.chapterDao.getAll();

  Future<List<String>> getChapterIdsWithContent() =>
      _database.chapterDao.getIdsWithContent();

  /// 章节不存在或已软删除时返回 null，由批量处理调用方跳过。
  Future<String?> getChapterBodyById(String chapterId) =>
      _database.chapterDao.getBodyById(chapterId);

  Future<Chapter?> getChapterById(String chapterId, {Set<String>? types}) {
    return _database.chapterDao.getById(chapterId, types: types);
  }

  Future<List<Item>> getItemsByType(String type) {
    return _database.itemDao.getByType(type);
  }

  Future<Item?> getItemById(String entryId) {
    return _database.itemDao.getById(entryId);
  }

  Future<String> createItem({
    required String type,
    String? defaultTitle,
    String? title,
    String content = '',
    String status = itemEntryStatusActive,
    String category = '',
    List<String> photoIds = const [],
  }) => _database.transaction(() async {
    final now = DateTime.now();
    final nextSortOrder = await _nextSortOrder(_database.items);
    final resolvedTitle =
        title ??
        (defaultTitle == null
            ? ''
            : buildUniqueDisplayName(
                baseName: defaultTitle,
                existingNames: (await getItemsByType(type)).map((item) {
                  return item.title;
                }),
              ));
    if (status != itemEntryStatusActive) {
      _assertAllowedStatus(status, itemEntryStatuses, fieldName: 'status');
    }
    if (nameHasAiPathStructuralChars(resolvedTitle)) {
      throw ArgumentError.value(
        resolvedTitle,
        'title',
        'Item title must not contain "?" or "/" (AI path separators)',
      );
    }
    if (resolvedTitle.isNotEmpty &&
        await _database.itemDao.getByTypeAndTitle(type, resolvedTitle) !=
            null) {
      throw StateError('item.duplicate_title');
    }
    try {
      return await insertWithShortEntityId(
        type: _itemIdType(type),
        tableName: 'items',
        idExists: (id) => _idExists('items', id),
        buildId: _buildEntityId,
        insert: (id) => _database
            .into(_database.items)
            .insert(
              ItemsCompanion.insert(
                id: id,
                type: type,
                title: resolvedTitle,
                content: Value(content),
                status: Value(status),
                category: Value(category),
                photos: photoIds.isEmpty
                    ? const Value.absent()
                    : Value([
                        for (final id in photoIds) SubjectPhoto(assetId: id),
                      ]),
                sortOrder: Value(nextSortOrder),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            ),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=items operation=INSERT type=$type error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  });

  Future<void> updateItem({
    required String entryId,
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    bool restoreHistory = false,
  }) async {
    if (title case Present(:final value)) {
      if (nameHasAiPathStructuralChars(value)) {
        throw ArgumentError.value(
          value,
          'title',
          'Item title must not contain "?" or "/" (AI path separators)',
        );
      }
    }
    if (status case Present(:final value)) {
      _assertAllowedStatus(value, itemEntryStatuses, fieldName: 'status');
    }
    try {
      await _database.transaction(() async {
        final current = await _database.itemDao.getById(entryId);
        if (current == null) {
          throw StateError('item.unavailable');
        }
        if (title case Present(:final value)) {
          if (!restoreHistory &&
              value != current.title &&
              value.isNotEmpty &&
              await _database.itemDao.getByTypeAndTitle(current.type, value) !=
                  null) {
            throw StateError('item.duplicate_title');
          }
        }
        await (_database.update(
          _database.items,
        )..where((row) => row.id.equals(entryId))).write(
          ItemsCompanion(
            title: _fieldValue(title),
            content: _fieldValue(content, (value) => value.trimRight()),
            category: _fieldValue(category),
            status: _fieldValue(status),
            updatedAt: Value(DateTime.now()),
          ),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=items operation=UPDATE id=$entryId',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> addItemPhotos(String id, List<String> assetIds) =>
      _editItemPhotos(id, (photos) {
        final existing = photos.map((photo) => photo.assetId).toSet();
        return [
          ...photos,
          for (final assetId in assetIds)
            if (existing.add(assetId)) SubjectPhoto(assetId: assetId),
        ];
      });

  Future<void> removeItemPhoto(String id, String assetId) => _editItemPhotos(
    id,
    (photos) => [
      for (final photo in photos)
        if (photo.assetId != assetId) photo,
    ],
  );

  Future<void> renameItemPhoto(String id, String assetId, String name) =>
      _editItemPhotos(id, (photos) {
        if (!photos.any((photo) => photo.assetId == assetId)) {
          throw StateError('Photo no longer exists');
        }
        return [
          for (final photo in photos)
            photo.assetId == assetId
                ? photo.copyWith(name: name.trim())
                : photo,
        ];
      });

  Future<void> _editItemPhotos(
    String id,
    List<SubjectPhoto> Function(List<SubjectPhoto>) edit,
  ) async {
    try {
      await _database.transaction(() async {
        final item = await _database.itemDao.getById(id);
        if (item == null) {
          throw StateError('Compendium entry no longer exists');
        }
        await _database.itemDao.updatePhotos(id, edit(item.photos ?? const []));
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=items operation=UPDATE_PHOTOS id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> deleteItem(String entryId) => _database.transaction(() async {
    final item = await _database.itemDao.getById(entryId);
    if (item == null) {
      return;
    }
    await deleteEntityWithRelations(
      entityType: item.type,
      entityId: entryId,
      validateBeforeDelete: () =>
          requireUnusedProductionSubject(_database, itemId: entryId),
      deleteEntityRow: () => _database.itemDao.softDelete(entryId),
    );
  });

  Future<void> deleteEntityWithRelations({
    required String entityType,
    required String entityId,
    required Future<void> Function() deleteEntityRow,
    Future<void> Function()? validateBeforeDelete,
  }) async {
    try {
      await _database.transaction(() async {
        await validateBeforeDelete?.call();
        await entityRelationsService.deleteRelationsForEntity(
          entityType: entityType,
          entityId: entityId,
        );
        await deleteEntityRow();
      });
    } catch (error, stackTrace) {
      _log.error(
        'DELETE entity type=$entityType id=$entityId error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<List<CharacterProfile>> getCharacterProfiles() {
    return _database.characterProfileDao.getAll();
  }

  Future<CharacterProfile?> getCharacterProfileById(String entryId) {
    return _database.characterProfileDao.getById(entryId);
  }

  Future<List<Foreshadowing>> getForeshadowings() {
    return _database.foreshadowingDao.getAll();
  }

  Future<Foreshadowing?> getForeshadowingById(String entryId) {
    return _database.foreshadowingDao.getById(entryId);
  }

  Future<T> _chapterTransaction<T>(
    String operation,
    Future<T> Function() action,
  ) async {
    try {
      return await _database.transaction(action);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=chapter_nodes operation=$operation work=$novelId error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 在变更所在的事务内校验归卷目标和节点类型，也排除已软删除的记录。
  Future<void> _requireChapterNode(String id, {bool volume = false}) async {
    final table = _database.chapters;
    final query = _database.selectOnly(table)
      ..addColumns([table.type])
      ..where(table.id.equals(id) & table.deletedAt.equals(notDeletedSentinel));
    final type = (await query.getSingleOrNull())?.read(table.type);
    if (volume
        ? type != nodeTypeVolume
        : type != nodeTypeChapter && type != nodeTypeExtra) {
      throw StateError(
        volume ? 'chapter.volume_unavailable' : 'chapter.unavailable',
      );
    }
  }

  Future<String> createChapter({
    int? siblingOrder,
    required String title,
    String type = nodeTypeChapter,
    String? parentId,
    String outline = '',
    String content = '',
    String brief = '',
  }) async {
    if (type != nodeTypeChapter && type != nodeTypeExtra) {
      throw ArgumentError.value(type, 'type', 'Unsupported chapter type.');
    }
    final id = await _insertChapterNode(
      type: type,
      title: title,
      parentId: parentId,
      siblingOrder: siblingOrder,
      outline: outline,
      content: content,
      brief: brief,
    );
    await _syncNovelWordCount();
    return id;
  }

  Future<String> createVolume({required String title, String? description}) =>
      _insertChapterNode(
        type: nodeTypeVolume,
        title: title,
        outline: description ?? '',
      );

  Future<String> _insertChapterNode({
    required String type,
    required String title,
    required String outline,
    int? siblingOrder,
    String? parentId,
    String content = '',
    String brief = '',
  }) => _chapterTransaction('INSERT type=$type parent=$parentId', () async {
    if (parentId != null) {
      await _requireChapterNode(parentId, volume: true);
    }
    final order =
        siblingOrder ??
        (parentId == null
            ? await _database.chapterDao.nextSiblingOrderAtRoot()
            : await _database.chapterDao.nextSiblingOrderInVolume(parentId));
    final now = DateTime.now();
    return insertWithShortEntityId(
      type: switch (type) {
        nodeTypeVolume => ShortEntityIdType.volume,
        nodeTypeExtra => ShortEntityIdType.extra,
        _ => ShortEntityIdType.chapter,
      },
      tableName: 'chapter_nodes',
      idExists: (candidate) => _idExists('chapter_nodes', candidate),
      buildId: _buildEntityId,
      insert: (candidate) => _database.chapterDao.insert(
        ChaptersCompanion.insert(
          id: candidate,
          type: type,
          parentId: Value(parentId),
          siblingOrder: order,
          title: Value(title),
          outline: Value(outline),
          content: Value(content),
          brief: Value(brief),
          wordCount: Value(_countWords(content)),
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      ),
    );
  });

  Future<void> renameVolume(String volumeId, String title) =>
      _chapterTransaction('UPDATE volume id=$volumeId', () async {
        await _requireChapterNode(volumeId, volume: true);
        await (_database.update(
          _database.chapters,
        )..where((table) => table.id.equals(volumeId))).write(
          ChaptersCompanion(
            title: Value(title),
            updatedAt: Value(DateTime.now()),
          ),
        );
      });

  Future<void> replaceChaptersForImport(List<ImportedChapterNode> chapters) {
    return _database.transaction(() async {
      try {
        final now = DateTime.now();
        await (_database.update(
          _database.chapters,
        )..where((table) => table.deletedAt.equals(notDeletedSentinel))).write(
          ChaptersCompanion(deletedAt: Value(now), updatedAt: Value(now)),
        );
        var rootOrder = 1;
        final volumeIds = <String, String>{};
        final volumeChildOrders = <String, int>{};
        final reservedIds = <String>{};

        for (final chapter in chapters) {
          final volumeTitle = chapter.volumeTitle?.trim();
          String? parentId;
          var siblingOrder = rootOrder;
          if (volumeTitle != null && volumeTitle.isNotEmpty) {
            parentId = volumeIds[volumeTitle];
            if (parentId == null) {
              parentId = await insertWithShortEntityId(
                type: ShortEntityIdType.volume,
                tableName: 'chapter_nodes',
                idExists: (id) => _idExists('chapter_nodes', id),
                reservedIds: reservedIds,
                buildId: _buildEntityId,
                insert: (id) => _database.chapterDao.insert(
                  ChaptersCompanion.insert(
                    id: id,
                    type: nodeTypeVolume,
                    parentId: const Value(null),
                    siblingOrder: rootOrder,
                    title: Value(volumeTitle),
                    outline: const Value(''),
                    content: const Value(''),
                    wordCount: const Value(0),
                    createdAt: Value(now),
                    updatedAt: Value(now),
                  ),
                ),
              );
              volumeIds[volumeTitle] = parentId;
              volumeChildOrders[parentId] = 0;
              rootOrder += 1;
            }
            siblingOrder = (volumeChildOrders[parentId] ?? 0) + 1;
            volumeChildOrders[parentId] = siblingOrder;
          } else {
            rootOrder += 1;
          }

          final content = chapter.content.trimRight();
          await insertWithShortEntityId(
            type: ShortEntityIdType.chapter,
            tableName: 'chapter_nodes',
            idExists: (id) => _idExists('chapter_nodes', id),
            reservedIds: reservedIds,
            buildId: _buildEntityId,
            insert: (id) => _database.chapterDao.insert(
              ChaptersCompanion.insert(
                id: id,
                type: nodeTypeChapter,
                parentId: Value(parentId),
                siblingOrder: siblingOrder,
                title: Value(chapter.title.trim()),
                outline: const Value(''),
                content: Value(content),
                wordCount: Value(_countWords(content)),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            ),
          );
        }
        await _syncNovelWordCount();
      } catch (error, stackTrace) {
        _log.error(
          'REPLACE_IMPORT chapters error=$error',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    });
  }

  Future<void> moveToVolume(String chapterId, String volumeId) =>
      _chapterTransaction(
        'UPDATE move id=$chapterId parent=$volumeId',
        () async {
          await _requireChapterNode(chapterId);
          await _requireChapterNode(volumeId, volume: true);
          await _database.chapterDao.moveToVolume(chapterId, volumeId);
        },
      );

  Future<void> moveOutOfVolume(String chapterId) =>
      _chapterTransaction('UPDATE move id=$chapterId parent=null', () async {
        await _requireChapterNode(chapterId);
        await _database.chapterDao.moveOutOfVolume(chapterId);
      });

  /// 正文 ⇄ 番外互转；[type] 取 [nodeTypeChapter] 或 [nodeTypeExtra]。
  Future<void> updateChapterNodeType(String chapterId, String type) =>
      _chapterTransaction('UPDATE type id=$chapterId', () async {
        if (type != nodeTypeChapter && type != nodeTypeExtra) {
          throw ArgumentError.value(type, 'type');
        }
        await _requireChapterNode(chapterId);
        await _database.chapterDao.updateNodeType(chapterId, type);
      });

  Future<void> updateChapterContent({
    required String chapterId,
    required String title,
    required String outline,
    required String content,
    String? brief,
    bool preserveHighlightSelection = false,
  }) => updateChapterContentPartial(
    chapterId: chapterId,
    title: Optional.present(title),
    outline: Optional.present(outline),
    content: Optional.present(content),
    brief: Optional.ofNullable(brief),
    preserveHighlightSelection: preserveHighlightSelection,
  );

  Future<void> updateChapterContentPartial({
    required String chapterId,
    Optional<String> title = const Optional.absent(),
    Optional<String> outline = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> brief = const Optional.absent(),
    bool preserveHighlightSelection = false,
  }) async {
    await _chapterTransaction('UPDATE content id=$chapterId', () async {
      final baseline = await _database.chapterDao.getContentForWrite(chapterId);
      if (baseline == null) {
        throw Exception('Chapter not found: $chapterId');
      }
      if (baseline.hasHighlights && content is Present<String>) {
        await _database.chapterDao.rebaseHighlights(
          chapterId: chapterId,
          before: baseline.chapter.content,
          after: content.value,
          preserveSelection: preserveHighlightSelection,
        );
      }
      // 不 trim：回流基线必须等于编辑器提交的原文，保留输入中的尾部空行。
      await (_database.update(
        _database.chapters,
      )..where((table) => table.id.equals(chapterId))).write(
        ChaptersCompanion(
          title: _fieldValue(title),
          outline: _fieldValue(outline),
          content: _fieldValue(content),
          brief: _fieldValue(brief),
          wordCount: content is Present<String>
              ? Value(_countWords(content.value))
              : const Value.absent(),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
    await _syncNovelWordCount();
  }

  /// 批量排版专用写入：保留已有字数，不同步小说记录。
  Future<void> updateFormattedChapterContent({
    required String chapterId,
    required String content,
  }) async {
    try {
      await _database.transaction(() async {
        final baseline = await _database.chapterDao.getBodyForWrite(chapterId);
        if (baseline == null) {
          throw StateError('Chapter not found: $chapterId');
        }
        if (baseline.hasHighlights) {
          await _database.chapterDao.rebaseHighlights(
            chapterId: chapterId,
            before: baseline.content,
            after: content,
            preserveSelection: false,
          );
        }
        final updated =
            await (_database.update(_database.chapters)..where(
                  (table) =>
                      table.id.equals(chapterId) &
                      table.deletedAt.equals(notDeletedSentinel),
                ))
                .write(
                  ChaptersCompanion(
                    content: Value(content),
                    updatedAt: Value(DateTime.now()),
                  ),
                );
        if (updated == 0) {
          throw StateError('Chapter not found: $chapterId');
        }
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] chapter_nodes UPDATE formatting failed, id=$chapterId',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> deleteChapter(String chapterId) async {
    final deleted = await _chapterTransaction(
      'UPDATE soft delete id=$chapterId',
      () async {
        final existing = await _database.chapterDao.getContentById(chapterId);
        if (existing == null) {
          return false;
        }
        final chapterIdsToDelete = <String>[chapterId];
        if (existing.isVolume) {
          final chapters = _database.chapters;
          final children = _database.selectOnly(chapters)
            ..addColumns([chapters.id])
            ..where(
              chapters.parentId.equals(chapterId) &
                  chapters.deletedAt.equals(notDeletedSentinel),
            );
          final childIds = await children
              .map((row) => row.read(chapters.id)!)
              .get();
          chapterIdsToDelete.addAll(childIds);
        }
        for (final id in chapterIdsToDelete) {
          await entityRelationsService.deleteRelationsForEntity(
            entityType: entityTypeChapter,
            entityId: id,
          );
          await entityRelationsService.clearChapterReferences(id);
        }
        for (final id in chapterIdsToDelete) {
          await _database.chapterDao.softDelete(id);
        }
        // 删除与顺序修复一起提交，订阅者只观察完整的新树。
        await _database.chapterDao.repairOrphanChapterParents();
        await _database.chapterDao.compactSiblingOrders(existing.parentId);
        return true;
      },
    );
    if (deleted) {
      await _syncNovelWordCount();
    }
  }

  Future<void> moveSiblingToPosition(String nodeId, int newPosition) =>
      _chapterTransaction('UPDATE sort id=$nodeId', () async {
        final node = await _database.chapterDao.getContentById(nodeId);
        if (node == null) {
          throw StateError('chapter.unavailable');
        }
        final siblings = await _database.chapterDao.getSiblings(node.parentId);
        if (newPosition < 1 || newPosition > siblings.length) {
          throw RangeError.range(
            newPosition,
            1,
            siblings.length,
            'newPosition',
          );
        }
        final reordered = siblings.where((s) => s.id != nodeId).toList();
        reordered.insert(newPosition - 1, node);
        for (var i = 0; i < reordered.length; i++) {
          await _database.chapterDao.updateSiblingOrder(reordered[i].id, i + 1);
        }
      });

  /// 分析字段不走审阅历史；tension 显式传入 null 清空评分。
  Future<void> updateChapterAnalysis({
    required String chapterId,
    Optional<int?> tension = const Optional.absent(),
    Optional<List<String>> emotion = const Optional.absent(),
    Optional<List<Map<String, dynamic>>> events = const Optional.absent(),
  }) => _chapterTransaction('UPDATE analysis id=$chapterId', () async {
    await _requireChapterNode(chapterId);
    await (_database.update(
      _database.chapters,
    )..where((table) => table.id.equals(chapterId))).write(
      ChaptersCompanion(
        tension: _fieldValue(tension),
        emotion: _fieldValue(emotion),
        events: _fieldValue(events),
        updatedAt: Value(DateTime.now()),
      ),
    );
  });

  Stream<List<ChapterHighlight>> watchChapterHighlights(String chapterId) =>
      _database.chapterDao.watchHighlights(chapterId);

  Future<void> setChapterHighlightColor({
    required String chapterId,
    required String highlightId,
    required int? colorArgb,
  }) => _database.chapterDao.setHighlightColor(
    chapterId: chapterId,
    id: highlightId,
    colorArgb: colorArgb,
  );

  Future<void> writeChapterHighlight({
    required String chapterId,
    required String expectedContent,
    required ChapterHighlightRange selection,
    bool clear = false,
  }) => _database.chapterDao.writeHighlight(
    chapterId: chapterId,
    expectedContent: expectedContent,
    selection: selection,
    clear: clear,
  );

  Future<String> createChapterComment({
    required String chapterId,
    required int start,
    required int end,
    required String quote,
    required String content,
  }) async {
    // 选区可来自尚未落盘的正文，按引文重定位，不拿旧正文校验偏移。
    if (start < 0 || end - start != quote.length || quote.trim().isEmpty) {
      throw ArgumentError('Invalid chapter comment selection');
    }
    if (content.trim().isEmpty) {
      throw ArgumentError('Empty chapter comment');
    }
    final id = buildRandomId('comment');
    await _editChapterComments(chapterId, (comments, now) {
      comments.add(
        ChapterComment(
          id: id,
          start: start,
          end: end,
          quote: quote,
          content: content,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
    return id;
  }

  Future<void> updateChapterComment({
    required String chapterId,
    required String commentId,
    Optional<String> content = const Optional.absent(),
    Optional<bool> resolved = const Optional.absent(),
  }) {
    if (content case Present(:final value) when value.trim().isEmpty) {
      throw ArgumentError('Empty chapter comment');
    }
    return _changeChapterComment(
      chapterId,
      commentId,
      (current, now) => current.copyWith(
        content: content.orElse(current.content),
        status: resolved.orElse(current.isResolved)
            ? chapterCommentStatusResolved
            : chapterCommentStatusOpen,
        updatedAt: now,
      ),
    );
  }

  Future<void> deleteChapterComment({
    required String chapterId,
    required String commentId,
  }) => _changeChapterComment(
    chapterId,
    commentId,
    (current, now) => current.copyWith(deletedAt: now, updatedAt: now),
  );

  Future<void> _changeChapterComment(
    String chapterId,
    String commentId,
    ChapterComment Function(ChapterComment current, DateTime now) edit,
  ) => _editChapterComments(chapterId, (comments, now) {
    final index = comments.indexWhere(
      (comment) => comment.id == commentId && !comment.isDeleted,
    );
    if (index < 0) {
      throw StateError('chapter.comment_unavailable');
    }
    comments[index] = edit(comments[index], now);
  });

  /// 批注共用一列，在同一事务内基于最新列表改动目标条目，保留软删除记录。
  /// 作者批注不走正文审阅历史。
  Future<void> _editChapterComments(
    String chapterId,
    void Function(List<ChapterComment> comments, DateTime now) edit,
  ) => _chapterTransaction('UPDATE id=$chapterId field=comments', () async {
    final table = _database.chapters;
    final target =
        table.id.equals(chapterId) &
        table.type.isIn([nodeTypeChapter, nodeTypeExtra]) &
        table.deletedAt.equals(notDeletedSentinel);
    final query = _database.selectOnly(table)
      ..addColumns([table.comments])
      ..where(target);
    final row = await query.getSingleOrNull();
    if (row == null) {
      throw StateError('chapter.unavailable');
    }
    final comments = [...?row.readWithConverter(table.comments)];
    final now = DateTime.now();
    edit(comments, now);
    await (_database.update(table)..where((_) => target)).write(
      ChaptersCompanion(comments: Value(comments), updatedAt: Value(now)),
    );
  });

  Future<void> updateChapterStat({
    required String chapterId,
    required String stat,
  }) => _chapterTransaction('UPDATE stat id=$chapterId', () async {
    if (stat != chapterStatPublished && stat != chapterStatDraft) {
      throw ArgumentError.value(stat, 'stat');
    }
    await _requireChapterNode(chapterId);
    await (_database.update(
      _database.chapters,
    )..where((table) => table.id.equals(chapterId))).write(
      ChaptersCompanion(stat: Value(stat), updatedAt: Value(DateTime.now())),
    );
  });

  Future<String> createCharacterProfile({
    String? defaultName,
    String? name,
    String role = characterRoleSupporting,
    String gender = characterGenderUnknown,
    List<String> aliases = const [],
    List<String> tags = const [],
    String identity = '',
    String age = '未知',
    String motivation = '',
    String arc = '',
    String biography = '',
    String appearance = '',
    String personality = '',
    String description = '',
    List<CharacterBehaviorTag> behaviorTags = const [],
    String currentState = '',
    String? firstAppearChapterId,
  }) => _database.transaction(() async {
    final now = DateTime.now();
    final nextSortOrder = await _nextSortOrder(_database.characterProfiles);
    final resolvedName =
        name ??
        (defaultName == null
            ? 'New Character'
            : buildUniqueDisplayName(
                baseName: defaultName,
                existingNames: (await getCharacterProfiles()).map((character) {
                  return character.name;
                }),
              ));
    _assertAllowedStatus(role, characterRoles, fieldName: 'role');
    _assertAllowedStatus(gender, characterGenders, fieldName: 'gender');
    final normalizedAliases = _normalizeCharacterAliases(
      name: resolvedName,
      aliases: aliases,
    );
    final normalizedTags = _normalizeCharacterTags(tags);
    final normalizedBehaviorTags = _normalizeCharacterBehaviorTags(
      behaviorTags,
    );
    await _assertCharacterFirstAppearChapter(firstAppearChapterId);
    try {
      return await insertWithShortEntityId(
        type: ShortEntityIdType.character,
        tableName: 'character_profiles',
        idExists: (id) => _idExists('character_profiles', id),
        buildId: _buildEntityId,
        insert: (id) => _database
            .into(_database.characterProfiles)
            .insert(
              CharacterProfilesCompanion.insert(
                id: id,
                name: resolvedName,
                role: Value(role),
                gender: Value(gender),
                aliases: Value(normalizedAliases),
                tags: Value(normalizedTags),
                identity: Value(identity),
                age: Value(age),
                motivation: Value(motivation),
                arc: Value(arc),
                biography: Value(biography),
                appearance: Value(appearance),
                personality: Value(personality),
                description: Value(description),
                behaviorTags: Value(normalizedBehaviorTags),
                currentState: Value(currentState),
                firstAppearChapterId: Value(firstAppearChapterId),
                sortOrder: Value(nextSortOrder),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            ),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=character_profiles operation=INSERT error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  });

  Future<void> updateCharacterProfile({
    required String entryId,
    required CharacterPatch patch,
  }) async {
    try {
      await _database.transaction(() async {
        final current = await _database.characterProfileDao.getById(entryId);
        if (current == null) {
          throw StateError('character.unavailable');
        }
        if (patch.role case Present(:final value)) {
          _assertAllowedStatus(value, characterRoles, fieldName: 'role');
        }
        if (patch.gender case Present(:final value)) {
          _assertAllowedStatus(value, characterGenders, fieldName: 'gender');
        }
        if (patch.firstAppearChapterId case Present(:final value)) {
          await _assertCharacterFirstAppearChapter(value);
        }
        final aliases = patch.aliases.isPresent || patch.name.isPresent
            ? Value(
                _normalizeCharacterAliases(
                  name: patch.name.orElse(current.name),
                  aliases: patch.aliases.orElse(current.aliases),
                ),
              )
            : const Value<List<String>>.absent();
        await (_database.update(
          _database.characterProfiles,
        )..where((table) => table.id.equals(entryId))).write(
          CharacterProfilesCompanion(
            name: _fieldValue(patch.name),
            role: _fieldValue(patch.role, (s) => s.trimRight()),
            gender: _fieldValue(patch.gender),
            aliases: aliases,
            tags: _fieldValue(patch.tags, _normalizeCharacterTags),
            biography: _fieldValue(patch.biography, (s) => s.trimRight()),
            appearance: _fieldValue(patch.appearance, (s) => s.trimRight()),
            description: _fieldValue(patch.description, (s) => s.trimRight()),
            currentState: _fieldValue(patch.currentState, (s) => s.trimRight()),
            identity: _fieldValue(patch.identity),
            age: _fieldValue(patch.age),
            motivation: _fieldValue(patch.motivation),
            arc: _fieldValue(patch.arc),
            personality: _fieldValue(patch.personality),
            behaviorTags: _fieldValue(
              patch.behaviorTags,
              _normalizeCharacterBehaviorTags,
            ),
            firstAppearChapterId: _fieldValue(patch.firstAppearChapterId),
            avatarAssetId: _fieldValue(patch.avatarAssetId),
            photos: _fieldValue(patch.photos),
            updatedAt: Value(DateTime.now()),
          ),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=character_profiles operation=UPDATE id=$entryId error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 更新仅用于列表筛选与分组的角色标签，不创建可回滚的正文变更。
  Future<void> updateCharacterTags({
    required String entryId,
    required List<String> tags,
  }) => updateCharacterProfile(
    entryId: entryId,
    patch: CharacterPatch(tags: Optional.present(tags)),
  );

  Future<void> updateCharacterFirstAppearChapter({
    required String characterId,
    required String? firstAppearChapterId,
  }) => updateCharacterProfile(
    entryId: characterId,
    patch: CharacterPatch(
      firstAppearChapterId: Optional.present(firstAppearChapterId),
    ),
  );

  Future<List<SubjectPhoto>> renameCharacterPhoto({
    required String id,
    required String assetId,
    required String name,
  }) async {
    try {
      return await _database.transaction(() async {
        final entry = await _database.characterProfileDao.getById(id);
        final photos = entry?.photos ?? const <SubjectPhoto>[];
        bool matches(SubjectPhoto photo) => photo.assetId == assetId;
        if (!photos.any(matches)) {
          throw StateError('Photo no longer exists');
        }
        final next = photos
            .map(
              (photo) =>
                  matches(photo) ? photo.copyWith(name: name.trim()) : photo,
            )
            .toList();
        await updateCharacterAvatarAndPhotos(entryId: id, photos: next);
        return next;
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=character_profiles operation=RENAME_PHOTO id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> addCharacterPhotos(String id, List<String> assetIds) async {
    try {
      await _database.transaction(() async {
        final character = await getCharacterProfileById(id);
        if (character == null) {
          throw StateError('Character no longer exists');
        }
        final photos = character.photos ?? const <SubjectPhoto>[];
        final existing = photos.map((photo) => photo.assetId).toSet();
        final added = [
          for (final assetId in assetIds)
            if (existing.add(assetId)) SubjectPhoto(assetId: assetId),
        ];
        if (added.isEmpty) {
          return;
        }
        await updateCharacterAvatarAndPhotos(
          entryId: id,
          photos: [...photos, ...added],
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=character_profiles operation=ADD_PHOTOS id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> updateCharacterAvatarAndPhotos({
    required String entryId,
    String? avatarAssetId,
    List<SubjectPhoto>? photos,
  }) => updateCharacterProfile(
    entryId: entryId,
    patch: CharacterPatch(
      avatarAssetId: avatarAssetId == null
          ? const Optional.absent()
          : Optional.present(avatarAssetId.isEmpty ? null : avatarAssetId),
      photos: Optional.ofNullable(photos),
    ),
  );

  Future<void> removeCharacterPhoto(String id, String assetId) =>
      _database.transaction(() async {
        final current = await _database.characterProfileDao.getById(id);
        if (current == null) {
          throw StateError('character.unavailable');
        }
        await updateCharacterProfile(
          entryId: id,
          patch: CharacterPatch(
            photos: Optional.present([
              for (final photo in current.photos ?? const <SubjectPhoto>[])
                if (photo.assetId != assetId) photo,
            ]),
          ),
        );
      });

  /// 图片资产的相对路径；资产缺失或未注入图片库时为 null。
  Future<String?> imagePath(String? assetId) async =>
      assetId == null ? null : imageLibraryService?.assetPath(assetId);

  /// 将图片导入统一图片库，返回资产 id。
  Future<String> saveCharacterImage({
    required String sourcePath,
    required String kind,
  }) async {
    final library = imageLibraryService;
    if (library == null) {
      throw StateError('Character images require the image library.');
    }
    final asset = await library.importFile(
      sourcePath,
      novelId: await requireNovelId(),
      purpose: kind == 'avatar' ? AssetPurpose.avatar : AssetPurpose.photo,
    );
    return asset.id;
  }

  /// 本内容库所属作品的 id；图片入库按作品隔离，找不到作品时不能入库。
  Future<String> requireNovelId() async {
    final workId = novelId;
    if (workId == null) {
      throw StateError('Content operation requires a work ID.');
    }
    return workId;
  }

  Future<List<ScreenplaySceneReference>> getCharacterScreenplayScenes(
    String entryId,
  ) => _database.screenplayDao.getCharacterSceneReferences(entryId);

  Future<void> deleteCharacterProfile(
    String entryId, {
    bool restoreHistory = false,
  }) async {
    await deleteEntityWithRelations(
      entityType: entityTypeCharacter,
      entityId: entryId,
      validateBeforeDelete: () async {
        await requireUnusedProductionSubject(_database, characterId: entryId);
        if (restoreHistory) {
          return;
        }
        final scenes = await getCharacterScreenplayScenes(entryId);
        if (scenes.isNotEmpty) {
          throw ScreenplayServiceException(
            'entity_in_use',
            'Character is still referenced by screenplay scenes.',
            details: [
              for (final scene in scenes)
                for (final source in scene.sources)
                  <String, String>{'scene_id': scene.sceneId, 'source': source},
            ],
          );
        }
      },
      deleteEntityRow: () => _database.characterProfileDao.softDelete(entryId),
    );
  }

  Future<String> createForeshadowing({
    String? defaultTitle,
    String? title,
    String setup = '',
    String payoff = '',
    String status = foreshadowingStatusPlanted,
    String? setupChapterId,
    String? payoffChapterId,
    String? setupSceneId,
    String? payoffSceneId,
  }) async {
    final now = DateTime.now();
    _assertAllowedStatus(status, foreshadowingStatuses, fieldName: 'status');
    try {
      return await _database.transaction(() async {
        final nextSortOrder = await _nextSortOrder(_database.foreshadowings);
        final titles = (await _database.foreshadowingDao.getAll()).map(
          (entry) => entry.title,
        );
        final resolvedTitle =
            title ??
            (defaultTitle == null
                ? ''
                : buildUniqueDisplayName(
                    baseName: defaultTitle,
                    existingNames: titles,
                  ));
        if (titles.contains(resolvedTitle)) {
          throw const FormatException('Foreshadowing title already exists.');
        }
        await _validateForeshadowingPositions({
          'setup_chapter_id': setupChapterId,
          'payoff_chapter_id': payoffChapterId,
          'setup_scene_id': setupSceneId,
          'payoff_scene_id': payoffSceneId,
        });
        return insertWithShortEntityId(
          type: ShortEntityIdType.foreshadowing,
          tableName: 'foreshadowings',
          idExists: (id) => _idExists('foreshadowings', id),
          buildId: _buildEntityId,
          insert: (id) => _database
              .into(_database.foreshadowings)
              .insert(
                ForeshadowingsCompanion.insert(
                  id: id,
                  title: resolvedTitle,
                  setup: Value(setup),
                  payoff: Value(payoff),
                  status: Value(status),
                  setupChapterId: Value(setupChapterId),
                  payoffChapterId: Value(payoffChapterId),
                  setupSceneId: Value(setupSceneId),
                  payoffSceneId: Value(payoffSceneId),
                  sortOrder: Value(nextSortOrder),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              ),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] Foreshadowings INSERT failed error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> updateForeshadowing({
    required String entryId,
    required ForeshadowingEdit edit,
    bool restoreHistory = false,
  }) async {
    if (edit.fields.isEmpty) {
      return;
    }
    try {
      await _database.transaction(() async {
        final current = await _database.foreshadowingDao.getById(entryId);
        if (current == null) {
          throw const FormatException('Foreshadowing was not found.');
        }
        if (edit.status case Present(:final value)) {
          _assertAllowedStatus(
            value,
            foreshadowingStatuses,
            fieldName: 'status',
          );
        }
        if (!restoreHistory && edit.title.isPresent) {
          final title = edit.title.orElse(current.title);
          if (title != current.title &&
              (await _database.foreshadowingDao.getAll()).any(
                (row) => row.id != entryId && row.title == title,
              )) {
            throw const FormatException('Foreshadowing title already exists.');
          }
        }
        final fields = edit.positions;
        if (fields.isNotEmpty) {
          final positions = <String, String?>{
            'setup_chapter_id': current.setupChapterId,
            'payoff_chapter_id': current.payoffChapterId,
            'setup_scene_id': current.setupSceneId,
            'payoff_scene_id': current.payoffSceneId,
          };
          final changed = {
            for (final entry in fields.entries)
              if (entry.value != positions[entry.key]) entry.key,
          };
          positions.addAll(fields);
          await _validateForeshadowingPositions(positions, changed: changed);
        }
        await (_database.update(
          _database.foreshadowings,
        )..where((row) => row.id.equals(entryId))).write(
          ForeshadowingsCompanion(
            title: _fieldValue(edit.title),
            setup: _fieldValue(edit.setup, (value) => value.trimRight()),
            payoff: _fieldValue(edit.payoff, (value) => value.trimRight()),
            status: _fieldValue(edit.status),
            setupChapterId: _fieldValue(edit.setupChapterId),
            payoffChapterId: _fieldValue(edit.payoffChapterId),
            setupSceneId: _fieldValue(edit.setupSceneId),
            payoffSceneId: _fieldValue(edit.payoffSceneId),
            updatedAt: Value(DateTime.now()),
          ),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=foreshadowings operation=UPDATE id=$entryId',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> _validateForeshadowingPositions(
    Map<String, String?> positions, {
    Set<String>? changed,
  }) async {
    final screenplay = await _database.screenplayDao.getRoot();
    for (final position in ['setup', 'payoff']) {
      final chapter = positions['${position}_chapter_id'];
      final scene = positions['${position}_scene_id'];
      if (chapter != null && scene != null) {
        throw const FormatException(
          'A position can reference either a chapter or a scene.',
        );
      }
      if ((screenplay != null && chapter != null) ||
          (screenplay == null && scene != null)) {
        throw const FormatException(
          'Position reference does not match the work type.',
        );
      }
      if (chapter != null &&
          (changed == null || changed.contains('${position}_chapter_id'))) {
        final target = await _database.chapterDao.getById(chapter);
        if (target == null || target.type == nodeTypeVolume) {
          throw const FormatException(
            'Position chapter was not found or is a volume.',
          );
        }
      }
      if (scene != null &&
          (changed == null || changed.contains('${position}_scene_id'))) {
        final target = await _database.screenplayDao.getScene(scene);
        if (target == null || target.screenplayId != screenplay!.id) {
          throw const FormatException('Position scene was not found.');
        }
      }
    }
  }

  Future<void> deleteForeshadowing(String entryId) async {
    await deleteEntityWithRelations(
      entityType: entityTypeForeshadowing,
      entityId: entryId,
      deleteEntityRow: () => _database.foreshadowingDao.softDelete(entryId),
    );
  }

  Future<NovelState?> getNovelState(String key) {
    return _database.novelStateDao.get(key);
  }

  Future<void> upsertNovelState({required String key, required String status}) {
    return _database.novelStateDao.upsert(key: key, status: status);
  }

  /// 当前故事状态快照，没有时返回 null。
  Future<NovelStateSnapshot?> getCurrentStateSnapshot() {
    return _database.novelStateSnapshotDao.getLatestActive();
  }

  Stream<NovelStateSnapshot?> watchCurrentStateSnapshot() {
    return _database.novelStateSnapshotDao.watchLatestActive();
  }

  /// 版本检查与快照切换在同一事务中，避免编辑期间覆写别处提交的新版本。
  Future<bool> writeCurrentStateSnapshot({
    required String content,
    String createdBy = novelStateSnapshotCreatedByChronicler,
    Optional<String?> expectedId = const Optional.absent(),
  }) => _database.transaction(() async {
    final current = await _database.novelStateSnapshotDao.getLatestActive();
    if (expectedId case Present(:final value)) {
      if (current?.id != value) {
        throw StateError('story_progress.snapshot_changed');
      }
    } else if (current?.content == content) {
      return false;
    }
    await _database.novelStateSnapshotDao.createSnapshot(
      content: content,
      createdBy: createdBy,
    );
    return true;
  });

  void _assertAllowedStatus(
    String value,
    List<String> allowedValues, {
    required String fieldName,
  }) {
    if (!allowedValues.contains(value)) {
      throw ArgumentError.value(
        value,
        fieldName,
        'Allowed values: ${allowedValues.join(', ')}',
      );
    }
  }

  int _countWords(String content) {
    return countTextUnits(content);
  }

  Future<void> _syncNovelWordCount() async {
    final novelWriteService = this.novelWriteService;
    final workId = novelId;
    if (novelWriteService == null || workId == null) {
      return;
    }
    final stats = await _database.chapterDao.getListStats();
    await novelWriteService.updateNovelWordCount(
      novelId: workId,
      wordCount: stats.totalWordCount,
    );
  }

  Future<int> _nextSortOrder<T extends Table, D>(TableInfo<T, D> table) async {
    final row = await _database
        .customSelect(
          'SELECT COALESCE(MAX(sort_order), -1) AS max_order FROM ${table.actualTableName}',
        )
        .getSingle();
    return row.read<int>('max_order') + 1;
  }

  Future<List<AgentRule>> getAgentRules() => _database.agentRuleDao.getAll();

  Stream<List<AgentRule>> watchAgentRules() =>
      _database.agentRuleDao.watchAll();

  Future<void> upsertAgentRule(AgentRule rule) =>
      _database.agentRuleDao.upsert(rule);

  Future<void> deleteAgentRule(String id) async {
    try {
      await _database.agentRuleDao.softDelete(id);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] UPDATE agent_rules soft delete id=$id error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> reorderAgentRules(List<String> ids) =>
      _database.agentRuleDao.reorder(ids);
}

Future<String> buildNovelContentDatabasePath(String novelId) async {
  final appSupportDir = await getApplicationSupportDirectory();
  final novelsDir = Directory(p.join(appSupportDir.path, 'novel_workspaces'));
  if (!await novelsDir.exists()) {
    await novelsDir.create(recursive: true);
  }
  // 存相对路径（相对 Application Support 根），避免沙盒容器变化（重装 / 备份恢复 /
  // 换机）后绝对路径失效；打开时由 NovelContentDatabase 工厂 resolve 为绝对并做
  // Windows 8.3 短路径归一化。
  return p.join('novel_workspaces', '$novelId.sqlite');
}
