// 职责: 按作品来源装配聊天工具运行、子会话详情和诊断数据的访问入口。
// 关联文件:
//   lib/shared/services/ai/session_tools.dart
//   lib/shared/providers/spawn_agent_run_providers.dart
//   lib/shared/widgets/ai/chat/background_agents.dart
//   lib/shared/widgets/ai/tools/spawn_agent_activity_line.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../agent/agent_run_state.dart';
import '../models/work_ref.dart';
import '../services/ai/session_tools.dart';
import '../services/remote_access/tools.dart';
import 'remote_access_providers.dart';
import 'spawn_agent_run_providers.dart';

final sessionToolsProvider = Provider.autoDispose.family<SessionTools, WorkRef>(
  (ref, work) {
    if (work.source != localSource) {
      return RemoteSessionTools(
        ref.container,
        work,
        ref.watch(remoteClientProvider(work.source)),
      );
    }
    return LocalSessionTools(ref.container, work);
  },
);

final sessionBackgroundRunsProvider = Provider.autoDispose
    .family<List<SessionBackgroundRun>, SessionRef>((ref, target) {
      final tools = ref.watch(sessionToolsProvider(target.work));
      return ref.watch(tools.runs(target.sessionId));
    });

/// 无作品的独立工具展示沿用本机实时记录。只读回放不订阅实时记录。
final sessionActiveRunProvider = Provider.autoDispose
    .family<AgentRunState?, ({WorkRef? work, String callId})>((ref, key) {
      final work = key.work;
      if (work == null) {
        return ref.watch(spawnAgentActiveRunProvider(key.callId));
      }
      return ref.watch(
        ref.watch(sessionToolsProvider(work)).activeRun(key.callId),
      );
    });
