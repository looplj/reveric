// 职责: 按作品、目录及文档身份查询世界观与素材。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/database/novel_content_daos/document_dao.dart
//   lib/shared/providers/document_providers.dart

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class DocumentQueries {
  Stream<List<Document>> watchDocuments(WorkRef work, String type);
  Future<List<Document>> getDocuments(WorkRef work, String type);
  Future<Document?> getDocument(DocumentRef target);
  Future<Document?> findByNamePath(
    WorkRef work, {
    required String type,
    required List<String> namePath,
  });
  Future<List<Document>> getChildren(WorkRef work, String? parentId);
  Future<bool> isTitleAvailable(
    WorkRef work, {
    required String type,
    required String title,
    String? parentId,
    String? excludeId,
  });
}

final class LocalDocumentQueries implements DocumentQueries {
  const LocalDocumentQueries(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('document.work_mismatch');
    }
  }

  @override
  Stream<List<Document>> watchDocuments(WorkRef work, String type) {
    _check(work);
    return _content.database.documentDao.watchByType(type);
  }

  @override
  Future<List<Document>> getDocuments(WorkRef work, String type) {
    _check(work);
    return _content.getDocumentsByType(type);
  }

  @override
  Future<Document?> getDocument(DocumentRef target) {
    _check(target.work);
    return _content.database.documentDao.getById(target.documentId);
  }

  @override
  Future<Document?> findByNamePath(
    WorkRef work, {
    required String type,
    required List<String> namePath,
  }) {
    _check(work);
    return _content.database.documentDao.getDocumentByNamePath(
      type: type,
      namePath: namePath,
    );
  }

  @override
  Future<List<Document>> getChildren(WorkRef work, String? parentId) {
    _check(work);
    return _content.database.documentDao.getChildren(parentId);
  }

  @override
  Future<bool> isTitleAvailable(
    WorkRef work, {
    required String type,
    required String title,
    String? parentId,
    String? excludeId,
  }) {
    _check(work);
    return _content.database.documentDao.isTitleAvailable(
      type: type,
      title: title,
      parentId: parentId,
      excludeId: excludeId,
    );
  }
}
