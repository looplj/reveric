// 职责: Timeline 大纲服务 — 负责结构化大纲的创建、读取、保存与删除。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/outline.dart
//   lib/shared/utils/unique_display_name.dart
//   lib/shared/logger/app_logger.dart
import '../database/novel_content_database.dart';
import '../logger/app_logger.dart';
import '../models/outline.dart';
import '../models/outline_edit.dart';
import '../utils/ai_path_name_check.dart';
import '../utils/short_entity_id.dart';
import '../utils/short_entity_id_allocator.dart';
import '../utils/unique_display_name.dart';

final _log = AppLogger.forModule('OutlineService');

/// 同一内容库内的只读入口，供本机查询、导出和历史审阅使用。
final class OutlineReader {
  const OutlineReader(this._database);
  final NovelContentDatabase _database;

  Future<List<OutlineDraft>> getAll() => _database.outlineDao.getAll();

  Future<OutlineDraft?> getByDocumentId(String documentId) =>
      _database.outlineDao.getByDocumentId(documentId);

  Future<OutlineDraft?> getByTitle(String title) =>
      _database.transaction(() async {
        final row = await _database.outlineDao.getOutlineRowByTitle(title);
        return row == null ? null : getByDocumentId(row.documentId);
      });

  Future<Set<String>> allBeatIds(String id) async =>
      (await _database.outlineDao.getBeatRows(id)).map((row) => row.id).toSet();
}

class OutlineService {
  OutlineService(
    this._database, {
    ShortEntityIdBuilder idBuilder = buildShortEntityId,
  }) : _buildEntityId = idBuilder;

  final NovelContentDatabase _database;
  final ShortEntityIdBuilder _buildEntityId;

  /// 大纲标题是 AI 路径 `/outlines/{title}` 的键；结构字符会让路径截断或错位。
  void _assertTitlePathSafe(String title) {
    if (nameHasAiPathStructuralChars(title)) {
      throw ArgumentError.value(
        title,
        'title',
        'Outline title must not contain "?" or "/" (AI path separators)',
      );
    }
  }

