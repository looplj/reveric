// 职责: Agent context manager — 对话历史存储、构建、压缩（usage 驱动 + 显式 compact 步骤）
// 关联文件:
//   lib/shared/agent/agent.dart
//   lib/shared/agent/agent_event.dart
//   lib/shared/agent/token_estimator.dart
//   lib/shared/agent/message.dart
//   lib/shared/services/ai/ai_chat_service.dart
//   lib/shared/services/ai/session_persistence.dart

import 'dart:math';

import 'token_estimator.dart';
import 'agent_tool_dispatcher.dart' show AgentCancellationToken;
import 'message.dart';
import 'client.dart' show AiUsage;

const _compressedUserMessagesHeader = '[原始用户消息]';
const _compressedUserMessagesMaxTokens = 2048;

/// 未知模型没有上下文限制时使用的保守默认窗口。
const defaultContextTokenLimit = 200000;

/// 大上下文窗口的默认压缩触发上限（400K tokens）。
///
/// 500K / 1M 模型按纯比例 80% 拖到 400K 以上易出现上下文衰减与高输入成本，
/// 统一封顶在 400K（与主流 1M Agent 自动压缩线对齐）。
const maxCompactThresholdTokens = 400000;

/// 新用户回合压缩时，紧邻其前的上一轮纯文本 assistant 回复的保留上限（tokens）。
///
/// 仅在普通新回合保留这 1 条（不含 tool_call），兼顾「把刚才那段改短 / 继续」
/// 类追问，同时避免重新带回旧工具历史或大段膨胀。
const maxRetainedLastAssistantTokens = 8000;

/// 清理旧工具结果时，从对话尾部保护的近期 token 预算。
const defaultToolResultPurgeProtectTokens = 40000;

/// 单条工具结果至少达到该 token 估算值才值得清理；简短回执直接保留。
const defaultToolResultPurgeMinBlockTokens = 400;

/// 触发批量清理至少需要回收的 token 下限，避免收益过小时打断前缀缓存。
const defaultToolResultPurgeMinReclaimTokens = 20000;

/// 返回模型触发上下文压缩的 token 阈值：`min(80% 窗口, 400K)`。
///
/// 此处只描述压缩时机；单轮输出预算由 Agent 的固定上限负责。
int compactThresholdForContextLimit(int contextTokens) =>
    min((contextTokens * 0.8).floor(), maxCompactThresholdTokens);

/// Context manager 运行时快照，供 fork 或持久化使用。
class AgentContextSnapshot {
  const AgentContextSnapshot({
    required this.messages,
    this.summary,
    this.compactionCount = 0,
    this.roundIndex = 0,
    this.lastCompactionTokensBefore,
    this.lastCompactionTokensAfter,
    this.lastCompactionMessageCount,
  });

  final List<AgentMessage> messages;
  final String? summary;
  final int compactionCount;
  final int roundIndex;

  /// 最近一次压缩的 token 前后值，供落库写进 compact_summary 消息 metadata。
  final int? lastCompactionTokensBefore;
  final int? lastCompactionTokensAfter;

  /// 最近一次压缩完成时 [messages] 的长度：此下标及之后的消息产生于压缩之后，
  /// 供 UI / 落库把摘要放在压缩实际发生的位置。
  final int? lastCompactionMessageCount;

  AgentContextSnapshot copyWith({
    List<AgentMessage>? messages,
    String? summary,
    int? compactionCount,
    int? roundIndex,
    int? lastCompactionTokensBefore,
    int? lastCompactionTokensAfter,
    int? lastCompactionMessageCount,
  }) {
    return AgentContextSnapshot(
      messages: messages ?? List.of(this.messages),
      summary: summary ?? this.summary,
      compactionCount: compactionCount ?? this.compactionCount,
      roundIndex: roundIndex ?? this.roundIndex,
      lastCompactionTokensBefore:
          lastCompactionTokensBefore ?? this.lastCompactionTokensBefore,
      lastCompactionTokensAfter:
          lastCompactionTokensAfter ?? this.lastCompactionTokensAfter,
      lastCompactionMessageCount:
          lastCompactionMessageCount ?? this.lastCompactionMessageCount,
    );
  }
}

/// 压缩切点类型。
enum CompactionCutKind {
  /// 切点落在 turn 边界（user text 消息）。
  turnBoundary,

  /// 单 turn 超大，fallback 到 assistant 边界。
  intraTurn,

  /// 无需压缩（overflow 为空）。
  skipped,
}

/// 压缩结果。
class CompactionOutcome {
  const CompactionOutcome({
    required this.cutKind,
    required this.tokensBefore,
    required this.tokensAfterEstimate,
    required this.overflowCount,
  });

  final CompactionCutKind cutKind;

  /// 触发时的评估 token 数。
  final int tokensBefore;

