// 职责: 在原工具组下展示待批准的审批卡与已处理运行的一行回执。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/tool_approval_card.dart
//   lib/shared/providers/session_access.dart
//   lib/shared/services/ai/tool_operations.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../models/ai_message_block.dart';
import '../../models/work_ref.dart';
import '../../providers/session_access.dart';
import '../../services/ai/session_queries.dart';
import '../../services/ai/tool_operations.dart';
import '../../theme/theme.dart';
import 'tool_approval_card.dart';

/// 图片生成卡替换了原工具卡，按 `img_<callId>` 找回调用身份。
const _imageBlockPrefix = 'img_';

// 审批内容在创建时冻结；回执只展示状态、目标和错误类型。
final _sameApprovals = ListEquality<SessionApproval>(
  EqualityBy((a) => (a.ref, a.resolving, a.saveFailed)),
);
final _sameReceipts = ListEquality<SessionOperation>(
  EqualityBy(
    (op) => (
      op.runId,
      op.kind,
      op.capability,
      op.target,
      op.status,
      op.result?['error_code'],
    ),
  ),
);

class ToolOperationActivity extends ConsumerWidget {
  const ToolOperationActivity({
    super.key,
    required this.target,
    required this.blocks,
  });
  final SessionRef target;
  final List<AiMessageBlock> blocks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = <String>{
      for (final block in blocks)
        if (block is AiToolCallBlock)
          block.callId
        else if (block is AiImageBlock &&
            block.id.startsWith(_imageBlockPrefix))
          block.id.substring(_imageBlockPrefix.length),
    };
    if (ids.isEmpty) {
      return const SizedBox.shrink();
    }

    // 只在本组展示内容发生变化时给 select 返回新的列表。
    var approvals = const <SessionApproval>[];
    var receiptsForGroup = const <SessionOperation>[];
    final (pending, live) = ref.watch(
      chatPanelRuntimeProvider(target).select((value) {
        final snapshot = value.value;
        final requests = [
          for (final a in snapshot?.approvals ?? const <SessionApproval>[])
            if (ids.contains(a.callId)) a,
        ];
        final operations = [
          for (final op in snapshot?.operations ?? const <SessionOperation>[])
            if (op.approvalRequested && ids.contains(op.callId)) op,
        ];
        if (!_sameApprovals.equals(approvals, requests)) {
          approvals = requests;
        }
        if (!_sameReceipts.equals(receiptsForGroup, operations)) {
          receiptsForGroup = operations;
        }
        return (approvals, receiptsForGroup);
      }),
    );
    final records = <String, SessionOperation>{};
    for (final block in blocks) {
      if (block is! AiToolCallBlock) {
        continue;
      }
      final operations = block.metadata?['operations'] as List?;
      if (operations == null || operations.isEmpty) {
        continue;
      }
      for (final snapshot in operations) {
        final record = ToolOperationRecord.fromJson(
          Map<String, dynamic>.from(snapshot as Map),
        );
        records[record.runId] = describeSessionOperation(record);
      }
    }
    for (final record in live) {
      records[record.runId] = record;
    }
    final waiting = {for (final request in pending) request.approvalId};
    // 待批准的运行由审批卡代表；只有真正弹过审批的运行才出回执。
    final receipts = [
      for (final record in records.values)
        if (record.approvalRequested && !waiting.contains(record.runId))
          _receipt(context, record),
    ];
    if (receipts.isEmpty && pending.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (receipts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: receipts,
            ),
          ),
        for (final request in pending)
          ToolApprovalCard(key: ValueKey(request.ref), request: request),
      ],
    );
  }

  Widget _receipt(BuildContext context, SessionOperation record) {
    final view = describeToolOperation(context, (
      capability: record.capability,
      kind: record.kind,
      target: record.target,
      status: record.status.name,
      result: record.result,
    ));
    return ToolOperationReceipt(
      key: ValueKey(record.runId),
      capability: record.capability,
      title: view.title,
      target: view.target,
      state: view.state,
      stateIcon: view.icon,
      stateColor: view.color,
    );
  }
}
