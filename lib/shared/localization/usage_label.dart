// 职责: 为用量页和年度报告提供一致的 AI 来源名称。
// 关联文件:
//   lib/shared/services/ai/usage_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json

import 'package:flutter/widgets.dart';
import '../services/ai/usage_service.dart';
import 'app_localization.dart';
import 'locale_keys.dart';

String usageSourceLabel(BuildContext context, String rawSource) {
  return context.t(switch (UsageSources.canonicalize(rawSource)) {
    UsageSources.chat => LocaleKeys.settingsUsageSourceChat,
    UsageSources.assistant => LocaleKeys.settingsUsageSourceAssistant,
    UsageSources.roleplay => LocaleKeys.settingsUsageSourceRoleplay,
    UsageSources.monologue => LocaleKeys.settingsUsageSourceMonologue,
    UsageSources.theater => LocaleKeys.settingsUsageSourceTheater,
    UsageSources.council => LocaleKeys.settingsUsageSourceCouncil,
    UsageSources.plugin => LocaleKeys.settingsUsageSourcePlugin,
    _ => LocaleKeys.settingsUsageSourceOther,
  });
}
