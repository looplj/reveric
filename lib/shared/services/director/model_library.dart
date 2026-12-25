// 职责: 按作品保存不可变的建模源码和版本摘要，引用本机道具库中的 GLB。
// 关联文件:
//   lib/shared/services/director/model_build_orchestrator.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/bob_runner.dart
//   lib/shared/utils/storage_paths.dart
// 遵循的 Rules: .agents/rules/file-access.md
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../models/director/local_prop.dart';
import '../../utils/storage_paths.dart';
import 'bob_runner.dart';

class ModelLibrary {
  ModelLibrary(String workId, {Directory? support})
    : _support = support ?? Directory(RevericPaths.supportRoot),
      _work = sha256.convert(utf8.encode(workId)).toString() {
    if (workId.trim().isEmpty) {
      throw const BobException('invalid_argument', 'A work ID is required.');
    }
  }

  final Directory _support;
  final String _work;
  Directory get _root =>
      Directory(p.join(_support.path, 'director_models', _work));

  static final _id = RegExp(r'^model_[a-f0-9]{32}$');
  static const _missing = BobException(
    'not_found',
    'Model revision not found in this work.',
  );
  static const _conflict = BobException(
    'conflict',
    'Model changed. Read the latest revision before editing.',
  );
  static final _publishing = <String>{};

  void _validate(String id, int? revision) {
    if (!_id.hasMatch(id) || (revision != null && revision < 1)) {
      throw const BobException(
        'invalid_argument',
        'Expected a model_id and positive revision.',
      );
    }
  }

  Directory _revision(String id, int revision) =>
      Directory(p.join(_root.path, '$id.$revision'));

  /// 扫描目录名即可分页；列表仅读取当前页的摘要，不读取源码、诊断或模型。
  Future<Map<String, int>> _latest() async {
    final root = _root;
    await RevericPaths.requireNoLinks(_support, root.path);
    final latest = <String, int>{};
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return latest;
    }
    if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid model library directory');
    }
    await for (final item in root.list(followLinks: false)) {
      final parts = p.basename(item.path).split('.');
      if (parts.length != 2 || !_id.hasMatch(parts.first)) {
        continue;
      }
      final revision = int.tryParse(parts.last);
      if (item is! Directory ||
          revision == null ||
          revision < 1 ||
          parts.last != '$revision') {
        throw const FormatException('Invalid model revision directory');
      }
      if (revision > (latest[parts.first] ?? 0)) {
        latest[parts.first] = revision;
      }
    }
    return latest;
  }

  Future<String> _text(Directory dir, String file, int limit) async {
    final entry = File(p.join(dir.path, file));
    await RevericPaths.requireNoLinks(_support, entry.path);
    if (await entry.length() > limit) {
      throw const FormatException('Model file exceeds size limit');
    }
    return entry.readAsString();
  }

  Future<Map<String, dynamic>> _summary(String id, int revision) async {
    final dir = _revision(id, revision);
    await RevericPaths.requireNoLinks(_support, dir.path);
    if (!await dir.exists()) {
      throw _missing;
    }
    final item = jsonDecode(await _text(dir, 'summary.json', 4096));
    if (item is! Map<String, dynamic> ||
        item.length != 5 ||
        item['model_id'] != id ||
        item['revision'] is! int ||
        item['revision'] != revision ||
        item['name'] is! String ||
        !LocalProp.matches(item['geometry_key']) ||
        !LocalProp.validSize(item['local_size_m'])) {
      throw const FormatException('Invalid model revision');
    }
    return item;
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
    final latest = await _latest();
    final ids = latest.keys.toList()..sort();
    final entries = await Future.wait([
      for (final id in ids.skip(offset).take(limit)) _summary(id, latest[id]!),
    ]);
    return {
      'entries': entries,
      'total': ids.length,
      if (offset + entries.length < ids.length)
        'next_offset': offset + entries.length,
    };
  }

  Future<Map<String, dynamic>> read(String modelId, {int? revision}) async {
    _validate(modelId, revision);
    final number = revision ?? (await _latest())[modelId];
    if (number == null) {
      throw _missing;
    }
    final item = await _summary(modelId, number);
    final dir = _revision(modelId, number);
    final report = jsonDecode(
      await _text(dir, 'diagnostics.json', _maxDiagnostics),
    );
    if (report is! Map<String, dynamic>) {
      throw const FormatException('Invalid model diagnostics');
    }
    return {
      ...item,
      'source': await _text(dir, 'source.pipe', BobRunner.maxSourceBytes),
      'diagnostics': report,
    };
  }

  Future<void> checkBase(String modelId, int expectedRevision) async {
    _validate(modelId, expectedRevision);
    final current = (await _latest())[modelId];
    if (current == null) {
      throw _missing;
    }
    if (current != expectedRevision) {
      throw _conflict;
    }
  }

  static const _maxDiagnostics = 4 * 1024 * 1024;

  /// 新版本目录整体发布。并发构建时只在落盘阶段互斥；非空的历史目录不能被重命名覆盖。
  Future<Map<String, dynamic>> publish({
    required String? modelId,
    required int? expectedRevision,
    required String name,
    required String source,
    required Map<String, dynamic> diagnostics,
    required Future<LocalProp> Function() importProp,
  }) async {
    final id = modelId ?? 'model_${const Uuid().v4().replaceAll('-', '')}';
    final revision = (expectedRevision ?? 0) + 1;
    _validate(id, revision);
    final target = _revision(id, revision);
    if (!_publishing.add(target.path)) {
      throw _conflict;
    }
    try {
      if (modelId != null) {
        await checkBase(modelId, expectedRevision!);
      }
      await RevericPaths.requireNoLinks(_support, target.path);
      await _root.create(recursive: true);
      final pending = await _root.createTemp('.pending-');
      try {
        final report = utf8.encode(jsonEncode(diagnostics));
        if (report.length > _maxDiagnostics) {
          throw const BobException(
            'invalid_argument',
            'Model diagnostics exceed size limit.',
          );
        }
        await File(
          p.join(pending.path, 'source.pipe'),
        ).writeAsString(source, flush: true);
        await File(
          p.join(pending.path, 'diagnostics.json'),
        ).writeAsBytes(report, flush: true);
        final prop = await importProp();
        final summary = {
          'model_id': id,
          'name': name,
          'revision': revision,
          'geometry_key': prop.geometry,
          'local_size_m': prop.size,
        };
        await File(
          p.join(pending.path, 'summary.json'),
        ).writeAsString(jsonEncode(summary), flush: true);
        try {
          await pending.rename(target.path);
        } on FileSystemException {
          if (await target.exists()) {
            throw _conflict;
          }
          rethrow;
        }
        return {...summary, 'diagnostics': diagnostics};
      } finally {
        if (await pending.exists()) {
          await pending.delete(recursive: true);
        }
      }
    } finally {
      _publishing.remove(target.path);
    }
  }
}
