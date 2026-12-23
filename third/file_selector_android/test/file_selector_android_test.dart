// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
// 职责: 验证 Android 选择器通道只传元数据，XFile 从缓存文件按需读取。
// 关联文件:
//   lib/src/file_selector_android.dart
//   pigeons/file_selector_api.dart

import 'dart:io';

import 'package:file_selector_android/file_selector_android.dart';
import 'package:file_selector_android/src/file_selector_api.g.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final plugin = FileSelectorAndroid();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.file_selector_android.FileSelectorApi.';
  void reply(String method, List<Object?> Function(List<Object?>) handle) {
    final channel = BasicMessageChannel<Object?>(
      '$prefix$method',
      FileSelectorApi.pigeonChannelCodec,
    );
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      return handle(message! as List<Object?>);
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
    );
  }

  const group = XTypeGroup(extensions: ['mp4'], mimeTypes: ['video/mp4']);
  for (final many in [false, true]) {
    test('path-backed selection, multiple=$many', () async {
      final dir = await Directory.systemTemp.createTemp('file-selector-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/cache.mp4');
      await file.writeAsBytes([1, 2, 3, 4]);
      final selected = FileResponse(
        path: file.path,
        name: '镜头.mp4',
        mimeType: 'video/mp4',
        size: 4,
      );
      reply(many ? 'openFiles' : 'openFile', (args) {
        final types = args[1]! as FileTypes;
        expect(types.extensions, ['mp4']);
        expect(types.mimeTypes, ['video/mp4']);
        return [
          many ? [selected, selected] : selected,
        ];
      });
      final files = many
          ? await plugin.openFiles(acceptedTypeGroups: [group])
          : [
              (await plugin.openFile(acceptedTypeGroups: [group]))!,
            ];
      expect(files, hasLength(many ? 2 : 1));
      expect(files.first.name, '镜头.mp4');
      expect(files.first.path, file.path);
      expect(files.first.mimeType, 'video/mp4');
      expect(await files.first.length(), 4);
      expect(
        await files.first.openRead(1, 3).expand((chunk) => chunk).toList(),
        [2, 3],
      );
      await file.writeAsBytes([5, 6]);
      expect(await files.last.readAsBytes(), [5, 6]);
    });
  }

  test('cancel, denied access and invalid names stay distinct', () async {
    reply('openFile', (_) => [null]);
    reply('openFiles', (_) => [<Object?>[]]);
    expect(await plugin.openFile(), isNull);
    expect(await plugin.openFiles(), isEmpty);
    reply('openFile', (_) => ['permission_denied', 'denied', null]);
    await expectLater(plugin.openFile(), throwsA(isA<PlatformException>()));
    reply('openFiles', (_) => ['invalid_argument', 'invalid', null]);
    await expectLater(
      plugin.openFiles(),
      throwsA(isA<NativeIllegalArgumentException>()),
    );
    reply('getDirectoryPath', (_) => ['/storage/emulated/0']);
    expect(await plugin.getDirectoryPath(), '/storage/emulated/0');
  });
}
