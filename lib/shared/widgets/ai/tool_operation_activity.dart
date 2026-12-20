// 职责: 在原工具组下展示待批准的审批卡与已处理运行的一行回执。
// 关联文件:
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/tool_approval_card.dart
//   lib/shared/providers/tool_permissions.dart
//   lib/shared/services/ai/tool_operations.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../models/ai_message_block.dart';
import '../../providers/tool_operations.dart';
import '../../providers/tool_permissions.dart';
import '../../services/ai/tool_operations.dart';
import '../../theme/theme.dart';
import 'tool_approval_card.dart';

/// 图片生成卡替换了原工具卡，按 `img_<callId>` 找回调用身份。
const _imageBlockPrefix = 'img_';

class ToolOperationActivity extends HookConsumerWidget {
  const ToolOperationActivity({
    super.key,
    required this.sessionId,
    required this.blocks,
  });
  final String sessionId;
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
    final idsRef = useRef(ids);
    idsRef.value = ids;
    final hasIds = ids.isNotEmpty;
    final revision = useState(0);
    final registry = ref.watch(toolOperationRegistryProvider);

    // 复用单条 stream 订阅：避免 build 中每次 `.where(...)` 构造新 Stream 导致
    // StreamBuilder 在父级 rebuild 时反复退订和重订阅。
    useEffect(() {
      if (!hasIds) {
        return null;
      }
      final subscription = registry.changes.listen((record) {
        if (record.ownerSessionId == sessionId &&
            idsRef.value.contains(record.displayCallId ?? record.callId)) {
          revision.value++;
        }
      });
      return subscription.cancel;
    }, [registry, sessionId, hasIds]);

    if (!hasIds) {
      return const SizedBox.shrink();
    }
    // 读取 revision 建立响应式依赖（仅在匹配到本组工具调用的操作变更时重建）。
    revision.value;

    final pending =
        (ref.watch(pendingToolApprovalsProvider(sessionId)).value ?? const [])
            .where(
              (request) =>
                  ids.contains(request.displayCallId ?? request.callId),
            )
            .toList(growable: false);

    final records = <String, ToolOperationRecord>{};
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
        records[record.runId] = record;
      }
    }
    for (final record in registry.records.values) {
      if (record.ownerSessionId == sessionId &&
          ids.contains(record.displayCallId ?? record.callId)) {
        records[record.runId] = record;
      }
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
          ToolApprovalCard(key: ValueKey(request), request: request),
      ],
    );
  }

  Widget _receipt(BuildContext context, ToolOperationRecord record) {
    final view = describeToolOperation(context, (
      capability: record.capability,
      kind: record.kind,
      target: record.targetLabel ?? record.targetPath,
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
