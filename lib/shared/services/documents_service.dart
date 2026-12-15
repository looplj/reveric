// 职责: 世界观与素材文档的写入服务，支持多层级文件夹管理和文本文件/目录导入。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/utils/text_file_decoder.dart
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:easy_localization/easy_localization.dart';

import '../database/novel_content_database.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../models/optional.dart';
import '../utils/ai_path_name_check.dart';
import '../utils/short_entity_id.dart';
import '../utils/short_entity_id_allocator.dart';
import '../utils/text_file_decoder.dart';
import '../utils/unique_display_name.dart';

final _log = AppLogger.forModule('DocumentsService');

class DocumentsService {
  DocumentsService(
    this._database, {
    ShortEntityIdBuilder idBuilder = buildShortEntityId,
  }) : _buildEntityId = idBuilder;

  final NovelContentDatabase _database;
  final ShortEntityIdBuilder _buildEntityId;

  ShortEntityIdType _idType(String type, {required bool isFolder}) {
    return switch ((type, isFolder)) {
      (documentTypeLore, false) => ShortEntityIdType.loreDocument,
      (documentTypeLore, true) => ShortEntityIdType.loreFolder,
      (documentTypeMaterial, false) => ShortEntityIdType.materialsDocument,
      (documentTypeMaterial, true) => ShortEntityIdType.materialsFolder,
      _ => throw ArgumentError.value(
        type,
        'type',
        'Unsupported model-visible document type.',
      ),
    };
  }

