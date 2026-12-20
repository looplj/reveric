// 职责: 生成「加入 / 移出资产库」菜单项，按资产当前是否在库切换文案与图标。
// 关联文件:
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/widgets/production/node_bar.dart
//   lib/shared/widgets/production/asset_picker.dart
//   lib/shared/widgets/editing/assets.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
import 'package:flutter/widgets.dart';
import '../../components/reveric_context_menu.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../theme/theme.dart';

/// 只切换资产库标记；文件和已有引用不受影响。
RevericMenuItem assetLibraryMenuItem(
  BuildContext context, {
  required bool inLibrary,
  required VoidCallback onToggle,
}) => RevericMenuItem(
  icon: inLibrary ? RevericIcons.tray_arrow_up : RevericIcons.tray_arrow_down,
  label: context.t(
    inLibrary
        ? LocaleKeys.productionRemoveFromLibrary
        : LocaleKeys.productionAddToLibrary,
  ),
  onTap: onToggle,
);
