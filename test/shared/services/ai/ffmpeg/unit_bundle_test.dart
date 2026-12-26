// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'audio_cases.dart' as t0_audio;
import 'command_cases.dart' as t1_command;
import 'frames_cases.dart' as t2_frames;
import 'processing_cases.dart' as t3_processing;
import 'sequence_cases.dart' as t4_sequence;

void main() {
  group('audio', t0_audio.main);
  group('command', t1_command.main);
  group('frames', t2_frames.main);
  group('processing', t3_processing.main);
  group('sequence', t4_sequence.main);
}
