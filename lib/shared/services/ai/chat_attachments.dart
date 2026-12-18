// 职责: 将聊天草稿中的有序文件引用归档到会话，并恢复模型可读取的文字、图片和音频块。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/agent/message.dart
//   lib/shared/services/ai/files/session_files.dart
//   lib/shared/services/ai/image_reference_compression.dart
//   lib/shared/utils/text_file_decoder.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../agent/message.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_message_block.dart';
import '../../utils/random_id.dart';
import '../../utils/text_file_decoder.dart';
import '../production/ffmpeg_runner.dart';
import 'files/attachments.dart' show readAudioSnapshot;
import 'files/session_files.dart';
import 'media/audio.dart';
import 'image_reference_compression.dart';

const chatImageMaxBytes = 1024 * 1024;
const chatImageMaxCount = 4;
const chatImageMaxDimension = 2048;
const chatImageJpegQuality = 85;
const chatTextMaxBytes = 32 * 1024 * 1024;
const chatAudioExtensions = ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac'];
const chatAudioMaxCount = 2;
const chatFileExtensions = [
  'png',
  'jpg',
  'jpeg',
  'webp',
  'txt',
  'md',
  'csv',
  ...chatAudioExtensions,
];
final _log = AppLogger.forModule('ChatAttachments');

enum ChatAttachmentFailure {
  unsupported,
  too_large,
  too_many_attachments,
  too_many_images,
  empty,
  invalid_image,
  invalid_audio,
  audio_too_long,
  too_many_audio,
  read_failed,
  save_failed,
  clipboard_unavailable,
}

class ChatAttachmentException implements Exception {
  const ChatAttachmentException(this.reason);
  final ChatAttachmentFailure reason;

  String get messageKey => switch (reason) {
    ChatAttachmentFailure.unsupported => LocaleKeys.aiAttachmentUnsupported,
    ChatAttachmentFailure.too_large => LocaleKeys.aiAttachmentTooLarge,
    ChatAttachmentFailure.too_many_attachments =>
      LocaleKeys.aiAttachmentTooMany,
    ChatAttachmentFailure.too_many_images =>
      LocaleKeys.aiAttachmentTooManyImages,
    ChatAttachmentFailure.empty => LocaleKeys.aiAttachmentEmpty,
    ChatAttachmentFailure.invalid_audio => LocaleKeys.aiAttachmentInvalidAudio,
    ChatAttachmentFailure.audio_too_long => LocaleKeys.aiAttachmentAudioTooLong,
    ChatAttachmentFailure.too_many_audio => LocaleKeys.aiAttachmentTooManyAudio,
    ChatAttachmentFailure.invalid_image => LocaleKeys.aiAttachmentInvalidImage,
    ChatAttachmentFailure.read_failed => LocaleKeys.aiAttachmentReadFailed,
    ChatAttachmentFailure.save_failed => LocaleKeys.aiAttachmentSaveFailed,
    ChatAttachmentFailure.clipboard_unavailable =>
      LocaleKeys.aiClipboardUnavailable,
  };

  @override
  String toString() => 'ChatAttachmentException(${reason.name})';
}

Object _safeFileError(Object error) => error is FileSystemException
    ? FileSystemException('Attachment I/O failed', '', error.osError)
    : error;

class NamedChatFile extends XFile {
  NamedChatFile.data(super.bytes, {required String name})
    : _displayName = name,
      super.fromData();
  NamedChatFile.path(super.path, {required String name}) : _displayName = name;
  final String _displayName;
  @override
  String get name => _displayName;
}

class ChatDraftAttachment {
  const ChatDraftAttachment(this.file, {this._name, this.imageNumber});
  final XFile file;
  final String? _name;
  final int? imageNumber;

  ChatDraftAttachment withImageNumber(int number) =>
      ChatDraftAttachment(file, name: _name, imageNumber: number);
  String get name => _name ?? file.name;
  Future<Uint8List> readBytes() async {
    const sizeLimit = chatTextMaxBytes;
    if (await file.length() > sizeLimit) {
      throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > sizeLimit) {
      throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
    }
    return bytes;
  }

