// 职责: 统一世界观与素材的目录操作、正文编辑和审阅历史，拒绝跨来源写入。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/documents_service.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/document_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';
import 'working_overlay.dart';

typedef DocumentEditSource = ({
  String? sessionId,
  String? turnId,
  String toolName,
});

abstract interface class DocumentCommands {
  Future<String> createDocument(
    WorkRef work, {
    required String type,
    String? parentId,
    String title = '',
    String? defaultTitle,
    String content = '',
    String category = '',
  });
  Future<String> createFolder(
    WorkRef work, {
    required String type,
    String? parentId,
    required String title,
  });
  Future<void> updateDocument(
    DocumentRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> tags = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
  });
  Future<List<WorkingChange>> saveDocumentChanges(
    DocumentRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    DocumentEditSource? agent,
    String? expectedText,
  });
  Future<void> moveDocument(DocumentRef target, {required String? newParentId});
  Future<void> reorderChildren(
    WorkRef work, {
    required String type,
    required String? parentId,
    required List<String> ids,
  });
  Future<void> deleteDocument(DocumentRef target, {bool recursive = false});
}

final class LocalDocumentCommands implements DocumentCommands {
  const LocalDocumentCommands(this._content, this._overlay);

  final NovelContentService _content;
  final WorkingOverlayService _overlay;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('document.work_mismatch');
    }
  }

  @override
  Future<String> createDocument(
    WorkRef work, {
    required String type,
    String? parentId,
    String title = '',
    String? defaultTitle,
    String content = '',
    String category = '',
  }) {
    _check(work);
    return _content.documentsService.createDocument(
      type: type,
      parentId: parentId,
      title: title,
      defaultTitle: defaultTitle,
      content: content,
      category: category,
    );
  }

  @override
  Future<String> createFolder(
    WorkRef work, {
    required String type,
    String? parentId,
    required String title,
  }) {
    _check(work);
    return _content.documentsService.createFolder(
      type: type,
      parentId: parentId,
      title: title,
    );
  }

  @override
  Future<void> updateDocument(
    DocumentRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<String> tags = const Optional.absent(),
    Optional<String> status = const Optional.absent(),
  }) {
    _check(target.work);
    return _content.documentsService.updateDocument(
      id: target.documentId,
      title: title,
      content: content,
      category: category,
      tags: tags,
      status: status,
    );
  }

  @override
  Future<List<WorkingChange>> saveDocumentChanges(
    DocumentRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<String> content = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    DocumentEditSource? agent,
    String? expectedText,
  }) {
    _check(target.work);
    return _overlay.saveDocumentChanges(
      target.documentId,
      title: title,
      content: content,
      category: category,
      agent: agent,
      expectedText: expectedText,
    );
  }

  @override
  Future<void> moveDocument(
    DocumentRef target, {
    required String? newParentId,
  }) {
    _check(target.work);
    return _content.documentsService.moveDocument(
      id: target.documentId,
      newParentId: newParentId,
    );
  }

  @override
  Future<void> reorderChildren(
    WorkRef work, {
    required String type,
    required String? parentId,
    required List<String> ids,
  }) {
    _check(work);
    return _content.documentsService.reorderChildren(
      type: type,
      parentId: parentId,
      ids: List.unmodifiable(ids),
    );
  }

  @override
  Future<void> deleteDocument(DocumentRef target, {bool recursive = false}) {
    _check(target.work);
    return recursive
        ? _content.documentsService.deleteDocumentRecursive(target.documentId)
        : _content.documentsService.deleteDocument(target.documentId);
  }
}
