// 职责: 校验包内音色并将其初始化为全局共享、不可删除的内置音频资产。
// 关联文件:
//   lib/shared/models/production/builtin_voices.dart
//   lib/shared/services/app_initialization.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/utils/storage_paths.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../database/app_database.dart';
import '../../logger/app_logger.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/asset_content.dart';
import '../../models/production/builtin_voices.dart';
import '../../utils/storage_paths.dart';

final _log = AppLogger.forModule('BuiltinVoice');

class BuiltinVoiceOrchestrator {
  Future<List<AssetRow>> ensureAll({
    required AppDatabase database,
    required Directory root,
    AssetBundle? bundle,
  }) async {
    final assets = <AssetRow>[];
    for (final voice in productionBuiltinVoices) {
      assets.add(
        await ensureVoice(
          database: database,
          root: root,
          voice: voice,
          bundle: bundle,
        ),
      );
    }
    return assets;
  }

  Future<AssetRow> ensureVoice({
    required AppDatabase database,
    required Directory root,
    required BuiltinVoice voice,
    AssetBundle? bundle,
  }) async {
    if (!productionBuiltinVoices.contains(voice)) {
      throw ArgumentError.value(voice.id, 'voice', 'Unknown built-in voice');
    }
    try {
      final relativePath = RevericPaths.mediaPath(
        null,
        'audio',
        'builtin_voice_${voice.id}.wav',
      );
      final targetFile = File(p.join(root.path, relativePath));
      await RevericPaths.requireNoLinks(root, targetFile.path);

      Uint8List? bundleBytes;
      Future<Uint8List> loadVerifiedBytes() async {
        final cached = bundleBytes;
        if (cached != null) {
          return cached;
        }
        final data = await (bundle ?? rootBundle).load(voice.bundlePath);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        if (crypto.sha256.convert(bytes).toString() != voice.sha256) {
          throw const FormatException('Built-in voice integrity check failed');
        }
        return bundleBytes = bytes;
      }

      var fileLength = 0;
      var fileValid = false;
      if (await targetFile.exists()) {
        final existingBytes = await targetFile.readAsBytes();
        if (crypto.sha256.convert(existingBytes).toString() == voice.sha256) {
          fileValid = true;
          fileLength = existingBytes.length;
        }
      }
      if (!fileValid) {
        final bytes = await loadVerifiedBytes();
        fileLength = bytes.length;
        await targetFile.parent.create(recursive: true);
        final staged = File(
          '${targetFile.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        try {
          await staged.writeAsBytes(bytes, flush: true);
          await staged.rename(targetFile.path);
        } catch (_) {
          if (await staged.exists()) {
            await staged.delete();
          }
          rethrow;
        }
      }

      final content = AudioAssetContent(
        mimeType: 'audio/wav',
        durationMs: voice.durationMs,
        bytes: fileLength,
      );
      return await database.transaction(() async {
        final existing = await (database.select(
          database.assets,
        )..where((t) => t.id.equals(voice.assetId))).getSingleOrNull();
        if (existing == null) {
          final companion = AssetsCompanion.insert(
            id: voice.assetId,
            type: 'audio',
            name: Value(voice.defaultName),
            novelId: const Value(null),
            purpose: AssetPurpose.production_upload.value,
            source: const Value('bundled'),
            path: Value(relativePath),
            sha256: Value(voice.sha256),
            inLibrary: const Value(true),
            content: Value(content),
          );
          await database.assetDao.insertAsset(companion);
          _log.info(
            'seeded builtin voice id=${voice.id} asset=${voice.assetId}',
          );
        } else {
          final needsUpdate =
              existing.novelId != null ||
              existing.source != 'bundled' ||
              !existing.inLibrary ||
              existing.path != relativePath ||
              existing.sha256 != voice.sha256 ||
              existing.deletedAt != notDeletedSentinel ||
              existing.name.trim().isEmpty ||
              existing.durationMs != voice.durationMs ||
              existing.bytes != fileLength;
          if (needsUpdate) {
            await (database.update(
              database.assets,
            )..where((t) => t.id.equals(voice.assetId))).write(
              AssetsCompanion(
                name: Value(
                  existing.name.trim().isEmpty
                      ? voice.defaultName
                      : existing.name,
                ),
                novelId: const Value(null),
                source: const Value('bundled'),
                path: Value(relativePath),
                sha256: Value(voice.sha256),
                inLibrary: const Value(true),
                content: Value(content),
                deletedAt: Value(notDeletedSentinel),
                updatedAt: Value(DateTime.now()),
              ),
            );
            _log.info(
              'repaired builtin voice id=${voice.id} asset=${voice.assetId}',
            );
          }
        }
        return (await database.assetDao.getAsset(voice.assetId))!;
      });
    } catch (error, stack) {
      _log.error(
        'ensureVoice failed id=${voice.id}',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }
}
