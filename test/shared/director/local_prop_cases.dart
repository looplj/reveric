// 职责: 验证本机 GLB 的文件边界、导演工程复用和避障契约。
// 关联文件:
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/commands.dart
//   lib/shared/services/director/navigation.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:reveric/shared/services/director/prop_glb.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/director/navigation.dart';
import 'package:reveric/shared/services/director/prop_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final local = LocalProp(
    geometry: 'prop.local.${'b' * 64}.v1',
    name: '客厅模型',
    size: [2, 1, 4],
  );
  test('local props round-trip with collision dimensions, undo and redo', () {
    final history = CommandHistory(DirectorDocument.blank('Local props'));
    addTearDown(history.dispose);
    history.addLocalProp(local);
    final document = DirectorDocument.parse(history.document.encode());
    final object = document.objects.single;
    expect(object['position'], [0, 0, 0]);
    expect(object['local_size_m'], local.size);
    expect(object['color'], '#FFFFFF');
    expect(object['geometry_key'], local.geometry);
    final nav = StageNavigation(null, document.objects, radius: 0);
    expect(nav.clear((-2, 1.99), (2, 1.99)), isFalse);
    expect(nav.clear((-2, 2.01), (2, 2.01)), isTrue);
    history.undo();
    expect(history.document.objects, isEmpty);
    history.redo();
    expect(history.document.objects.single, object);
    for (final override in [
      {'geometry_key': 'actor.female.v1', 'kind': 'actor'},
      {'geometry_key': 'prop.cube.v1'},
      {'geometry_key': 'prop.local.../asset.v1'},
      {
        'local_size_m': [1, 2],
      },
      {
        'local_size_m': [0, 0, 3],
      },
      {
        'local_size_m': [1, -2, 3],
      },
      {
        'local_size_m': [1, 1001, 3],
      },
      {'local_size_m': null},
    ]) {
      expect(
        () => document.mutate((data) {
          data['objects'][0].addAll(override);
        }),
        throwsA(isA<DocumentError>()),
      );
    }
  });

  late Directory support;
  late PropStorage storage;
  setUp(() async {
    support = await Directory.systemTemp.createTemp('director_local_prop_');
    final app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    storage = PropStorage(app, Directory('${support.path}/external'));
  });
  tearDown(() async {
    await support.delete(recursive: true);
  });
  test(
    'cancellation, picker failure and invalid GLBs publish no assets',
    () async {
      final importer = PropImportOrchestrator();
      expect(
        await importer.run(pick: () async => null, storage: storage),
        isNull,
      );
      await expectLater(
        importer.run(
          pick: () async =>
              throw const FileSystemException('permission denied'),
          storage: storage,
        ),
        throwsA(isA<FileSystemException>()),
      );
      for (final name in ['.hidden.glb', 'empty.glb', 'other.txt']) {
        await expectLater(
          importer.run(
            pick: () async => XFile.fromData(Uint8List(0), path: name),
            storage: storage,
          ),
          throwsFormatException,
        );
      }
      final bytes = await File(
        'assets/director/models/props/cube.glb',
      ).readAsBytes();
      await expectLater(
        importer.run(
          pick: () async => XFile.fromData(bytes, path: '不同.glb'),
          expectedGeometry: local.geometry,
          storage: storage,
        ),
        throwsA(isA<LocalPropMismatch>()),
      );
      validatePropGlb(bytes, local: true);
      final end = 20 + ByteData.sublistView(bytes).getUint32(12, Endian.little);
      final json = utf8.decode(bytes.sublist(20, end));
      for (final tamper in <void Function(Json)>[
        (g) => g['buffers'][0]['uri'] = 'external.bin',
        (g) => g['accessors'][0]['count'] = -1,
        (g) => g['nodes'][0]['extensions'] = {
          'KHR_node_visibility': {'visible': false},
        },
        (g) => g['accessors'][2]['componentType'] = 5122,
        (g) => g['accessors'][2]['normalized'] = true,
        (g) => g['accessors'][2]['byteOffset'] = 2,
        (g) => g['meshes'][0]['primitives'][0]['indices'] = 3,
        // 索引字节范围仍合法，但立方体引用了第 24 个顶点。
        for (final type in [5121, 5123])
          (g) {
            g['accessors'][0]['count'] = 23;
            g['accessors'][1]['count'] = 23;
            g['accessors'][2]['componentType'] = type;
            g['accessors'][2]['count'] = type == 5121 ? 72 : 36;
          },
        (g) {
          // 按 uint32 读两个连续的 uint16，首个索引就超出了顶点范围。
          g['accessors'][2]['componentType'] = 5125;
          g['accessors'][2]['count'] = 18;
        },
        (g) => g['bufferViews'][2]['byteOffset'] = 577,
        (g) => g['bufferViews'][2]['byteStride'] = 4,
        (g) => g['bufferViews'][0]['byteStride'] = 8,
        (g) {
          g['accessors'][2]['type'] = 'VEC2';
          g['accessors'][2]['count'] = 18;
        },
        (g) => g['nodes'][0]['skin'] = 0,
        (g) => g['nodes'][0]['children'] = [0],
        (g) => g['scenes'][0]['nodes'] = [1],
        (g) => g['animations'] = [{}],
        (g) => g['meshes'][0]['primitives'][0]['mode'] = 1,
        (g) => g['images'] = [
          {'uri': 'external.png'},
        ],
        (g) => g['textures'] = List.filled(9, {'source': 0}),
      ]) {
        final data = jsonDecode(json) as Json;
        tamper(data);
        final body = utf8.encode(jsonEncode(data));
        final offset = 20 + (body.length + 3) ~/ 4 * 4;
        final value = Uint8List(offset + bytes.length - end);
        value.setRange(0, 20, bytes);
        value.fillRange(20, offset, 32);
        value.setRange(20, 20 + body.length, body);
        value.setRange(offset, value.length, bytes, end);
        ByteData.sublistView(value)
          ..setUint32(8, value.length, Endian.little)
          ..setUint32(12, offset - 20, Endian.little);
        expect(
          () => validatePropGlb(value, local: true),
          throwsFormatException,
        );
        await expectLater(
          importer.run(
            pick: () async => XFile.fromData(value, path: '模型.glb'),
            storage: storage,
          ),
          throwsFormatException,
        );
      }
      expect(await support.list().toList(), isEmpty);
    },
  );
  test(
    'library lists metadata only and fails explicitly on missing or changed bytes',
    () async {
      expect(await DirectorPropLibrary.list(storage: storage), isEmpty);
      final digest = 'b' * 64;
      final relative = PropStorage.relativePath(digest);
      await storage.database.customStatement(
        'INSERT INTO director_props (digest,name,path,width,height,depth) VALUES (?,?,?,2,1,4)',
        [digest, local.name, relative],
      );
      final file = File('${storage.parent.path}/$relative');
      await file.parent.create(recursive: true);
      final imported = (await DirectorPropLibrary.list(
        storage: storage,
      )).single;
      expect(imported.name, local.name);
      expect(imported.geometry, local.geometry);
      expect(imported.size, local.size);
      await expectLater(
        DirectorPropLibrary.verify(
          imported.geometry,
          imported.size,
          storage: storage,
        ),
        throwsA(
          isA<LocalPropUnavailable>().having(
            (e) => e.geometry,
            'geometry',
            imported.geometry,
          ),
        ),
      );
      await expectLater(
        DirectorPropLibrary.load(imported.geometry, storage: storage),
        throwsA(isA<LocalPropUnavailable>()),
      );
      await file.writeAsString('wrong content');
      await expectLater(
        DirectorPropLibrary.load(imported.geometry, storage: storage),
        throwsA(isA<LocalPropUnavailable>()),
      );
    },
  );

  test('failed legacy copy is retryable and cannot follow links', () async {
    final bytes = await File(
      'assets/director/models/props/cube.glb',
    ).readAsBytes();
    final digest = sha256.convert(bytes).toString();
    final dir = await Directory('${support.path}/director_props').create();
    await File('${dir.path}/$digest.json').writeAsString(
      jsonEncode({
        'name': 'Cube',
        'size': [1, 1, 1],
      }),
    );
    final source = File('${dir.path}/$digest.glb');
    final importer = PropImportOrchestrator();
    await source.writeAsString('corrupt');
    await expectLater(
      importer.migrateLegacy(support, storage),
      throwsA(isA<FileSystemException>()),
    );
    expect(await storage.list(), isEmpty);
    await source.writeAsBytes(bytes);
    if (!Platform.isWindows) {
      await storage.parent.create(recursive: true);
      final link = await Link(
        '${storage.parent.path}/file_workspaces',
      ).create(support.path);
      await expectLater(
        importer.migrateLegacy(support, storage),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.list(), isEmpty);
      await link.delete();
    }
    await importer.migrateLegacy(support, storage);
    expect((await storage.list()).single.geometry, 'prop.local.$digest.v1');
  });

  test('non-indexed meshes with normals cannot wrap past uint16', () {
    Uint8List model(int count) {
      final size = count * 12;
      final body = utf8.encode(
        jsonEncode({
          'asset': {'version': '2.0'},
          'scenes': [
            {
              'nodes': [0],
            },
          ],
          'nodes': [
            {'mesh': 0},
          ],
          'buffers': [
            {'byteLength': size},
          ],
          'bufferViews': [
            {'buffer': 0, 'byteLength': size},
          ],
          'accessors': [
            {
              'bufferView': 0,
              'count': count,
              'type': 'VEC3',
              'componentType': 5126,
            },
          ],
          'meshes': [
            {
              'primitives': [
                {
                  'attributes': {'POSITION': 0, 'NORMAL': 0},
                },
              ],
            },
          ],
        }),
      );
      final offset = 20 + (body.length + 3) ~/ 4 * 4;
      final value = Uint8List(offset + 8 + size);
      value.fillRange(20, offset, 32);
      value.setRange(20, 20 + body.length, body);
      ByteData.sublistView(value)
        ..setUint32(0, 0x46546c67, Endian.little)
        ..setUint32(4, 2, Endian.little)
        ..setUint32(8, value.length, Endian.little)
        ..setUint32(12, offset - 20, Endian.little)
        ..setUint32(16, 0x4e4f534a, Endian.little)
        ..setUint32(offset, size, Endian.little)
        ..setUint32(offset + 4, 0x004e4942, Endian.little);
      return value;
    }

    validatePropGlb(model(65535), local: true);
    expect(
      () => validatePropGlb(model(65538), local: true),
      throwsFormatException,
    );
  });

  test(
    'verify local file identity and measured dimensions before writing',
    () async {
      final bytes = await File(
        'assets/director/models/props/cube.glb',
      ).readAsBytes();
      final digest = sha256.convert(bytes).toString();
      final geometry = 'prop.local.$digest.v1';
      final dir = await Directory('${support.path}/director_props').create();
      final legacy = await File('${dir.path}/$digest.glb').writeAsBytes(bytes);
      await File('${dir.path}/$digest.json').writeAsString(
        jsonEncode({
          'name': '模型',
          'size': [1, 1, 1],
        }),
      );
      final importer = PropImportOrchestrator();
      await importer.migrateLegacy(support, storage);
      final oldMetadata = File('${dir.path}/$digest.json');
      await oldMetadata.writeAsString('unreadable after migration');
      await importer.migrateLegacy(support, storage);
      final row = await storage.database
          .select(storage.database.directorProps)
          .getSingle();
      expect(
        row.path,
        'file_workspaces/shared/files/director/props/$digest.glb',
      );
      expect(row.name, '模型');
      expect(row.digest, digest);
      final file = File('${storage.parent.path}/${row.path}');
      expect(await file.readAsBytes(), bytes);
      expect(await legacy.readAsBytes(), bytes);
      await DirectorPropLibrary.verify(geometry, [
        1,
        1.00001,
        1,
      ], storage: storage);
      await expectLater(
        DirectorPropLibrary.verify(geometry, [1, 2, 1], storage: storage),
        throwsA(
          isA<LocalPropUnavailable>().having(
            (e) => e.sizeMismatch,
            'sizeMismatch',
            true,
          ),
        ),
      );
      await file.writeAsBytes([1, 2, 3]);
      await expectLater(
        DirectorPropLibrary.verify(geometry, [1, 1, 1], storage: storage),
        throwsA(
          isA<LocalPropUnavailable>().having(
            (e) => e.geometry,
            'geometry',
            geometry,
          ),
        ),
      );
    },
  );

  group('Android GLB picker', () {
    const channel = MethodChannel('ai.reveric.director/storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<XFile?> pick() =>
        PropImportOrchestrator.pickAndroidGlb(temporary: support);

    test(
      'keeps DISPLAY_NAME independent of MIME and clears its temporary copy',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'pickGlb');
          expect(call.arguments['maxBytes'], 32 * 1024 * 1024);
          final token = call.arguments['token'];
          await File(
            '${support.path}/reveric_glb_$token.tmp',
          ).writeAsBytes([1, 2, 3]);
          return {'name': '模型.GlB', 'bytes': 3};
        });
        final file = await pick();
        expect(file!.name, '模型.GlB');
        expect(await file.readAsBytes(), [1, 2, 3]);
        expect(await support.list().toList(), isEmpty);
      },
    );

    test(
      'cancellation, oversize and provider errors have distinct results',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async => null);
        expect(await pick(), isNull);
        for (final code in [
          'glb_too_large',
          'glb_invalid',
          'glb_provider_failed',
          'glb_busy',
          'glb_closed',
        ]) {
          messenger.setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: code);
          });
          await expectLater(
            pick(),
            code == 'glb_too_large' || code == 'glb_invalid'
                ? throwsFormatException
                : throwsA(isA<PlatformException>()),
          );
        }
      },
    );

    test(
      'invalid metadata and partial writes clean only request-owned cache',
      () async {
        final source = await File(
          '${support.path}/existing.glb',
        ).writeAsString('keep');
        for (final name in [
          '../existing.glb',
          '.hidden.glb',
          'other.txt',
          'partial.glb',
        ]) {
          messenger.setMockMethodCallHandler(channel, (call) async {
            final token = call.arguments['token'];
            await File(
              '${support.path}/reveric_glb_$token.tmp',
            ).writeAsBytes([0]);
            return {'name': name, 'bytes': 2, 'path': source.path};
          });
          await expectLater(
            pick(),
            name == 'partial.glb'
                ? throwsA(isA<FileSystemException>())
                : throwsFormatException,
          );
          expect(await source.readAsString(), 'keep');
          expect(await support.list().toList(), hasLength(1));
        }
      },
    );
  });
}
