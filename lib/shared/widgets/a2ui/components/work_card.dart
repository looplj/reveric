// 职责: 只使用消息所属作品的查询订阅解析聊天卡片，不把模型传入的 ID 当作路径或操作。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/chat_surface.dart
//   lib/shared/widgets/a2ui/components/work_preview.dart
//   lib/shared/providers/production_canvas.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/character.json
//   assets/translations/zh-CN/character.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/reading.json
//   assets/translations/zh-CN/reading.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../database/novel_content_database.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../logger/app_logger.dart';
import '../../../models/novel_workspace.dart';
import '../../../models/production/asset_content.dart';
import '../../../models/work_ref.dart';
import '../../../providers/chapter_providers.dart';
import '../../../providers/character_providers.dart';
import '../../../providers/document_providers.dart';
import '../../../providers/foreshadowing_providers.dart';
import '../../../providers/outline_providers.dart';
import '../../../providers/production_canvas.dart';
import '../../../providers/production_media.dart';
import '../../../providers/storyboard.dart';
import '../../../providers/workspace_navigation_provider.dart';
import '../../../theme/theme.dart';
import '../../production/task_status.dart' show productionTaskLabelKey;
import '../chat_surface.dart';
import 'work_preview.dart';

final _log = AppLogger.forModule('ChatWorkCard');

enum ChatResourceKind {
  character('CharacterCard', 'characterId', NovelWorkspaceSection.characters),
  chapter('ChapterCard', 'chapterId', NovelWorkspaceSection.chapters),
  outline('OutlineCard', 'outlineId', NovelWorkspaceSection.outlines),
  foreshadowing(
    'ForeshadowingCard',
    'foreshadowingId',
    NovelWorkspaceSection.foreshadowings,
  ),
  lore('LoreCard', 'loreId', NovelWorkspaceSection.lore),
  canvas('CanvasCard', 'canvasId'),
  canvas_node('CanvasNodeCard', 'nodeId'),
  media('MediaCard', 'assetId');

  const ChatResourceKind(this.component, this.field, [this.section]);
  final String component;
  final String field;
  final NovelWorkspaceSection? section;
}

class WorkCard extends ConsumerWidget {
  const WorkCard({
    super.key,
    required this.kind,
    required this.id,
    this.canvasId,
  });

  final ChatResourceKind kind;
  final String id;
  final String? canvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = ChatA2uiSurface.of(context);
    final work = host.work;
    final state = _watch(context, ref, work);
    if (state.hasError) {
      _log.error(
        'Could not load ${kind.component}',
        error: state.error,
        stackTrace: state.stackTrace,
      );
    } else if (!state.hasValue) {
      return const WorkCardSkeleton();
    }
    final card = state.value;
    if (state.hasError || card == null) {
      return const WorkCardUnavailable();
    }

    final onOpen = _resolveOpenCallback(host, work);
    final assetId = card.assetId;
    final onOpenMedia =
        assetId != null && assetId.isNotEmpty && host.onOpenMedia != null
        ? () => host.onOpenMedia!(assetId)
        : null;

