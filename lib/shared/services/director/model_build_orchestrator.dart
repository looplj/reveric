// 职责: 编排 Bob 编译、GLB 导入与作品内源码版本发布。
// 关联文件:
//   lib/shared/services/director/model_library.dart
//   lib/shared/services/director/bob_runner.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/ai/stagings_run_command_handler.dart
// 遵循的 Rules: .agents/rules/file-access.md
import 'dart:io';
import 'dart:typed_data';

import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import 'bob_runner.dart';
import 'model_library.dart';
import 'prop_library.dart';

final _log = AppLogger.forModule('DirectorModel');

class ModelBuildOrchestrator {
  ModelBuildOrchestrator(
    String workId,
    NovelContentDatabase database, {
    this.storage,
    this.runner = const BobRunner(),
  }) : _library = ModelLibrary(workId, database);

  final ModelLibrary _library;
  final PropStorage? storage;
  final BobRunner runner;

  Future<T> _run<T>(String stage, Future<T> Function() operation) async {
    final message = 'model platform=${Platform.operatingSystem} stage=$stage';
    _log.info('$message status=start');
    try {
      final result = await operation();
      _log.info('$message status=success');
      return result;
    } on BobException catch (error) {
      _log.warning('$message status=${error.code}');
      rethrow;
    } catch (error, stack) {
      final code = error is FileSystemException
          ? error.osError?.errorCode
          : null;
      _log.error(
        '$message status=failed code=$code',
        error: error.runtimeType,
        stackTrace: stack,
      );
      Error.throwWithStackTrace(
        BobException(
          'storage_error',
          'Model $stage failed (${error.runtimeType}, code $code).',
        ),
        stack,
      );
    }
  }

  Future<Map<String, dynamic>> list({int offset = 0, int limit = 20}) =>
      _run('list', () => _library.list(offset: offset, limit: limit));

  Future<Map<String, dynamic>> read(String modelId, {int? revision}) =>
      _run('read', () => _library.read(modelId, revision: revision));

  Future<({Map<String, dynamic> result, Uint8List? preview})> build({
    required String name,
    required String source,
    String? modelId,
    int? expectedRevision,
    bool preview = true,
    Future<void>? cancelled,
  }) => _run('build', () async {
    final title = name.trim();
    if (title.isEmpty ||
        title.runes.length > 40 ||
        title.startsWith('.') ||
        title.contains(RegExp(r'[/\\\x00-\x1f]'))) {
      throw const BobException(
        'invalid_argument',
        'Expected a model name of 1 to 40 characters without path separators, control characters or a leading dot.',
      );
    }
    if ((modelId == null) != (expectedRevision == null)) {
      throw const BobException(
        'invalid_argument',
        'Supply model_id and expected_revision together to create a new revision.',
      );
    }
    if (modelId != null) {
      await _library.checkBase(modelId, expectedRevision!);
    }
    var stopped = false;
    cancelled?.then((_) {
      stopped = true;
    });
    final built = await runner.build(
      source,
      preview: preview,
      cancelled: cancelled,
    );
    final result = await _library.publish(
      modelId: modelId,
      expectedRevision: expectedRevision,
      name: title,
      source: source,
      diagnostics: built.diagnostics,
      importProp: () async {
        if (stopped) {
          throw const BobException('cancelled', 'Model build cancelled.');
        }
        try {
          return await PropImportOrchestrator().importGenerated(
            built.glb,
            title,
            storage: storage,
          );
        } on FormatException catch (error) {
          throw BobException('invalid_glb', error.message);
        }
      },
    );
    return (result: result, preview: built.preview);
  });
}
