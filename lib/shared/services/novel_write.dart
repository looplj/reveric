// 职责: 小说元数据操作 — 创建、更新作品，移入回收站与恢复，并管理封面文件和内容库连接。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/database/novel_content_daos/novel_state_dao.dart
//   lib/shared/models/content_kind.dart
//   lib/shared/models/novel_type.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/logger/app_logger.dart
import 'dart:io';
import 'package:reveric/shared/models/asset_purpose.dart';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';

import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/content_kind.dart';
import '../models/novel_cover_input.dart';
import '../models/novel_type.dart';
import '../models/optional.dart';
import '../logger/app_logger.dart';
import '../utils/short_entity_id.dart';
import '../utils/storage_paths.dart';
import 'image_library_service.dart';
import 'documents_service.dart';
import 'novel_content.dart';
import 'screenplay_service.dart';

final _log = AppLogger.forModule('NovelWrite');

class NovelTitleConflictException implements Exception {
  const NovelTitleConflictException(this.title);

  final String title;

  @override
  String toString() => 'Novel title conflict: "$title"';
}

class NovelDraftReversionException implements Exception {
  const NovelDraftReversionException();

  @override
  String toString() => 'A work on the bookshelf cannot be moved back to draft.';
}

class NovelWriteService {
  NovelWriteService(
    this._database, {
    required this._onBeforeDeleteContentDatabase,
    required this._aroundDeleteNovel,
    required this._imageLibraryService,
    @visibleForTesting
    NovelContentDatabase Function(String path)? contentDatabaseFactory,
    @visibleForTesting this._seedNovelWorkspace,
    @visibleForTesting this._seedScreenplayWorkspace,
    @visibleForTesting
    Future<void> Function(NovelContentDatabase database)? closeContentDatabase,
  }) : _contentDatabaseFactory =
           contentDatabaseFactory ?? NovelContentDatabase.new,
       _closeContentDatabaseForCreation = closeContentDatabase;

  final AppDatabase _database;
  final Future<void> Function(String novelId, String databasePath)
  _onBeforeDeleteContentDatabase;
  final Future<bool> Function(String novelId, Future<bool> Function() delete)
  _aroundDeleteNovel;
  final ImageLibraryService _imageLibraryService;
  final NovelContentDatabase Function(String path) _contentDatabaseFactory;
  final Future<void> Function(NovelContentDatabase database)?
  _seedNovelWorkspace;
  final Future<void> Function(
    NovelContentDatabase database,
    int? plannedEpisodeCount,
  )?
  _seedScreenplayWorkspace;
  final Future<void> Function(NovelContentDatabase database)?
  _closeContentDatabaseForCreation;

