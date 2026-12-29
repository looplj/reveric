// 职责: 在会话网络边界转换输入、回执、运行状态和可展示的消息块。
// 关联文件:
//   lib/shared/services/remote_access/session.dart
//   lib/shared/services/ai/session_input.dart
//   lib/shared/services/ai/session_queries.dart
//   lib/shared/services/remote_access/media.dart

import 'dart:typed_data';

import '../../heuristic/chat_next_action.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ai_session_mode.dart';
import '../../models/ask_user_models.dart';
import '../../models/novel_workspace.dart';
import '../../models/queued_chat_message.dart';
import '../../models/todo.dart';
import '../../models/tool_permission.dart';
import '../../models/work_ref.dart';
import '../ai/chat_attachments.dart';
import '../ai/session_commands.dart';
import '../ai/session_queries.dart';
import '../ai/tool_operations.dart';
import 'rpc.dart';

Params sessionArgs(SessionRef target) => {
  'workId': target.work.workId,
  'sessionId': target.sessionId,
};
SessionRef localSession(Params a) =>
    (work: localWorkRef(a['workId']), sessionId: a['sessionId'] as String);

Params encodeWorkspace(ChatPanelWorkspace w) => {
  'section': w.section?.name,
  'chapterId': w.chapterId,
  'chapterTitle': w.chapterTitle,
  'seasonId': w.seasonId,
  'episodeId': w.episodeId,
  'multiple': w.hasMultipleSeasons,
  'embedded': w.embedded,
};

ChatPanelWorkspace decodeWorkspace(Params w) => (
  section: w['section'] == null
      ? null
      : NovelWorkspaceSection.values.byName(w['section']),
  chapterId: w['chapterId'],
  chapterTitle: w['chapterTitle'],
  seasonId: w['seasonId'],
  episodeId: w['episodeId'],
  hasMultipleSeasons: w['multiple'],
  embedded: w['embedded'],
);

Params? _model(PendingChatModelSelection? m) => m == null
    ? null
    : {'provider': m.providerId, 'model': m.model, 'effort': m.reasoningEffort};
PendingChatModelSelection? _decodeModel(Params? m) => m == null
    ? null
    : PendingChatModelSelection(
        providerId: m['provider'],
        model: m['model'],
        reasoningEffort: m['effort'],
      );

Params _reference(AiContextReference r) => {
  'section': r.section.name,
  'kind': r.kind.name,
  'id': r.itemId,
  'label': r.label,
  'path': r.path,
  'content': r.content,
};
List<AiContextReference> _references(List values) => [
  for (final r in values.cast<Params>())
    AiContextReference(
      section: NovelWorkspaceSection.values.byName(r['section']),
      kind: AiContextReferenceKind.values.byName(r['kind']),
      itemId: r['id'],
      label: r['label'],
      path: r['path'],
      content: r['content'],
    ),
];

Params encodeInput(SessionInput input) => {
  'origin': input.originId,
  'text': input.draft.text,
  'workspace': encodeWorkspace(input.workspace),
  'model': _model(input.model),
  'references': input.references.map(_reference).toList(),
  'files': [
    for (final e in input.draft.attachments.entries)
      {'token': e.key, 'name': e.value.name, 'number': e.value.imageNumber},
  ],
  if (input.handoff case final h?)
    'handoff': {
      'label': h.label,
      'content': h.content,
      'auto': h.autoSend,
      'initial': h.initialText,
      'session': h.sourceSessionId,
      'mode': h.sourceMode?.name,
      'provider': h.providerId,
      'model': h.model,
      'effort': h.reasoningEffort,
      'references': h.references.map(_reference).toList(),
    },
};