  /// 压缩后 retained + summary 的估算 token 数。
  final int tokensAfterEstimate;

  /// 被压缩的消息数。
  final int overflowCount;

  bool get skipped => cutKind == CompactionCutKind.skipped;
}

/// 批量清理旧工具结果的结果。
class ToolResultPurgeOutcome {
  const ToolResultPurgeOutcome({
    required this.purgedCount,
    this.purgedToolCallIds = const {},
    required this.tokensBefore,
    required this.tokensAfterEstimate,
  });

  /// 被替换正文的工具结果块数量；为 0 表示未执行清理。
  final int purgedCount;
  final Set<String> purgedToolCallIds;

  /// 清理前的评估 token 数。
  final int tokensBefore;

  /// 清理后的估算 token 数。
  final int tokensAfterEstimate;

  bool get purged => purgedCount > 0;
}

/// Agent 对话历史的抽象。
///
/// Agent 不直接持 [List<AgentMessage>]，而是通过 context manager 读写。
/// - [SimpleAgentContextManager]：纯内存，无压缩（isolated / subagent / council 用）
/// - [SmartAgentContextManager]：装饰器，加 token 感知压缩（Chat Panel 用）
abstract class AgentContextManager {
  /// 追加消息到对话历史末尾。
  void addMessages(List<AgentMessage> msgs);

  /// 整体替换对话历史。
  void setMessages(List<AgentMessage> msgs);

  /// 当前对话历史（不含 system prompt）。
  List<AgentMessage> get messages;

  /// 清空对话历史。
  void clearMessages();

  /// 构建送给 LLM 的消息列表。
  /// 简单实现直接返回 messages；Smart 实现前置注入摘要（压缩由 Agent 显式调用）。
  Future<List<AgentMessage>> buildMessages();

  /// 返回运行时快照，供 fork 或持久化。
  AgentContextSnapshot snapshot();

  /// 当前轮次索引（由 Agent 维护，context manager 存储）。
  int get roundIndex;
  set roundIndex(int value);

  /// 压缩次数。
  int get compactionCount;
}

/// 纯内存 context manager，无压缩。
///
/// 用于 isolated agent（SubAgent/Council/Theater/Monologue）。
class SimpleAgentContextManager implements AgentContextManager {
  SimpleAgentContextManager({
    List<AgentMessage>? initialMessages,
    int initialRoundIndex = 0,
  }) : _msgs = List.of(initialMessages ?? const <AgentMessage>[]) {
    _roundIndex = initialRoundIndex;
  }

  List<AgentMessage> _msgs;
  int _roundIndex = 0;
  int _compactionCount = 0;

  @override
  void addMessages(List<AgentMessage> msgs) => _msgs.addAll(msgs);

  @override
  void setMessages(List<AgentMessage> msgs) => _msgs = List.of(msgs);

  @override
  List<AgentMessage> get messages => List.unmodifiable(_msgs);

  @override
  void clearMessages() {
    _msgs = [];
    _roundIndex = 0;
    _compactionCount = 0;
  }

  @override
  Future<List<AgentMessage>> buildMessages() async => List.of(_msgs);

  @override
  AgentContextSnapshot snapshot() => AgentContextSnapshot(
    messages: List.of(_msgs),
    compactionCount: _compactionCount,
    roundIndex: _roundIndex,
  );

  @override
  int get roundIndex => _roundIndex;

  @override
  set roundIndex(int v) => _roundIndex = v;

  @override
  int get compactionCount => _compactionCount;
}

/// LLM 摘要回调。接收当前完整消息历史与既有摘要，返回合并后的摘要文本。
///
/// 完整历史同时包含将被压缩的溢出部分与压缩后保留的最近消息（Codex 式
/// 全量交接），摘要模型可结合最新进度判断早期细节的去留。
typedef AgentSummarizer =
    Future<String> Function({
      required List<AgentMessage> messages,
      String? previousSummary,
      AgentCancellationToken? cancellationToken,
    });

/// 压缩成功时派生的结构化上下文，由代码追加到摘要末尾。
typedef AgentContextSupplementProvider = Future<List<AgentMessage>> Function();

/// 装饰器 context manager，在 token 超限时触发 LLM 压缩。
///
/// 装饰 [AgentContextManager]（通常是 [SimpleAgentContextManager]）。
/// 压缩由 Agent 循环显式调用 [shouldCompact] + [compact] 触发，
/// [buildMessages] 仅做摘要前置注入。
class SmartAgentContextManager implements AgentContextManager {
  SmartAgentContextManager({
    AgentContextManager? inner,
    this.compactThreshold = 180000,
    this.contextTokens = 200000,
    this.outputFloor = 16000,
    this.summaryMaxChars = 8000,
    this.toolResultPurgeProtectTokens = defaultToolResultPurgeProtectTokens,
    this.toolResultPurgeMinBlockTokens = defaultToolResultPurgeMinBlockTokens,
    this.toolResultPurgeMinReclaimTokens =
        defaultToolResultPurgeMinReclaimTokens,
    this.contextSupplementProvider,
  }) : _inner = inner ?? SimpleAgentContextManager();

