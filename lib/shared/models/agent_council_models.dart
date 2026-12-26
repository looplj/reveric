// 职责: Agent Council 多智能体讨论的数据模型 — 定义参与者、讨论轮次、消息与总结。
// 关联文件:
//   lib/shared/services/ai/agent_council_orchestrator.dart
//   lib/shared/providers/agent_council_providers.dart
//   lib/shared/services/ai/council_session_codec.dart
//   lib/shared/models/ai_run_failure.dart

import 'package:json_annotation/json_annotation.dart';

import 'ai_run_failure.dart';

part 'agent_council_models.g.dart';

enum CouncilPhase { idle, discussing, summarizing, completed, cancelled, error }

/// 作者本人插话时 [CouncilMessage.participantId] 的取值。
const councilUserParticipantId = '__user__';

enum CouncilParticipantRole {
  moderator,
  plot_architect,
  character_analyst,
  world_builder,
  pacing_expert,
  conflict_designer,
  theme_guardian,
  custom,
}

@JsonSerializable(fieldRename: FieldRename.snake)
class CouncilParticipant {
  final String id;
  final String name;
  final String nameKey;
  final String description;
  final String descKey;
  final String prompt;
  final String promptKey;
  final CouncilParticipantRole role;
  final String? avatarEmoji;
  final String? avatarPath;
  final String? colorHex;
  final String? modelOptionId;

  const CouncilParticipant({
    required this.id,
    required this.name,
    this.nameKey = '',
    required this.description,
    this.descKey = '',
    required this.prompt,
    this.promptKey = '',
    this.role = CouncilParticipantRole.custom,
    this.avatarEmoji,
    this.avatarPath,
    this.colorHex,
    this.modelOptionId,
  });

  factory CouncilParticipant.fromJson(Map<String, dynamic> json) =>
      _$CouncilParticipantFromJson(json);

  Map<String, dynamic> toJson() => _$CouncilParticipantToJson(this);

  CouncilParticipant copyWith({
    String? id,
    String? name,
    String? nameKey,
    String? description,
    String? descKey,
    String? prompt,
    String? promptKey,
    CouncilParticipantRole? role,
    String? avatarEmoji,
    String? avatarPath,
    String? colorHex,
    String? modelOptionId,
    bool clearModelOptionId = false,
  }) {
    return CouncilParticipant(
      id: id ?? this.id,
      name: name ?? this.name,
      nameKey: nameKey ?? this.nameKey,
      description: description ?? this.description,
      descKey: descKey ?? this.descKey,
      prompt: prompt ?? this.prompt,
      promptKey: promptKey ?? this.promptKey,
      role: role ?? this.role,
      avatarEmoji: avatarEmoji ?? this.avatarEmoji,
      avatarPath: avatarPath ?? this.avatarPath,
      colorHex: colorHex ?? this.colorHex,
      modelOptionId: clearModelOptionId
          ? null
          : modelOptionId ?? this.modelOptionId,
    );
  }

  String resolveName(String Function(String) t) {
    if (nameKey.isNotEmpty) {
      final translated = t(nameKey);
      if (translated != nameKey) return translated;
    }
    return name;
  }

  String resolveDescription(String Function(String) t) {
    if (descKey.isNotEmpty) {
      final translated = t(descKey);
      if (translated != descKey) return translated;
    }
    return description;
  }

  String resolvePrompt(String Function(String) t) {
    if (promptKey.isNotEmpty) {
      final translated = t(promptKey);
      if (translated != promptKey) return translated;
    }
    return prompt;
  }
}

@JsonSerializable(fieldRename: FieldRename.snake)
class CouncilMessage {
  final String id;
  final String participantId;
  final String participantName;
  final String content;
  final DateTime timestamp;
  final int round;

  /// 发言最后点名请其回应的成员 id；没有点名为 null。
  final String? addresseeId;

  const CouncilMessage({
    required this.id,
    required this.participantId,
    required this.participantName,
    required this.content,
    required this.timestamp,
    required this.round,
    this.addresseeId,
  });

  bool get isUser => participantId == councilUserParticipantId;

  factory CouncilMessage.fromJson(Map<String, dynamic> json) =>
      _$CouncilMessageFromJson(json);

