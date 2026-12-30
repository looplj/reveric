// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'atlascloud_client_cases.dart' as t0_atlascloud_client;
import 'channels_cases.dart' as t1_channels;
import 'client_cases.dart' as t2_client;
import 'mimo_client_cases.dart' as t3_mimo_client;
import 'minimax_client_cases.dart' as t4_minimax_client;
import 'music_cases.dart' as music;
import 'qwen_client_cases.dart' as t5_qwen_client;
import 'speech_cases.dart' as t6_speech;

void main() {
  group('atlascloud_client', t0_atlascloud_client.main);
  group('channels', t1_channels.main);
  group('client', t2_client.main);
  group('mimo_client', t3_mimo_client.main);
  group('minimax_client', t4_minimax_client.main);
  group('qwen_client', t5_qwen_client.main);
  group('music', music.main);
  group('speech', t6_speech.main);
}
