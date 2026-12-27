// 职责: 移动制片的共享播放区域与全屏预览，会话退出或退后台时释放播放权或暂停。
// 关联文件:
//   lib/shared/services/production/playback_service.dart
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/editing/preview.dart
//   lib/shared/providers/asset_resources.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/error-handling.md
//   .agents/rules/i18n.md

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../../shared/components/reveric_icon_button.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/asset_resources.dart';
import '../../shared/providers/production_media.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/services/production/media_file.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/production/asset_thumbnail.dart';
import '../services/share_production_media.dart';

final _log = AppLogger.forModule('MobileProductionPreview');

enum PreviewOrigin { asset, file, temporary, proxy }

typedef MobileMediaSource = ({
  String path,
  String type,
  Duration startAt,
  PreviewOrigin origin,
});

extension MobilePreviewDiagnostics on MobileMediaSource {
  Future<String> failureContext() async {
    final kind = type == 'video' || type == 'audio' ? type : 'unknown';
    final context =
        'platform=${Platform.operatingSystem} type=$kind source=${origin.name}';
    if (origin == PreviewOrigin.proxy) {
      return context;
    }
    final ext = p.extension(path).toLowerCase();
    final suffix = productionMediaFormats.containsKey(ext) ? ext : 'unknown';
    try {
      final bytes = await File(path).length();
      return '$context ext=$suffix bytes=$bytes';
    } on FileSystemException catch (error) {
      return '$context ext=$suffix bytes=unknown '
          'length_error=${error.runtimeType} os_code=${error.osError?.errorCode}';
    }
  }
}

class MobileAssetPreviewPage extends ConsumerWidget {
  const MobileAssetPreviewPage({
    super.key,
    required this.asset,
    required this.work,
    this.startAt = Duration.zero,
  });

  final AssetRef asset;
  final WorkRef work;
  final Duration startAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget loading() =>
        const Scaffold(body: Center(child: CircularProgressIndicator()));
    Widget unavailable() => Scaffold(
      backgroundColor: RevericTheme.colorsOf(context).canvas,
      body: Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.productionMediaUnavailable),
          action: RevericIconButton(
            icon: RevericIcons.arrow_back,
            tooltip: context.t(LocaleKeys.commonBack),
            onPressed: () => Navigator.pop(context),
          ),
        ),
      ),
    );
    final preview = ref.watch(
      playableAssetProvider((asset: asset, work: work)),
    );
    final canExport = ref.watch(
      workspaceCapabilitiesProvider(work.source).select((v) => v.canExport),
    );
    return preview.when(
      data: (value) {
        final asset = value.asset;
        return MobileProductionMediaPage(
          key: ValueKey(value.media?.handle ?? asset.resource),
          media: value.media,
          source: (
            path: value.path,
            type: asset.type,
            startAt: startAt,
            origin: value.media == null
                ? PreviewOrigin.proxy
                : PreviewOrigin.asset,
          ),
          shareFile: !canExport || asset.mimeType == null
              ? null
              : (name: asset.name, mimeType: asset.mimeType!),
          autoplay: asset.type == 'video',
        );
      },
      loading: loading,
      error: (_, _) => unavailable(),
    );
  }
}

class MobileProductionMediaPage extends StatelessWidget {
  const MobileProductionMediaPage({
    super.key,
    required this.source,
    this.media,
    this.shareFile,
    this.autoplay = true,
  });

  final MobileMediaSource source;
  final AssetFile? media;
  final ({String name, String mimeType})? shareFile;
  final bool autoplay;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: RevericTheme.colorsOf(context).canvas,
    body: SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              RevericIconButton(
                icon: RevericIcons.arrow_back,
                tooltip: context.t(LocaleKeys.commonBack),
                onPressed: () => Navigator.of(context).pop(),
              ),
              const Spacer(),
              if (shareFile case final file?)
                RevericIconButton(
                  icon: RevericIcons.share_outlined,
                  tooltip: context.t(LocaleKeys.commonShare),
                  onPressed: () async {
                    final releaseFile = media?.handle.retain();
                    try {
                      await shareMobileProductionMedia(
                        source.path,
                        name: file.name,
                        mimeType: file.mimeType,
                      );
                    } catch (error, stack) {
                      _log.error(
                        'Share preview failed',
                        error: error,
                        stackTrace: stack,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              context.t(LocaleKeys.productionAssetShareFailed),
                            ),
                          ),
                        );
                      }
                    } finally {
                      await releaseFile?.call();
                    }
                  },
                ),
            ],
          ),
          Expanded(
            child: source.type == 'image'
                ? InteractiveViewer(
                    child: Center(
                      child: Image(
                        image: media == null
                            ? FileImage(File(source.path))
                            : AssetFileImage(media!.file, media!.resource),
                        errorBuilder: (context, _, _) =>
                            RevericPlaceholder.error(
                              title: context.t(
                                LocaleKeys.productionMediaUnavailable,
                              ),
                            ),
                      ),
                    ),
                  )
                : MobileProductionPlayer(
                    source: source,
                    media: media,
                    autoplay: autoplay,
                  ),
          ),
        ],
      ),
    ),
  );
}

