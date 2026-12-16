// 职责: 首页一句话快速开创作的编排服务 — 按小说/短剧/图像/视频模式建作品、导入画布素材并拼装开场聊天指令。
// 关联文件:
//   lib/shared/services/novel_commands.dart
//   lib/shared/services/novel_queries.dart
//   lib/shared/services/novel_import.dart
//   lib/shared/services/home_attachment_picker.dart
//   lib/shared/services/ai/chat_attachments.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/derived_placement.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/widgets/quick_start_idea.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/content_kind.dart
//   lib/shared/models/queued_chat_message.dart
// 遵循的 Rules:
//   .agents/rules/enum-naming.md
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md

import 'dart:io';
import 'dart:ui' show Offset;

import 'package:cross_file/cross_file.dart';
import 'package:path/path.dart' as p;

import '../database/app_database.dart' show AssetRow;
import '../database/novel_content_database.dart';
import '../logger/app_logger.dart';
import '../models/ai_provider.dart';
import '../models/asset_purpose.dart';
import '../models/content_kind.dart';
import '../models/queued_chat_message.dart';
import '../models/work_ref.dart';
import '../theme/theme.dart' show RevericSpacing;
import '../widgets/quick_start_idea.dart';
import 'ai/chat_attachments.dart' show NamedChatFile;
import 'novel_commands.dart';
import 'novel_import.dart' show novelDistillationKickoffPrompt;
import 'novel_queries.dart';
import 'production/canvas_service.dart';
import 'production/derived_placement.dart';
import 'production/ffmpeg_runner.dart';
import 'production/library_service.dart';
import 'storyboard/service.dart';

final _log = AppLogger.forModule('HomeQuickCreate');

/// 首页上传素材的大类。
enum HomeUploadKind { text, image, video }

const List<String> _textExtensions = ['txt', 'md', 'csv'];
const List<String> _imageExtensions = ['png', 'jpg', 'jpeg', 'webp'];
const List<String> _videoExtensions = ['mp4', 'mov', 'mkv', 'webm'];

List<String> homeUploadExtensionsForKind(HomeUploadKind kind) => switch (kind) {
  HomeUploadKind.text => _textExtensions,
  HomeUploadKind.image => _imageExtensions,
  HomeUploadKind.video => _videoExtensions,
};

List<String> homeUploadMimeTypesForKind(HomeUploadKind kind) => switch (kind) {
  HomeUploadKind.text => const ['text/plain', 'text/markdown', 'text/csv'],
  HomeUploadKind.image => const ['image/png', 'image/jpeg', 'image/webp'],
  HomeUploadKind.video => const [
    'video/mp4',
    'video/quicktime',
    'video/x-matroska',
    'video/webm',
  ],
};

List<String> homeUploadUtisForKind(HomeUploadKind kind) => switch (kind) {
  HomeUploadKind.text => const [
    'public.plain-text',
    'net.daringfireball.markdown',
    'public.comma-separated-values-text',
  ],
  HomeUploadKind.image => const [
    'public.png',
    'public.jpeg',
    'org.webmproject.webp',
  ],
  HomeUploadKind.video => const ['public.movie'],
};

HomeUploadKind? homeUploadKindForName(String name) {
  final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
  if (_textExtensions.contains(ext)) {
    return HomeUploadKind.text;
  }
  if (_imageExtensions.contains(ext)) {
    return HomeUploadKind.image;
  }
  if (_videoExtensions.contains(ext)) {
    return HomeUploadKind.video;
  }
  return null;
}

/// 首页输入框已选中的待上传文件。
class HomeStartAttachment {
  const HomeStartAttachment({
    required this.file,
    required this.name,
    required this.kind,
    this.ownedCacheCopy = false,
  });

  final XFile file;
  final String name;
  final HomeUploadKind kind;

  /// 是否是 Android 选择器复制到 App cache 的临时副本，清理时只删标记为 true 的项。
  final bool ownedCacheCopy;
}

