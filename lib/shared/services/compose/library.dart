// 职责: 按作品保存不可变的代码合成脚本和版本摘要，支持分页、读取与乐观锁发布。
// 关联文件:
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/ai/compose_run_command_handler.dart
//   lib/shared/database/novel_content_daos/script_revisions.dart
// 遵循的 Rules: .agents/rules/file-access.md

import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../database/novel_content_database.dart';
import '../../database/novel_content_daos/script_revisions.dart';
import 'draw_list.dart';

class ComposeLibrary {
  ComposeLibrary(String workId, NovelContentDatabase database)
    : _store = ScriptRevisionStore.compose(database, workId) {
    if (workId.trim().isEmpty) {
      throw const ComposeException(
        'invalid_argument',
        'A work ID is required.',
      );
    }
  }

  final ScriptRevisionStore _store;

  static final _idPattern = RegExp(r'^cmp_[a-f0-9]{32}$');
  static const _missing = ComposeException(
    'not_found',
    'Compose script not found in this work.',
  );
  static const _conflict = ComposeException(
    'conflict',
    'Compose script changed. Read the latest revision before editing.',
  );
  static final _publications = StreamController<(String, String)>.broadcast();
  Stream<String> get publications => publicationsFor(_store.workId);
  static Stream<String> publicationsFor(String workId) => _publications.stream
      .where((item) => item.$1 == workId)
      .map((item) => item.$2);

  Future<Map<String, Map<String, dynamic>>> latestSummaries(
    Iterable<String> ids,
  ) async {
    final requested = ids.toSet();
    final summaries = await _store.summaries(ids: requested);
    if (summaries.length != requested.length) {
      throw _missing;
    }
    return summaries;
  }

  static const _maxDiagnostics = 2 * 1024 * 1024;

  void _validate(String id, int? revision) {
    if (!_idPattern.hasMatch(id) || (revision != null && revision < 1)) {
      throw const ComposeException(
        'invalid_argument',
        'Expected a compose_id (cmp_...) and positive revision.',
      );
    }
  }

  Future<Map<String, dynamic>> list({int offset = 0, int limit = 20}) async {
    if (offset < 0 || limit < 1 || limit > 50) {
      throw const ComposeException(
        'invalid_argument',
        'Expected offset >= 0 and limit between 1 and 50.',
      );
    }
    return _store.list(offset, limit);
  }

  Future<Map<String, dynamic>> read(String composeId, {int? revision}) async {
    _validate(composeId, revision);
    final record = await _store.read(composeId, revision) ?? (throw _missing);
    final diagnostics = record['diagnostics'] as Map<String, dynamic>;
    final config = diagnostics.remove('script_config');
    if (config is! Map<String, dynamic>) {
      throw const ComposeException('invalid_script', 'Missing script_config.');
    }
    return {...record, 'config': config};
  }

  // 只有跨作品导入的脚本需要覆盖源码中的素材 ID。
  static Map<String, String> assetBindings(Map<String, dynamic> record) {
    final bindings = (record['diagnostics'] as Map)['asset_bindings'];
    return bindings == null
        ? const {}
        : Map<String, String>.from(bindings as Map);
  }

  Future<void> checkBase(String composeId, int expectedRevision) async {
    _validate(composeId, expectedRevision);
    final current = await _store.latest(composeId);
    if (current == null) {
      throw _missing;
    }
    if (current != expectedRevision) {
      throw _conflict;
    }
  }

