// 职责: 合并同目录 Widget 测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'change_labels_cases.dart' as w0_change_labels;
import 'diff_view_review_cases.dart' as w1_diff_view_review;
import 'diff_view_cases.dart' as w2_diff_view;
import 'historical_rollback_cases.dart' as w3_historical_rollback;
import 'diff_detail_dialog_cases.dart' as diff_detail_dialog;

void main() {
  group('change_labels', w0_change_labels.main);
  group('diff_view_review', w1_diff_view_review.main);
  group('diff_view', w2_diff_view.main);
  group('historical_rollback', w3_historical_rollback.main);
  group('diff_detail_dialog', diff_detail_dialog.main);
}