  factory SmartAgentContextManager.fromSnapshot({
    required AgentContextSnapshot snapshot,
    int compactThreshold = 180000,
    int contextTokens = 200000,
    int outputFloor = 16000,
    int summaryMaxChars = 8000,
    int toolResultPurgeProtectTokens = defaultToolResultPurgeProtectTokens,
    int toolResultPurgeMinBlockTokens = defaultToolResultPurgeMinBlockTokens,
    int toolResultPurgeMinReclaimTokens =
        defaultToolResultPurgeMinReclaimTokens,
    AgentSummarizer? summarizer,
    AgentContextSupplementProvider? contextSupplementProvider,
  }) {
    final manager = SmartAgentContextManager(
      inner: SimpleAgentContextManager(
        initialMessages: snapshot.messages,
        initialRoundIndex: snapshot.roundIndex,
      ),
      compactThreshold: compactThreshold,
      contextTokens: contextTokens,
      outputFloor: outputFloor,
      summaryMaxChars: summaryMaxChars,
      toolResultPurgeProtectTokens: toolResultPurgeProtectTokens,
      toolResultPurgeMinBlockTokens: toolResultPurgeMinBlockTokens,
      toolResultPurgeMinReclaimTokens: toolResultPurgeMinReclaimTokens,
      contextSupplementProvider: contextSupplementProvider,
    );
    manager.summarizer = summarizer;
    manager._summary = snapshot.summary;
    manager._compactionCount = snapshot.compactionCount;
    return manager;
  }

  final AgentContextManager _inner;

  /// 触发压缩的输入 token 线（`min(80% 窗口, 400K)`）。
  final int compactThreshold;

  /// 模型上下文窗口大小，供上下文压缩策略和诊断使用。
  final int contextTokens;

  /// 单轮输出的最低保障空间。
  final int outputFloor;

  /// 摘要最大字符数（与提示词约束对齐）。
  final int summaryMaxChars;

  /// 清理旧工具结果时尾部保护预算（tokens）。
  final int toolResultPurgeProtectTokens;

  /// 单条工具结果达到该 token 估算值才参与清理。
  final int toolResultPurgeMinBlockTokens;

  /// 单次批量清理的最小回收 token 门槛。
  final int toolResultPurgeMinReclaimTokens;

  AgentSummarizer? summarizer;
  AgentContextSupplementProvider? contextSupplementProvider;

  String? _summary;
  List<AgentMessage> _contextSupplement = const [];
  int _compactionCount = 0;

  /// 上次压缩时的轮次，用于判断同轮无增量时跳过重复压缩。
  int _roundIndexAtLastCompaction = -1;

  /// 上次压缩时 retained 的消息数，供 UI / 持久化定位压缩发生位置。
  int _messageCountAtLastCompaction = 0;

  /// 该下标及之后生成的 assistant usage 才可作为有效 token 基线；
  /// 压缩或旧工具结果清理后会推进到新列表末尾，避免复用过期 usage。
  int _usageValidFromIndex = 0;

  /// 本 turn 内是否因失败退避。
  bool _suppressedThisTurn = false;

  /// 最近一次压缩结果，随 snapshot() 输出。
  CompactionOutcome? _lastCompactionOutcome;

  // ---- delegation ----

  @override
  void addMessages(List<AgentMessage> msgs) => _inner.addMessages(msgs);

  @override
  void setMessages(List<AgentMessage> msgs) => _inner.setMessages(msgs);

  /// 将对话历史与压缩状态整体回滚到 [snapshot] 拍摄时刻。
  ///
  /// 与 [setMessages] 不同，摘要、压缩计数与压缩统计一并恢复；
  /// 内部记账对齐到恢复后的列表，等价于「快照时的压缩刚刚完成」，
  /// 此后生成的 assistant usage 才会被当作有效 token 基线。
  /// roundIndex 由 Agent 自管、不属于快照语义，不在此回滚。
  void restoreSnapshot(AgentContextSnapshot snapshot) {
    _inner.setMessages(snapshot.messages);
    _summary = snapshot.summary;
    _compactionCount = snapshot.compactionCount;
    if (snapshot.compactionCount > 0) {
      _roundIndexAtLastCompaction = _inner.roundIndex;
      _messageCountAtLastCompaction = snapshot.messages.length;
      // 摘要后的清理提供了更精确的边界，后续回复的 usage 已基于占位内容。
      final purgeIndex = snapshot.messages.lastIndexWhere(
        (message) => message.purgedToolCallIds.isNotEmpty,
      );
      _usageValidFromIndex = purgeIndex < 0
          ? snapshot.messages.length
          : purgeIndex + 1;
    } else {
      _roundIndexAtLastCompaction = -1;
      _messageCountAtLastCompaction = 0;
      _usageValidFromIndex = 0;
    }
    final tokensBefore = snapshot.lastCompactionTokensBefore;
    final tokensAfter = snapshot.lastCompactionTokensAfter;
    _lastCompactionOutcome = tokensBefore != null && tokensAfter != null
        ? CompactionOutcome(
            // cutKind/overflowCount 不随快照持久化，此处仅回填 token 统计。
            cutKind: CompactionCutKind.turnBoundary,
            tokensBefore: tokensBefore,
            tokensAfterEstimate: tokensAfter,
            overflowCount: 0,
          )
        : null;
    _contextSupplement = const [];
  }