  Future<bool> _idExists(String id) async {
    final row =
        await (_database.selectOnly(_database.documents)
              ..addColumns([_database.documents.id])
              ..where(_database.documents.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<void> _assertTitleAvailable({
    required String type,
    required String title,
    String? parentId,
    String? excludeId,
  }) async {
    if (nameHasAiPathStructuralChars(title)) {
      throw ArgumentError.value(
        title,
        'title',
        tr(LocaleKeys.commonNameHasPathChar),
      );
    }
    final available = await _database.documentDao.isTitleAvailable(
      type: type,
      title: title,
      parentId: parentId,
      excludeId: excludeId,
    );
    if (!available) {
      final location = parentId == null
          ? tr(LocaleKeys.commonRootDirectory)
          : tr(LocaleKeys.commonThisFolder);
      throw ArgumentError.value(
        title,
        'title',
        tr(
          LocaleKeys.commonDuplicateTitleIn,
          namedArgs: {'title': title, 'location': location},
        ),
      );
    }
  }

  Future<String> createDocument({
    required String type,
    String? parentId,
    String title = '',
    String? defaultTitle,
    String content = '',
    String tags = '',
    String category = '',
    String status = documentStatusActive,
  }) => _database.transaction(() async {
    await _checkParent(type, parentId);
    final now = DateTime.now();
    final nextSortOrder = await _nextSortOrder(parentId: parentId);
    final documentTitle = title.isNotEmpty || defaultTitle == null
        ? title
        : buildUniqueDisplayName(
            baseName: defaultTitle,
            existingNames: (await _getSiblings(type: type, parentId: parentId))
                .map((document) {
                  return document.title;
                }),
          );
    await _assertTitleAvailable(
      type: type,
      title: documentTitle,
      parentId: parentId,
    );
    try {
      return await insertWithShortEntityId(
        type: _idType(type, isFolder: false),
        tableName: 'documents',
        idExists: _idExists,
        buildId: _buildEntityId,
        insert: (id) => _database
            .into(_database.documents)
            .insert(
              DocumentsCompanion.insert(
                id: id,
                type: type,
                title: documentTitle,
                content: Value(content),
                status: Value(status),
                tags: Value(tags),
                category: Value(category),
                parentId: Value(parentId),
                isFolder: const Value(false),
                sortOrder: Value(nextSortOrder),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            ),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=documents operation=INSERT type=$type folder=false failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  });

  Future<String> createFolder({
    required String type,
    String? parentId,
    String title = '',
  }) => _database.transaction(() async {
    await _checkParent(type, parentId);
    final now = DateTime.now();
    final nextSortOrder = await _nextSortOrder(parentId: parentId);
    await _assertTitleAvailable(type: type, title: title, parentId: parentId);
    try {
      return await insertWithShortEntityId(
        type: _idType(type, isFolder: true),
        tableName: 'documents',
        idExists: _idExists,
        buildId: _buildEntityId,
        insert: (id) => _database
            .into(_database.documents)
            .insert(
              DocumentsCompanion.insert(
                id: id,
                type: type,
                title: title,
                content: const Value(''),
                status: const Value(documentStatusActive),
                tags: const Value(''),
                parentId: Value(parentId),
                isFolder: const Value(true),
                sortOrder: Value(nextSortOrder),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            ),
      );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=documents operation=INSERT type=$type folder=true failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  });

  /// 批量创建文档（同一 [type] + [parentId]）。
  ///
  /// 一次性解析 sortOrder 与唯一标题，并在一个事务中严格插入。标题去重语义与
  /// [createDocument] 一致：先对已存在的兄弟去重，再对本批内部去重。返回新建
  /// 文档 id（与入参同序）。
  Future<List<String>> createDocuments({
    required String type,
    String? parentId,
    required List<({String title, String content, String category})> entries,
  }) => _database.transaction(() async {
    await _checkParent(type, parentId);
    if (entries.isEmpty) {
      return const [];
    }
    final now = DateTime.now();
    final usedNames = <String>{
      for (final sibling in await _getSiblings(type: type, parentId: parentId))
        sibling.title.trim(),
    };
    var sortOrder = await _nextSortOrder(parentId: parentId);
    final idType = _idType(type, isFolder: false);
    try {
      final ids = <String>[];
      final reservedIds = <String>{};
      for (final entry in entries) {
        final title = buildUniqueDisplayName(
          baseName: entry.title,
          existingNames: usedNames,
        );
        usedNames.add(title);
        final currentSortOrder = sortOrder;
        final id = await insertWithShortEntityId(
          type: idType,
          tableName: 'documents',
          idExists: _idExists,
          reservedIds: reservedIds,
          buildId: _buildEntityId,
          insert: (candidate) => _database
              .into(_database.documents)
              .insert(
                DocumentsCompanion.insert(
                  id: candidate,
                  type: type,
                  title: title,
                  content: Value(entry.content),
                  status: const Value(documentStatusActive),
                  category: Value(entry.category),
                  parentId: Value(parentId),
                  isFolder: const Value(false),
                  sortOrder: Value(currentSortOrder),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              ),
        );
        ids.add(id);
        sortOrder += 1;
      }
      return ids;
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=documents operation=INSERT_BATCH type=$type failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  });

  Future<List<Document>> _getSiblings({
    required String type,
    required String? parentId,
  }) {
    return (_database.select(_database.documents)..where((table) {
          final parentCondition = parentId == null
              ? table.parentId.isNull()
              : table.parentId.equals(parentId);
          return table.type.equals(type) &
              parentCondition &
              table.deletedAt.equals(notDeletedSentinel);
        }))
        .get();
  }

  Future<void> _update(String id, Future<void> Function() action) async {
    try {
      await _database.transaction(action);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=documents operation=UPDATE id=$id',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<Document> _requireDocument(String id) async {
    final document = await _database.documentDao.getById(id);
    if (document == null) {
      throw StateError('document.unavailable');
    }
    return document;
  }

  Future<void> _checkParent(
    String type,
    String? parentId, {
    String? movingId,
  }) async {
    final visited = <String>{?movingId};
    while (parentId != null) {
      if (!visited.add(parentId)) {
        throw StateError('document.cycle');
      }
      final parent = await _requireDocument(parentId);
      if (!parent.isFolder || parent.type != type) {
        throw StateError('document.invalid_parent');
      }
      if (movingId == null) {
        return;
      }
      parentId = parent.parentId;
    }
  }

  Future<void> updateDocument({
    required String id,
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> tags = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
  }) => _update(id, () async {
    final existing = await _requireDocument(id);
    if (title case Present(:final value) when value != existing.title) {
      await _assertTitleAvailable(
        type: existing.type,
        title: value,
        parentId: existing.parentId,
        excludeId: id,
      );
    }
    if (status case Present(:final value)) {
      _assertAllowedStatus(value, documentStatuses, fieldName: 'status');
    }
    Value<String> field(Optional<String> input) => switch (input) {
      Present(:final value) => Value(value),
      Absent() => const Value.absent(),
    };
    await (_database.update(
      _database.documents,
    )..where((table) => table.id.equals(id))).write(
      DocumentsCompanion(
        title: field(title),
        content: switch (content) {
          Present(:final value) => Value(value.trimRight()),
          Absent() => const Value.absent(),
        },
        tags: field(tags),
        category: field(category),
        status: field(status),
        updatedAt: Value(DateTime.now()),
      ),
    );
  });

  Future<void> moveDocument({required String id, String? newParentId}) =>
      _update(id, () async {
        final existing = await _requireDocument(id);
        await _checkParent(existing.type, newParentId, movingId: id);
        await _assertTitleAvailable(
          type: existing.type,
          title: existing.title,
          parentId: newParentId,
          excludeId: id,
        );
        final nextSortOrder = await _nextSortOrder(parentId: newParentId);
        await (_database.update(
          _database.documents,
        )..where((table) => table.id.equals(id))).write(
          DocumentsCompanion(
            parentId: Value(newParentId),
            sortOrder: Value(nextSortOrder),
            updatedAt: Value(DateTime.now()),
          ),
        );
      });

  Future<void> deleteDocument(String id) async {
    await _database.transaction(() async {
      final children = _database.selectOnly(_database.documents)
        ..addColumns([_database.documents.id])
        ..where(
          _database.documents.parentId.equals(id) &
              _database.documents.deletedAt.equals(notDeletedSentinel),
        )
        ..limit(1);
      if (await children.getSingleOrNull() != null) {
        throw Exception('Cannot delete folder with children');
      }
      await _softDeleteDocument(id);
    });
  }

  Future<void> deleteDocumentRecursive(String id) async {
    await _database.transaction(() async {
      await _deleteDocumentRecursive(id);
    });
  }

  Future<void> _deleteDocumentRecursive(String id) async {
    final children = await _database.documentDao.getChildren(id);
    for (final child in children) {
      await _deleteDocumentRecursive(child.id);
    }
    await _softDeleteDocument(id);
  }

  Future<void> _softDeleteDocument(String id) async {
    try {
      await _database.documentDao.softDelete(id);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] UPDATE documents soft delete id=$id error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> reorderChildren({
    required String type,
    required String? parentId,
    required List<String> ids,
  }) => _update(ids.join(','), () async {
    final siblings = await _getSiblings(type: type, parentId: parentId);
    if (siblings.length != ids.length ||
        !ids.toSet().containsAll(siblings.map((doc) => doc.id))) {
      throw StateError('document.siblings_changed');
    }
    for (var i = 0; i < ids.length; i++) {
      await (_database.update(_database.documents)
            ..where((table) => table.id.equals(ids[i])))
          .write(DocumentsCompanion(sortOrder: Value(i)));
    }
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

  Future<int> _nextSortOrder({String? parentId}) async {
    final items =
        await (_database.select(_database.documents)..where(
              (table) => parentId == null
                  ? table.parentId.isNull()
                  : table.parentId.equals(parentId),
            ))
            .get();
    if (items.isEmpty) {
      return 0;
    }
    final maxSortOrder = items
        .map((item) => item.sortOrder)
        .reduce((a, b) => a > b ? a : b);
    return maxSortOrder + 1;
  }

  Future<String> ensureImportFolder({
    required String type,
    required String title,
    String? parentId,
  }) => _database.transaction(() async {
    final existing = await _database.documentDao.getDocumentByTitle(
      type: type,
      title: title,
      parentId: parentId,
    );
    if (existing != null && existing.isFolder) {
      return existing.id;
    }
    return createFolder(type: type, title: title, parentId: parentId);
  });

  Future<({int imported, int skipped})> importDirectory({
    required String type,
    required String directoryPath,
    String? parentId,
  }) async {
    final dir = Directory(directoryPath);
    final exists = dir.existsSync();
    _log.info(
      'directory import started type=$type exists=$exists '
      'pathKind=${_pathKind(directoryPath)}',
    );
    if (!exists) {
      _log.warning(
        'directory import failed: selected directory is not readable',
      );
      throw FileSystemException('Directory is not readable', directoryPath);
    }

    var imported = 0;
    var skipped = 0;
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync()..sort((a, b) => a.path.compareTo(b.path));
    } catch (error, stackTrace) {
      _log.error(
        'directory import enumeration failed pathKind=${_pathKind(directoryPath)}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }

    for (final entry in entries) {
      if (entry is File) {
        final result = await _importTextFile(
          type: type,
          file: entry,
          parentId: parentId,
        );
        imported += result.imported;
        skipped += result.skipped;
      } else if (entry is Directory) {
        final path = entry.path;
        final folderName = _baseName(path);
        if (folderName.isEmpty || folderName.startsWith('.')) continue;
        final folderId = await ensureImportFolder(
          type: type,
          title: folderName,
          parentId: parentId,
        );
        final sub = await importDirectory(
          type: type,
          directoryPath: entry.path,
          parentId: folderId,
        );
        imported += sub.imported;
        skipped += sub.skipped;
      }
    }

    _log.info(
      'directory import completed type=$type imported=$imported skipped=$skipped',
    );
    return (imported: imported, skipped: skipped);
  }

  Future<({int imported, int skipped})> importFile({
    required String type,
    required String filePath,
    String? parentId,
  }) {
    return _importTextFile(
      type: type,
      file: File(filePath),
      parentId: parentId,
    );
  }

  /// 批量导入多个文本文件。逐文件复用 [_importTextFile] 的扩展名过滤、
  /// 空文件跳过与同名 upsert 语义，汇总返回导入/跳过计数。
  Future<({int imported, int skipped})> importFiles({
    required String type,
    required List<String> filePaths,
    String? parentId,
  }) async {
    var imported = 0;
    var skipped = 0;
    for (final filePath in filePaths) {
      final result = await _importTextFile(
        type: type,
        file: File(filePath),
        parentId: parentId,
      );
      imported += result.imported;
      skipped += result.skipped;
    }
    return (imported: imported, skipped: skipped);
  }

  Future<({int imported, int skipped})> _importTextFile({
    required String type,
    required File file,
    required String? parentId,
  }) async {
    final name = _baseName(file.path);
    if (name.isEmpty || name.startsWith('.')) return (imported: 0, skipped: 0);

    final dotIndex = name.lastIndexOf('.');
    final ext = dotIndex > 0 ? name.substring(dotIndex + 1).toLowerCase() : '';
    if (ext != 'txt' && ext != 'md' && ext != 'csv') {
      return (imported: 0, skipped: 0);
    }

    final title = dotIndex > 0 ? name.substring(0, dotIndex) : name;

    try {
      final content = decodeImportedTextBytes(await file.readAsBytes());
      if (content.isEmpty) {
        return (imported: 0, skipped: 1);
      }

      await _upsertImportedDocument(
        type: type,
        parentId: parentId,
        title: title,
        content: content,
      );
      return (imported: 1, skipped: 0);
    } on FileSystemException catch (error, stackTrace) {
      _log.error(
        'document import file read failed extension=$ext',
        error: error,
        stackTrace: stackTrace,
      );
      return (imported: 0, skipped: 1);
    }
  }

  Future<void> _upsertImportedDocument({
    required String type,
    required String? parentId,
    required String title,
    required String content,
  }) => _database.transaction(() async {
    await _checkParent(type, parentId);
    final existing = await _database.documentDao.getDocumentByTitle(
      type: type,
      title: title,
      parentId: parentId,
    );
    if (existing != null) {
      await updateDocument(id: existing.id, content: Optional.present(content));
      return;
    }

    await createDocument(
      type: type,
      parentId: parentId,
      title: title,
      content: content.trimRight(),
    );
  });

  String _baseName(String path) {
    final normalized = path.endsWith(Platform.pathSeparator)
        ? path.substring(0, path.length - 1)
        : path;
    return normalized.split(Platform.pathSeparator).last;
  }

  String _pathKind(String path) {
    final uri = Uri.tryParse(path);
    if (uri != null && uri.scheme.isNotEmpty) {
      return uri.scheme;
    }
    return path.startsWith(Platform.pathSeparator) ? 'absolute' : 'relative';
  }
}
