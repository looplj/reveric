// 职责: 展示移动制片工作台的返回和标题，允许编辑的独立画布可点标题重命名。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/mobile/features/production/rename_sheet.dart
//   lib/shared/widgets/production/region.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/canvas/glass.dart';
import '../../widgets/sheet.dart';
import 'rename_sheet.dart';

class MobileProductionWorkspaceHeader extends ConsumerWidget {
  const MobileProductionWorkspaceHeader({
    super.key,
    required this.title,
    required this.work,
    required this.canRename,
    required this.onBack,
  });

  final String title;
  final WorkRef work;
  final bool canRename;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTitle = ref.watch(
      novelProvider(work).select((state) => state.value?.title),
    );
    final label = Text(
      currentTitle ?? title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: RevericTheme.typographyOf(context).uiSemibold,
    );
    return CanvasGlass(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIconButton(
            icon: RevericIcons.arrow_back,
            tooltip: context.t(LocaleKeys.commonBack),
            onPressed: onBack,
          ),
          Flexible(
            child: canRename
                ? Tooltip(
                    message: context.t(LocaleKeys.commonRename),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: currentTitle == null
                          ? null
                          : () => showMobileSheet<void>(
                              context: context,
                              wide: true,
                              builder: (_) => MobileCanvasRenameSheet(
                                work: work,
                                title: currentTitle,
                              ),
                            ),
                      child: SizedBox(
                        height: RevericSizes.touchTargetSize,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: label),
                            const SizedBox(width: RevericSpacing.xs),
                            RevericIcon(
                              RevericIcons.edit,
                              size: RevericSizes.iconButtonIconSize,
                              color: RevericTheme.colorsOf(context).textSubtle,
                            ),
                            const SizedBox(width: RevericSpacing.md),
                          ],
                        ),
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: RevericSpacing.md),
                    child: label,
                  ),
          ),
        ],
      ),
    );
  }
}
