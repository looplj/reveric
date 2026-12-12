// 职责: 在剧本制作标签展示当前集的片段状态，并提供进入横屏工作台的操作。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_surfaces.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/storyboard.dart';
import '../../../shared/theme/theme.dart';

class MobileEpisodeProductionEntry extends ConsumerWidget {
  const MobileEpisodeProductionEntry({
    super.key,
    required this.databasePath,
    required this.episodeId,
    required this.onOpen,
  });

  final String databasePath;
  final String episodeId;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clips = ref.watch(storyboardShotsProvider(databasePath, episodeId));
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(RevericSpacing.xl),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RevericSizes.mobileWideSideSheetWidth,
          ),
          child: RevericElevatedCard(
            fallback: colors.surface,
            padding: const EdgeInsets.all(RevericSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                clips.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, _) => Text(context.t(LocaleKeys.commonLoadFailed)),
                  data: (items) => Text(
                    context.t(
                      LocaleKeys.productionStatusDone,
                      namedArgs: {
                        'done':
                            '${items.where((item) => item.adoptedAssetId != null).length}',
                        'count': '${items.length}',
                      },
                    ),
                    style: typo.ui.copyWith(color: colors.textSecondary),
                  ),
                ),
                const SizedBox(height: RevericSpacing.lg),
                RevericButton.primary(
                  icon: RevericIcons.flow_arrow,
                  label: context.t(LocaleKeys.productionOpenWorkspace),
                  onPressed: onOpen,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