  bool get isAudio => chatAudioExtensions.contains(
    p.extension(name).toLowerCase().replaceFirst('.', ''),
  );
  bool get isImage => const [
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
  ].contains(p.extension(name).toLowerCase());
}

/// Snapshot captured at send/copy time; controller edits cannot mutate it.
class ChatDraft {
  ChatDraft(this.text, Map<String, ChatDraftAttachment> attachments)
    : attachments = Map.unmodifiable(attachments);
  final String text;
  final Map<String, ChatDraftAttachment> attachments;
  bool get hasAudio => attachments.values.any((a) => a.isAudio);
  bool get hasImages => attachments.values.any((a) => a.isImage);
}

class ChatAttachmentOrchestrator {
  Future<List<AiMessageBlock>> prepare(
    String sessionId,
    ChatDraft draft, {
    required String novelId,
    String? root,
    FfmpegRunner? audioRunner,
  }) async {
    final files = SessionFiles(root: root, novelId: novelId);
    _log.info(
      'prepare started session=$sessionId attachments=${draft.attachments.length}',
    );
    final blocks = <AiMessageBlock>[];
    var imageCount = 0;
    var audioCount = 0;
    var textFiles = 0;
    final pendingText = StringBuffer();
    void flushText() {
      if (pendingText.isNotEmpty) {
        blocks.add(
          AiTextBlock(id: buildRandomId('text'), text: pendingText.toString()),
        );
        pendingText.clear();
      }
    }

    var ioFailure = ChatAttachmentFailure.read_failed;
    try {
      for (final rune in draft.text.runes) {
        final token = String.fromCharCode(rune);
        final attachment = draft.attachments[token];
        if (attachment == null) {
          pendingText.write(token);
          continue;
        }
        flushText();
        final extension = p.extension(attachment.name).toLowerCase();
        if (!chatFileExtensions.contains(extension.replaceFirst('.', ''))) {
          throw const ChatAttachmentException(
            ChatAttachmentFailure.unsupported,
          );
        }
        if (attachment.isAudio && ++audioCount > chatAudioMaxCount) {
          throw const ChatAttachmentException(
            ChatAttachmentFailure.too_many_audio,
          );
        }
        var bytes = await attachment.readBytes();
        var outputExtension = extension;
        var mime = 'text/plain';
        if (attachment.isImage) {
          if (++imageCount > chatImageMaxCount) {
            throw const ChatAttachmentException(
              ChatAttachmentFailure.too_many_images,
            );
          }
          final result = await Isolate.run(
            () => prepareChatImage(bytes, extension),
          );
          bytes = result.bytes;
          outputExtension = '.${result.extension}';
          mime = result.extension == 'jpg' || result.extension == 'jpeg'
              ? 'image/jpeg'
              : 'image/${result.extension}';
          _log.info(result.logLine);
        } else if (attachment.isAudio) {
          final temp = await Directory.systemTemp.createTemp(
            'reveric_chat_audio_',
          );
          try {
            final source = File(p.join(temp.path, 'source$extension'));
            await source.writeAsBytes(bytes, flush: true);
            try {
              final decoded = await prepareAudioAttachment(
                source,
                runner: audioRunner,
              );
              bytes = decoded.bytes;
            } on AudioTooLongException {
              throw const ChatAttachmentException(
                ChatAttachmentFailure.audio_too_long,
              );
            } catch (error, stack) {
              _log.error(
                'audio decode failed type=${error.runtimeType}',
                error: _safeFileError(error),
                stackTrace: stack,
              );
              throw const ChatAttachmentException(
                ChatAttachmentFailure.invalid_audio,
              );
            }
          } finally {
            await temp.delete(recursive: true);
          }
          outputExtension = '.wav';
          mime = 'audio/wav';
        } else {
          bytes = await Isolate.run(() => _normalizeTextAttachment(bytes));
          textFiles++;
        }
        ioFailure = ChatAttachmentFailure.save_failed;
        final target = await files.allocate(sessionId, outputExtension);
        await target.writeAsBytes(bytes, flush: true);
        ioFailure = ChatAttachmentFailure.read_failed;
        blocks.add(
          AiAttachmentBlock(
            id: buildRandomId('attachment'),
            name: attachment.name,
            path: files.reference(target),
            mimeType: mime,
            imageNumber: attachment.isImage
                ? attachment.imageNumber ?? imageCount
                : null,
          ),
        );
      }
      flushText();
      _log.info(
        'prepare completed session=$sessionId images=$imageCount textFiles=$textFiles',
      );
      return blocks;
    } catch (error, stack) {
      _log.error(
        'prepare failed session=$sessionId images=$imageCount',
        error: _safeFileError(error),
        stackTrace: stack,
      );
      // Files already owned by the session remain under its normal GC boundary.
      if (error is ChatAttachmentException) {
        rethrow;
      }
      throw ChatAttachmentException(ioFailure);
    }
  }
}