class MobileProductionPlayer extends HookConsumerWidget {
  const MobileProductionPlayer({
    super.key,
    required this.source,
    this.media,
    this.autoplay = true,
  });

  final MobileMediaSource source;
  final AssetFile? media;
  final bool autoplay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackServiceProvider);
    final owner = useMemoized(() => UniqueKey().toString(), [
      source,
      media,
      autoplay,
      playback,
    ]);
    final active = useValueListenable(playback.active);
    final opening = useFuture(
      useMemoized(() async {
        try {
          await playback.open(owner: owner, path: source.path);
          if (!context.mounted || playback.active.value != owner) {
            return;
          }
          final player = playback.player;
          if (source.startAt > Duration.zero &&
              source.startAt < player.value.duration) {
            await player.seekTo(source.startAt);
          }
          if (autoplay &&
              context.mounted &&
              playback.active.value == owner &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed) {
            await player.play();
          }
        } catch (error, stack) {
          _log.error(
            'Open preview failed ${await source.failureContext()}',
            error: error,
            stackTrace: stack,
          );
          rethrow;
        }
      }, [playback, owner]),
    );
    useEffect(() {
      final releaseFile = media?.handle.retain();
      Future<void> pause() async {
        if (playback.active.value != owner) {
          return;
        }
        try {
          await playback.player.pause();
        } catch (error, stack) {
          _log.error('Pause preview failed', error: error, stackTrace: stack);
        }
      }

      final lifecycle = AppLifecycleListener(
        onInactive: () => unawaited(pause()),
        onPause: () => unawaited(pause()),
      );
      return () {
        lifecycle.dispose();
        unawaited(
          playback.release(owner).whenComplete(() => releaseFile?.call()),
        );
      };
    }, [playback, owner, media]);
    if (opening.hasError) {
      return _playbackError(
        context,
        opening.error,
        video: source.type == 'video',
      );
    }
    if (opening.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator());
    }
    if (active != owner) {
      return const SizedBox.shrink();
    }
    return _PlayerControls(
      key: ObjectKey(playback.player),
      player: playback.player,
      audio: source.type == 'audio',
    );
  }
}

Widget _playbackError(
  BuildContext context,
  Object? error, {
  required bool video,
}) {
  // Media3 在打开时提供错误码，播放中断时 video_player 只保留错误描述。
  const marker = 'format_supported=NO_EXCEEDS_CAPABILITIES';
  final exceedsCapabilities =
      video &&
      switch (error) {
        PlatformException(code: 'VideoError', details: {'errorCode': 4004}) =>
          true,
        PlatformException(code: 'VideoError', :final message) =>
          message?.contains(marker) ?? false,
        String description => description.contains(marker),
        _ => false,
      };
  return Center(
    child: SingleChildScrollView(
      child: RevericPlaceholder.error(
        title: context.t(
          exceedsCapabilities
              ? LocaleKeys.productionVideoExceedsCapabilities
              : LocaleKeys.productionPlaybackFailed,
        ),
        description: exceedsCapabilities
            ? context.t(LocaleKeys.productionVideoExceedsCapabilitiesHint)
            : null,
      ),
    ),
  );
}

class _PlayerControls extends HookWidget {
  const _PlayerControls({super.key, required this.player, required this.audio});

  final VideoPlayerController player;
  final bool audio;

  @override
  Widget build(BuildContext context) {
    final value = useValueListenable(player);
    final colors = RevericTheme.colorsOf(context);
    final artwork = audio
        ? const RevericIcon(RevericIcons.speaker_high, size: RevericSpacing.x5l)
        : AspectRatio(
            aspectRatio: value.aspectRatio,
            child: VideoPlayer(player),
          );
    if (value.hasError) {
      return _playbackError(context, value.errorDescription, video: !audio);
    }
    return Column(
      children: [
        Expanded(child: Center(child: artwork)),
        Row(
          children: [
            RevericIconButton(
              icon: value.isPlaying
                  ? RevericIcons.pause
                  : RevericIcons.play_arrow,
              tooltip: context.t(
                value.isPlaying
                    ? LocaleKeys.commonPause
                    : LocaleKeys.commonPlay,
              ),
              onPressed: () async {
                try {
                  if (value.isPlaying) {
                    await player.pause();
                  } else {
                    await player.play();
                  }
                } catch (error, stack) {
                  _log.error(
                    'Toggle preview failed',
                    error: error,
                    stackTrace: stack,
                  );
                }
              },
            ),
            Expanded(
              child: VideoProgressIndicator(
                player,
                allowScrubbing: true,
                colors: VideoProgressColors(
                  playedColor: colors.accent,
                  backgroundColor: colors.borderSubtle,
                  bufferedColor: colors.border,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