  @override
  List<AgentMessage> get messages => _inner.messages;

  @override
  void clearMessages() {
    _inner.clearMessages();
    _summary = null;
    _contextSupplement = const [];
    _compactionCount = 0;
    _roundIndexAtLastCompaction = -1;
    _messageCountAtLastCompaction = 0;
    _usageValidFromIndex = 0;
    _suppressedThisTurn = false;
    _lastCompactionOutcome = null;
  }

  @override
  int get roundIndex => _inner.roundIndex;

  @override
  set roundIndex(int v) => _inner.roundIndex = v;

  @override
  int get compactionCount => _compactionCount;

  /// 复位 turn 级状态（Agent 在 process 开始时调用）。
  void resetTurnState() {
    _suppressedThisTurn = false;
  }

  /// 读取本次压缩的结构化补充上下文。失败时保留旧缓存并向上抛错。
  Future<void> refreshContextSupplement() async {
    final provider = contextSupplementProvider;
    if (provider == null) {
      _contextSupplement = const [];
      return;
    }
    final next = await provider();
    _contextSupplement = List<AgentMessage>.unmodifiable(next);
  }

  /// 当前压缩已读取的补充上下文，供 summarizer 在模型返回后追加。
  List<AgentMessage> get contextSupplementMessages => _contextSupplement;

  // ---- build (pure, no compaction) ----

  @override
  Future<List<AgentMessage>> buildMessages() async {
    final msgs = await _inner.buildMessages();
    return [..._summaryMessages(), ...msgs];
  }

  List<AgentMessage> _summaryMessages() {
    if (_summary == null || _summary!.isEmpty) {
      return const [];
    }
    return <AgentMessage>[
      AgentMessage.user(
        id: 'ctx_summary',
        content: _summary!,
        type: AgentMessageType.compact_summary,
      ),
    ];
  }

  // ---- compaction ----

  /// 当前 token 估算值，供 Agent 判断是否需要压缩和诊断使用。
  int currentTokensEstimate({required int systemPromptTokens}) {
    return _estimateCurrentTokens(systemPromptTokens: systemPromptTokens);
  }

  /// 是否需要压缩。
  ///
  /// 优先使用上一轮真实 [AiUsage.inputTokens]（已含 system prompt 与 blocks），
  /// 无有效 usage 时退化为估算（覆盖全部 blocks + CJK 计权）。
  bool shouldCompact({required int systemPromptTokens}) {
    if (_suppressedThisTurn) return false;
    if (summarizer == null) return false;
    // 同轮仅在上下文未新增消息时跳过；压缩期间或重试前的追加指令仍需检查。
    if (_inner.roundIndex == _roundIndexAtLastCompaction &&
        _inner.messages.length == _messageCountAtLastCompaction) {
      return false;
    }

    final currentTokens = _estimateCurrentTokens(
      systemPromptTokens: systemPromptTokens,
    );
    return currentTokens > compactThreshold;
  }

  int _estimateCurrentTokens({required int systemPromptTokens}) {
    final msgs = _inner.messages;
    final derivedTokens = estimateAgentMessagesTokens(_summaryMessages());

    // 尝试取最近一条带 usage 的 assistant 消息（仅压缩或清理后生成的才有效）。
    for (var i = msgs.length - 1; i >= 0; i--) {
      final m = msgs[i];
      // 标记位于清理前最后一条消息上，其自身 usage 也已过期。
      if (m.purgedToolCallIds.isNotEmpty) {
        break;
      }
      if (m.role == AgentMessageRole.assistant &&
          m.usage != null &&
          m.usage!.inputTokens > 0) {
        // 只有压缩或清理后生成的 usage 才有效（避免用过期基线重复触发）。
        if (i >= _usageValidFromIndex) {
          // inputTokens 是生成当前 assistant 消息之前的请求输入；当前
          // assistant 及其后的工具结果都会进入下一次请求，需要一并估算。
          final messagesAddedSinceUsage = msgs.sublist(i);
          return m.usage!.inputTokens +
              estimateAgentMessagesTokens(messagesAddedSinceUsage);
        }
        break; // 找到的是压缩/清理前的 usage，不用它
      }
    }

    // 无有效 usage — 估算全部消息 + system prompt
    return estimateAgentMessagesTokens(msgs) +
        derivedTokens +
        systemPromptTokens;
  }

