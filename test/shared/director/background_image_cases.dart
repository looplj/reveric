// 职责: 验证导演背景图的选择、同机重用和损坏文件诊断。
// 关联文件:
//   lib/shared/services/director/background_image.dart
//   lib/shared/models/director/document.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/background_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late BackgroundImageOrchestrator store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('director_backdrop_');
    store = BackgroundImageOrchestrator(support: root);
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'cancel, provider errors and invalid images do not import assets',
    () async {
      expect(await store.importImage(pick: () async => null), isNull);
      await expectLater(
        store.importImage(pick: () async => throw const FileSystemException()),
        throwsA(isA<FileSystemException>()),
      );
      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList([1, 2, 3]),
      ]) {
        await expectLater(
          store.importImage(
            pick: () async => XFile.fromData(bytes, path: 'bad.png'),
          ),
          throwsA(anything),
        );
      }
      await expectLater(store.load('../test'), throwsA(isA<DocumentError>()));
      expect(root.listSync(), isEmpty);
    },
  );

  test(
    'duplicate import, damage and restore preserve the project identifier',
    () async {
      final bytes = img.encodePng(img.Image(width: 32, height: 16));
      Future<String?> pick() => store.importImage(
        pick: () async => XFile.fromData(bytes, path: '夜景.png'),
      );
      final digest = (await pick())!;
      expect(await pick(), digest);
      final file = root.listSync(recursive: true).whereType<File>().single;
      expect(file.path.endsWith(digest), isTrue);
      await file.writeAsBytes([0]);
      await expectLater(store.load(digest), throwsFormatException);
      expect(await pick(), digest);
      final image = await store.load(digest);
      try {
        expect((image.width, image.height), (32, 16));
      } finally {
        image.dispose();
      }
    },
  );
}
