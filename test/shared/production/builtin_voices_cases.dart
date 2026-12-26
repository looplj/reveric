// 职责: 验证包内音色原始字节、全局共享内置资产初始化、幂等自愈、不可删除保护和损坏资源的失败边界。
// 关联文件:
//   lib/shared/models/production/builtin_voices.dart
//   lib/shared/services/production/builtin_voice_orchestrator.dart
//   lib/shared/database/daos/asset_dao.dart
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/services/production/builtin_voice_orchestrator.dart';

class _CorruptBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData(44);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'seven bundled voices preserve their approved WAV bytes and metadata',
    () async {
      expect(productionBuiltinVoices, hasLength(7));
      expect(productionBuiltinVoices.map((v) => v.id).toSet(), hasLength(7));
      expect(
        productionBuiltinVoices.map((v) => v.assetId).toSet(),
        hasLength(7),
      );
      for (final voice in productionBuiltinVoices) {
        final data = await rootBundle.load(voice.bundlePath);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        expect(
          sha256.convert(bytes).toString(),
          voice.sha256,
          reason: voice.id,
        );
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        expect(data.getUint16(20, Endian.little), 1);
        expect(data.getUint16(22, Endian.little), 2);
        expect(data.getUint32(24, Endian.little), 24000);
        expect(data.getUint16(34, Endian.little), 16);
        final duration =
            ((bytes.length - 44) * 1000 / data.getUint32(28, Endian.little))
                .round();
        expect(duration, voice.durationMs);
      }
    },
  );

  test(
    'ensureAll seeds shared protected bundled voice assets idempotently and blocks deletion or library removal',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'builtin-voices-test-',
      );
      final db = AppDatabase.forTest(NativeDatabase.memory());
      final orchestrator = BuiltinVoiceOrchestrator();
      try {
        final first = await orchestrator.ensureAll(database: db, root: root);
        final again = await orchestrator.ensureAll(database: db, root: root);
        expect(first, hasLength(7));
        expect(
          again.map((asset) => asset.id).toList(),
          first.map((asset) => asset.id).toList(),
        );
        expect(await db.select(db.assets).get(), hasLength(7));

        for (final voice in productionBuiltinVoices) {
          final asset = first.singleWhere((item) => item.id == voice.assetId);
          expect(asset.novelId, isNull);
          expect(asset.source, 'bundled');
          expect(asset.type, 'audio');
          expect(asset.inLibrary, isTrue);
          expect(asset.isProtectedBuiltin, isTrue);
          expect(asset.durationMs, voice.durationMs);
          expect(
            asset.path,
            'file_workspaces/shared/audio/builtin_voice_${voice.id}.wav',
          );
          expect(
            sha256
                .convert(
                  await File(p.join(root.path, asset.path!)).readAsBytes(),
                )
                .toString(),
            voice.sha256,
          );
        }

        // 所有作品查询 watchAssets(novelId: ...) 时都能直接看到 7 条共享内置音色。
        final workAudio = await db.assetDao
            .watchAssets(novelId: 'work-a', type: 'audio')
            .first;
        expect(workAudio, hasLength(7));

        // 内置共享资产不可删除，也不可移出素材库。
        final protectedId = productionBuiltinVoices.first.assetId;
        await expectLater(
          db.assetDao.softDeleteAsset(protectedId),
          throwsStateError,
        );
        await expectLater(
          db.assetDao.setInLibrary(protectedId, false),
          throwsStateError,
        );
        final stillThere = await db.assetDao.getAsset(protectedId);
        expect(stillThere, isNotNull);
        expect(stillThere!.inLibrary, isTrue);

        // 若磁盘文件意外缺失，ensureVoice 自动自愈重建文件。
        final diskFile = File(p.join(root.path, stillThere.path!));
        await diskFile.delete();
        expect(await diskFile.exists(), isFalse);
        await orchestrator.ensureVoice(
          database: db,
          root: root,
          voice: productionBuiltinVoices.first,
        );
        expect(await diskFile.exists(), isTrue);
        expect(
          sha256.convert(await diskFile.readAsBytes()).toString(),
          productionBuiltinVoices.first.sha256,
        );
      } finally {
        await db.close();
        await root.delete(recursive: true);
      }
    },
  );

  test(
    'older shared voice copies can be removed from the library and deleted',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      const id = 'ast_older_shared_voice';
      await db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: id,
          type: 'audio',
          name: const Value('Warm female.wav'),
          purpose: 'production.upload',
          source: const Value('bundled'),
          path: const Value('file_workspaces/shared/audio/shared_voice.wav'),
          inLibrary: const Value(true),
          content: const Value(AudioAssetContent(mimeType: 'audio/wav')),
        ),
      );

      await db.assetDao.setInLibrary(id, false);
      expect((await db.assetDao.getAsset(id))!.inLibrary, isFalse);
      await db.assetDao.softDeleteAsset(id);
      expect(await db.assetDao.getAsset(id), isNull);
    },
  );

  test('damaged bundled audio does not leave asset records or files', () async {
    final root = await Directory.systemTemp.createTemp(
      'builtin-voices-failure-',
    );
    final db = AppDatabase.forTest(NativeDatabase.memory());
    try {
      await expectLater(
        BuiltinVoiceOrchestrator().ensureVoice(
          database: db,
          root: root,
          voice: productionBuiltinVoices.first,
          bundle: _CorruptBundle(),
        ),
        throwsFormatException,
      );
      expect(await db.select(db.assets).get(), isEmpty);
      expect(
        await root.list(recursive: true).where((e) => e is File).toList(),
        isEmpty,
      );
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  });
}