typedef HomeCanvasMediaImporter =
    Future<void> Function({
      required String novelId,
      required List<HomeStartAttachment> mediaFiles,
    });

/// 首页一句话创作的目标形态。
enum HomeCreationMode {
  novel,
  short_drama,
  image,
  video;

  String get contentKind => switch (this) {
    HomeCreationMode.novel => contentKindNovel,
    HomeCreationMode.short_drama => contentKindScreenplay,
    HomeCreationMode.image => contentKindCanvas,
    HomeCreationMode.video => contentKindCanvas,
  };

  /// 该创作模式需要用到的模型类型，用于在首页按缺项提醒配置。
  List<AiModelKind> get requiredModelKinds => switch (this) {
    HomeCreationMode.novel => const [AiModelKind.chat],
    HomeCreationMode.short_drama => const [
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
    ],
    HomeCreationMode.image => const [AiModelKind.chat, AiModelKind.image],
    HomeCreationMode.video => const [
      AiModelKind.chat,
      AiModelKind.image,
      AiModelKind.video,
    ],
  };

  /// 该创作模式允许从首页上传的文件类型。
  List<HomeUploadKind> get allowedUploadKinds => switch (this) {
    HomeCreationMode.novel => const [HomeUploadKind.text],
    HomeCreationMode.short_drama => const [HomeUploadKind.text],
    HomeCreationMode.image => const [HomeUploadKind.image],
    HomeCreationMode.video => const [
      HomeUploadKind.image,
      HomeUploadKind.text,
      HomeUploadKind.video,
    ],
  };
}

/// 首页创建作品后进入编辑器所需的启动参数。
class HomeQuickCreateLaunch {
  const HomeQuickCreateLaunch({
    required this.novelId,
    required this.contentKind,
    this.kickoffPrompt,
    this.kickoffTitle,
    this.handoff,
    this.openChatOnEntry = true,
  });

  final String novelId;
  final String contentKind;
  final String? kickoffPrompt;
  final String? kickoffTitle;
  final PendingChatHandoff? handoff;
  final bool openChatOnEntry;
}

String buildNovelKickoffPrompt(String idea, {bool hasTextAttachments = false}) {
  final trimmed = idea.trim();
  if (trimmed.isNotEmpty) {
    final isDistillation = trimmed.contains(
      novelDistillationKickoffPrompt.trim(),
    );
    final base = isDistillation
        ? trimmed
        : buildQuickStartKickoffPrompt(trimmed);
    return hasTextAttachments ? '$base\n\n请同时参考我上传的文本文件。' : base;
  }
  return '请使用「创作向导」技能，结合我上传的文本文件帮我开书。';
}

String buildShortDramaKickoffPrompt(
  String idea, {
  bool hasTextAttachments = false,
}) {
  final trimmed = idea.trim();
  if (trimmed.isNotEmpty) {
    final base = '创作短剧剧本：$trimmed';
    return hasTextAttachments ? '$base\n\n请同时参考我上传的文本文件。' : base;
  }
  return '请结合我上传的文本文件，帮我创作一部短剧剧本。';
}

String buildImageCanvasKickoffPrompt(
  String idea, {
  bool hasCanvasMedia = false,
}) {
  final trimmed = idea.trim();
  final mediaHint = hasCanvasMedia ? '\n\n已上传参考图到当前画布，请先查看画布上已有内容。' : '';
  if (trimmed.isNotEmpty) {
    return '生成图像：$trimmed$mediaHint';
  }
  return '已上传参考图到当前画布，请先查看画布上已有内容并基于参考图生成图像。';
}

String buildVideoCanvasKickoffPrompt(
  String idea, {
  bool hasCanvasMedia = false,
  bool hasTextAttachments = false,
}) {
  final trimmed = idea.trim();
  final mediaHint = hasCanvasMedia ? '\n\n已上传素材到当前画布，请先查看画布上已有内容。' : '';
  final textHint = hasTextAttachments ? '\n\n请同时参考我上传的文本文件。' : '';
  if (trimmed.isNotEmpty) {
    return '制作视频：$trimmed$mediaHint$textHint';
  }
  return '请结合上传的素材制作视频。$mediaHint$textHint';
}