  /// 全部定位都在原始版本中完成，避免后续修改意外命中前一条插入的文字。
  /// 调用方校验合成脚本后通过 [publish] 再次核对版本并原子发布。
  Future<({String name, String source, Map<String, String> assetBindings})>
  preparePatch(String composeId, int expectedRevision, Object? edits) async {
    if (edits is! List || edits.isEmpty || edits.length > 128) {
      throw const ComposeException(
        'invalid_argument',
        'edits must contain 1..128 replacements.',
      );
    }
    await checkBase(composeId, expectedRevision);
    final record = await read(composeId, revision: expectedRevision);
    final base = record['source'] as String;
    final changes = <({int index, int start, int end, String text})>[];
    final growth = <({int index, int bytes})>[];
    var remaining = composeMaxSourceBytes - utf8.encode(base).length;
    for (var i = 0; i < edits.length; i++) {
      final edit = edits[i];
      if (edit is! Map ||
          edit.length != 2 ||
          edit['old_text'] is! String ||
          edit['new_text'] is! String) {
        throw ComposeException(
          'invalid_argument',
          'edits[$i] requires only old_text and new_text strings.',
          details: {'edit_index': i},
        );
      }
      final old = edit['old_text'] as String;
      final text = edit['new_text'] as String;
      if (old.isEmpty || old == text) {
        throw ComposeException(
          'invalid_argument',
          'edits[$i] must change a nonempty old_text.',
          details: {'edit_index': i},
        );
      }
      final start = base.indexOf(old);
      if (start < 0 || base.indexOf(old, start + 1) != -1) {
        throw ComposeException(
          'invalid_argument',
          start < 0
              ? 'edits[$i].old_text not found. Read the base revision.'
              : 'edits[$i].old_text is ambiguous. Include more context.',
          details: {
            'edit_index': i,
            'reason': start < 0 ? 'not_found' : 'ambiguous',
          },
        );
      }
      changes.add((
        index: i,
        start: start,
        end: start + old.length,
        text: text,
      ));
      // 单个替换串的码元数已超限时，无需再分配 UTF-8 缓冲区。
      final newBytes = text.length > composeMaxSourceBytes
          ? text.length
          : utf8.encode(text).length;
      final delta = newBytes - utf8.encode(old).length;
      if (delta > 0) {
        growth.add((index: i, bytes: delta));
      } else {
        remaining -= delta;
      }
    }
    // 所有缩容已计入可用空间，扩容按请求顺序归因，与源码位置无关。
    for (final change in growth) {
      remaining -= change.bytes;
      if (remaining < 0) {
        throw ComposeException(
          'resource_limit',
          'The patched source exceeds $composeMaxSourceBytes bytes.',
          details: {'edit_index': change.index},
        );
      }
    }

    changes.sort((a, b) => a.start.compareTo(b.start));
    final result = StringBuffer();
    var cursor = 0;
    for (final change in changes) {
      if (change.start < cursor) {
        throw ComposeException(
          'invalid_argument',
          'edits[${change.index}] overlaps another edit.',
          details: {'edit_index': change.index, 'reason': 'overlap'},
        );
      }
      result
        ..write(base.substring(cursor, change.start))
        ..write(change.text);
      cursor = change.end;
    }
    result.write(base.substring(cursor));
    final source = result.toString();
    if (source == base || source.trim().isEmpty) {
      throw const ComposeException(
        'invalid_argument',
        'The patch must produce a changed, nonempty script.',
      );
    }
    return (
      name: record['name'] as String,
      source: source,
      assetBindings: assetBindings(record),
    );
  }

  Future<Map<String, dynamic>> publish({
    required String? composeId,
    required int? expectedRevision,
    required String name,
    required String source,
    required ComposeConfig config,
    required Map<String, dynamic> diagnostics,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty || trimmedName.length > 60) {
      throw const ComposeException(
        'invalid_argument',
        'name must be 1..60 characters.',
      );
    }
    if (composeId != null && expectedRevision == null) {
      throw const ComposeException(
        'invalid_argument',
        'expected_revision is required when updating an existing compose_id.',
      );
    }
    if (composeId == null && expectedRevision != null) {
      throw const ComposeException(
        'invalid_argument',
        'expected_revision cannot be passed without compose_id.',
      );
    }
    if (composeId != null) {
      _validate(composeId, expectedRevision);
    }
    final id = composeId ?? 'cmp_${const Uuid().v4().replaceAll('-', '')}';
    final revision = (expectedRevision ?? 0) + 1;
    _validate(id, revision);
    if (utf8.encode(source).length > composeMaxSourceBytes) {
      throw const ComposeException(
        'resource_limit',
        'Compose source exceeds size limit.',
      );
    }
    final report = {...diagnostics, 'script_config': config.toJson()};
    final reportBytes = utf8.encode(jsonEncode(report));
    if (reportBytes.length > _maxDiagnostics) {
      throw const ComposeException(
        'invalid_argument',
        'Compose diagnostics exceed size limit.',
      );
    }
    final summary = <String, dynamic>{
      'compose_id': id,
      'name': trimmedName,
      'revision': revision,
      'width': config.width,
      'height': config.height,
      'fps': config.fps,
      'duration_frames': config.durationFrames,
      'duration_seconds': config.durationSeconds,
      'has_audio': ((diagnostics['audio_event_count'] as int?) ?? 0) > 0,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (!await _store.append(id, revision, summary, source, report)) {
      if (composeId != null && await _store.latest(id) == null) {
        throw _missing;
      }
      throw _conflict;
    }
    _publications.add((_store.workId, id));
    return {...summary, 'config': config.toJson(), 'diagnostics': diagnostics};
  }
}
