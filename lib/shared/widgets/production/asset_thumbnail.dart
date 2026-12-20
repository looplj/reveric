// 职责: 按素材版本展示图片、视频首帧和音频占位，不可见时停止抽帧。
// 关联文件:
//   lib/shared/providers/asset_resources.dart
//   lib/shared/widgets/production/video_thumb.dart
//   lib/desktop/features/asset/asset_library_card.dart
//   lib/shared/widgets/production/asset_picker.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/production/library_asset.dart';
import '../../providers/asset_resources.dart';
import '../../theme/theme.dart';
import 'video_thumb.dart';

export 'video_thumb.dart' show AssetFileImage;

class AssetLibraryThumbnail extends ConsumerWidget {
  const AssetLibraryThumbnail({
    super.key,
    required this.asset,
    this.fit = BoxFit.cover,
    this.maxZoom = 1.5,
  });

  final LibraryAsset asset;
  final BoxFit fit;
  final double maxZoom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final video = asset.type == 'video';
    final placeholder = ColoredBox(
      color: colors.surfaceDim,
      child: video
          ? Center(
              child: RevericIcon(
                RevericIcons.video_camera,
                size: 24,
                color: colors.textMuted,
              ),
            )
          : null,
    );
    if (video && !TickerMode.valuesOf(context).enabled) {
      return placeholder;
    }
    final result = ref.watch(
      video
          ? assetThumbnailProvider(asset.resource)
          : assetFileProvider(asset.resource),
    );
    final missing = ColoredBox(
      color: colors.surfaceDim,
      child: Center(
        child: Tooltip(
          message: context.t(LocaleKeys.productionFileMissing),
          child: RevericIcon(
            RevericIcons.broken_image_outlined,
            size: 20,
            color: colors.error,
          ),
        ),
      ),
    );
    if (result.hasError) {
      return missing;
    }
    final file = result.value;
    if (file == null) {
      return placeholder;
    }
    if (asset.type == 'audio') {
      return ColoredBox(
        color: colors.surfaceDim,
        child: Center(
          child: RevericIcon(
            RevericIcons.waveform,
            size: 26,
            color: colors.textMuted,
          ),
        ),
      );
    }
    return ProductionCoverFileImage(
      key: ValueKey(asset.resource),
      file: file,
      resource: asset.resource,
      maxZoom: maxZoom,
      fit: fit,
      fallback: video ? placeholder : missing,
      placeholderUntilDecoded: video,
    );
  }
}
