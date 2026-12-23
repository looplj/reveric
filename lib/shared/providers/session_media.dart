// 职责: 按会话来源装配正文图片、生成图和附件预览，隔离本机存储路径解析。
// 关联文件:
//   lib/shared/services/ai/files/command_paths.dart
//   lib/shared/services/ai/files/session_files.dart
//   lib/shared/widgets/ai/chat/inline_image.dart
//   lib/shared/widgets/ai/chat/attachment_body.dart
//   lib/shared/widgets/ai/chat/published_chat_image.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/state-management.md

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../models/ai_message_block.dart';
import '../models/work_ref.dart';
import '../services/ai/files/command_paths.dart';
import '../services/ai/files/session_files.dart';
import '../services/production/runtime.dart';
import '../utils/storage_paths.dart';
import '../widgets/ai/chat/published_chat_image.dart';
import '../services/remote_access/media.dart';
import 'remote_access_providers.dart';
import 'settings_providers.dart';

/// 头像跟随当前用户的本机资料，所有消息行共用一次路径解析。
final chatUserAvatarProvider = Provider.autoDispose<ImageProvider?>((ref) {
  final path = ref.watch(
    appSettingsProvider.select(
      (value) => value.asData?.value.avatarPath.trim(),
    ),
  );
  final resolved = RevericPaths.resolveStored(path);
  return resolved == null ? null : FileImage(File(resolved));
});

typedef SessionTextPreview = ({String text, bool truncated});

abstract interface class SessionMedia {
  Future<ImageProvider> inlineImage(String path);
  ImageProvider? generatedImage(AiImageBlock block, {required bool published});
  ImageProvider? thumbnail(AiAttachmentBlock block, {required bool published});
  Future<ImageProvider> image(
    AiAttachmentBlock block, {
    required bool published,
  });
  Future<SessionTextPreview> text(AiAttachmentBlock block);

  /// 调用方负责播放器的初始化与释放。
  Future<VideoPlayerController> audio(AiAttachmentBlock block);
}

/// 无会话身份的本机独立预览与公开归档继续使用本机资源。
/// 未连接的来源没有可用读取器，不能借用本机的同名文件。
final sessionMediaProvider = Provider.autoDispose
    .family<SessionMedia?, SessionRef?>((ref, target) {
      if (target != null && target.work.source != localSource) {
        final client = ref.watch(
          remoteAccessProvider.select(
            (s) => s.clients[target.work.source.sourceId],
          ),
        );
        return client == null ? null : RemoteSessionMedia(client, target);
      }
      return _LocalSessionMedia(target);
    });

final class _LocalSessionMedia implements SessionMedia {
  const _LocalSessionMedia(this.target);
  final SessionRef? target;
  static const _textPreviewMaxBytes = 100 * 1024;
  static final _imageName = RegExp(
    r'^[^/\\:]+\.(png|jpe?g|webp|gif|bmp)$',
    caseSensitive: false,
  );

  @override
  Future<ImageProvider> inlineImage(String path) async {
    final scope = target!;
    final files = SessionFiles(novelId: scope.work.workId);
    // CommandPaths 也支持绝对路径和同作品的其他会话，正文只允许当前会话。
    final stored = '${files.sessionPath(scope.sessionId)}/';
    final prefix = path.startsWith(stored)
        ? stored
        : 'sessions/${scope.sessionId}/';
    if (!path.startsWith(prefix) ||
        !_imageName.hasMatch(path.substring(prefix.length))) {
      throw const FormatException('Invalid session image path');
    }
    return FileImage(await CommandPaths(files).resolve(path));
  }

  @override
  ImageProvider? generatedImage(AiImageBlock block, {required bool published}) {
    final path = RevericPaths.resolveStored(block.localFilePath);
    if (published) {
      return path == null ? null : PublishedChatImage(path);
    }
    if (path != null) {
      return FileImage(File(path));
    }
    final encoded = block.imageBase64;
    if (encoded != null) {
      try {
        return MemoryImage(base64Decode(encoded));
      } on FormatException {
        return null;
      }
    }
    final url = block.imageUrl;
    return url == null ? null : NetworkImage(url);
  }

  @override
  ImageProvider? thumbnail(AiAttachmentBlock block, {required bool published}) {
    final path = RevericPaths.resolveStored(block.path);
    if (path == null) {
      return null;
    }
    return published
        ? PublishedChatImage(path, previewSide: 192)
        : ResizeImage(FileImage(File(path)), width: 192);
  }

  @override
  Future<ImageProvider> image(
    AiAttachmentBlock block, {
    required bool published,
  }) async {
    final file = await SessionFiles().resolve(block.path);
    return published ? PublishedChatImage(file.path) : FileImage(file);
  }

  @override
  Future<VideoPlayerController> audio(AiAttachmentBlock block) async {
    final file = await SessionFiles().resolve(block.path);
    if (!SessionFiles.isSessionPath(block.path) ||
        await file.length() > 6 * 1024 * 1024) {
      throw const FormatException('Invalid audio preview');
    }
    await initializeMediaRuntime();
    return VideoPlayerController.file(file);
  }

  @override
  Future<SessionTextPreview> text(AiAttachmentBlock block) async {
    final file = await SessionFiles().resolve(block.path);
    final totalBytes = await file.length();
    if (totalBytes <= _textPreviewMaxBytes) {
      return (text: await file.readAsString(), truncated: false);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, _textPreviewMaxBytes)) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    var end = bytes.length;
    while (end > 0 && (bytes[end - 1] & 0xC0) == 0x80) {
      end--;
    }
    if (end > 0) {
      final lead = bytes[end - 1];
      final expected = lead < 0x80
          ? 1
          : (lead & 0xE0) == 0xC0
          ? 2
          : (lead & 0xF0) == 0xE0
          ? 3
          : (lead & 0xF8) == 0xF0
          ? 4
          : 1;
      if (bytes.length - (end - 1) < expected) {
        end--;
      } else {
        end = bytes.length;
      }
    }
    return (
      text: utf8.decode(bytes.sublist(0, end), allowMalformed: true),
      truncated: true,
    );
  }
}
