// 职责: 只同步聊天选择器所需的模型目录，凭据和服务地址留在桌面端。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/services/remote_access/session.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ai_provider.dart';
import '../../models/work_ref.dart';
import '../../providers/settings_providers.dart';
import 'rpc.dart';
import 'subscriptions.dart';

final chatModels = RemoteMethod<AiModelDirectory>(
  'session.models',
  (d) => {
    'default': d.defaultOptionId,
    'effort': d.defaultChatReasoningEffort,
    'providers': [
      for (final p in d.providers)
        {
          'id': p.id,
          'name': p.displayName,
          'type': p.type,
          'enabled': p.enabled,
          'configured': p.configured,
        },
    ],
    'options': [
      for (final m in d.options)
        {
          'id': m.providerId,
          'provider': m.providerDisplayName,
          'type': m.providerType,
          'model': m.model,
          'name': m.modelDisplayName,
          'default': m.isDefault,
          'efforts': m.reasoningEfforts,
          'unverified':
              m.catalogReasoningEfforts == null && m.reasoningEfforts != null,
        },
    ],
  },
  (data) {
    final v = data as Params;
    return AiModelDirectory(
      kind: AiModelKind.chat,
      defaultOptionId: v['default'],
      defaultChatReasoningEffort: v['effort'],
      providers: [
        for (final p in (v['providers'] as List).cast<Params>())
          (
            id: p['id'] as String,
            displayName: p['name'] as String,
            type: p['type'] as String,
            enabled: p['enabled'] as bool,
            configured: p['configured'] as bool,
          ),
      ],
      options: [
        for (final m in (v['options'] as List).cast<Params>())
          AiModelOption(
            providerId: m['id'],
            providerDisplayName: m['provider'],
            providerType: m['type'],
            model: m['model'],
            kind: AiModelKind.chat,
            modelDisplayName: m['name'],
            isDefault: m['default'],
            reasoningEfforts: (m['efforts'] as List?)?.cast<String>(),
            offerUnverifiedReasoningEfforts: m['unverified'],
          ),
      ],
    );
  },
);

void registerModels(RemoteRouter router, ProviderContainer container) {
  router.stream(
    chatModels,
    (_) => watchValue(
      container,
      aiModelDirectoryProvider(localSource, AiModelKind.chat),
    ),
  );
}
