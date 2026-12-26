// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'markdown_block_controller_cases.dart' as t0_markdown_block_controller;
import 'markdown_block_document_cases.dart' as t1_markdown_block_document;
import 'markdown_edit_patch_stack_cases.dart' as t2_markdown_edit_patch_stack;

void main() {
  group('markdown_block_controller', t0_markdown_block_controller.main);
  group('markdown_block_document', t1_markdown_block_document.main);
  group('markdown_edit_patch_stack', t2_markdown_edit_patch_stack.main);
}
