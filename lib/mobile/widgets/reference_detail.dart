// 职责: 在资料编辑页展示只读字段、远程照片并打开关联章节。
// 关联文件:
//   lib/mobile/widgets/editor_app_bar.dart
//   lib/mobile/widgets/detail_scaffold.dart
//   lib/mobile/features/reading/work_references.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/theme/theme.dart';
import '../../shared/providers/novel_providers.dart';
import '../pages/chapter_editor_page.dart';
import 'detail_scaffold.dart';
import 'production_media_preview.dart';

/// 只读详情的字段跟随远端快照，页面及其滚动、分栏状态随条目身份保留。
void useReadOnlyDetailSync(Object? snapshot, VoidCallback sync) {
  useEffect(() {
    if (snapshot == null) {
      return null;
    }
    var active = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (active) {
        sync();
      }
    });
    return () => active = false;
  }, [snapshot]);
}

void syncDetailText(TextEditingController controller, String text) {
  if (controller.text != text) {
    controller.text = text;
  }
}

Widget referenceValue(BuildContext context, String labelKey, String value) =>
    MobileDetailFieldRow(
      label: context.t(labelKey),
      child: Text(
        value.trim().isEmpty ? context.t(LocaleKeys.commonNone) : value,
        textAlign: TextAlign.end,
        style: RevericTheme.typographyOf(context).uiSmallSemibold,
      ),
    );

Future<void> openReferencePhoto(
  BuildContext context,
  WorkRef work,
  String assetId,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileAssetPreviewPage(
      asset: (source: work.source, assetId: assetId),
      work: work,
    ),
  ),
);

/// 首次出场和伏笔位置都需要在原作品的章节视图内定位。
Future<void> openReferenceChapter(
  BuildContext context,
  WorkRef work,
  String chapterId,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => Consumer(
      builder: (context, ref, _) {
        final state = ref.watch(novelProvider(work));
        final novel = state.value;
        if (novel == null) {
          return MobileDetailPlaceholder(loading: state.isLoading);
        }
        return MobileChapterEditorPage(
          novel: novel,
          source: work.source,
          initialChapterId: chapterId,
        );
      },
    ),
  ),
);