  /// 先建好内容库，再登记作品行：登记失败只需删掉刚建的库文件，
  /// 不会留下没有内容库的作品记录。
  /// [populateContent] 在内容库初始化完成、作品登记之前写入初始内容（如导入章节），
  /// 失败则整个创建失败，作品不登记。
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
    Future<void> Function(NovelContentDatabase content)? populateContent,
  }) async {
    validateContentKind(contentKind);
    if (!draft) {
      await _ensureShelfTitleAvailable(title);
    }
    final novelId = buildShortEntityId(switch (contentKind) {
      contentKindScreenplay => ShortEntityIdType.screenplay,
      contentKindCanvas => ShortEntityIdType.canvas_work,
      _ => ShortEntityIdType.novel,
    });
    final contentDatabasePath = await buildNovelContentDatabasePath(novelId);
    try {
      await _initializeContentDatabase(
        contentDatabasePath: contentDatabasePath,
        contentKind: contentKind,
        plannedEpisodeCount: plannedEpisodeCount,
        setNovelOnboardingEligible: setNovelOnboardingEligible,
        populateContent: populateContent,
      );
      final coverAssetId = await _storeCoverFile(
        novelId: novelId,
        coverSourcePath: coverSourcePath,
      );
      await _database.transaction(() async {
        if (!draft) {
          await _ensureShelfTitleAvailable(title);
        }
        await _database.novelDao.create(
          id: novelId,
          title: title,
          authorName: authorName,
          description: description,
          coverAssetId: coverAssetId,
          contentDatabasePath: contentDatabasePath,
          tags: tags,
          category: category,
          type: type ?? novelTypeOriginal,
          contentKind: contentKind,
          sourceNovelId: sourceNovelId,
          draft: draft,
        );
      });
    } catch (error, stackTrace) {
      await _discardUnregisteredContentDatabase(
        contentDatabasePath,
        error,
        stackTrace,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
    return novelId;
  }

  /// 默认标题由界面本地化；登记前再查重，处理并发创建抢占同名的情况。
  Future<String> createCanvas({required String defaultTitle}) async {
    final base = defaultTitle.trim();
    if (base.isEmpty) {
      throw ArgumentError.value(defaultTitle, 'defaultTitle');
    }
    var number = 1;
    while (true) {
      final title = number == 1 ? base : '$base $number';
      number++;
      if (await _database.novelDao.getShelfByTitle(title) != null) {
        continue;
      }
      try {
        return await createNovel(
          title: title,
          description: '',
          contentKind: contentKindCanvas,
          setNovelOnboardingEligible: false,
        );
      } on NovelTitleConflictException {
        // 登记事务中被另一创建占用，重选默认标题；失败的新库已由 createNovel 收尾。
      }
    }
  }

  Future<void> _initializeContentDatabase({
    required String contentDatabasePath,
    required String contentKind,
    required int? plannedEpisodeCount,
    required bool setNovelOnboardingEligible,
    required Future<void> Function(NovelContentDatabase content)?
    populateContent,
  }) async {
    final contentDatabase = _contentDatabaseFactory(contentDatabasePath);
    Object? operationError;
    try {
      if (contentKind == contentKindCanvas) {
        await ScreenplayService(contentDatabase).createCanvasStructure();
      } else if (contentKind == contentKindScreenplay) {
        final seedScreenplay = _seedScreenplayWorkspace;
        if (seedScreenplay == null) {
          await ScreenplayService(
            contentDatabase,
          ).createInitialStructure(plannedEpisodeCount: plannedEpisodeCount);
        } else {
          await seedScreenplay(contentDatabase, plannedEpisodeCount);
        }
      } else {
        final seedNovel = _seedNovelWorkspace;
        if (seedNovel == null) {
          await contentDatabase.seedDefaultWorkspace();
        } else {
          await seedNovel(contentDatabase);
        }
        if (setNovelOnboardingEligible) {
          try {
            await contentDatabase.novelStateDao.upsert(
              key: 'novel_onboarding',
              status: 'eligible',
            );
          } catch (error, stackTrace) {
            _log.error(
              '[DB][novel_states][UPSERT] key=novel_onboarding status=eligible failed path=$contentDatabasePath',
              error: error,
              stackTrace: stackTrace,
            );
            rethrow;
          }
        }
      }
      await populateContent?.call(contentDatabase);
    } catch (error, stackTrace) {
      operationError = error;
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      try {
        final closeContentDatabase = _closeContentDatabaseForCreation;
        if (closeContentDatabase == null) {
          await contentDatabase.close();
        } else {
          await closeContentDatabase(contentDatabase);
        }
      } catch (error, stackTrace) {
        if (operationError == null) {
          rethrow;
        }
        _log.error(
          '[DB][content][CLOSE] failed after create failure path=$contentDatabasePath',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// 创建失败的收尾：作品尚未登记，只需删掉刚建的内容库文件。
  /// 收尾本身失败只记日志，不覆盖原始错误。
  Future<void> _discardUnregisteredContentDatabase(
    String contentDatabasePath,
    Object creationError,
    StackTrace creationStackTrace,
  ) async {
    try {
      await NovelContentDatabase.closeCached(contentDatabasePath);
      await NovelContentDatabase.deleteFiles(contentDatabasePath);
    } catch (error, stackTrace) {
      _log.error(
        '[DB][novel_content_database][DISCARD] failed path=$contentDatabasePath; original=$creationError',
        error: error,
        stackTrace: stackTrace,
      );
      _log.error(
        '[DB][novels][CREATE] original failure path=$contentDatabasePath',
        error: creationError,
        stackTrace: creationStackTrace,
      );
    }
  }

  /// 快速开书：用占位标题建一部最小作品（原创、无简介/分类/标签/封面），
  /// 返回新作品 id。其余设定留给编辑器内的创作向导 onboarding 引导补全。
  /// [untitledTitle] 由调用方按当前 locale 传入（如「未命名作品」）。
  Future<String> createQuickStartNovel({required String untitledTitle}) async {
    return createNovel(
      title: untitledTitle,
      description: '',
      category: '',
      type: novelTypeOriginal,
      tags: const [],
      draft: true,
    );
  }

  /// 首页快速创建短剧剧本：使用本地化默认标题建一部最小剧本，重名时自动追加序号。
  Future<String> createQuickStartScreenplay({
    required String defaultTitle,
  }) async {
    final base = defaultTitle.trim();
    if (base.isEmpty) {
      throw ArgumentError.value(defaultTitle, 'defaultTitle');
    }
    var number = 1;
    while (true) {
      final title = number == 1 ? base : '$base $number';
      number++;
      if (await _database.novelDao.getShelfByTitle(title) != null) {
        continue;
      }
      try {
        return await createNovel(
          title: title,
          description: '',
          contentKind: contentKindScreenplay,
          setNovelOnboardingEligible: false,
        );
      } on NovelTitleConflictException {
        // 登记事务中被另一创建占用，重选默认标题；失败的新库已由 createNovel 收尾。
      }
    }
  }

  /// 导入剧本：以源文件名建一部空剧本，原文整份存为同名资料，交给 AI 按提示词改编。
  /// 书架上已有同名作品时依次追加「 (2)」「 (3)」…，资料标题保持 [title]，返回新作品 id。
  Future<String> createImportedScreenplay({
    required String title,
    required String sourceContent,
  }) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await createNovel(
          title: attempt == 1 ? title : '$title ($attempt)',
          description: '',
          contentKind: contentKindScreenplay,
          populateContent: (content) =>
              DocumentsService(content).createDocument(
                type: documentTypeMaterial,
                title: title,
                content: sourceContent,
              ),
        );
      } on NovelTitleConflictException {
        if (attempt >= 99) {
          rethrow;
        }
      }
    }
  }

  /// 「加入书架」：清除快速开书占位标记，让作品正式进入书库。
  /// 供界面「加入书架」入口调用。
  Future<void> clearNovelDraft(String novelId) async {
    try {
      await _database.transaction(() async {
        final novel = await _database.novelDao.get(novelId);
        if (novel == null || !novel.draft) {
          return;
        }
        await _ensureShelfTitleAvailable(novel.title, excludingId: novel.id);
        await _database.novelDao.updateDraft(id: novelId, draft: false);
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB][novels][PUBLISH] failed id=$novelId',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 移入回收站：停止该作品的会话并关闭内容库，作品及其会话、文件原样保留，
  /// 到期后由 StorageCleanupService 彻底删除。
  /// 作品不存在时返回 false，导入失败的回滚可直接调用收尾。
  Future<bool> deleteNovel(String novelId) {
    // 进入删除保护后再查库，查询期间也不能建立新的 MCP 租约。
    return _aroundDeleteNovel(novelId, () async {
      final novel = await _database.novelDao.get(novelId);
      if (novel == null) {
        return false;
      }
      await _closeContentDatabase(novelId, novel.contentDatabasePath);
      try {
        return await _database.novelDao.softDelete(novelId) > 0;
      } catch (error, stackTrace) {
        _log.error(
          '[DB][novels][SOFT_DELETE] failed id=$novelId',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    });
  }

  /// 从回收站恢复；书架作品与现有书架作品重名时抛 [NovelTitleConflictException]。
  Future<void> restoreNovel(String novelId) async {
    try {
      await _database.transaction(() async {
        final novel = await _database.novelDao.getDeleted(novelId);
        if (novel == null) {
          throw StateError('Deleted work not found: $novelId');
        }
        if (!novel.draft) {
          await _ensureShelfTitleAvailable(novel.title);
        }
        await _database.novelDao.restore(novelId);
      });
    } on NovelTitleConflictException {
      rethrow;
    } catch (error, stackTrace) {
      _log.error(
        '[DB][novels][RESTORE] failed id=$novelId',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 按字段部分更新作品，未提供的字段保持库里的当前值。
  /// 封面文件在事务外导入；事务内读当前行完成存在性校验和书架查重。
  /// 事务内校验失败时，已导入的封面资产没有作品引用，不回收，留给统一的数据清理。
  Future<void> updateNovel({
    required String novelId,
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  }) async {
    final coverAssetId = await _resolveCoverAssetId(novelId, cover);
    await _database.transaction(() async {
      final novel = await _database.novelDao.get(novelId);
      if (novel == null) {
        throw StateError('workspace.work_unavailable');
      }
      if (!novel.draft && title is Present<String>) {
        await _ensureShelfTitleAvailable(title.value, excludingId: novelId);
      }
      await _database.novelDao.updateDetails(
        id: novelId,
        title: title.toValue(),
        description: description.toValue(),
        authorName: authorName.toValue(),
        coverAssetId: coverAssetId.toValue(),
        tags: tags.toValue(),
        category: category.toValue(),
        type: type.toValue(),
      );
      // 类型变化后来源作品是否合法要按新类型重新校验，所以没改来源也要重写一次。
      final typeChanged = type is Present<String> && type.value != novel.type;
      if (sourceNovelId.isPresent || typeChanged) {
        await _database.novelDao.updateSourceNovel(
          id: novelId,
          sourceNovelId: sourceNovelId.orElse(novel.sourceNovelId),
        );
      }
    });
  }

  /// 更新 AI 工具传入的作品元数据字段，不读取/回写未变更字段。
  Future<void> updateNovelMetadata({
    required String novelId,
    Optional<String> title = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
    Optional<bool> draft = const Optional.absent(),
  }) async {
    final addToShelf = draft is Present<bool> && !draft.value;
    final hasMetadata =
        title.isPresent ||
        authorName.isPresent ||
        description.isPresent ||
        tags.isPresent ||
        category.isPresent ||
        status.isPresent;
    if (!hasMetadata && !draft.isPresent) {
      return;
    }
    await _database.transaction(() async {
      if (title.isPresent || draft.isPresent) {
        final novel = await _database.novelDao.get(novelId);
        if (novel == null) {
          throw StateError('Novel not found: $novelId');
        }
        if (draft is Present<bool> && draft.value && !novel.draft) {
          throw const NovelDraftReversionException();
        }
        if (addToShelf || !novel.draft) {
          await _ensureShelfTitleAvailable(
            title.orElse(novel.title),
            excludingId: novelId,
          );
        }
        if (!hasMetadata) {
          if (addToShelf && novel.draft) {
            await _database.novelDao.updateDraft(id: novelId, draft: false);
          }
          return;
        }
      }
      final updated = await _database.novelDao.updateMetadata(
        id: novelId,
        title: title.toValue(),
        authorName: authorName.toValue(),
        description: description.toValue(),
        tags: tags.toValue(),
        category: category.toValue(),
        status: status.toValue(),
        draft: addToShelf ? const Value(false) : const Value.absent(),
      );
      if (updated == 0) {
        throw StateError('Novel not found: $novelId');
      }
    });
  }

  /// 内容编辑只更新所属作品的时间，保留主记录的元数据与字数。
  /// 尚未绑定到作品的内容库（初始化、导入）不参与书库排序。
  Future<void> markContentEdited(String novelId) async {
    final novel = await _database.novelDao.get(novelId);
    if (novel == null) {
      return;
    }
    await _database.novelDao.updateMetadata(id: novel.id);
  }

  Future<void> updateNovelWordCount({
    required String novelId,
    required int wordCount,
  }) async {
    await _database.novelDao.updateWordCount(id: novelId, wordCount: wordCount);
  }

  Future<void> updateNovelStatus({
    required String novelId,
    required String status,
  }) async {
    await _database.novelDao.updateStatus(id: novelId, status: status);
  }

  Future<void> _ensureShelfTitleAvailable(
    String title, {
    String? excludingId,
  }) async {
    final existing = await _database.novelDao.getShelfByTitle(title);
    if (existing != null && existing.id != excludingId) {
      throw NovelTitleConflictException(title);
    }
  }

  Future<String> ensureNovelContentDatabasePath(Novel novel) async {
    final existingPath = novel.contentDatabasePath;
    if (existingPath != null && existingPath.isNotEmpty) {
      // 解析存储路径后检查内容库是否存在。
      final resolvedPath = RevericPaths.resolveDatabasePath(existingPath);
      final exists = await File(resolvedPath).exists();
      if (exists) {
        final contentDatabase = NovelContentDatabase(existingPath);
        if (novel.contentKind != contentKindCanvas) {
          await contentDatabase.seedDefaultWorkspace();
        }
        await contentDatabase.close();
        // 返回存储原值（相对路径），保持其作为 Riverpod family key 的一致性。
        return existingPath;
      }
    }

    final databasePath = await buildNovelContentDatabasePath(novel.id);
    final contentDatabase = NovelContentDatabase(databasePath);
    if (novel.contentKind == contentKindCanvas) {
      await ScreenplayService(contentDatabase).createCanvasStructure();
    } else {
      await contentDatabase.seedDefaultWorkspace();
    }
    await contentDatabase.close();
    await _database.novelDao.updateContentDatabasePath(
      id: novel.id,
      contentDatabasePath: databasePath,
    );
    return databasePath;
  }

  Future<String?> _storeCoverFile({
    required String novelId,
    required String? coverSourcePath,
  }) async {
    if (coverSourcePath == null || coverSourcePath.isEmpty) {
      return null;
    }
    return _importCoverFile(novelId: novelId, sourcePath: coverSourcePath);
  }

  Future<String> _importCoverFile({
    required String novelId,
    required String sourcePath,
  }) async {
    final asset = await _imageLibraryService.importFile(
      sourcePath,
      novelId: novelId,
      purpose: AssetPurpose.cover,
    );
    return asset.id;
  }

  Future<void> _closeContentDatabase(
    String novelId,
    String? databasePath,
  ) async {
    if (databasePath == null || databasePath.isEmpty) {
      return;
    }
    try {
      // 回调用存储原值（相对路径）作 key 失效相关 provider；closeCached 内部会
      // resolve 到当前根以关闭缓存连接。
      await _onBeforeDeleteContentDatabase(novelId, databasePath);
      await NovelContentDatabase.closeCached(databasePath);
    } catch (error, stackTrace) {
      _log.error(
        '[DB][novel_content_database][CLOSE] failed path=$databasePath',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// 把封面编辑换算成要写入的资产 ID；本地文件在这里导入图片库。
  Future<Optional<String?>> _resolveCoverAssetId(
    String novelId,
    Optional<NovelCoverInput?> cover,
  ) async {
    return switch (cover) {
      Absent() => const Optional.absent(),
      Present(value: null) => const Optional.present(null),
      Present(value: NovelCoverAsset(:final assetId)) => Optional.present(
        assetId,
      ),
      Present(value: NovelCoverFile(:final sourcePath)) => Optional.present(
        await _importCoverFile(novelId: novelId, sourcePath: sourcePath),
      ),
    };
  }
}

extension<T> on Optional<T> {
  Value<T> toValue() => switch (this) {
    Absent() => Value<T>.absent(),
    Present(:final value) => Value(value),
  };
}