Future<SessionInput> decodeInput(Params a) {
  final h = a['handoff'] as Params?;
  final bytes = a['attachments'] as List<Uint8List>? ?? const [];
  final files = (a['files'] as List).cast<Params>();
  return SessionInput.freeze(
    originId: a['origin'],
    workspace: decodeWorkspace(a['workspace']),
    model: _decodeModel(a['model']),
    draft: ChatDraft(a['text'], {
      for (final (i, f) in files.indexed)
        f['token'] as String: ChatDraftAttachment(
          NamedChatFile.data(bytes[i], name: f['name']),
          imageNumber: f['number'],
        ),
    }),
    references: _references(a['references']),
    handoff: h == null
        ? null
        : PendingChatHandoff(
            label: h['label'],
            content: h['content'],
            autoSend: h['auto'],
            initialText: h['initial'],
            sourceSessionId: h['session'],
            sourceMode: h['mode'] == null
                ? null
                : AiSessionMode.values.byName(h['mode']),
            providerId: h['provider'],
            model: h['model'],
            reasoningEffort: h['effort'],
            references: _references(h['references']),
          ),
  );
}

Params encodeReceipt(SubmitOutcome value) => switch (value) {
  SubmitStarted(:final turnId, :final sessionId) => {
    'started': turnId,
    'sessionId': sessionId,
  },
  SubmitQueued(:final inputId) => {'queued': inputId},
  SubmitQueueFull() => {'full': true},
  SubmitRejected(:final code, :final sessionId) => {
    'rejected': code,
    'sessionId': sessionId,
  },
};

SubmitOutcome decodeReceipt(Object? data) => switch (data) {
  {'started': String id, 'sessionId': String session} => SubmitStarted(
    id,
    sessionId: session,
  ),
  {'queued': String id} => SubmitQueued(id),
  {'full': true} => const SubmitQueueFull(),
  {'rejected': String code, 'sessionId': String? session} => SubmitRejected(
    code,
    sessionId: session,
  ),
  _ => throw const FormatException('Invalid submit receipt'),
};

// 图片只携带块标识。文件、本地路径、内嵌字节留在桌面，按需通过二进制帧读取。
List<Params> encodeBlocks(List<AiMessageBlock> blocks) => [
  for (final b in blocks)
    switch (b) {
      AiAttachmentBlock() => b.withPath(b.id).toJson(),
      AiImageBlock() =>
        b.toJson()
          ..['image_base64'] = null
          ..['local_file_path'] =
              b.localFilePath != null || b.imageBase64 != null ? b.id : null,
      AiThinkingBlock() =>
        b.toJson()
          ..remove('signature')
          ..remove('encryptedContents'),
      AiToolCallBlock() => b.toJson()..remove('thought_signature'),
      _ => b.toJson(),
    },
];

Params encodeMessage(AiMessage message) =>
    message.copyWith(blocks: const []).toJson()
      ..['blocks'] = encodeBlocks(message.blocks);

List<AiMessageBlock> decodeBlocks(List blocks) =>
    blocks.cast<Params>().map(AiMessageBlock.fromJson).toList();

Params? encodeQueue(SessionQueuedInput? value) => value == null
    ? null
    : {
        'id': value.inputId,
        'origin': value.originId,
        'model': _model(value.model),
        'text': value.text,
        'blocks': encodeBlocks(value.blocks),
        'next': value.sendOnNextTurn,
      };

SessionQueuedInput? decodeQueue(Object? data) {
  if (data == null) {
    return null;
  }
  final v = data as Params;
  return SessionQueuedInput.fromMessage(
    QueuedChatMessage(
      inputId: v['id'],
      originId: v['origin'],
      modelSelection: _decodeModel(v['model']),
      text: v['text'],
      blocks: decodeBlocks(v['blocks']),
      sendOnNextTurn: v['next'],
      agentText: v['text'],
      references: const [],
    ),
  );
}

Params questionArgs(SessionQuestionRef q) => {
  'runId': q.runId,
  'instanceId': q.instanceId,
  'callId': q.callId,
};
SessionQuestionRef questionRef(SessionRef target, Params q) => (
  session: target,
  runId: q['runId'],
  instanceId: q['instanceId'],
  callId: q['callId'],
);