    return WorkPreview(
      key: ValueKey((work, kind, id, canvasId)),
      card: card,
      work: work,
      onOpen: onOpen,
      onOpenMedia: onOpenMedia,
    );
  }

  VoidCallback? _resolveOpenCallback(ChatA2uiSurface host, WorkRef work) {
    final section = kind.section;
    if (section != null) {
      final open = host.onOpenResource;
      if (open == null) {
        return null;
      }
      return () => open(
        WorkspaceNavigationRequest(work: work, section: section, itemId: id),
      );
    }
    if (kind == ChatResourceKind.canvas) {
      final openCanvas = host.onOpenCanvas;
      return openCanvas == null ? null : () => openCanvas(id);
    }
    if (kind == ChatResourceKind.canvas_node) {
      final openCanvas = host.onOpenCanvas;
      final targetCanvas = canvasId;
      if (openCanvas == null || targetCanvas == null || targetCanvas.isEmpty) {
        return null;
      }
      return () => openCanvas(targetCanvas, nodeId: id);
    }
    if (kind == ChatResourceKind.media) {
      final openMedia = host.onOpenMedia;
      return openMedia == null ? null : () => openMedia(id);
    }
    return null;
  }

  AsyncValue<WorkPreviewData?> _watch(
    BuildContext context,
    WidgetRef ref,
    WorkRef work,
  ) {
    switch (kind) {
      case ChatResourceKind.character:
        return ref.watch(characterProfilesProvider(work)).whenData((profiles) {
          final profile = profiles.firstWhereOrNull((p) => p.id == id);
          if (profile == null || profile.deletedAt != notDeletedSentinel) {
            return null;
          }
          final (roleLabel, roleTone) = switch (profile.role) {
            characterRoleProtagonist => (
              context.t(LocaleKeys.characterRoleProtagonist),
              WorkPreviewBadgeTone.accent,
            ),
            characterRoleAntagonist => (
              context.t(LocaleKeys.characterRoleAntagonist),
              WorkPreviewBadgeTone.error,
            ),
            characterRoleSupporting => (
              context.t(LocaleKeys.characterRoleSupporting),
              WorkPreviewBadgeTone.neutral,
            ),
            characterRoleMinor => (
              context.t(LocaleKeys.characterRoleMinor),
              WorkPreviewBadgeTone.neutral,
            ),
            _ => (profile.role, WorkPreviewBadgeTone.neutral),
          };
          return WorkPreviewData(
            variant: WorkPreviewVariant.character,
            icon: RevericIcons.person_outline,
            kindLabel: context.t(LocaleKeys.workspaceCharacters),
            title: profile.name,
            badge: roleLabel.trim().isEmpty
                ? null
                : WorkPreviewBadge(roleLabel, roleTone),
            specs: [if (profile.age.trim().isNotEmpty) profile.age.trim()],
            summary: _lines([
              profile.identity,
              profile.description,
              profile.biography,
              profile.currentState,
            ]),
            assetId: profile.avatarAssetId,
          );
        });

      case ChatResourceKind.chapter:
        return ref
            .watch(chapterByIdProvider((work: work, chapterId: id)))
            .whenData((chapter) {
              if (chapter == null ||
                  !chapter.isChapter ||
                  chapter.deletedAt != notDeletedSentinel) {
                return null;
              }
              return WorkPreviewData(
                variant: WorkPreviewVariant.document,
                icon: RevericIcons.menu_book_outlined,
                kindLabel: context.t(LocaleKeys.workspaceChapters),
                badge: WorkPreviewBadge(
                  context.t(
                    LocaleKeys.readingWordCount,
                    namedArgs: {'count': '${chapter.wordCount}'},
                  ),
                ),
                title: chapter.displayTitle,
                summary: _lines([chapter.brief, chapter.outline]),
              );
            });

      case ChatResourceKind.outline:
        return ref
            .watch(outlineProvider((work: work, documentId: id)))
            .whenData((outline) {
              if (outline == null || outline.deletedAt != notDeletedSentinel) {
                return null;
              }
              return WorkPreviewData(
                variant: WorkPreviewVariant.document,
                icon: RevericIcons.account_tree_outlined,
                kindLabel: context.t(LocaleKeys.workspaceOutlines),
                title: outline.title,
                summary: outline.content.trim(),
                tags: [
                  for (final beat in outline.beats)
                    if (beat.title.trim().isNotEmpty) beat.title.trim(),
                ],
              );
            });

      case ChatResourceKind.foreshadowing:
        return ref.watch(foreshadowingsProvider(work)).whenData((items) {
          final item = items.firstWhereOrNull((f) => f.id == id);
          if (item == null || item.deletedAt != notDeletedSentinel) {
            return null;
          }
          final (statusKey, statusTone) = switch (item.status) {
            foreshadowingStatusPayoff => (
              LocaleKeys.foreshadowingStatusPayoff,
              WorkPreviewBadgeTone.success,
            ),
            foreshadowingStatusPlanted => (
              LocaleKeys.foreshadowingStatusPlanted,
              WorkPreviewBadgeTone.accent,
            ),
            foreshadowingStatusAbandoned => (
              LocaleKeys.foreshadowingStatusAbandoned,
              WorkPreviewBadgeTone.error,
            ),
            _ => (
              LocaleKeys.foreshadowingStatusPending,
              WorkPreviewBadgeTone.neutral,
            ),
          };
          return WorkPreviewData(
            variant: WorkPreviewVariant.document,
            icon: RevericIcons.auto_awesome_outlined,
            kindLabel: context.t(LocaleKeys.workspaceForeshadowings),
            badge: WorkPreviewBadge(context.t(statusKey), statusTone),
            title: item.title,
            summary: _lines([item.setup, item.payoff]),
          );
        });

      case ChatResourceKind.lore:
        return ref
            .watch(documentsProvider((work: work, type: documentTypeLore)))
            .whenData((documents) {
              final doc = documents.firstWhereOrNull((d) => d.id == id);
              if (doc == null ||
                  doc.type != documentTypeLore ||
                  doc.isFolder ||
                  doc.deletedAt != notDeletedSentinel) {
                return null;
              }
              final category = doc.category.trim();
              return WorkPreviewData(
                variant: WorkPreviewVariant.document,
                icon: RevericIcons.public_outlined,
                kindLabel: context.t(LocaleKeys.workspaceLore),
                badge: category.isEmpty ? null : WorkPreviewBadge(category),
                title: doc.title,
                summary: doc.content.trim(),
              );
            });

      case ChatResourceKind.canvas:
      case ChatResourceKind.canvas_node:
        final target = (work: work, canvasId: canvasId ?? id);
        return ref.watch(productionCanvasSnapshotProvider(target)).whenData((
          data,
        ) {
          final canvas = data.canvas;
          if (canvas.kind != canvasKindProduction ||
              canvas.id != target.canvasId ||
              canvas.deletedAt != notDeletedSentinel) {
            return null;
          }
          final canvasLabel = context.t(LocaleKeys.productionCanvas);
          final customCanvasName = _customCanvasName(canvas.name);
          if (kind == ChatResourceKind.canvas) {
            final nodes = data.nodes
                .where(
                  (node) =>
                      node.canvasId == canvas.id &&
                      node.deletedAt == notDeletedSentinel,
                )
                .toList();
            return WorkPreviewData(
              variant: WorkPreviewVariant.document,
              icon: RevericIcons.space_dashboard_outlined,
              kindLabel: canvasLabel,
              badge: WorkPreviewBadge(
                context.t(
                  LocaleKeys.productionGalleryNodeCount,
                  namedArgs: {'count': '${nodes.length}'},
                ),
                WorkPreviewBadgeTone.accent,
              ),
              title: customCanvasName ?? canvasLabel,
              summary: canvas.description.trim(),
              tags: [
                for (final node in nodes)
                  if ((data.clips[node.clipId]?.title ?? node.title)
                      .trim()
                      .isNotEmpty)
                    (data.clips[node.clipId]?.title ?? node.title).trim(),
              ],
              primaryActionLabel: context.t(LocaleKeys.a2uiViewInCanvas),
              primaryActionIcon: RevericIcons.space_dashboard_outlined,
            );
          }

          final node = data.nodes.firstWhereOrNull(
            (item) => item.id == id && item.canvasId == canvas.id,
          );
          if (node == null || node.deletedAt != notDeletedSentinel) {
            return null;
          }
          final clip = data.clips[node.clipId];
          if (node.isGenerationNode && clip == null) {
            return null;
          }
          final assetId = node.mediaAssetId ?? clip?.adoptedAssetId;
          final isVisualNode =
              node.type == canvasNodeTypeImage ||
              node.type == canvasNodeTypeVideo ||
              node.type == canvasNodeTypeAudio ||
              (assetId != null && assetId.isNotEmpty);

          ClipTaskFeedback? task;
          if (node.isGenerationNode && clip != null) {
            task = ref
                .watch(
                  productionClipTaskFeedbackProvider((
                    work: work,
                    clipId: clip.id,
                    adoptedAssetId: clip.adoptedAssetId,
                  )),
                )
                .value;
          }

          final taskBadge = _taskStatusBadge(context, task);
          final nodeTypeLabel = context.t(_nodeTypeLabelKey(node.type));
          final nodeIcon = _nodeTypeIcon(node.type);

          if (isVisualNode) {
            final mediaType = switch (node.type) {
              canvasNodeTypeAudio => 'audio',
              canvasNodeTypeVideo => 'video',
              _ => 'image',
            };
            final specs = <String>[
              if (clip != null &&
                  mediaType != 'audio' &&
                  clip.ratio.trim().isNotEmpty)
                clip.ratio.trim(),
              if (clip != null &&
                  mediaType != 'audio' &&
                  clip.resolution.trim().isNotEmpty)
                clip.resolution.trim(),
              if (clip?.durationMs case final ms? when ms > 0)
                _formatDurationMs(ms),
            ];
            final hasAsset = assetId != null && assetId.isNotEmpty;
            final emptyStatus = hasAsset
                ? null
                : (taskBadge ??
                      WorkPreviewBadge(context.t(LocaleKeys.a2uiNotGenerated)));
            return WorkPreviewData(
              variant: WorkPreviewVariant.media,
              icon: nodeIcon,
              kindLabel: nodeTypeLabel,
              subtitle: customCanvasName,
              badge: hasAsset ? taskBadge : null,
              title: clip?.title ?? node.title,
              copyableText: clip?.prompt,
              copyLabel: context.t(LocaleKeys.storyboardPrompt),
              specs: specs,
              assetId: assetId,
              mediaType: mediaType,
              aspectRatio: clip == null ? null : _parseAspectRatio(clip.ratio),
              emptyMediaLabel: emptyStatus?.label,
              emptyMediaTone: emptyStatus?.tone ?? WorkPreviewBadgeTone.neutral,
              primaryActionLabel: context.t(LocaleKeys.a2uiViewInCanvas),
              primaryActionIcon: RevericIcons.space_dashboard_outlined,
            );
          }

          return WorkPreviewData(
            variant: WorkPreviewVariant.document,
            icon: nodeIcon,
            kindLabel: nodeTypeLabel,
            subtitle: customCanvasName,
            title: clip?.title ?? node.title,
            summary: node.type == canvasNodeTypeText
                ? null
                : _lines([if (clip != null) clip.prompt]),
            copyableText: node.type == canvasNodeTypeText ? node.content : null,
            tags: [
              if (node.type == canvasNodeTypeGroup)
                for (final member in data.nodes)
                  if (member.parentId == node.id &&
                      member.canvasId == canvas.id &&
                      (data.clips[member.clipId]?.title ?? member.title)
                          .trim()
                          .isNotEmpty)
                    (data.clips[member.clipId]?.title ?? member.title).trim(),
            ],
            primaryActionLabel: context.t(LocaleKeys.a2uiViewInCanvas),
            primaryActionIcon: RevericIcons.space_dashboard_outlined,
          );
        });

      case ChatResourceKind.media:
        return ref
            .watch(libraryAssetProvider((source: work.source, assetId: id)))
            .whenData((asset) {
              if (asset == null ||
                  !asset.visibleIn(work) ||
                  !fileAssetTypes.contains(asset.type)) {
                return null;
              }
              final content = asset.content;
              final mime = _shortMimeType(asset.mimeType);
              final (aspectRatio, durationMs) = switch (content) {
                ImageAssetContent(:final width?, :final height?)
                    when width > 0 && height > 0 =>
                  (width / height, null),
                VideoAssetContent(
                  :final width?,
                  :final height?,
                  :final durationMs,
                )
                    when width > 0 && height > 0 =>
                  (width / height, durationMs),
                VideoAssetContent(:final durationMs) => (null, durationMs),
                AudioAssetContent(:final durationMs) => (null, durationMs),
                _ => (null, null),
              };
              return WorkPreviewData(
                variant: WorkPreviewVariant.media,
                icon: switch (asset.type) {
                  'audio' => RevericIcons.waveform,
                  'video' => RevericIcons.video_camera,
                  _ => RevericIcons.image_outlined,
                },
                kindLabel: context.t(switch (asset.type) {
                  'audio' => LocaleKeys.mediaAudio,
                  'video' => LocaleKeys.mediaVideos,
                  _ => LocaleKeys.mediaImages,
                }),
                title: asset.name,
                specs: [
                  ?mime,
                  if (durationMs != null && durationMs > 0)
                    _formatDurationMs(durationMs),
                ],
                copyableText: content is MediaAssetContent
                    ? content.generation?.prompt
                    : null,
                copyLabel: context.t(LocaleKeys.storyboardPrompt),
                assetId: asset.id,
                mediaType: asset.type,
                aspectRatio: aspectRatio,
                primaryActionLabel: context.t(LocaleKeys.commonPreview),
                primaryActionIcon: RevericIcons.open_in_full_rounded,
              );
            });
    }
  }
}

