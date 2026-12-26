// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'tools_item_path_cases.dart' as t0_tools_item_path;
import 'tools_outline_cases.dart' as t1_tools_outline;
import 'tools_output_schema_cases.dart' as t2_tools_output_schema;
import 'tools_read_pagination_fidelity_cases.dart'
    as t3_tools_read_pagination_fidelity;
import 'tools_read_query_cases.dart' as t4_tools_read_query;
import 'tools_relation_history_cases.dart' as t5_tools_relation_history;
import 'tools_remove_cases.dart' as t6_tools_remove;
import 'tools_replace_cases.dart' as t7_tools_replace;
import 'tools_resource_links_cases.dart' as t8_tools_resource_links;
import 'tools_schema_cases.dart' as t9_tools_schema;
import 'tools_scope_cases.dart' as t10_tools_scope;
import 'tools_screenplay_cases.dart' as t11_tools_screenplay;
import 'tools_skill_cases.dart' as t12_tools_skill;
import 'tools_story_state_cases.dart' as t13_tools_story_state;
import 'tools_styles_cases.dart' as t14_tools_styles;
import 'tools_suggest_next_action_cases.dart' as t15_tools_suggest_next_action;
import 'tools_unique_title_cases.dart' as t16_tools_unique_title;
import 'tools_volume_routing_cases.dart' as t17_tools_volume_routing;
import 'tools_write_null_contract_cases.dart' as t18_tools_write_null_contract;
import 'trace_error_classify_cases.dart' as t19_trace_error_classify;
import 'usage_service_cases.dart' as t20_usage_service;

void main() {
  group('tools_item_path', t0_tools_item_path.main);
  group('tools_outline', t1_tools_outline.main);
  group('tools_output_schema', t2_tools_output_schema.main);
  group(
    'tools_read_pagination_fidelity',
    t3_tools_read_pagination_fidelity.main,
  );
  group('tools_read_query', t4_tools_read_query.main);
  group('tools_relation_history', t5_tools_relation_history.main);
  group('tools_remove', t6_tools_remove.main);
  group('tools_replace', t7_tools_replace.main);
  group('tools_resource_links', t8_tools_resource_links.main);
  group('tools_schema', t9_tools_schema.main);
  group('tools_scope', t10_tools_scope.main);
  group('tools_screenplay', t11_tools_screenplay.main);
  group('tools_skill', t12_tools_skill.main);
  group('tools_story_state', t13_tools_story_state.main);
  group('tools_styles', t14_tools_styles.main);
  group('tools_suggest_next_action', t15_tools_suggest_next_action.main);
  group('tools_unique_title', t16_tools_unique_title.main);
  group('tools_volume_routing', t17_tools_volume_routing.main);
  group('tools_write_null_contract', t18_tools_write_null_contract.main);
  group('trace_error_classify', t19_trace_error_classify.main);
  group('usage_service', t20_usage_service.main);
}