Params encodeRuntime(SessionRuntimeSnapshot state) => {
  'phase': state.phase.name,
  'queued': encodeQueue(state.queued),
  'preparing': state.isPreparingQueuedMessage,
  'mutating': state.isSessionMutationInFlight,
  'active': state.activeToolExecutions,
  'todos': state.todos.map((v) => v.toJson()).toList(),
  if (state.nextActions case final actions?)
    'nextActions': {
      'requestId': actions.requestId,
      'prompt': ?actions.prompt,
      'buttons': actions.buttons.map(serializeChatNextAction).toList(),
    },
  'approvals': [
    for (final a in state.approvals)
      {
        'id': a.approvalId,
        'callId': a.callId,
        'action': a.action,
        'tool': a.toolName,
        'path': a.targetPath,
        'label': a.targetLabel,
        'args': a.arguments,
        'resolving': a.resolving,
        'saveFailed': a.saveFailed,
        'work': a.permissionContext.workId,
        'session': a.permissionContext.sessionId,
        'episode': a.permissionContext.episodeId,
      },
  ],
  'questions': [
    for (final q in state.questions)
      {
        ...questionArgs(q.ref),
        'block': q.blockId,
        'started': q.startedAt.millisecondsSinceEpoch,
        'items': q.questions.map((v) => v.toJson()).toList(),
      },
  ],
  'operations': [
    for (final o in state.operations)
      {
        'runId': o.runId,
        'callId': o.callId,
        'kind': o.kind,
        'target': o.target,
        'capability': o.capability,
        'status': o.status.name,
        'approval': o.approvalRequested,
        'result': o.result,
      },
  ],
};

// 旧执行端没有该字段。只解码展示数据，设备上的采纳状态不随快照传输。
SessionNextActions? _decodeNextActions(Object? raw) {
  if (raw is Params && raw['requestId'] is int && raw['buttons'] is List) {
    final buttons = raw['buttons'] as List;
    return SessionNextActions(
      requestId: raw['requestId'] as int,
      prompt: raw['prompt'] as String?,
      buttons: List.unmodifiable([
        for (final button in buttons.whereType<Params>())
          ?deserializeChatNextAction(button),
      ]),
    );
  }
  return null;
}

SessionRuntimeSnapshot decodeRuntime(SessionRef target, Params v) =>
    SessionRuntimeSnapshot(
      phase: SessionPhase.values.byName(v['phase']),
      nextActions: _decodeNextActions(v['nextActions']),
      queued: decodeQueue(v['queued']),
      isPreparingQueuedMessage: v['preparing'],
      isSessionMutationInFlight: v['mutating'],
      activeToolExecutions: v['active'],
      todos: (v['todos'] as List).cast<Params>().map(Todo.fromJson).toList(),
      approvals: [
        for (final a in (v['approvals'] as List).cast<Params>())
          SessionApproval(
            ref: (session: target, approvalId: a['id'] as String),
            callId: a['callId'],
            action: a['action'],
            toolName: a['tool'],
            targetPath: a['path'],
            targetLabel: a['label'],
            arguments: a['args'],
            resolving: a['resolving'],
            saveFailed: a['saveFailed'],
            permissionContext: ToolPermissionContext(
              workId: a['work'],
              sessionId: a['session'],
              episodeId: a['episode'],
            ),
          ),
      ],
      questions: [
        for (final q in (v['questions'] as List).cast<Params>())
          (
            ref: questionRef(target, q),
            blockId: q['block'] as String,
            startedAt: DateTime.fromMillisecondsSinceEpoch(q['started']),
            questions: (q['items'] as List)
                .cast<Params>()
                .map(AskUserQuestion.fromJson)
                .toList(),
          ),
      ],
      operations: [
        for (final o in (v['operations'] as List).cast<Params>())
          (
            runId: o['runId'] as String,
            callId: o['callId'] as String,
            kind: o['kind'] as String,
            target: o['target'] as String,
            capability: o['capability'] as String?,
            status: ToolOperationStatus.values.byName(o['status']),
            approvalRequested: o['approval'] as bool,
            result: o['result'] as Params?,
          ),
      ],
    );