  /// 高水位批量清理旧工具结果正文，尝试免去一次有损 LLM 摘要压缩。
  ///
  /// 仅在即将触发全量压缩时调用，平时不改写历史前缀以保住 Prompt Cache。
  /// 保护条件：
  /// 1. 最后一条 assistant 及其后的 tool_result（当前尚未回应的步骤）绝不清理；
  /// 2. 尾部近期保护区（`min(toolResultPurgeProtectTokens, compactThreshold ~/ 4)`）
  ///    内的工具输出保留原文；
  /// 3. 只有回收量达到门槛且清理后估算 token 回落到 `<= compactThreshold` 时才提交；
  ///    否则保持原历史不变，让后续全量压缩仍能命中原前缀缓存并读取完整上下文。
  ToolResultPurgeOutcome purgeOldToolResults({int systemPromptTokens = 0}) {
    final msgs = _inner.messages;
    final tokensBefore = _estimateCurrentTokens(
      systemPromptTokens: systemPromptTokens,
    );
    if (msgs.isEmpty) {
      return ToolResultPurgeOutcome(
        purgedCount: 0,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensBefore,
      );
    }

    final protectBudget = min(
      toolResultPurgeProtectTokens,
      compactThreshold ~/ 4,
    );
    var protectStart = msgs.length;
    var protectedTokens = 0;
    for (var i = msgs.length - 1; i >= 0; i--) {
      final msgTokens = estimateAgentMessagesTokens([msgs[i]]);
      if (protectedTokens + msgTokens > protectBudget &&
          protectStart < msgs.length) {
        break;
      }
      protectedTokens += msgTokens;
      protectStart = i;
    }

    final lastAssistantIdx = _lastAssistantIndex(msgs);
    if (lastAssistantIdx >= 0 && protectStart > lastAssistantIdx) {
      protectStart = lastAssistantIdx;
    }

    if (protectStart <= 0) {
      return ToolResultPurgeOutcome(
        purgedCount: 0,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensBefore,
      );
    }

    final placeholderTokens = estimateTextTokens(purgedToolResultPlaceholder);
    final candidateMessages = List<AgentMessage>.of(msgs);
    final purgedToolCallIds = <String>{};
    var reclaimedTokens = 0;

    for (var i = 0; i < protectStart; i++) {
      final msg = msgs[i];
      if (msg.type != AgentMessageType.tool_result) {
        continue;
      }

      // 只清理能按调用 ID 回放的结果，保留无 ID 的历史原文。
      List<MessageBlock>? updatedBlocks;
      for (var j = 0; j < msg.blocks.length; j++) {
        final block = msg.blocks[j];
        if (block is! ToolResultBlock || block.toolCallId.isEmpty) {
          continue;
        }
        final blockTokens = estimateMessageBlockTokens(block);
        // 已清理的结果与占位等长，不会重复计入回收量。
        if (blockTokens < toolResultPurgeMinBlockTokens ||
            blockTokens <= placeholderTokens) {
          continue;
        }
        updatedBlocks ??= List.of(msg.blocks);
        updatedBlocks[j] = ToolResultBlock(
          toolCallId: block.toolCallId,
          toolName: block.toolName,
          isError: block.isError,
          payload: block.payload,
          content: const [TextBlock(purgedToolResultPlaceholder)],
        );
        purgedToolCallIds.add(block.toolCallId);
        reclaimedTokens += blockTokens - placeholderTokens;
      }
      if (updatedBlocks != null) {
        candidateMessages[i] = msg.copyWith(content: '', blocks: updatedBlocks);
      }
    }

    final minReclaim = min(
      toolResultPurgeMinReclaimTokens,
      max(1, (compactThreshold * 0.15).round()),
    );
    if (purgedToolCallIds.isEmpty || reclaimedTokens < minReclaim) {
      return ToolResultPurgeOutcome(
        purgedCount: 0,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensBefore,
      );
    }

    final summaryTokens = estimateAgentMessagesTokens(_summaryMessages());
    final contextTokensBefore =
        estimateAgentMessagesTokens(msgs) + summaryTokens;
    final contextTokensAfter =
        estimateAgentMessagesTokens(candidateMessages) + summaryTokens;
    final tokensAfterEstimate = max(
      contextTokensAfter,
      tokensBefore - contextTokensBefore + contextTokensAfter,
    );
    if (tokensAfterEstimate > compactThreshold) {
      return ToolResultPurgeOutcome(
        purgedCount: 0,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensBefore,
      );
    }

    // 子会话直接从 Agent 历史落库，独立 tool_result 会并入对应的 assistant。
    final anchor = candidateMessages.lastIndexWhere(
      (m) =>
          m.type == AgentMessageType.text && m.role != AgentMessageRole.system,
    );
    if (anchor >= 0) {
      final message = candidateMessages[anchor];
      candidateMessages[anchor] = message.copyWith(
        purgedToolCallIds: {...message.purgedToolCallIds, ...purgedToolCallIds},
      );
    }
    _inner.setMessages(candidateMessages);
    _usageValidFromIndex = candidateMessages.length;
    return ToolResultPurgeOutcome(
      purgedCount: purgedToolCallIds.length,
      purgedToolCallIds: Set.unmodifiable(purgedToolCallIds),
      tokensBefore: tokensBefore,
      tokensAfterEstimate: tokensAfterEstimate,
    );
  }

