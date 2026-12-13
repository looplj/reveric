// 职责: 供应商 config 列的结构化配置，管理温度开关和 ComfyUI 工作流映射。
// 关联文件:
//   lib/shared/database/type_converters.dart
//   lib/shared/database/app_database.dart
//   lib/shared/models/ai_provider.dart

import 'package:collection/collection.dart';
import 'comfy_workflow.dart';

class AiProviderConfig {
  const AiProviderConfig({
    this.enableTemperature = false,
    this.workflows = const {},
  });

  /// 为 true 时，模型接受 temperature 的请求才会带上该参数。默认不发送。
  final bool enableTemperature;
  final Map<String, ComfyWorkflow> workflows;

  factory AiProviderConfig.fromJson(Object? value) {
    if (value is! Map) {
      return const AiProviderConfig();
    }
    return AiProviderConfig(
      enableTemperature: value['enableTemperature'] == true,
      workflows: {
        for (final e in (value['comfyui'] as Map? ?? {}).entries)
          e.key as String: ComfyWorkflow.fromJson(
            e.value as Map<String, dynamic>,
          ),
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'enableTemperature': enableTemperature,
    if (workflows.isNotEmpty)
      'comfyui': workflows.map((id, w) => MapEntry(id, w.toJson())),
  };

  AiProviderConfig copyWith({
    bool? enableTemperature,
    Map<String, ComfyWorkflow>? workflows,
  }) {
    return AiProviderConfig(
      enableTemperature: enableTemperature ?? this.enableTemperature,
      workflows: workflows ?? this.workflows,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AiProviderConfig &&
        const DeepCollectionEquality().equals(other.toJson(), toJson());
  }

  @override
  int get hashCode => const DeepCollectionEquality().hash(toJson());
}
