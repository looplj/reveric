// 职责: 统一图鉴条目的创建、字段更新、审阅、照片管理和软删除。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/item_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

typedef ItemEditSource = ({String? sessionId, String? turnId, String toolName});

abstract interface class ItemCommands {
  Future<String> createItem(
    WorkRef work, {
    required String type,
    String? defaultTitle,
    String? title,
    String content = '',
    String category = '',
    List<String> photoIds = const [],
  });

  /// 原有移动端直接保存路径。
  Future<void> updateItem(
    ItemRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
  });

  /// 桌面手动保存会提交历史；Agent 修改保留待审字段和发起回合。
  Future<List<WorkingChange>> saveItemChanges(
    ItemRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<SubjectPhoto>> photos = const Optional.absent(),
    List<SubjectPhoto>? expectedPhotos,
    ItemEditSource? agent,
  });

  Future<void> deleteItem(ItemRef target);
  Future<void> addPhotos(ItemRef target, List<String> assetIds);
  Future<void> removePhoto(ItemRef target, String assetId);
  Future<void> renamePhoto(ItemRef target, String assetId, String name);
}

final class LocalItemCommands implements ItemCommands {
  const LocalItemCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('item.work_mismatch');
    }
  }

  /// 先核对素材库中的图片，再进入作品库事务。共享素材没有作品归属。
  Future<void> _checkPhotos(WorkRef work, Iterable<String> ids) async {
    final library = _content.imageLibraryService;
    if (library == null) {
      throw StateError('item.image_library_unavailable');
    }
    for (final id in ids.toSet()) {
      final asset = await library.getAsset(id);
      if (asset == null ||
          (asset.novelId != null && asset.novelId != work.workId)) {
        throw ArgumentError.value(
          id,
          'assetId',
          'Image is unavailable in this work',
        );
      }
    }
  }

  @override
  Future<String> createItem(
    WorkRef work, {
    required String type,
    String? defaultTitle,
    String? title,
    String content = '',
    String category = '',
    List<String> photoIds = const [],
  }) async {
    _check(work);
    if (photoIds.isNotEmpty) {
      await _checkPhotos(work, photoIds);
    }
    return _content.createItem(
      type: type,
      defaultTitle: defaultTitle,
      title: title,
      content: content,
      category: category,
      photoIds: photoIds,
    );
  }

  @override
  Future<void> updateItem(
    ItemRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
  }) {
    _check(target.work);
    return _content.updateItem(
      entryId: target.itemId,
      title: title,
      content: content,
      category: category,
      status: status,
    );
  }

  @override
  Future<List<WorkingChange>> saveItemChanges(
    ItemRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<SubjectPhoto>> photos = const Optional.absent(),
    List<SubjectPhoto>? expectedPhotos,
    ItemEditSource? agent,
  }) async {
    _check(target.work);
    if (photos case Present(:final value) when value.isNotEmpty) {
      await _checkPhotos(target.work, value.map((photo) => photo.assetId));
    }
    return _overlay.saveItemChanges(
      target.itemId,
      title: title,
      content: content,
      category: category,
      photos: photos,
      expectedPhotos: expectedPhotos,
      agent: agent,
    );
  }

  @override
  Future<void> deleteItem(ItemRef target) {
    _check(target.work);
    return _content.deleteItem(target.itemId);
  }

  @override
  Future<void> addPhotos(ItemRef target, List<String> assetIds) async {
    _check(target.work);
    if (assetIds.isNotEmpty) {
      await _checkPhotos(target.work, assetIds);
    }
    return _content.addItemPhotos(target.itemId, assetIds);
  }

  @override
  Future<void> removePhoto(ItemRef target, String assetId) {
    _check(target.work);
    return _content.removeItemPhoto(target.itemId, assetId);
  }

  @override
  Future<void> renamePhoto(ItemRef target, String assetId, String name) {
    _check(target.work);
    return _content.renameItemPhoto(target.itemId, assetId, name);
  }
}