  bool get canCompactAfterRejection =>
      summarizer != null && _selectCutPoint(_inner.messages).$1 > 0;

  /// 执行压缩。
  ///
  /// 早期历史全量压进摘要（不保留已完成的历史轮次）；普通新回合保留末尾待回复
  /// 的 user 消息及紧邻的 1 条纯文本 assistant（≤8K tokens）；工具循环或续跑
  /// 中途触发则保住最后一条 assistant 及其后未消费的步骤，并以 restate 承接任务。
  /// 失败时异常向上抛由 Agent 处理（不静默吞掉）。
  ///
  /// [systemPromptTokens] 与 [shouldCompact] 传入的值一致，使 outcome 的前后
  /// token 数与触发判断同一口径（含 system prompt 与上次 usage 中的工具定义）。
  Future<CompactionOutcome> compact({
    bool afterRejection = false,
    String? taskText,
    AgentCancellationToken? cancellationToken,
    int systemPromptTokens = 0,
  }) async {
    void checkCancellation() {
      if (cancellationToken?.isCancellationRequested ?? false) {
        throw const _CompactionCancelledException();
      }
    }

    checkCancellation();
    final summarizer = this.summarizer;
    if (summarizer == null) {
      return CompactionOutcome(
        cutKind: CompactionCutKind.skipped,
        tokensBefore: 0,
        tokensAfterEstimate: 0,
        overflowCount: 0,
      );
    }

    final msgs = _inner.messages;
    final tokensBefore = _estimateCurrentTokens(
      systemPromptTokens: systemPromptTokens,
    );
    final contextTokensBefore =
        estimateAgentMessagesTokens(msgs) +
        estimateAgentMessagesTokens(_summaryMessages());

    // 选切点
    final cutResult = _selectCutPoint(msgs);
    final cutIdx = cutResult.$1;
    final cutKind = cutResult.$2;
    final needsRestate = cutResult.$3;

    // overflow 为空 — 无需压缩
    if (cutIdx <= 0) {
      return CompactionOutcome(
        cutKind: CompactionCutKind.skipped,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensBefore,
        overflowCount: 0,
      );
    }

    final overflow = msgs.sublist(0, cutIdx);
    var retained = msgs.sublist(cutIdx);

    try {
      // 先计算完整候选状态，全部验证通过后再一次性提交。
      _contextSupplement = const [];
      final rawSummary = await summarizer(
        // 已被服务端拒绝的完整请求不能原样交给摘要模型。仅总结将被替换的历史。
        messages: afterRejection ? overflow : msgs,
        previousSummary: _summary,
        cancellationToken: cancellationToken,
      );
      checkCancellation();
      await refreshContextSupplement();
      checkCancellation();
      final trimmedSummary = rawSummary.trim();
      final supplementText = _contextSupplementText();
      final narrativeSummary = _withoutGeneratedContext(
        trimmedSummary,
        supplementText,
      );
      if (narrativeSummary.isEmpty) {
        throw StateError('Context compaction returned an empty summary.');
      }
      final candidateNarrative = safeTruncate(
        narrativeSummary,
        summaryMaxChars,
      ).trim();
      if (candidateNarrative.isEmpty) {
        throw StateError('Context compaction produced an empty summary.');
      }
      final compressedUserMessages = _compressedUserMessagesText(overflow);
      final candidateSummary = [
        candidateNarrative,
        if (compressedUserMessages.isNotEmpty) compressedUserMessages,
        if (supplementText.isNotEmpty) supplementText,
      ].join('\n\n');
      final candidateCompactionCount = _compactionCount + 1;

      // intra-turn fallback 时在 retained 头部插入 restate。
      if (needsRestate && taskText != null && taskText.isNotEmpty) {
        final restateContent = safeTruncate(taskText, 4000);
        retained = [
          AgentMessage.user(
            id: 'ctx_restate_$candidateCompactionCount',
            content: '[用户当前指令原文] $restateContent',
          ),
          ...retained,
        ];
      }

      // 从触发基线中扣除消息部分的估算降幅，保留基线里的 system prompt 与工具定义。
      final contextTokensAfter =
          estimateAgentMessagesTokens(retained) +
          estimateTextTokens(candidateSummary);
      final tokensAfterEstimate = max(
        contextTokensAfter,
        tokensBefore - contextTokensBefore + contextTokensAfter,
      );
      final outcome = CompactionOutcome(
        cutKind: cutKind,
        tokensBefore: tokensBefore,
        tokensAfterEstimate: tokensAfterEstimate,
        overflowCount: overflow.length,
      );

      _summary = candidateSummary;
      _compactionCount = candidateCompactionCount;
      _inner.setMessages(retained);
      _roundIndexAtLastCompaction = _inner.roundIndex;
      _messageCountAtLastCompaction = retained.length;
      _usageValidFromIndex = retained.length;
      _lastCompactionOutcome = outcome;
      _contextSupplement = const [];
      return outcome;
    } catch (_) {
      _contextSupplement = const [];
      if (!(cancellationToken?.isCancellationRequested ?? false)) {
        _suppressedThisTurn = true;
      }
      rethrow;
    }
  }

