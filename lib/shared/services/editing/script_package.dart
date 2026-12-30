// 职责: 画布打包时冻结剪辑脚本，导入时重建新作品的脚本及素材引用。
// 关联文件:
//   lib/shared/services/production/canvas_package.dart
//   lib/shared/services/editing/compose_sources.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/services/compose/prelude.dart
import 'dart:convert';

import '../../models/editing/document.dart';
import '../compose/draw_list.dart';
import '../compose/library.dart';
import 'compose_sources.dart';

/// 在画布快照事务外读取不可变的脚本和它们的素材声明。
Future<void> packEditingScripts(
  String workId,
  Map<String, Object?> documents,
) async {
  late final library = ComposeLibrary(workId);
  late final registry = EditingScripts(library);
  for (final entry in documents.entries.toList()) {
    final raw = entry.value;
    if (raw is! Map<String, dynamic> || raw['format'] != 'editing') {
      continue;
    }
    final doc = EditingDocument.fromJson({...raw, 'format': 'reveric.editing'});
    if (doc.scripts.isEmpty) {
      continue;
    }
    final snapshot = await doc.pinned(() => library);
    final scripts = <String, Object?>{};
    for (final (ref, role) in snapshot.scripts) {
      final script = await registry.read(ref);
      script.validate(ref, role);
      scripts[script.key] = {
        'name': script.name,
        'source': script.source,
        'config': script.config.toJson(),
        'has_audio': script.hasAudio,
      };
    }
    documents[entry.key] = {
      ...snapshot.toJson(),
      'format': 'editing',
      'scripts': scripts,
    };
  }
}

class EditingScriptImporter {
  EditingScriptImporter(this.workId);
  final String workId;
  final _imported = <String, String>{};
  late final _library = ComposeLibrary(workId);

  /// 归档中的脚本是不可信输入，导入时只还原数据，不执行 JavaScript。
  Future<EditingDocument> restore(Map<String, dynamic> raw) async {
    final doc = EditingDocument.fromJson(raw);
    if (doc.scripts.isEmpty) {
      return doc;
    }
    final records = raw['scripts'];
    if (records is! Map) {
      throw const FormatException('Missing timeline scripts');
    }
    final scripts = <String, EditingScript>{};
    for (final (ref, role) in doc.scripts) {
      final key = '${ref.composeId}.${ref.revision}';
      final record = records[key];
      if (record is! Map || ref.revision == null) {
        throw FormatException('Missing script $key');
      }
      final script = scripts.putIfAbsent(key, () {
        final rawConfig = record['config'] as Map<String, dynamic>;
        final config = ComposeConfig.fromJson({
          ...rawConfig,
          'durationFrames': rawConfig['duration_frames'],
        });
        if (config.sources.values.any((s) => s.assetId == null)) {
          throw FormatException('Invalid script sources for $key');
        }
        final source = record['source'] as String;
        if (source.trim().isEmpty ||
            utf8.encode(source).length > composeMaxSourceBytes) {
          throw FormatException('Invalid script length for $key');
        }
        return EditingScript(
          ref.composeId,
          ref.revision!,
          record['name'] as String,
          source,
          config,
          record['has_audio'] == true,
        );
      });
      script.validate(ref, role);
    }
    final ids = <String, String>{};
    for (final MapEntry(key: key, value: script) in scripts.entries) {
      final record = records[key];
      final fingerprint = jsonEncode([key, record]);
      final previous = _imported[fingerprint];
      if (previous != null) {
        ids[key] = previous;
        continue;
      }
      final saved = await _library.publish(
        composeId: null,
        expectedRevision: null,
        name: script.name,
        source: script.source,
        config: script.config,
        diagnostics: {
          'audio_event_count': script.hasAudio ? 1 : 0,
          if (script.config.sources.isNotEmpty)
            'asset_bindings': {
              for (final entry in script.config.sources.entries)
                entry.key: entry.value.assetId!,
            },
        },
      );
      ids[key] = _imported[fingerprint] = saved['compose_id'] as String;
    }
    final restored = mapComposeReferences(
      doc,
      (ref) => EditingComposeRef(
        composeId: ids['${ref.composeId}.${ref.revision}']!,
        revision: 1,
        params: ref.params,
        enabled: ref.enabled,
        keyframes: ref.keyframes,
      ),
    );
    restored.validate();
    return restored;
  }
}