/// 过滤库内自动生成的默认制作画布名（`production` 或 `production-<episodeId>`）。
String? _customCanvasName(String raw) {
  final name = raw.trim();
  if (name.isEmpty ||
      name == canvasKindProduction ||
      name.startsWith('$canvasKindProduction-')) {
    return null;
  }
  return name;
}

String _nodeTypeLabelKey(String type) => switch (type) {
  canvasNodeTypeImage => LocaleKeys.productionImage,
  canvasNodeTypeAudio => LocaleKeys.mediaAudio,
  canvasNodeTypeVideo => LocaleKeys.productionVideoTag,
  canvasNodeTypeText => LocaleKeys.productionText,
  canvasNodeTypeEditing => LocaleKeys.editingTitle,
  canvasNodeTypeStaging => LocaleKeys.directorTitle,
  canvasNodeTypeGroup => LocaleKeys.productionGroupFree,
  canvasNodeTypeScene => LocaleKeys.screenplayScene,
  _ => LocaleKeys.productionCanvas,
};

String _nodeTypeIcon(String type) => switch (type) {
  canvasNodeTypeImage => RevericIcons.image_outlined,
  canvasNodeTypeAudio => RevericIcons.waveform,
  canvasNodeTypeVideo => RevericIcons.video_camera,
  canvasNodeTypeText => RevericIcons.file_text,
  canvasNodeTypeEditing => RevericIcons.scissors_outlined,
  canvasNodeTypeStaging => RevericIcons.film_slate,
  canvasNodeTypeGroup => RevericIcons.layers_outlined,
  canvasNodeTypeScene => RevericIcons.movie_outlined,
  _ => RevericIcons.space_dashboard_outlined,
};