  Future<String> createOutline({
    String? defaultTitle,
    String content = '',
    String status = outlineStatusPending,
    int startChapterNum = 1,
    List<OutlineBeatDraft> beats = const [],
  }) async {
    try {
      return await _database.transaction(() async {
        final now = DateTime.now();
        final existingItems = await _database.outlineDao.getOutlineRows();
        final title = defaultTitle == null
            ? existingItems.isEmpty
                  ? '主线'
                  : ''
            : buildUniqueDisplayName(
                baseName: defaultTitle,
                existingNames: existingItems.map((item) {
                  return item.title;
                }),
              );
        _assertTitlePathSafe(title);
        final nextSortOrder = existingItems.isEmpty
            ? 0
            : existingItems
                      .map((item) => item.sortOrder)
                      .reduce(
                        (value, element) => value > element ? value : element,
                      ) +
                  1;
        final documentId = await insertWithShortEntityId(
          type: ShortEntityIdType.outline,
          tableName: 'outlines',
          primaryKeyColumn: 'document_id',
          idExists: _database.outlineDao.outlineIdExists,
          buildId: _buildEntityId,
          insert: (id) => _database.outlineDao.insertOutline(
            Outline(
              documentId: id,
              title: title,
              content: content.trimRight(),
              status: status,
              startChapterNum: startChapterNum < 1 ? 1 : startChapterNum,
              sortOrder: nextSortOrder,
              createdAt: now,
              updatedAt: now,
              deletedAt: notDeletedSentinel,
            ),
          ),
        );
        await _replaceBeats(
          documentId,
          beats.map((beat) => beat.copyWith(isNew: true)).toList(),
          creatingOutline: true,
        );
        return documentId;
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=outlines op=INSERT failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<String> _resolveUniqueTitle(
    String title, {
    String? excludingDocumentId,
  }) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      return '';
    }
    final existingItems = await _database.outlineDao.getOutlineRows();
    return buildUniqueDisplayName(
      baseName: normalizedTitle,
      existingNames: existingItems
          .where((item) => item.documentId != excludingDocumentId)
          .map((item) => item.title),
    );
  }

  /// 将外部文本作为一个独立的大纲导入，沿用创建大纲时的标题去重与排序规则。
  Future<String> importOutline({
    required String title,
    required String content,
  }) async {
    return createOutline(defaultTitle: title, content: content);
  }

  Future<OutlineDraft> updateOutline(String id, OutlineEdit edit) =>
      _update(id, edit, restoreDeleted: false);

  /// Only trusted historical snapshots may restore same-outline tombstones.
  Future<OutlineDraft> restoreFields(String id, OutlineEdit edit) =>
      _update(id, edit, restoreDeleted: true);

  Future<OutlineDraft> _update(
    String id,
    OutlineEdit edit, {
    required bool restoreDeleted,
  }) async {
    final dao = _database.outlineDao;
    List<OutlineBeatDraft> submitted = const [];
    try {
      final saved = await _database.transaction(() async {
        final current = await dao.getByDocumentId(id);
        if (current == null) {
          throw ArgumentError('Outline is no longer available.');
        }
        if (edit.isEmpty) {
          return current;
        }
        var title = edit.title.orElse(current.title);
        if (!restoreDeleted && edit.title.isPresent) {
          _assertTitlePathSafe(title);
          title = await _resolveUniqueTitle(title, excludingDocumentId: id);
        }
        final start = edit.startChapterNum.orElse(current.startChapterNum);
        final status = edit.status.orElse(current.status);
        if (!restoreDeleted &&
            edit.status.isPresent &&
            !outlineStatuses.contains(status)) {
          throw ArgumentError('Invalid outline status.');
        }
        await dao.updateActiveOutline(
          Outline(
            documentId: id,
            title: title,
            content: edit.content.isPresent
                ? edit.content.orElse('').trimRight()
                : current.content,
            status: status,
            startChapterNum:
                !restoreDeleted && edit.startChapterNum.isPresent && start < 1
                ? 1
                : start,
            sortOrder: current.sortOrder,
            createdAt: current.createdAt,
            updatedAt: DateTime.now(),
            deletedAt: notDeletedSentinel,
          ),
        );
        if (edit.hasBeatChanges) {
          submitted = edit.applyBeats(current.beats);
          await _replaceBeats(id, submitted, restoreDeleted: restoreDeleted);
        }
        return (await dao.getByDocumentId(id))!;
      });
      for (var index = 0; index < submitted.length; index++) {
        submitted[index].acceptPersistedIdentity(saved.beats[index].id);
      }
      return saved;
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=outlines,outline_beats op=UPDATE id=$id failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  OutlineBeatDraft createBeatDraft({
    String title = '',
    String content = '',
    String status = outlineStatusPending,
    int chapterCount = 1,
    int sortOrder = 0,
  }) {
    return OutlineBeatDraft(
      id: _buildEntityId(ShortEntityIdType.outlineBeat),
      isNew: true,
      title: title,
      content: content,
      status: status,
      chapterCount: chapterCount,
      sortOrder: sortOrder,
    );
  }

  Future<void> _replaceBeats(
    String outlineDocumentId,
    List<OutlineBeatDraft> beats, {
    bool restoreDeleted = false,
    bool creatingOutline = false,
  }) async {
    final retainedIdsSeen = <String>{};
    for (final beat in beats) {
      if (beat.id.trim().isEmpty) {
        throw ArgumentError('Beat IDs must be nonempty.');
      }
      if (!creatingOutline && !beat.isNew && !retainedIdsSeen.add(beat.id)) {
        throw ArgumentError('Existing beat IDs must be unique.');
      }
      if (!restoreDeleted &&
          (!outlineStatuses.contains(beat.status) || beat.chapterCount < 1)) {
        throw ArgumentError('Invalid outline beat status or chapter count.');
      }
    }

    final currentRows = creatingOutline
        ? const <OutlineBeat>[]
        : await _database.outlineDao.getBeatRows(outlineDocumentId);
    final currentById = {for (final row in currentRows) row.id: row};
    for (final beat in beats) {
      if (creatingOutline || beat.isNew) {
        continue;
      }
      final current = currentById[beat.id];
      if (current == null) {
        throw ArgumentError('Beat ${beat.id} is not part of this outline.');
      }
      if (!restoreDeleted && current.deletedAt != notDeletedSentinel) {
        throw ArgumentError('Beat ${beat.id} has been deleted.');
      }
    }

    final now = DateTime.now();
    final retainedIds = {
      for (final beat in beats)
        if (!creatingOutline && !beat.isNew) beat.id,
    };
    if (!creatingOutline) {
      await _database.outlineDao.softDeleteActiveBeatsExcept(
        outlineDocumentId,
        retainedIds,
        now,
      );
    }

    final reservedIds = <String>{};
    for (var index = 0; index < beats.length; index++) {
      final beat = beats[index];
      if (creatingOutline || beat.isNew) {
        var useCandidate = beat.id.isNotEmpty;
        await insertWithShortEntityId(
          type: ShortEntityIdType.outlineBeat,
          tableName: 'outline_beats',
          idExists: _database.outlineDao.beatIdExists,
          reservedIds: reservedIds,
          buildId: (type) {
            if (useCandidate) {
              useCandidate = false;
              return beat.id;
            }
            return _buildEntityId(type);
          },
          insert: (id) => _database.outlineDao.insertBeat(
            OutlineBeat(
              id: id,
              outlineDocumentId: outlineDocumentId,
              title: beat.title.trim(),
              content: beat.content.trimRight(),
              status: beat.status,
              chapterCount: beat.chapterCount,
              sortOrder: index,
              createdAt: now,
              updatedAt: now,
              deletedAt: notDeletedSentinel,
            ),
          ),
        );
        continue;
      }

      final previous = currentById[beat.id]!;
      final row = OutlineBeat(
        id: beat.id,
        outlineDocumentId: outlineDocumentId,
        title: beat.title.trim(),
        content: beat.content.trimRight(),
        status: beat.status,
        chapterCount: beat.chapterCount,
        sortOrder: index,
        createdAt: previous.createdAt,
        updatedAt: previous.updatedAt,
        deletedAt: notDeletedSentinel,
      );
      if (row != previous) {
        await _database.outlineDao.updateBeat(
          row.copyWith(updatedAt: now),
          restoreDeleted: restoreDeleted,
        );
      }
    }
  }

  Future<void> deleteOutline(String documentId) async {
    try {
      await _database.outlineDao.softDelete(documentId);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=outlines,outline_beats op=UPDATE id=$documentId failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
