// 职责: 按作品保存不可变的建模源码和版本摘要，引用本机道具库中的 GLB。
// 关联文件:
//   lib/shared/services/director/model_build_orchestrator.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/bob_runner.dart
//   lib/shared/database/novel_content_daos/script_revisions.dart
// 遵循的 Rules: .agents/rules/file-access.md
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../models/director/local_prop.dart';
import '../../database/novel_content_database.dart';
import '../../database/novel_content_daos/script_revisions.dart';
import 'bob_runner.dart';

class ModelLibrary {
  ModelLibrary(String workId, NovelContentDatabase database)
    : _store = ScriptRevisionStore.model(database, workId) {
    if (workId.trim().isEmpty) {
      throw const BobException('invalid_argument', 'A work ID is required.');
    }
  }

  final ScriptRevisionStore _store;

  static final _id = RegExp(r'^model_[a-f0-9]{32}$');
  static const _missing = BobException(
    'not_found',
    'Model revision not found in this work.',
  );
  static const _conflict = BobException(
    'conflict',
    'Model changed. Read the latest revision before editing.',
  );
  static final _publishing = <(String, String, int)>{};

  void _validate(String id, int? revision) {
    if (!_id.hasMatch(id) || (revision != null && revision < 1)) {
      throw const BobException(
        'invalid_argument',
        'Expected a model_id and positive revision.',
      );
    }
  }

  Future<Map<String, dynamic>> list({
    required int offset,
    required int limit,
  }) async {
    if (offset < 0 || limit < 1 || limit > 50) {
      throw const BobException(
        'invalid_argument',
        'Expected offset >= 0 and limit between 1 and 50.',
      );
    }
    return _store.list(offset, limit);
  }

  Future<Map<String, dynamic>> read(String modelId, {int? revision}) async {
    _validate(modelId, revision);
    return await _store.read(modelId, revision) ?? (throw _missing);
  }

  Future<void> checkBase(String modelId, int expectedRevision) async {
    _validate(modelId, expectedRevision);
    final current = await _store.latest(modelId);
    if (current == null) {
      throw _missing;
    }
    if (current != expectedRevision) {
      throw _conflict;
    }
  }

  static const _maxDiagnostics = 4 * 1024 * 1024;

  /// 导入道具期间锁住同一目标版本，不持有作品库的写事务。
  Future<Map<String, dynamic>> publish({
    required String? modelId,
    required int? expectedRevision,
    required String name,
    required String source,
    required Map<String, dynamic> diagnostics,
    required Future<LocalProp> Function() importProp,
  }) async {
    if ((modelId == null) != (expectedRevision == null)) {
      throw const BobException(
        'invalid_argument',
        'Expected model_id and expected_revision together.',
      );
    }
    if (utf8.encode(source).length > BobRunner.maxSourceBytes) {
      throw const BobException(
        'invalid_argument',
        'Model source exceeds size limit.',
      );
    }
    final id = modelId ?? 'model_${const Uuid().v4().replaceAll('-', '')}';
    final revision = (expectedRevision ?? 0) + 1;
    _validate(id, revision);
    final target = (_store.workId, id, revision);
    if (!_publishing.add(target)) {
      throw _conflict;
    }
    try {
      if (modelId != null) {
        await checkBase(modelId, expectedRevision!);
      }
      final report = utf8.encode(jsonEncode(diagnostics));
      if (report.length > _maxDiagnostics) {
        throw const BobException(
          'invalid_argument',
          'Model diagnostics exceed size limit.',
        );
      }
      final prop = await importProp();
      final summary = {
        'model_id': id,
        'name': name,
        'revision': revision,
        'geometry_key': prop.geometry,
        'local_size_m': prop.size,
      };
      if (!await _store.append(id, revision, summary, source, diagnostics)) {
        throw _conflict;
      }
      return {...summary, 'diagnostics': diagnostics};
    } finally {
      _publishing.remove(target);
    }
  }
}
