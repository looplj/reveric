// 职责: 在 provider SDK 序列化前校验 tool call/result 历史的 ID、配对、连续顺序与原生音频的协议限制。
// 关联文件:
//   lib/shared/agent/message.dart
//   lib/shared/agent/client/openai_client.dart
//   lib/shared/agent/client/openai_responses_client.dart
//   lib/shared/agent/client/anthropic_client.dart
//   lib/shared/agent/client/gemini_client.dart

import 'package:collection/collection.dart';

import '../../models/models_catalog.dart';
import '../message.dart';

enum ProviderHistoryProtocol {
  openAiChat('openai_chat'),
  openAiResponses('openai_responses'),
  anthropic('anthropic'),
  gemini('gemini');

  const ProviderHistoryProtocol(this.wireName);

  final String wireName;
}

enum ProviderHistoryIssue {
  emptyToolCallId('empty_tool_call_id'),
  emptyToolResultId('empty_tool_result_id'),
  duplicateToolCallId('duplicate_tool_call_id'),
  orphanToolResult('orphan_tool_result'),
  missingToolResult('missing_tool_result'),
  toolResultOutOfOrder('tool_result_out_of_order');

  const ProviderHistoryIssue(this.code);

  final String code;
}

class ProviderHistoryPolicy {
  const ProviderHistoryPolicy({
    required this.protocol,
    this.requiresNonEmptyToolIds = true,
    this.requiresUniqueToolCallIds = true,
    this.requiresContiguousToolResults = true,
  });

  static const openAiChat = ProviderHistoryPolicy(
    protocol: ProviderHistoryProtocol.openAiChat,
  );
  static const openAiResponses = ProviderHistoryPolicy(
    protocol: ProviderHistoryProtocol.openAiResponses,
  );
  static const anthropic = ProviderHistoryPolicy(
    protocol: ProviderHistoryProtocol.anthropic,
  );
  static const gemini = ProviderHistoryPolicy(
    protocol: ProviderHistoryProtocol.gemini,
  );

  final ProviderHistoryProtocol protocol;
  final bool requiresNonEmptyToolIds;
  final bool requiresUniqueToolCallIds;
  final bool requiresContiguousToolResults;
}

class ProviderHistoryValidationException implements Exception {
  const ProviderHistoryValidationException({
    required this.protocol,
    required this.issue,
    required this.messageIndex,
    required this.blockIndex,
    required this.pendingCallCount,
    this.duplicateOfMessageIndex,
    this.duplicateOfBlockIndex,
    this.sameMessageId,
    this.sameToolName,
    this.sameArguments,
  });

  final ProviderHistoryProtocol protocol;
  final ProviderHistoryIssue issue;
  final int messageIndex;
  final int blockIndex;
  final int pendingCallCount;
  final int? duplicateOfMessageIndex;
  final int? duplicateOfBlockIndex;
  final bool? sameMessageId;
  final bool? sameToolName;
  final bool? sameArguments;

  String get errorCode => 'history_${issue.code}';

  @override
  String toString() {
    return 'ProviderHistoryValidationException('
        'protocol=${protocol.wireName} '
        'issue=${issue.code} '
        'message_index=$messageIndex '
        'block_index=$blockIndex '
        'pending_call_count=$pendingCallCount'
        '${duplicateOfMessageIndex == null ? '' : ' duplicate_of_message_index=$duplicateOfMessageIndex duplicate_of_block_index=$duplicateOfBlockIndex same_message_id=$sameMessageId same_tool_name=$sameToolName same_arguments=$sameArguments'}'
        ')';
  }
}

class _PendingToolCall {
  const _PendingToolCall({
    required this.messageIndex,
    required this.blockIndex,
  });

  final int messageIndex;
  final int blockIndex;
}

class ProviderAudioInputException implements Exception {
  const ProviderAudioInputException.unsupported()
    : code = 'audio_input_unsupported';
  const ProviderAudioInputException.tooLarge() : code = 'audio_input_too_large';

  final String code;

  @override
  String toString() => 'ProviderAudioInputException($code)';
}