/// 把用户从首页上传的图片/视频导入新建的画布作品并横向排布在画布上。
Future<void> importHomeCanvasMedia({
  required String novelId,
  required List<HomeStartAttachment> mediaFiles,
  required NovelQueries queries,
  required MediaLibraryService mediaLibrary,
}) async {
  if (mediaFiles.isEmpty) {
    return;
  }
  final work = await queries.getWork(localWorkRef(novelId));
  final contentDatabasePath = work?.contentDatabasePath;
  if (contentDatabasePath == null || contentDatabasePath.isEmpty) {
    throw StateError('Canvas content database unavailable for $novelId');
  }
  final contentDb = NovelContentDatabase(contentDatabasePath);
  try {
    final service = ProductionCanvasService(
      StoryboardService(contentDb, contentKind: contentKindCanvas),
      mediaLibrary,
      novelId,
    );
    final canvas = await service.ensureCanvas('');
    final assets = <AssetRow>[];
    for (final attachment in mediaFiles) {
      final asset = await mediaLibrary.importFile(
        File(attachment.file.path),
        name: attachment.name,
        novelId: novelId,
        purpose: AssetPurpose.production_upload,
        cancellation: MediaCancellation(),
      );
      assets.add(asset);
    }
    final positions = <String, ({double x, double y})>{};
    Offset? right;
    for (final asset in assets) {
      final node = await service.addMedia(canvas.id, asset.id);
      final size = productionNodeSize(
        node,
        mediaType: asset.type,
        aspect: productionMediaAspect(asset.content),
      );
      final position = right ?? Offset(-size.width / 2, -size.height / 2);
      positions[node.id] = (x: position.dx, y: position.dy);
      right = position + Offset(size.width + RevericSpacing.x2l, 0);
    }
    if (positions.isNotEmpty) {
      await service.moveNodes(canvas.id, positions);
    }
    _log.info('canvas media imported novel=$novelId nodes=${assets.length}');
  } finally {
    await contentDb.close();
  }
}

/// 首页快速创建编排器：把四种创作模式映射到小说、剧本与画布三种作品实体。
class HomeQuickCreateOrchestrator {
  const HomeQuickCreateOrchestrator(this._commands, {this.importCanvasMedia});

  final NovelCommands _commands;
  final HomeCanvasMediaImporter? importCanvasMedia;

  Future<List<XFile>> _snapshotTextFiles(
    List<HomeStartAttachment> attachments,
  ) async {
    final files = <XFile>[];
    for (final item in attachments) {
      if (item.kind != HomeUploadKind.text) {
        continue;
      }
      final bytes = await item.file.readAsBytes();
      files.add(NamedChatFile.data(bytes, name: item.name));
    }
    return files;
  }

