// 职责: 按可见状态按需异步加载并显示视频首帧缩略图，避免紧凑缩放和后台状态下重复抽帧。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/services/production/video_thumbnail_cache.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/performance.md

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../../models/work_ref.dart';
import '../../providers/asset_resources.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';

final _log = AppLogger.forModule('ProductionVideoThumb');

/// 同一路径可以先后承载不同版本；不同来源也可能复用同一素材 ID。
final class AssetFileImage extends FileImage {
  const AssetFileImage(super.file, this.resource);

  final AssetResourceRef resource;

  @override
  bool operator ==(Object other) =>
      other is AssetFileImage && other.resource == resource && super == other;

  @override
  int get hashCode => Object.hash(super.hashCode, resource);
}

/// 按显示尺寸解码本地图片文件；留出画布最大缩放余量，失败或首帧未就绪时显示 [fallback]。
class ProductionCoverFileImage extends StatelessWidget {
  const ProductionCoverFileImage({
    super.key,
    required this.file,
    this.resource,
    required this.maxZoom,
    required this.fallback,
    this.gaplessPlayback = false,
    this.placeholderUntilDecoded = false,
    this.fit = BoxFit.cover,
  });

  final File file;
  final AssetResourceRef? resource;
  final double maxZoom;
  final Widget fallback;
  final bool gaplessPlayback;
  final bool placeholderUntilDecoded;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final ImageProvider provider = resource == null
            ? FileImage(file)
            : AssetFileImage(file, resource!);
        final side =
            math.max(box.maxWidth, box.maxHeight) *
            maxZoom *
            MediaQuery.devicePixelRatioOf(context);
        return Image(
          image: side.isFinite && side > 0
              ? ResizeImage(
                  provider,
                  width: side.ceil(),
                  height: side.ceil(),
                  policy: ResizeImagePolicy.fit,
                )
              : provider,
          fit: fit,
          gaplessPlayback: gaplessPlayback,
          frameBuilder: placeholderUntilDecoded
              ? (context, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded || frame != null) {
                    return child;
                  }
                  return fallback;
                }
              : null,
          errorBuilder: (_, error, stack) => fallback,
        );
      },
    );
  }
}

/// 异步抽取并展示视频第 0 帧缩略图；不可见、极小缩放或抽取失败时保留轻量图标占位。
class ProductionVideoThumb extends HookWidget {
  const ProductionVideoThumb({
    super.key,
    required this.service,
    required this.filePath,
    this.resource,
    required this.maxZoom,
    this.compact = false,
  });

  final ProductionCanvasService? service;
  final String? filePath;
  final AssetResourceRef? resource;
  final double maxZoom;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final enabled = TickerMode.valuesOf(context).enabled;
    final active = enabled && !compact;
    final library = service?.library;
    final path = filePath;
    final token = useMemoized(MediaCancellation.new, [library, path, active]);
    useEffect(
      () =>
          () => unawaited(token.cancel()),
      [token],
    );
    final thumb = useFuture(
      useMemoized(() async {
        if (!active || library == null || path == null) {
          return null;
        }
        try {
          return await library.videoThumbnail(path, cancellation: token);
        } on MediaException catch (error) {
          if (error.reason != MediaFailure.cancelled) {
            _log.warning(
              'video thumbnail failed name=${p.basename(path)}: $error',
            );
          }
          return null;
        } catch (error, stack) {
          _log.error(
            'video thumbnail failed name=${p.basename(path)}',
            error: error,
            stackTrace: stack,
          );
          return null;
        }
      }, [library, path, active, token]),
      preserveState: false,
    );
    final placeholder = ColoredBox(
      color: colors.surfaceDim,
      child: Center(
        child: RevericIcon(
          RevericIcons.movie_outlined,
          size: 18,
          color: colors.textSubtle,
        ),
      ),
    );
    final resource = this.resource;
    Widget render(File? file) {
      if (file == null) {
        return placeholder;
      }
      return ProductionCoverFileImage(
        key: ValueKey(file.path),
        file: file,
        resource: resource,
        maxZoom: maxZoom,
        fallback: placeholder,
        gaplessPlayback: true,
        placeholderUntilDecoded: true,
      );
    }

    if (resource == null || !active) {
      return render(thumb.data);
    }
    return Consumer(
      builder: (_, ref, _) =>
          render(ref.watch(assetThumbnailProvider(resource)).value),
    );
  }
}
