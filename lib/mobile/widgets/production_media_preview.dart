// 职责: 移动制片的共享播放区域与全屏预览，会话退出或退后台时释放播放权或暂停。
// 关联文件:
//   lib/shared/services/production/playback_service.dart
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/editing/preview.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/error-handling.md

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../shared/components/reveric_icon_button.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/providers/production_media.dart';
import '../../shared/theme/theme.dart';
import '../services/share_production_media.dart';

final _log = AppLogger.forModule('MobileProductionPreview');

typedef MobileMediaSource = ({String path, String type, Duration startAt});

class MobileProductionMediaPage extends StatelessWidget {
  const MobileProductionMediaPage({
    super.key,
    required this.source,
    this.shareFile,
    this.autoplay = true,
  });

  final MobileMediaSource source;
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
                    }
                  },
                ),
            ],
          ),
          Expanded(
            child: source.type == 'image'
                ? InteractiveViewer(
                    child: Center(
                      child: Image.file(
                        File(source.path),
                        errorBuilder: (context, _, _) =>
                            RevericPlaceholder.error(
                              title: context.t(
                                LocaleKeys.productionMediaUnavailable,
                              ),
                            ),
                      ),
                    ),
                  )
                : MobileProductionPlayer(source: source, autoplay: autoplay),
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
    this.autoplay = true,
  });

  final MobileMediaSource source;
  final bool autoplay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackServiceProvider);
    final owner = useMemoized(() => UniqueKey().toString(), [source]);
    final active = useValueListenable(playback.active);
    final opening = useFuture(
      useMemoized(() async {
        try {
          await playback.open(owner: owner, path: source.path);
          if (!context.mounted || playback.active.value != owner) return;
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
          _log.error('Open preview failed', error: error, stackTrace: stack);
          rethrow;
        }
      }, [playback, owner]),
    );
    useEffect(() {
      Future<void> pause() async {
        if (playback.active.value != owner) return;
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
        unawaited(playback.release(owner));
      };
    }, [playback, owner]);
    if (opening.hasError) {
      return Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.productionMediaUnavailable),
        ),
      );
    }
    if (opening.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator());
    }
    if (active != owner) return const SizedBox.shrink();
    return _PlayerControls(
      key: ObjectKey(playback.player),
      player: playback.player,
      audio: source.type == 'audio',
    );
  }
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
      return Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.productionMediaUnavailable),
        ),
      );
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
