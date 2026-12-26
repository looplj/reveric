// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'frame_decoder_cases.dart' as t0_frame_decoder;
import 'pipeline_cases.dart' as t1_pipeline;
import 'text_layout_cases.dart' as t2_text_layout;

void main() {
  group('frame_decoder', t0_frame_decoder.main);
  group('pipeline', t1_pipeline.main);
  group('text_layout', t2_text_layout.main);
}
