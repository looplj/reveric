// 职责: 订阅供应商配置，让制作输入框在设置变更后保留草稿并更新模型候选。
// 关联文件:
//   lib/shared/database/daos/ai_provider_dao.dart
//   lib/shared/widgets/production/audio_composer.dart
//   lib/shared/widgets/production/image_composer.dart
//   lib/shared/widgets/production/composer.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../database/app_database.dart';
import '../services/production/canvas_service.dart';
import '../services/production/inputs.dart';
import '../models/openrouter_media.dart';
import '../models/plugin/provider_registry.dart';
import '../services/ai/apibar.dart';
import '../services/ai/purefox_media.dart';

AsyncSnapshot<List<AiProvider>> useAiProviders(AppDatabase database) =>
    _useProviders(
      useMemoized(() => database.aiProviderDao.watchAll(), [database]),
    );

AsyncSnapshot<List<AiProvider>> useGenerationProviders(
  ProductionCanvasService service,
) => _useProviders(
  useMemoized(() => service.inputQueries.watchProviders(), [service]),
);

AsyncSnapshot<List<AiProvider>> _useProviders(
  Stream<List<AiProvider>> providers,
) {
  useListenable(pluginProviderModels);
  useListenable(openRouterMediaModelRevision);
  useListenable(apiBarModelRevision);
  useListenable(purefoxMediaModelRevision);
  return useStream(providers, preserveState: false);
}