  String _contextSupplementText() => _contextSupplement
      .map((message) => message.content.trim())
      .where((content) => content.isNotEmpty)
      .join('\n\n');

  String _compressedUserMessagesText(List<AgentMessage> overflow) {
    final selected = <AgentMessage>[];
    var remainingTokens = _compressedUserMessagesMaxTokens;
    for (var index = overflow.length - 1; index >= 0; index--) {
      final message = overflow[index];
      if (message.role != AgentMessageRole.user ||
          message.type != AgentMessageType.text ||
          message.id.startsWith('ctx_restate_')) {
        continue;
      }
      final trimmedContent = message.content.trim();
      if (trimmedContent.isEmpty ||
          trimmedContent.startsWith('<system-remind')) {
        continue;
      }
      final messageTokens = estimateTextTokens(message.content);
      if (messageTokens > remainingTokens) {
        break;
      }
      selected.add(message);
      remainingTokens -= messageTokens;
    }
    if (selected.isEmpty) {
      return '';
    }
    final lines = <String>[_compressedUserMessagesHeader];
    for (final message in selected.reversed) {
      final content = message.content.trim().replaceAll(
        RegExp(r'\r\n?|\n'),
        '\n  ',
      );
      lines.add('- $content');
    }
    return lines.join('\n');
  }

  String _withoutExpectedSupplement(String summary, String supplement) {
    if (supplement.isEmpty) {
      return summary.trim();
    }
    final suffix = '\n\n$supplement';
    if (!summary.endsWith(suffix)) {
      return summary.trim();
    }
    return summary.substring(0, summary.length - suffix.length).trim();
  }

  String _withoutGeneratedContext(String summary, String supplement) {
    final withoutSupplement = _withoutExpectedSupplement(summary, supplement);
    final marker = '$_compressedUserMessagesHeader\n';
    final markerIndex = withoutSupplement.startsWith(marker)
        ? 0
        : withoutSupplement.indexOf('\n\n$marker');
    if (markerIndex < 0) {
      return withoutSupplement;
    }
    return withoutSupplement.substring(0, markerIndex).trim();
  }

