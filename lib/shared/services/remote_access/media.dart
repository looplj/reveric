// 职责: 通过会话内的消息块读取图片和文本，按需播放音频附件。
// 关联文件:
//   lib/shared/providers/session_media.dart
//   lib/shared/services/remote_access/session_codec.dart
//   lib/shared/services/remote_access/rpc.dart

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../models/ai_message_block.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart';
import '../../providers/session_media.dart';
import '../../providers/session_tools.dart';
import '../ai/files/session_files.dart';
import 'playback.dart';
import 'rpc.dart';
import 'session_codec.dart';

const _audio = 'session.audio';
const _image = 'session.image';
final _text = RemoteMethod<SessionTextPreview>(
  'session.text',
  (v) => {'text': v.text, 'truncated': v.truncated},
  (v) => (
    text: (v as Params)['text'] as String,
    truncated: v['truncated'] as bool,
  ),
);

void registerSessionMedia(RemoteRouter router, ProviderContainer container) {
  // 由执行端拿原始块；客户端无法指定磁盘上的文件名。
  Future<AiMessageBlock> block(SessionRef target, String id) async {
    final session = container.read(aiChatSessionProvider(target.sessionId));
    final messages = session.isLoaded
        ? session.messages
        : (await container
                  .read(sessionToolsProvider(target.work))
                  .childTranscript(target.sessionId))
              .messages;
    for (final message in messages.reversed) {
      for (final candidate in message.blocks) {
        if (candidate.id == id) {
          return candidate;
        }
      }
    }
    final queued = container
        .read(aiChatRuntimeProvider(target.sessionId))
        .queuedMessage;
    for (final candidate in queued?.blocks ?? const <AiMessageBlock>[]) {
      if (candidate.id == id) {
        return candidate;
      }
    }
    throw StateError('session.attachment_unavailable');
  }

  router.binary(_image, (args) async {
    final target = localSession(args);
    final media = container.read(sessionMediaProvider(target))!;
    final ImageProvider? image;
    if (args['inline'] case String path) {
      image = await media.inlineImage(path);
    } else {
      final item = await block(target, args['block']);
      image = switch (item) {
        AiImageBlock() => media.generatedImage(item, published: false),
        AiAttachmentBlock() when item.isImage => await media.image(
          item,
          published: false,
        ),
        _ => null,
      };
    }
    return switch (image) {
      FileImage() => image.file.readAsBytes(),
      MemoryImage() => image.bytes,
      _ => throw StateError('session.image_unavailable'),
    };
  });
  registerPlayback(router, _audio, (args) async {
    final target = localSession(args);
    final item = await block(target, args['block']) as AiAttachmentBlock;
    if (!item.isAudio || !SessionFiles.isSessionPath(item.path)) {
      throw StateError('session.audio_unavailable');
    }
    return (file: await SessionFiles().resolve(item.path), mime: item.mimeType);
  });
  router.handle(_text, (args) async {
    final target = localSession(args);
    final item = await block(target, args['block']) as AiAttachmentBlock;
    return container.read(sessionMediaProvider(target))!.text(item);
  });
}

final class RemoteSessionMedia implements SessionMedia {
  const RemoteSessionMedia(this.client, this.target);
  final RemoteClient client;
  final SessionRef target;
  Params _args(String block) => {...sessionArgs(target), 'block': block};
  @override
  Future<ImageProvider> inlineImage(String path) async =>
      RemoteImage(client, _image, {...sessionArgs(target), 'inline': path});
  @override
  ImageProvider? generatedImage(AiImageBlock block, {required bool published}) {
    if (block.localFilePath != null) {
      return RemoteImage(client, _image, _args(block.id));
    }
    final url = block.imageUrl;
    return url == null ? null : NetworkImage(url);
  }

  @override
  ImageProvider thumbnail(AiAttachmentBlock block, {required bool published}) =>
      ResizeImage(RemoteImage(client, _image, _args(block.id)), width: 192);
  @override
  Future<ImageProvider> image(
    AiAttachmentBlock block, {
    required bool published,
  }) async => RemoteImage(client, _image, _args(block.id));
  @override
  Future<SessionTextPreview> text(AiAttachmentBlock block) =>
      client.call(_text, _args(block.id));
  @override
  Future<VideoPlayerController> audio(AiAttachmentBlock block) async =>
      _AudioPlayer(
        await RemoteMediaProxy.open(client, _audio, _args(block.id)),
      );
}

// 预览弹窗持有播放器，初始化失败、退出或切换来源时由同一 dispose 释放代理。
final class _AudioPlayer extends VideoPlayerController {
  _AudioPlayer(this.proxy) : super.networkUrl(proxy.uri);
  final RemoteMediaProxy proxy;

  @override
  Future<void> dispose() async {
    try {
      await super.dispose();
    } finally {
      await proxy.close();
    }
  }
}

@immutable
final class RemoteImage extends ImageProvider<RemoteImage> {
  const RemoteImage(this.client, this.name, this.args, {this.onRead});
  final RemoteClient client;
  final String name;
  final Params args;
  // 仅实际请求时通知预览页。缓存键不持有页面回调。
  final void Function(Future<Uint8List>)? onRead;

  @override
  Future<RemoteImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(
        onRead == null ? this : RemoteImage(client, name, args),
      );
  @override
  ImageStreamCompleter loadImage(
    RemoteImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final request = client.read(name, args);
      onRead?.call(request);
      final bytes = await request;
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteImage &&
      other.client == client &&
      other.name == name &&
      mapEquals(other.args, args);
  @override
  int get hashCode => Object.hash(
    client,
    name,
    Object.hashAllUnordered(
      args.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}
