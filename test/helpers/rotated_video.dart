// 职责: 在测试视频轨道写入 90 度显示矩阵，避免依赖打包工具的旋转选项。
// 关联文件:
//   integration_test/compose_decoder_test.dart
//   integration_test/production/depth_capture_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// Build an actual display-matrix fixture independently of FFmpegKit's remux
// options (its packaged command wrapper does not preserve -display_rotation).
Future<void> rotateFixture(String source, String destination) async {
  final bytes = await File(source).readAsBytes();
  final data = ByteData.sublistView(bytes);
  var changed = false;
  void visit(int start, int end) {
    for (var offset = start; offset + 8 <= end;) {
      final size = data.getUint32(offset);
      if (size < 8 || offset + size > end) {
        throw StateError('Invalid fixture box');
      }
      final type = ascii.decode(bytes.sublist(offset + 4, offset + 8));
      if (type == 'moov' || type == 'trak') {
        visit(offset + 8, offset + size);
      }
      if (type == 'tkhd') {
        final matrix = offset + (data.getUint8(offset + 8) == 1 ? 60 : 48);
        if (data.getUint32(matrix + 36) != 0) {
          final values = [0, 65536, 0, -65536, 0, 0, 0, 0, 1073741824];
          for (var i = 0; i < values.length; i++) {
            data.setInt32(matrix + i * 4, values[i]);
          }
          changed = true;
        }
      }
      offset += size;
    }
  }

  visit(0, bytes.length);
  if (!changed) {
    throw StateError('Video track missing from fixture');
  }
  await File(destination).writeAsBytes(bytes);
}
