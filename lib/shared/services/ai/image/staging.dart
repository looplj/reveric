// 职责: 按任务归属、确认回执与内容摘要核对图片暂存清单，恢复候选并清理已登记副本。
// 关联文件:
//   lib/shared/services/plugins/media_files.dart
//   lib/shared/services/production/image_service.dart
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../../../models/generation/provider_result.dart';
import '../../../models/generation/task.dart';
import '../../../utils/storage_paths.dart';
import '../../../logger/app_logger.dart';

final _log = AppLogger.forModule('ImageStaging');

class ImageStagingSnapshot {
  const ImageStagingSnapshot({this.outputs, required this.hasUnconfirmed});
  final List<ImageTaskOutput>? outputs;
  final bool hasUnconfirmed;
}

typedef ImageStagingRecords = Map<String, Map<String, dynamic>>;

final _handlePattern = RegExp(r'^[a-f0-9-]{36}$');

/// 暂存记录以随机句柄命名。只在启动恢复时枚举一次，按任务分组。
Future<Map<String, ImageStagingRecords>> scanImageStaging(
  Set<String> taskIds,
) async {
  final directory = Directory(RevericPaths.fileWorkspaceRoot);
  if (taskIds.isEmpty || !await directory.exists()) {
    return {};
  }
  final groups = <String, ImageStagingRecords>{};
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File || p.extension(entity.path) != '.json') {
      continue;
    }
    final handle = p.basenameWithoutExtension(entity.path);
    if (!_handlePattern.hasMatch(handle)) {
      continue;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(await entity.readAsString());
    } on PathNotFoundException {
      // 其他图片调用可能在枚举后清理了自己的临时输出。
      _log.warning('Staging record disappeared during startup scan');
      continue;
    } on FormatException catch (error, stack) {
      _log.error(
        'Incomplete staging ownership record name=${p.basename(entity.path)}',
        error: error,
        stackTrace: stack,
      );
      continue;
    }
    if (decoded is Map<String, dynamic>) {
      final id = decoded['taskId'];
      if (id is String && taskIds.contains(id)) {
        (groups[id] ??= {})[handle] = decoded;
      }
    }
  }
  return groups;
}

void _validateRecords(
  ImageStagingRecords records,
  String taskId,
  String providerId,
  String providerType,
) {
  final identity = providerType.startsWith('plugin:')
      ? providerType.substring(7)
      : providerType;
  final root = p.normalize(p.absolute(RevericPaths.fileWorkspaceRoot));
  for (final entry in records.entries) {
    final decoded = entry.value;
    if (decoded['taskId'] != taskId ||
        decoded['providerId'] != providerId ||
        decoded['pluginId'] != identity) {
      throw const FormatException('Staging owner does not match task');
    }
    final handle = entry.key;
    final path = decoded['path'];
    if (!_handlePattern.hasMatch(handle) ||
        decoded['handle'] != handle ||
        path is! String ||
        !p.equals(p.dirname(p.normalize(p.absolute(path))), root) ||
        !p.basename(path).startsWith('reveric_image_result_$handle.') ||
        !path.endsWith('.part')) {
      throw const FormatException('Invalid staging path');
    }
  }
}

Future<void> _verify(
  Map<String, dynamic> record,
  ProviderFileOutput output,
) async {
  final path = record['path'] as String;
  if (record['mimeType'] != output.mimeType ||
      record['byteLength'] != output.byteLength ||
      record['sha256'] is! String ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(record['sha256'] as String) ||
      await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
    throw const FormatException('Invalid staged image metadata');
  }
  final file = File(path);
  if (await file.length() != output.byteLength ||
      (await sha256.bind(file.openRead()).first).toString() !=
          record['sha256']) {
    throw const FormatException('Staged image content changed');
  }
}

Future<ImageStagingSnapshot> readImageStaging({
  required ImageStagingRecords records,
  required String taskId,
  required String providerId,
  required String providerType,
  List<ImageTaskOutput>? existing,
}) async {
  _validateRecords(records, taskId, providerId, providerType);
  final confirmed =
      records.values
          .where(
            (record) =>
                record['confirmed'] == true && record['receipt'] is List,
          )
          .toList()
        ..sort(
          (a, b) =>
              (b['confirmedAt'] as int).compareTo(a['confirmedAt'] as int),
        );
  if (confirmed.isEmpty) {
    return ImageStagingSnapshot(hasUnconfirmed: records.isNotEmpty);
  }
  final receipt = ProviderSucceeded.fromJson({
    'status': 'succeeded',
    'outputs': confirmed.first['receipt'],
  });
  if (existing != null && existing.length != receipt.outputs.length) {
    throw const FormatException('Staging candidate count changed');
  }
  final result = <ImageTaskOutput>[];
  for (final (index, output) in receipt.outputs.indexed) {
    final saved = existing == null ? null : existing[index];
    if (saved?.path != null || saved?.assetId != null) {
      result.add(saved!);
      continue;
    }
    if (output is ProviderUrlOutput) {
      result.add(saved ?? ImageTaskOutput(url: output.url));
    } else {
      final file = output as ProviderFileOutput;
      final record = records[file.handle];
      if (record == null) {
        throw const FormatException('Staged output has no ownership record');
      }
      await _verify(record, file);
      final path = RevericPaths.toRelative(record['path'] as String);
      if (path == null) {
        throw const FormatException(
          'Staged output is outside application storage',
        );
      }
      result.add(ImageTaskOutput(path: path, hash: record['sha256'] as String));
    }
  }
  return ImageStagingSnapshot(
    outputs: result,
    hasUnconfirmed: records.values.any((record) => record['confirmed'] != true),
  );
}

/// Only confirmed, task-owned temporary bytes already registered with the same hash are removed.
Future<void> cleanupRegisteredImageStaging({
  required String taskId,
  required String providerId,
  required String providerType,
  required Set<String> handles,
  required Set<String> registeredHashes,
}) async {
  // 入库后按句柄重新核对当前文件，不能用启动时的快照直接删除。
  final records = <String, Map<String, dynamic>>{};
  for (final handle in handles) {
    if (!_handlePattern.hasMatch(handle)) {
      throw const FormatException('Invalid staging handle');
    }
    final file = File(p.join(RevericPaths.fileWorkspaceRoot, '$handle.json'));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      continue;
    }
    if (type != FileSystemEntityType.file) {
      throw const FormatException('Invalid staging record file');
    }
    records[handle] =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }
  _validateRecords(records, taskId, providerId, providerType);
  final accepted = <String>{};
  for (final record in records.values.where(
    (record) => record['confirmed'] == true && record['receipt'] is List,
  )) {
    final receipt = ProviderSucceeded.fromJson({
      'status': 'succeeded',
      'outputs': record['receipt'],
    });
    accepted.addAll(
      receipt.outputs.whereType<ProviderFileOutput>().map(
        (file) => file.handle,
      ),
    );
  }
  for (final handle in accepted) {
    final record = records[handle];
    if (record == null || !registeredHashes.contains(record['sha256'])) {
      continue;
    }
    final file = File(record['path'] as String);
    if (await file.exists()) {
      await _verify(
        record,
        ProviderFileOutput(
          handle: handle,
          mimeType: record['mimeType'] as String,
          byteLength: record['byteLength'] as int,
        ),
      );
      await file.delete();
    }
    await File(p.join(file.parent.path, '$handle.json')).delete();
  }
}