void preflightProviderHistory(
  List<AgentMessage> messages,
  ProviderHistoryPolicy policy, {
  String? model,
}) {
  var audioBytes = 0;
  void checkAudio(AudioBlock audio) {
    final protocol = switch (policy.protocol) {
      ProviderHistoryProtocol.openAiResponses => NativeAudioProtocol.responses,
      ProviderHistoryProtocol.gemini => NativeAudioProtocol.gemini,
      _ => null,
    };
    if (protocol == null ||
        model == null ||
        !lookupCatalogAudioInput(model, protocol: protocol)) {
      throw const ProviderAudioInputException.unsupported();
    }
    if (protocol == NativeAudioProtocol.gemini) {
      // 20 MB 的内联请求还要容纳指令、工具和历史消息。
      audioBytes += audio.data.length;
      if (audioBytes > 16000000) {
        throw const ProviderAudioInputException.tooLarge();
      }
    } else {
      // 输入是未压缩的 WAV。Responses 的 64 MiB 包括所有历史音频。
      final padding = audio.data.endsWith('==')
          ? 2
          : audio.data.endsWith('=')
          ? 1
          : 0;
      audioBytes += audio.data.length ~/ 4 * 3 - padding;
      if (audioBytes > 64 * 1024 * 1024 ||
          audio.data.length + 'data:${audio.mimeType};base64,'.length >
              50 * 1024 * 1024 ||
          audio.durationMs > 1200000) {
        throw const ProviderAudioInputException.tooLarge();
      }
    }
  }

  final pending = <String, _PendingToolCall>{};
  final seenCallIds = <String, (int, int)>{};

  for (var messageIndex = 0; messageIndex < messages.length; messageIndex++) {
    final message = messages[messageIndex];
    var toolResultCount = 0;
    int? firstNonResultBlockIndex;

    for (var blockIndex = 0; blockIndex < message.blocks.length; blockIndex++) {
      final block = message.blocks[blockIndex];
      if (block is ToolResultBlock) {
        for (final audio in block.content.whereType<AudioBlock>()) {
          checkAudio(audio);
        }
        toolResultCount += 1;
        if (policy.requiresNonEmptyToolIds && block.toolCallId.trim().isEmpty) {
          _throwHistoryIssue(
            policy,
            ProviderHistoryIssue.emptyToolResultId,
            messageIndex,
            blockIndex,
            pending.length,
          );
        }
      } else {
        if (block is AudioBlock) {
          if (message.role != AgentMessageRole.user) {
            throw const ProviderAudioInputException.unsupported();
          }
          checkAudio(block);
        }
        firstNonResultBlockIndex ??= blockIndex;
      }
    }

    if (pending.isNotEmpty) {
      final resultTurnHasOtherContent =
          message.content.isNotEmpty || firstNonResultBlockIndex != null;
      if (policy.requiresContiguousToolResults &&
          (toolResultCount == 0 || resultTurnHasOtherContent)) {
        _throwHistoryIssue(
          policy,
          ProviderHistoryIssue.toolResultOutOfOrder,
          messageIndex,
          firstNonResultBlockIndex ?? 0,
          pending.length,
        );
      }

      for (
        var blockIndex = 0;
        blockIndex < message.blocks.length;
        blockIndex++
      ) {
        final block = message.blocks[blockIndex];
        if (block is! ToolResultBlock) {
          continue;
        }
        if (pending.remove(block.toolCallId) == null) {
          _throwHistoryIssue(
            policy,
            ProviderHistoryIssue.orphanToolResult,
            messageIndex,
            blockIndex,
            pending.length,
          );
        }
      }
      continue;
    }

    if (toolResultCount > 0) {
      final blockIndex = message.blocks.indexWhere(
        (block) => block is ToolResultBlock,
      );
      _throwHistoryIssue(
        policy,
        ProviderHistoryIssue.orphanToolResult,
        messageIndex,
        blockIndex,
        0,
      );
    }

    for (var blockIndex = 0; blockIndex < message.blocks.length; blockIndex++) {
      final block = message.blocks[blockIndex];
      if (block is! ToolCallBlock) {
        continue;
      }
      if (policy.requiresNonEmptyToolIds && block.callId.trim().isEmpty) {
        _throwHistoryIssue(
          policy,
          ProviderHistoryIssue.emptyToolCallId,
          messageIndex,
          blockIndex,
          pending.length,
        );
      }
      final first = seenCallIds[block.callId];
      if (policy.requiresUniqueToolCallIds && first != null) {
        final previousMessage = messages[first.$1];
        final previous = previousMessage.blocks[first.$2] as ToolCallBlock;
        throw ProviderHistoryValidationException(
          protocol: policy.protocol,
          issue: ProviderHistoryIssue.duplicateToolCallId,
          messageIndex: messageIndex,
          blockIndex: blockIndex,
          pendingCallCount: pending.length,
          duplicateOfMessageIndex: first.$1,
          duplicateOfBlockIndex: first.$2,
          sameMessageId: message.id == previousMessage.id,
          sameToolName: block.toolName == previous.toolName,
          sameArguments: const DeepCollectionEquality().equals(
            block.arguments,
            previous.arguments,
          ),
        );
      }
      seenCallIds[block.callId] = (messageIndex, blockIndex);
      pending[block.callId] = _PendingToolCall(
        messageIndex: messageIndex,
        blockIndex: blockIndex,
      );
    }
  }

  if (pending.isNotEmpty) {
    final first = pending.values.first;
    _throwHistoryIssue(
      policy,
      ProviderHistoryIssue.missingToolResult,
      first.messageIndex,
      first.blockIndex,
      pending.length,
    );
  }
}

Never _throwHistoryIssue(
  ProviderHistoryPolicy policy,
  ProviderHistoryIssue issue,
  int messageIndex,
  int blockIndex,
  int pendingCallCount,
) {
  throw ProviderHistoryValidationException(
    protocol: policy.protocol,
    issue: issue,
    messageIndex: messageIndex,
    blockIndex: blockIndex,
    pendingCallCount: pendingCallCount,
  );
}