  Map<String, dynamic> toJson() => _$CouncilMessageToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class CouncilRound {
  final int roundNumber;
  final List<CouncilMessage> messages;
  final bool isComplete;

  const CouncilRound({
    required this.roundNumber,
    required this.messages,
    this.isComplete = false,
  });

  factory CouncilRound.fromJson(Map<String, dynamic> json) =>
      _$CouncilRoundFromJson(json);

  Map<String, dynamic> toJson() => _$CouncilRoundToJson(this);

  CouncilRound copyWith({
    int? roundNumber,
    List<CouncilMessage>? messages,
    bool? isComplete,
  }) {
    return CouncilRound(
      roundNumber: roundNumber ?? this.roundNumber,
      messages: messages ?? this.messages,
      isComplete: isComplete ?? this.isComplete,
    );
  }
}

@JsonSerializable(fieldRename: FieldRename.snake)
class CouncilSummary {
  final String content;
  final DateTime timestamp;
  @JsonKey(defaultValue: 0)
  final int coveredThroughRound;

  /// 生成总结时的最后一条发言；之后再有发言即视为过期。尚无发言时为 null。
  final String? coveredThroughMessageId;

  /// 以下三项从 [content] 的固定小节解析而来，供交接到 chat 使用；展示只用 [content]。
  final List<String> keyPoints;
  final List<String> actionItems;
  final List<String> openQuestions;

  const CouncilSummary({
    required this.content,
    required this.timestamp,
    required this.coveredThroughRound,
    this.coveredThroughMessageId,
    this.keyPoints = const [],
    this.actionItems = const [],
    this.openQuestions = const [],
  });

  factory CouncilSummary.fromJson(Map<String, dynamic> json) =>
      _$CouncilSummaryFromJson(json);

  Map<String, dynamic> toJson() => _$CouncilSummaryToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class AgentCouncilSession {
  final String id;
  final String title;
  final String novelId;
  final String topic;
  final List<CouncilParticipant> participants;
  final List<CouncilRound> rounds;
  final CouncilSummary? summary;
  final CouncilPhase phase;
  final AiRunFailure? failure;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AgentCouncilSession({
    required this.id,
    required this.novelId,
    required this.topic,
    required this.participants,
    this.title = '',
    this.rounds = const [],
    this.summary,
    this.phase = CouncilPhase.idle,
    this.failure,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AgentCouncilSession.fromJson(Map<String, dynamic> json) =>
      _$AgentCouncilSessionFromJson(json);

  Map<String, dynamic> toJson() => _$AgentCouncilSessionToJson(this);

  AgentCouncilSession copyWith({
    String? id,
    String? title,
    String? novelId,
    String? topic,
    List<CouncilParticipant>? participants,
    List<CouncilRound>? rounds,
    CouncilSummary? summary,
    bool clearSummary = false,
    CouncilPhase? phase,
    AiRunFailure? failure,
    bool clearFailure = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return AgentCouncilSession(
      id: id ?? this.id,
      title: title ?? this.title,
      novelId: novelId ?? this.novelId,
      topic: topic ?? this.topic,
      participants: participants ?? this.participants,
      rounds: rounds ?? this.rounds,
      summary: clearSummary ? null : summary ?? this.summary,
      phase: phase ?? this.phase,
      failure: clearFailure ? null : failure ?? this.failure,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  int get currentRoundNumber => rounds.isEmpty ? 0 : rounds.last.roundNumber;

  int get nextDiscussionRoundNumber {
    if (rounds.isEmpty) {
      return 1;
    }
    final lastRound = rounds.last;
    return lastRound.isComplete
        ? lastRound.roundNumber + 1
        : lastRound.roundNumber;
  }

  String? get lastMessageId =>
      rounds.reversed.expand((r) => r.messages.reversed).firstOrNull?.id;

  bool get hasOutdatedSummary {
    final currentSummary = summary;
    if (currentSummary == null) return false;
    final coveredId = currentSummary.coveredThroughMessageId;
    // 点名单人发言追加在最后一轮里，轮次不变，只能按消息判断。
    return lastMessageId != coveredId;
  }

  bool get canUpdateSummary {
    return rounds.isNotEmpty &&
        rounds.last.isComplete &&
        (summary == null || hasOutdatedSummary);
  }

  bool get isActive =>
      phase == CouncilPhase.discussing || phase == CouncilPhase.summarizing;
}

class AgentCouncilConfig {
  final int maxRounds;
  final bool autoSummarize;

  const AgentCouncilConfig({this.maxRounds = 3, this.autoSummarize = true});
}
