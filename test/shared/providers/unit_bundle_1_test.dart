// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_council_providers_cases.dart' as t0_agent_council_providers;
import 'agent_skill_catalog_providers_cases.dart'
    as t1_agent_skill_catalog_providers;
import 'agent_skill_providers_cases.dart' as t2_agent_skill_providers;
import 'ai_assistant_message_tool_calls_cases.dart'
    as t3_ai_assistant_message_tool_calls;
import 'ai_chat_background_lifecycle_cases.dart'
    as t4_ai_chat_background_lifecycle;
import 'ai_chat_family_cases.dart' as t5_ai_chat_family;
import 'ai_chat_stream_coalescing_cases.dart' as t6_ai_chat_stream_coalescing;
import 'ai_mode_background_hydration_cases.dart'
    as t7_ai_mode_background_hydration;
import 'ai_mode_error_state_cases.dart' as t8_ai_mode_error_state;
import 'anonymous_reporting_consent_cases.dart'
    as t9_anonymous_reporting_consent;
import 'app_settings_aggregate_persistence_cases.dart'
    as t10_app_settings_aggregate_persistence;
import 'auto_backup_scheduler_provider_cases.dart'
    as t11_auto_backup_scheduler_provider;
import 'canvas_ai_activity_notifier_cases.dart'
    as t12_canvas_ai_activity_notifier;
import 'canvas_scene_references_cases.dart' as t13_canvas_scene_references;
import 'card_subscriptions_cases.dart' as t14_card_subscriptions;
import 'cover_studio_batch_params_cases.dart' as t15_cover_studio_batch_params;
import 'cover_studio_image_model_selection_cases.dart'
    as t16_cover_studio_image_model_selection;
import 'dictionary_providers_cases.dart' as t17_dictionary_providers;

void main() {
  group('agent_council_providers', t0_agent_council_providers.main);
  group('agent_skill_catalog_providers', t1_agent_skill_catalog_providers.main);
  group('agent_skill_providers', t2_agent_skill_providers.main);
  group(
    'ai_assistant_message_tool_calls',
    t3_ai_assistant_message_tool_calls.main,
  );
  group('ai_chat_background_lifecycle', t4_ai_chat_background_lifecycle.main);
  group('ai_chat_family', t5_ai_chat_family.main);
  group('ai_chat_stream_coalescing', t6_ai_chat_stream_coalescing.main);
  group('ai_mode_background_hydration', t7_ai_mode_background_hydration.main);
  group('ai_mode_error_state', t8_ai_mode_error_state.main);
  group('anonymous_reporting_consent', t9_anonymous_reporting_consent.main);
  group(
    'app_settings_aggregate_persistence',
    t10_app_settings_aggregate_persistence.main,
  );
  group(
    'auto_backup_scheduler_provider',
    t11_auto_backup_scheduler_provider.main,
  );
  group('canvas_ai_activity_notifier', t12_canvas_ai_activity_notifier.main);
  group('canvas_scene_references', t13_canvas_scene_references.main);
  group('card_subscriptions', t14_card_subscriptions.main);
  group('cover_studio_batch_params', t15_cover_studio_batch_params.main);
  group(
    'cover_studio_image_model_selection',
    t16_cover_studio_image_model_selection.main,
  );
  group('dictionary_providers', t17_dictionary_providers.main);
}