/// Fixed pipeline for vision input: cap the long edge, flatten any alpha onto
/// white, then encode once as JPEG at a fixed quality.
ImageReferenceCompressionResult prepareChatImage(
  Uint8List bytes,
  String extension,
) {
  img.Decoder? decoder;
  img.Image? decoded;
  try {
    decoder = img.findDecoderForData(bytes);
    if (decoder is! img.PngDecoder &&
        decoder is! img.JpegDecoder &&
        decoder is! img.WebPDecoder) {
      throw const ChatAttachmentException(ChatAttachmentFailure.invalid_image);
    }
    final info = decoder?.startDecode(bytes);
    if (info == null) {
      throw const ChatAttachmentException(ChatAttachmentFailure.invalid_image);
    }
    if (info.width * info.height > 64000000) {
      throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
    }
    decoded = decoder!.decodeFrame(0);
    if (decoded == null) {
      throw const ChatAttachmentException(ChatAttachmentFailure.invalid_image);
    }
  } on ChatAttachmentException {
    rethrow;
  } catch (_) {
    throw const ChatAttachmentException(ChatAttachmentFailure.invalid_image);
  }
  var working = img.bakeOrientation(decoded);
  if (working.width > chatImageMaxDimension ||
      working.height > chatImageMaxDimension) {
    final landscape = working.width >= working.height;
    working = img.copyResize(
      working,
      width: landscape ? chatImageMaxDimension : null,
      height: landscape ? null : chatImageMaxDimension,
    );
  }
  if (working.hasAlpha) {
    // JPEG drops alpha as-is, which turns transparent pixels black.
    final background = img.Image(width: working.width, height: working.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    working = img.compositeImage(background, working);
  }
  final encoded = img.encodeJpg(working, quality: chatImageJpegQuality);
  if (encoded.length > chatImageMaxBytes) {
    throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
  }
  return ImageReferenceCompressionResult(
    bytes: encoded,
    extension: 'jpg',
    logLine:
        'chat_image_encoded bytes=${encoded.length} '
        'dimensions=${working.width}x${working.height}',
  );
}

String chatBlocksText(Iterable<AiMessageBlock> blocks) => blocks
    .map(
      (b) => b is AiTextBlock
          ? b.text
          : b is AiAttachmentBlock
          ? b.isImage && b.imageNumber != null
                ? 'Image #${b.imageNumber}'
                : '[${b.name}]'
          : '',
    )
    .join();

Uint8List _normalizeTextAttachment(Uint8List bytes) {
  final text = decodeImportedTextBytes(bytes);
  if (text.trim().isEmpty) {
    throw const ChatAttachmentException(ChatAttachmentFailure.empty);
  }
  final encoded = Uint8List.fromList(utf8.encode(text));
  if (encoded.length > chatTextMaxBytes) {
    throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
  }
  return encoded;
}

Future<({int bytes, int lines, int chars})> _inspectTextAttachment(
  File file,
) async {
  final byteLength = await file.length();
  if (byteLength > chatTextMaxBytes) {
    throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
  }
  var chars = 0;
  var newlines = 0;
  var lastWasNewline = false;
  await for (final chunk in file.openRead().transform(utf8.decoder)) {
    for (final rune in chunk.runes) {
      chars++;
      if (rune == 10) {
        newlines++;
        lastWasNewline = true;
      } else {
        lastWasNewline = false;
      }
    }
  }
  final lines = chars == 0 ? 0 : newlines + (lastWasNewline ? 0 : 1);
  return (bytes: byteLength, lines: lines, chars: chars);
}

String _attribute(String value) =>
    const HtmlEscape(HtmlEscapeMode.attribute).convert(value);

Future<List<MessageBlock>> hydrateChatBlocks(
  Iterable<AiMessageBlock> blocks, {
  String? root,
  bool strict = false,
}) async {
  final result = <MessageBlock>[];
  final files = SessionFiles(root: root);
  for (final block in blocks) {
    if (block is AiTextBlock) {
      result.add(TextBlock(block.text));
    } else if (block is AiAttachmentBlock) {
      final tag = block.isImage
          ? 'image'
          : block.isAudio
          ? 'audio'
          : 'file';
      final label = block.isImage && block.imageNumber != null
          ? 'Image #${block.imageNumber}'
          : block.name;
      final filename = label == block.name
          ? ''
          : ' filename="${_attribute(block.name)}"';
      if (!block.isImage && !block.isAudio) {
        try {
          if (!SessionFiles.isSessionPath(block.path)) {
            throw const FormatException(
              'Attachment is outside session storage',
            );
          }
          final file = await files.resolve(block.path);
          final stats = await _inspectTextAttachment(file);
          result.add(
            TextBlock(
              '<$tag name="${_attribute(label)}" path="${_attribute(block.path)}" '
              'bytes="${stats.bytes}" lines="${stats.lines}" chars="${stats.chars}">',
            ),
          );
          final encodedPath = jsonEncode(block.path);
          result.add(
            TextBlock(
              'Text attachment is not inlined. '
              'Read pages with Run {"command":"files","subcommand":"read-text","options":{"path":$encodedPath,"offset":0,"limit":200}}, '
              'or search with Run {"command":"files","subcommand":"grep","options":{"path":$encodedPath,"pattern":"..."}}.',
            ),
          );
          result.add(TextBlock('</$tag>'));
        } catch (error, stack) {
          _log.error(
            'attachment unavailable id=${block.id}',
            error: _safeFileError(error),
            stackTrace: stack,
          );
          if (strict) {
            if (error is ChatAttachmentException) {
              rethrow;
            }
            throw const ChatAttachmentException(
              ChatAttachmentFailure.read_failed,
            );
          }
          result.add(
            TextBlock(
              '<$tag name="${_attribute(label)}" path="${_attribute(block.path)}">',
            ),
          );
          result.add(TextBlock('File unavailable: ${block.path}'));
          result.add(TextBlock('</$tag>'));
        }
        continue;
      }
      result.add(
        TextBlock(
          '<$tag name="${_attribute(label)}"$filename path="${_attribute(block.path)}">',
        ),
      );
      try {
        if (!SessionFiles.isSessionPath(block.path)) {
          throw const FormatException('Attachment is outside session storage');
        }
        final file = await files.resolve(block.path);
        if (block.isAudio) {
          result.add(await readAudioSnapshot(file));
          result.add(TextBlock('</$tag>'));
          continue;
        }
        const limit = chatImageMaxBytes;
        if (await file.length() > limit) {
          throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > limit) {
          throw const ChatAttachmentException(ChatAttachmentFailure.too_large);
        }
        result.add(
          ImageBlock(data: base64Encode(bytes), mimeType: block.mimeType),
        );
      } catch (error, stack) {
        _log.error(
          'attachment unavailable id=${block.id}',
          error: _safeFileError(error),
          stackTrace: stack,
        );
        if (strict) {
          if (error is ChatAttachmentException) {
            rethrow;
          }
          throw const ChatAttachmentException(
            ChatAttachmentFailure.read_failed,
          );
        }
        result.add(TextBlock('File unavailable: ${block.path}'));
      }
      result.add(TextBlock('</$tag>'));
    }
  }
  return result;
}