  Future<HomeQuickCreateLaunch> create({
    required HomeCreationMode mode,
    required String idea,
    List<HomeStartAttachment> attachments = const [],
    AiModelOption? model,
    String? reasoningEffort,
    required String untitledNovelTitle,
    required String defaultScreenplayTitle,
    required String defaultCanvasTitle,
    required String kickoffTitle,
  }) async {
    final trimmed = idea.trim();
    final validAttachments = attachments
        .where((item) => mode.allowedUploadKinds.contains(item.kind))
        .toList();
    if (trimmed.isEmpty && validAttachments.isEmpty) {
      throw ArgumentError.value(idea, 'idea', 'idea and attachments are empty');
    }

    final textFiles = await _snapshotTextFiles(validAttachments);
    final hasText = textFiles.isNotEmpty;
    final hasExplicitModel = model != null;

    switch (mode) {
      case HomeCreationMode.novel:
        final novelId = await _commands.createQuickStartNovel(
          untitledTitle: untitledNovelTitle,
        );
        final prompt = buildNovelKickoffPrompt(
          trimmed,
          hasTextAttachments: hasText,
        );
        if (hasText || hasExplicitModel) {
          return HomeQuickCreateLaunch(
            novelId: novelId,
            contentKind: contentKindNovel,
            kickoffTitle: kickoffTitle,
            handoff: PendingChatHandoff(
              label: kickoffTitle,
              content: prompt,
              initialText: prompt,
              files: textFiles,
              providerId: model?.providerId,
              model: model?.model,
              reasoningEffort: reasoningEffort,
              autoSend: true,
            ),
          );
        }
        return HomeQuickCreateLaunch(
          novelId: novelId,
          contentKind: contentKindNovel,
          kickoffPrompt: prompt,
          kickoffTitle: kickoffTitle,
        );
      case HomeCreationMode.short_drama:
        final screenplayId = await _commands.createQuickStartScreenplay(
          defaultTitle: defaultScreenplayTitle,
        );
        final prompt = buildShortDramaKickoffPrompt(
          trimmed,
          hasTextAttachments: hasText,
        );
        if (hasText || hasExplicitModel) {
          return HomeQuickCreateLaunch(
            novelId: screenplayId,
            contentKind: contentKindScreenplay,
            kickoffTitle: kickoffTitle,
            handoff: PendingChatHandoff(
              label: kickoffTitle,
              content: prompt,
              initialText: prompt,
              files: textFiles,
              providerId: model?.providerId,
              model: model?.model,
              reasoningEffort: reasoningEffort,
              autoSend: true,
            ),
          );
        }
        return HomeQuickCreateLaunch(
          novelId: screenplayId,
          contentKind: contentKindScreenplay,
          kickoffPrompt: prompt,
          kickoffTitle: kickoffTitle,
        );
      case HomeCreationMode.image:
      case HomeCreationMode.video:
        final canvasId = await _commands.createCanvas(
          defaultTitle: defaultCanvasTitle,
        );
        final mediaAttachments = validAttachments
            .where(
              (item) =>
                  item.kind == HomeUploadKind.image ||
                  item.kind == HomeUploadKind.video,
            )
            .toList();
        final hasCanvasMedia = mediaAttachments.isNotEmpty;
        if (hasCanvasMedia) {
          final importer = importCanvasMedia;
          if (importer == null) {
            throw StateError('Canvas media importer is required');
          }
          try {
            await importer(novelId: canvasId, mediaFiles: mediaAttachments);
          } catch (error, stackTrace) {
            _log.error(
              'canvas media import failed novel=$canvasId, rolling back work',
              error: error,
              stackTrace: stackTrace,
            );
            try {
              await _commands.deleteNovel(localWorkRef(canvasId));
            } catch (rollbackError, rollbackStack) {
              _log.error(
                'rollback deleteNovel failed novel=$canvasId',
                error: rollbackError,
                stackTrace: rollbackStack,
              );
            }
            Error.throwWithStackTrace(error, stackTrace);
          }
        }
        final prompt = mode == HomeCreationMode.image
            ? buildImageCanvasKickoffPrompt(
                trimmed,
                hasCanvasMedia: hasCanvasMedia,
              )
            : buildVideoCanvasKickoffPrompt(
                trimmed,
                hasCanvasMedia: hasCanvasMedia,
                hasTextAttachments: hasText,
              );
        return HomeQuickCreateLaunch(
          novelId: canvasId,
          contentKind: contentKindCanvas,
          kickoffTitle: kickoffTitle,
          handoff: PendingChatHandoff(
            label: kickoffTitle,
            content: prompt,
            initialText: prompt,
            files: textFiles,
            providerId: model?.providerId,
            model: model?.model,
            reasoningEffort: reasoningEffort,
            autoSend: true,
          ),
        );
    }
  }
}