  /// 选切点：全量压缩已完成历史，只保留当前未消费步骤或新回合最小上下文。
  ///
  /// 1. 末尾为工具调用步骤（最后一条 assistant 后存在 tool_result）或末尾就是
  ///    assistant 本身：切在最后一条 assistant 处，保住未发给主模型的工具结果及
  ///    配对 tool_call（`intraTurn`，头部追加 restate）。
  /// 2. 末尾为截断续写 / thinking-only 续跑 / 自动续跑提醒（最后一条 assistant
  ///    后紧跟 `incomplete_continue` / `todo_continuation` / `auto_verify_` /
  ///    `loop_hint_`）：切在最后一条 assistant 处，保住刚写出的截断正文或思考
  ///    自述（`intraTurn`，头部追加 restate），不受 8K 上限截断。
  /// 3. 普通新用户回合（末尾为待回复的 user text 消息）：保留末尾连续待回复的
  ///    user 消息（超半数阈值时至少保留最后一条）；若紧邻其前是一条非空纯文本
  ///    assistant（不含 tool_call），且在 [maxRetainedLastAssistantTokens] 与
  ///    半数阈值预算内、前面仍有可压缩历史，则一并保留这 1 条。
  ///
  /// 返回 (cutIndex, cutKind, needsRestate)。
  (int, CompactionCutKind, bool) _selectCutPoint(List<AgentMessage> msgs) {
    if (msgs.isEmpty) {
      return (0, CompactionCutKind.skipped, false);
    }

    final lastAssistantIdx = _lastAssistantIndex(msgs);
    if (lastAssistantIdx >= 0) {
      final hasTrailingMessages = lastAssistantIdx < msgs.length - 1;
      final hasTrailingToolResult =
          hasTrailingMessages &&
          msgs
              .sublist(lastAssistantIdx + 1)
              .any((m) => m.type == AgentMessageType.tool_result);
      final isContinuationAfterAssistant =
          hasTrailingMessages &&
          _isContinuationRemind(msgs[lastAssistantIdx + 1]);

      if (!hasTrailingMessages ||
          hasTrailingToolResult ||
          isContinuationAfterAssistant) {
        if (lastAssistantIdx <= 0) {
          return (0, CompactionCutKind.skipped, false);
        }
        return (lastAssistantIdx, CompactionCutKind.intraTurn, true);
      }
    }

    final last = msgs.last;
    if (last.role == AgentMessageRole.user &&
        last.type == AgentMessageType.text) {
      if (msgs.length == 1) {
        return (0, CompactionCutKind.skipped, false);
      }

      var cutIdx = msgs.length - 1;
      var retainedTokens = estimateAgentMessagesTokens([last]);
      final trailingBudget = max(1, compactThreshold ~/ 2);
      while (cutIdx > 1) {
        final prev = msgs[cutIdx - 1];
        if (prev.role != AgentMessageRole.user ||
            prev.type != AgentMessageType.text) {
          break;
        }
        final prevTokens = estimateAgentMessagesTokens([prev]);
        if (retainedTokens + prevTokens > trailingBudget) {
          break;
        }
        cutIdx--;
        retainedTokens += prevTokens;
      }

      // 若紧邻待回复 user 段之前是一条非空纯文本 assistant（不含 tool_call），
      // 且大小在 8K 及半数阈值预算内、前面仍有可压缩历史，则一并保留。
      if (lastAssistantIdx > 0 && cutIdx == lastAssistantIdx + 1) {
        final prevAssistant = msgs[lastAssistantIdx];
        if (_isRetainablePlainTextAssistant(prevAssistant)) {
          final assistantTokens = estimateAgentMessagesTokens([prevAssistant]);
          if (assistantTokens <= maxRetainedLastAssistantTokens &&
              retainedTokens + assistantTokens <= trailingBudget) {
            cutIdx = lastAssistantIdx;
          }
        }
      }

      return (cutIdx, CompactionCutKind.turnBoundary, false);
    }

    return (msgs.length, CompactionCutKind.intraTurn, true);
  }

  static bool _isContinuationRemind(AgentMessage msg) {
    if (msg.role != AgentMessageRole.user ||
        msg.type != AgentMessageType.text) {
      return false;
    }
    if (msg.id.startsWith('auto_incomplete_continue_') ||
        msg.id.startsWith('auto_thinking_continue_') ||
        msg.id.startsWith('auto_verify_') ||
        msg.id.startsWith('loop_hint_')) {
      return true;
    }
    final trimmed = msg.content.trim();
    return trimmed.startsWith("<system-remind type='incomplete_continue'") ||
        trimmed.startsWith('<system-remind type="incomplete_continue"') ||
        trimmed.startsWith("<system-remind type='todo_continuation'") ||
        trimmed.startsWith('<system-remind type="todo_continuation"');
  }

  static bool _isRetainablePlainTextAssistant(AgentMessage msg) {
    if (msg.role != AgentMessageRole.assistant ||
        msg.type != AgentMessageType.text) {
      return false;
    }
    if (msg.blocks.any((b) => b is ToolCallBlock)) {
      return false;
    }
    if (msg.content.trim().isNotEmpty) {
      return true;
    }
    return msg.blocks.any((b) => b is TextBlock && b.text.trim().isNotEmpty);
  }

  @override
  AgentContextSnapshot snapshot() {
    final inner = _inner.snapshot();
    return inner.copyWith(
      compactionCount: _compactionCount,
      summary: _summary,
      lastCompactionTokensBefore: _lastCompactionOutcome?.tokensBefore,
      lastCompactionTokensAfter: _lastCompactionOutcome?.tokensAfterEstimate,
      lastCompactionMessageCount: _lastCompactionOutcome == null
          ? null
          : min(_messageCountAtLastCompaction, inner.messages.length),
    );
  }

  // ---- helpers ----

  static int _lastAssistantIndex(List<AgentMessage> msgs) {
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].role == AgentMessageRole.assistant) {
        return i;
      }
    }
    return -1;
  }
}

class _CompactionCancelledException implements Exception {
  const _CompactionCancelledException();
}
