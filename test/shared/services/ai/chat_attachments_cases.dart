// 职责: 验证聊天附件有序归档、跨重启恢复、缺件反馈与图片大小限制。
// 关联文件:
//   lib/shared/services/ai/chat_attachments.dart
//   lib/shared/services/ai/agent_message_mapping.dart
//   lib/shared/services/ai/files/command_paths.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/services/ai/chat_attachments.dart';
import 'package:reveric/shared/services/ai/agent_message_mapping.dart';
import 'package:reveric/shared/services/ai/files/command_paths.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/ai/files/attachments.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _AudioRunner extends FfmpegRunner {
  late File input;
  int size = 96000;
  @override
  Future<String> execute(
    List<String> args, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    input = File(args[args.indexOf('-i') + 1]);
    expect(await input.readAsBytes(), [1, 2, 3, 4]);
    await File(args.last).writeAsBytes(Uint8List(size));
    return '';
  }
}

void main() {
  late Directory root;
  setUp(
    () async =>
        root = await Directory.systemTemp.createTemp('chat_attachments_'),
  );
  tearDown(() => root.delete(recursive: true));

  final draftAudio = ChatDraft('before\ue000after', {
    '\ue000': ChatDraftAttachment(
      NamedChatFile.data(Uint8List.fromList([1, 2, 3, 4]), name: '台词.M4A'),
    ),
  });

  test(
    'audio snapshots restore in order after chat and tool JSON round trips',
    () async {
      final runner = _AudioRunner();
      final blocks = await ChatAttachmentOrchestrator().prepare(
        'chat',
        draftAudio,
        novelId: 'work',
        root: root.path,
        audioRunner: runner,
      );
      expect(await runner.input.exists(), isFalse);
      final block = blocks.whereType<AiAttachmentBlock>().single;
      expect(block.isAudio, isTrue);
      expect(block.path, endsWith('.wav'));
      expect(block.name, '台词.M4A');
      final stored = jsonEncode(blocks.map((b) => b.toJson()).toList());
      expect(stored.length, lessThan(1000));
      final restored = (jsonDecode(stored) as List)
          .map((b) => AiMessageBlock.fromJson(b))
          .toList();
      final user = AiMessage.user(
        id: 'u',
        content: chatBlocksText(restored),
        blocks: restored,
      );
      expect(messageHasAudio(user), isTrue);
      final input = (await restoreAgentMessages([
        user,
      ], root: root.path)).single.blocks;
      expect(input.map((b) => b.runtimeType), [
        TextBlock,
        TextBlock,
        AudioBlock,
        TextBlock,
        TextBlock,
      ]);
      final audio = input[2] as AudioBlock;
      expect(audio.durationMs, 1000);
      expect(base64Decode(audio.data).length, 96044);
      final files = SessionFiles(root: root.path, novelId: 'work');
      final result = commandFileResult({
        'ok': true,
        'content_format': 'session_files_v1',
        'attachments': [
          {
            'type': 'audio',
            'file_path': block.path,
            'mime_type': 'audio/wav',
            'duration_ms': 1000,
          },
        ],
      }, files);
      expect(resultFilePaths(result), [block.path]);
      final tool = AiMessage.assistant(
        id: 'assistant',
        content: '',
        blocks: [
          AiToolCallBlock(
            id: 'listen',
            callId: 'listen',
            toolName: 'Run',
            arguments: const {'command': 'audios', 'subcommand': 'listen'},
            status: AiToolCallStatus.success,
            result: {'ok': true, 'result': result},
          ),
        ],
      );
      expect(messageHasAudio(tool), isTrue);
      final purgedHistory = [
        tool,
        AiMessage.user(
          id: 'next',
          content: 'next',
          metadata: toolResultPurgeMetadata({'listen'}),
        ),
      ];
      expect(historyHasAudio(purgedHistory), isFalse);
      final purged = await restoreAgentMessages(purgedHistory, root: root.path);
      final placeholder = purged
          .expand((m) => m.blocks)
          .whereType<ToolResultBlock>()
          .single;
      expect(
        (placeholder.content.single as TextBlock).text,
        purgedToolResultPlaceholder,
      );
      expect(
        placeholder.payload,
        (tool.blocks.single as AiToolCallBlock).result,
      );
      final history = await restoreAgentMessages([tool], root: root.path);
      final delivered = history
          .expand((m) => m.blocks)
          .whereType<ToolResultBlock>()
          .single;
      expect(delivered.content.whereType<AudioBlock>().single.data, audio.data);
      expect(jsonEncode(delivered.payload), isNot(contains(audio.data)));
      final file = await files.resolve(block.path);
      await file.writeAsBytes([1, 2, 3, 4]);
      await expectLater(
        assembleToolResultContent(result, root: root.path, strictAudio: true),
        throwsFormatException,
      );
      final missing = await assembleToolResultContent(result, root: root.path);
      expect(missing.whereType<AudioBlock>(), isEmpty);
      expect((missing.last as TextBlock).text, contains('Audio unavailable'));
    },
  );

  test(
    'oversize, invalid, and repeated audio cannot silently become text',
    () async {
      final runner = _AudioRunner();
      for (final (size, reason) in [
        (60 * 96000 + 4, ChatAttachmentFailure.audio_too_long),
        (0, ChatAttachmentFailure.invalid_audio),
        (960, ChatAttachmentFailure.too_many_audio),
      ]) {
        runner.size = size;
        await expectLater(
          ChatAttachmentOrchestrator().prepare(
            's',
            size == 960
                ? ChatDraft('\ue000' * 3, draftAudio.attachments)
                : draftAudio,
            novelId: 'work',
            root: root.path,
            audioRunner: runner,
          ),
          throwsA(
            isA<ChatAttachmentException>().having(
              (e) => e.reason,
              'reason',
              reason,
            ),
          ),
        );
        expect(await runner.input.parent.exists(), isFalse);
      }
    },
  );

  test(
    'text/image/text/file/text survives serialization and source removal',
    () async {
      final image = File('${root.path}/source.png');
      await image.writeAsBytes(img.encodePng(img.Image(width: 12, height: 8)));
      final text = File('${root.path}/说明.md');
      await text.writeAsString('文件正文');
      final draft = ChatDraft('前\ue000中\ue001后', {
        '\ue000': ChatDraftAttachment(XFile(image.path), imageNumber: 7),
        '\ue001': ChatDraftAttachment(XFile(text.path)),
      });
      final blocks = await ChatAttachmentOrchestrator().prepare(
        'session',
        draft,
        novelId: 'work',
        root: root.path,
      );
      expect(blocks.map((b) => b.runtimeType), [
        AiTextBlock,
        AiAttachmentBlock,
        AiTextBlock,
        AiAttachmentBlock,
        AiTextBlock,
      ]);
      final json = jsonEncode(blocks.map((b) => b.toJson()).toList());
      expect(json, isNot(contains('base64')));
      expect(json, isNot(contains(root.path)));
      final stored = (jsonDecode(json) as List)
          .map((b) => AiMessageBlock.fromJson(Map<String, dynamic>.from(b)))
          .toList();
      await image.delete();
      await text.delete();
      final message = AiMessage.user(
        id: 'user',
        content: chatBlocksText(stored),
        blocks: stored,
      );
      final savedImage = stored.whereType<AiAttachmentBlock>().first;
      expect(savedImage.imageNumber, 7);
      expect(
        savedImage
            .withPath('file_workspaces/work/sessions/copy/image.png')
            .imageNumber,
        7,
      );
      final live = await hydrateChatBlocks(
        blocks,
        root: root.path,
        strict: true,
      );
      final restored = (await restoreAgentMessages([
        message,
      ], root: root.path)).single;
      expect(
        restored.content,
        isEmpty,
        reason: 'Display labels must not be prepended to the model input',
      );
      String describe(MessageBlock b) =>
          b is TextBlock ? b.text : (b as ImageBlock).data;
      expect(restored.blocks.map(describe), live.map(describe));
      // The exact path advertised to the model must work as a file-command
      // input, both on the first send and after restoring persisted attachments.
      final files = SessionFiles(root: root.path, novelId: 'work');
      for (final hydrated in [live, restored.blocks]) {
        final paths = hydrated
            .whereType<TextBlock>()
            .expand(
              (block) => RegExp(r' path="([^"]+)"').allMatches(block.text),
            )
            .map((match) => match.group(1)!)
            .toList();
        expect(paths, hasLength(2));
        for (var i = 0; i < paths.length; i++) {
          final saved = stored.whereType<AiAttachmentBlock>().elementAt(i);
          expect(
            (await CommandPaths(files).resolve(paths[i])).path,
            (await files.resolve(saved.path)).path,
          );
        }
      }
      expect(live.map((b) => b.runtimeType), [
        TextBlock,
        TextBlock,
        ImageBlock,
        TextBlock,
        TextBlock,
        TextBlock,
        TextBlock,
        TextBlock,
        TextBlock,
      ]);
      expect((live[1] as TextBlock).text, contains('name="Image #7"'));
      expect((live[1] as TextBlock).text, contains('filename="source.png"'));
      expect((live[0] as TextBlock).text, '前');
      expect((live[3] as TextBlock).text, '</image>');
      expect((live[4] as TextBlock).text, '中');
      final savedText = stored.whereType<AiAttachmentBlock>().last;
      expect(
        await (await files.resolve(savedText.path)).readAsString(),
        '文件正文',
      );
      expect((live[5] as TextBlock).text, contains('bytes="12"'));
      expect((live[5] as TextBlock).text, contains('lines="1"'));
      expect((live[5] as TextBlock).text, contains('chars="4"'));
      expect((live[6] as TextBlock).text, isNot(contains('文件正文')));
      expect((live[6] as TextBlock).text, contains('"subcommand":"read-text"'));
      expect((live[6] as TextBlock).text, contains('"subcommand":"grep"'));
      expect((live[7] as TextBlock).text, '</file>');
      expect((live[8] as TextBlock).text, '后');
    },
  );

  test(
    'new sends reject missing files; historical replay keeps explicit path',
    () async {
      const blocks = [
        AiAttachmentBlock(
          id: 'file',
          name: 'gone.png',
          path: 'file_workspaces/work/sessions/s/gone.png',
          mimeType: 'image/png',
        ),
      ];
      await expectLater(
        hydrateChatBlocks(blocks, root: root.path, strict: true),
        throwsA(
          isA<ChatAttachmentException>().having(
            (error) => error.messageKey,
            'messageKey',
            LocaleKeys.aiAttachmentReadFailed,
          ),
        ),
      );
      final history = await hydrateChatBlocks(blocks, root: root.path);
      expect(history.whereType<ImageBlock>(), isEmpty);
      expect(
        history.whereType<TextBlock>().map((b) => b.text).join(),
        contains('File unavailable: file_workspaces/work/sessions/s/gone.png'),
      );

      const missingText = [
        AiAttachmentBlock(
          id: 'text-file',
          name: 'gone.txt',
          path: 'file_workspaces/work/sessions/s/gone.txt',
          mimeType: 'text/plain',
        ),
      ];
      await expectLater(
        hydrateChatBlocks(missingText, root: root.path, strict: true),
        throwsA(
          isA<ChatAttachmentException>().having(
            (error) => error.messageKey,
            'messageKey',
            LocaleKeys.aiAttachmentReadFailed,
          ),
        ),
      );
      final textHistory = await hydrateChatBlocks(missingText, root: root.path);
      expect(
        textHistory.whereType<TextBlock>().map((b) => b.text).join(),
        contains('File unavailable: file_workspaces/work/sessions/s/gone.txt'),
      );
    },
  );

  test(
    'limits apply to the whole message, including repeated images',
    () async {
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 8, height: 8)),
      );
      final draft = ChatDraft('\ue000' * 5, {
        '\ue000': ChatDraftAttachment(
          NamedChatFile.data(bytes, name: 'pic.png'),
        ),
      });
      await expectLater(
        ChatAttachmentOrchestrator().prepare(
          's',
          draft,
          novelId: 'work',
          root: root.path,
        ),
        throwsA(
          isA<ChatAttachmentException>().having(
            (error) => error.messageKey,
            'messageKey',
            LocaleKeys.aiAttachmentTooManyImages,
          ),
        ),
      );
      final texts = ChatDraft('\ue000\ue001', {
        '\ue000': ChatDraftAttachment(
          NamedChatFile.data(
            Uint8List.fromList(utf8.encode('中' * 60000)),
            name: 'one.txt',
          ),
        ),
        '\ue001': ChatDraftAttachment(
          NamedChatFile.data(
            Uint8List.fromList(utf8.encode('文' * 60000)),
            name: 'two.md',
          ),
        ),
      });
      final textBlocks = await ChatAttachmentOrchestrator().prepare(
        's',
        texts,
        novelId: 'work',
        root: root.path,
      );
      expect(textBlocks.whereType<AiAttachmentBlock>(), hasLength(2));
      final hydratedTexts = await hydrateChatBlocks(
        textBlocks,
        root: root.path,
        strict: true,
      );
      final joined = hydratedTexts
          .whereType<TextBlock>()
          .map((b) => b.text)
          .join();
      expect(joined, contains('chars="60000"'));
      expect(joined, isNot(contains('中' * 100)));
      expect(joined, isNot(contains('文' * 100)));
    },
  );

  test(
    'transparent images flatten onto white JPEG and invalid images fail',
    () {
      final image = img.Image(width: 16, height: 16, numChannels: 4);
      image.setPixelRgba(0, 0, 255, 0, 0, 100);
      final bytes = Uint8List.fromList(img.encodePng(image));
      final result = prepareChatImage(bytes, '.png');
      expect(result.extension, 'jpg');
      final corner = img.decodeJpg(result.bytes)!.getPixel(15, 15);
      expect(corner.r, greaterThan(240));
      expect(corner.g, greaterThan(240));
      expect(corner.b, greaterThan(240));
      expect(
        () => prepareChatImage(Uint8List.fromList([1, 2, 3]), '.png'),
        throwsA(
          isA<ChatAttachmentException>().having(
            (error) => error.messageKey,
            'messageKey',
            LocaleKeys.aiAttachmentInvalidImage,
          ),
        ),
      );
    },
  );

  test('opaque images are capped to the max edge and encoded as JPEG', () {
    final image = img.Image(width: 3000, height: 1500);
    final bytes = Uint8List.fromList(img.encodePng(image));
    final result = prepareChatImage(bytes, '.png');
    expect(result.extension, 'jpg');
    final decoded = img.decodeJpg(result.bytes)!;
    expect(decoded.width, chatImageMaxDimension);
    expect(decoded.height, 1024);
  });

  test('images over the byte ceiling after encoding are rejected', () {
    final image = img.Image(width: 1600, height: 1200, numChannels: 4);
    final random = Random(42);
    for (final pixel in image) {
      pixel.setRgba(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
        128,
      );
    }
    final bytes = Uint8List.fromList(img.encodePng(image));
    expect(
      () => prepareChatImage(bytes, '.png'),
      throwsA(
        isA<ChatAttachmentException>().having(
          (error) => error.messageKey,
          'messageKey',
          LocaleKeys.aiAttachmentTooLarge,
        ),
      ),
    );
  });
}
