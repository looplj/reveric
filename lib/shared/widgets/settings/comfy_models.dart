// 职责: 从当前服务器发现可用工作流，管理图片与视频模型的启用和映射。
// 关联文件:
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/widgets/settings/comfy_mapping.dart
//   lib/shared/services/ai/comfy.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:drift/drift.dart' show Value;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/comfy_workflow.dart';
import '../../services/ai/comfy.dart';
import '../../services/ai/comfy_graph.dart';
import '../../theme/theme.dart';
import 'comfy_mapping.dart';

final _log = AppLogger.forModule('ComfyModels');

class ComfyModels extends HookWidget {
  const ComfyModels({super.key, required this.provider, required this.save});
  final AiProvider provider;
  final Future<bool> Function(AiProvider Function(AiProvider)) save;

  @override
  Widget build(BuildContext context) {
    final graphs = useState<Map<String, ComfyGraph?>?>(null);
    final busy = useState(false);
    final reading = useState(false);
    final editing = useState<String?>(null);
    final active = useRef<http.Client?>(null);
    useEffect(
      () =>
          () => active.value?.close(),
      const [],
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final saved = provider.providerConfig.workflows;

    Future<void> refresh() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      reading.value = true;
      try {
        final client = provider.createProxyClient() ?? http.Client();
        active.value = client;
        final api = ComfyClient(provider, client);
        final models = <String, ComfyGraph?>{};
        for (final name in await api.list()) {
          if (!context.mounted) {
            return;
          }
          try {
            models[name] = await api.read(name);
          } on Object catch (error, stack) {
            if (error is! FormatException &&
                error is! TypeError &&
                error is! RangeError &&
                error is! StateError) {
              rethrow;
            }
            _log.warning('Cannot parse ComfyUI workflow $name $error\n$stack');
            models[name] = null;
          }
        }
        if (context.mounted) {
          graphs.value = models;
        }
      } catch (error, stack) {
        _log.warning('Reading ComfyUI models failed $error\n$stack');
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.t(LocaleKeys.providerComfyFailed))),
          );
        }
      } finally {
        active.value?.close();
        if (context.mounted) {
          busy.value = false;
          reading.value = false;
          active.value = null;
        }
      }
    }

    Future<void> change(String id, ComfyWorkflow? workflow) async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      final ok = await save((current) {
        if (current.effectiveBaseUrl != provider.effectiveBaseUrl) {
          throw StateError('ComfyUI server changed');
        }
        final workflows = {...current.providerConfig.workflows};
        if (workflow == null) {
          workflows.remove(id);
        } else {
          workflows[id] = workflow;
        }
        return current.copyWith(
          config: Value(current.providerConfig.copyWith(workflows: workflows)),
          enabled: current.enabled && workflows.isNotEmpty,
          imageModels: [
            for (final e in workflows.entries)
              if (!e.value.video) e.key,
          ],
          videoModels: [
            for (final e in workflows.entries)
              if (e.value.video) e.key,
          ],
        );
      });
      if (context.mounted) {
        busy.value = false;
        if (ok) {
          editing.value = null;
        }
      }
    }

    Widget notice(String key) => Padding(
      padding: const EdgeInsets.only(top: RevericSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: RevericSpacing.xxs / 2),
            child: RevericIcon(
              RevericIcons.warning,
              size: RevericSpacing.lg,
              color: colors.warningText,
            ),
          ),
          const SizedBox(width: RevericSpacing.xs),
          Expanded(
            child: Text(
              context.t(key),
              style: typo.uiSmall.copyWith(color: colors.warningText),
            ),
          ),
        ],
      ),
    );

    Widget row(String name) {
      final graph = graphs.value?[name];
      final previous = saved[name];
      final inferred = graph?.inferred;
      final changed =
          previous != null &&
          inferred != null &&
          previous.hash != inferred.hash;
      final video = inferred?.video ?? previous?.video;
      final open = editing.value == name && graph != null;
      return Container(
        margin: const EdgeInsets.only(bottom: RevericSpacing.xs),
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.sm,
          vertical: RevericSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                RevericCheckbox(
                  value: previous != null,
                  semanticLabel: name,
                  onChanged: busy.value || previous == null && graph == null
                      ? null
                      : (value) {
                          if (!value) {
                            change(name, null);
                          } else if (inferred!.valid) {
                            change(name, inferred);
                          } else {
                            editing.value = name;
                          }
                        },
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: typo.ui.copyWith(color: colors.textPrimary),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (video != null)
                        Text(
                          context.t(
                            video
                                ? LocaleKeys.providerVideoModelsLabel
                                : LocaleKeys.providerImageModelsLabel,
                          ),
                          style: typo.uiSmall.copyWith(color: colors.textMuted),
                        ),
                    ],
                  ),
                ),
                if (graph != null && !open)
                  RevericButton.text(
                    label: context.t(LocaleKeys.commonEdit),
                    size: RevericButtonSize.compact,
                    onPressed: busy.value
                        ? null
                        : () {
                            editing.value = name;
                          },
                  ),
              ],
            ),
            if (graph != null &&
                !(previous ?? graph.inferred).bindings.containsKey('prompt'))
              notice(LocaleKeys.providerComfyNoPrompt),
            if (changed)
              notice(LocaleKeys.providerComfyUpdated)
            else if (graphs.value != null && graph == null)
              notice(LocaleKeys.providerComfyUnavailable),
            if (open) ...[
              const SizedBox(height: RevericSpacing.sm),
              Divider(height: 1, color: colors.borderSubtle),
              const SizedBox(height: RevericSpacing.md),
              ComfyMapping(
                key: ValueKey((name, graph.inferred.hash)),
                graph: graph,
                previous: previous,
                onSave: (w) => change(name, w),
                onCancel: busy.value
                    ? null
                    : () {
                        editing.value = null;
                      },
              ),
              const SizedBox(height: RevericSpacing.xs),
            ],
          ],
        ),
      );
    }

    final ids = {...saved.keys, ...?graphs.value?.keys};
    final hint = switch (graphs.value) {
      null => LocaleKeys.providerComfyReadHint,
      final found when found.isEmpty => LocaleKeys.providerComfyEmpty,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.t(LocaleKeys.providerComfyWorkflows),
                style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              ),
            ),
            RevericButton.text(
              label: context.t(LocaleKeys.providerComfyRead),
              icon: RevericIcons.arrow_clockwise,
              size: RevericButtonSize.compact,
              loading: reading.value,
              onPressed:
                  provider.hasBaseUrl && !busy.value && editing.value == null
                  ? refresh
                  : null,
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(RevericSpacing.md),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            border: Border.all(color: colors.borderInput),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hint != null)
                Padding(
                  padding: EdgeInsets.only(
                    bottom: ids.isEmpty ? 0 : RevericSpacing.sm,
                  ),
                  child: Text(
                    context.t(hint),
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  ),
                ),
              for (final id in ids) row(id),
            ],
          ),
        ),
      ],
    );
  }
}