WorkPreviewBadge? _taskStatusBadge(
  BuildContext context,
  ClipTaskFeedback? task,
) {
  if (task == null) {
    return null;
  }
  final status = task.status;
  if (status == 'completed' || status == 'cancelled') {
    return null;
  }
  final tone = switch (status) {
    'queued' || 'running' || 'uploading' || 'submitting' || 'saving' =>
      WorkPreviewBadgeTone.accent,
    'failed' || 'expired' || 'action_required' => WorkPreviewBadgeTone.error,
    _ => WorkPreviewBadgeTone.warning,
  };
  return WorkPreviewBadge(context.t(productionTaskLabelKey(status)), tone);
}

double? _parseAspectRatio(String raw) {
  final parts = raw.split(':');
  if (parts.length != 2) {
    return null;
  }
  final w = double.tryParse(parts[0].trim());
  final h = double.tryParse(parts[1].trim());
  if (w == null || h == null || w <= 0 || h <= 0) {
    return null;
  }
  return w / h;
}

String _formatDurationMs(int ms) {
  final seconds = (ms / 1000).round();
  if (seconds < 60) {
    return '${seconds}s';
  }
  final minutes = seconds ~/ 60;
  final rem = seconds % 60;
  return '$minutes:${rem.toString().padLeft(2, '0')}';
}

String? _shortMimeType(String? mime) {
  if (mime == null || mime.trim().isEmpty) {
    return null;
  }
  final slash = mime.indexOf('/');
  final sub = slash >= 0 ? mime.substring(slash + 1) : mime;
  final cleaned = sub.split(';').first.trim().toUpperCase();
  return cleaned.isEmpty ? null : cleaned;
}

String _lines(List<String?> values) => values
    .whereType<String>()
    .map((v) => v.trim())
    .where((v) => v.isNotEmpty)
    .join('\n');
