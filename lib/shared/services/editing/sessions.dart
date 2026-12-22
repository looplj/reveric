// 职责: 为界面与 Agent 复用剪辑会话，并有界保留进程内撤销历史。
// 关联文件:
//   lib/shared/services/editing/session.dart
//   lib/shared/providers/editing.dart
import '../../models/work_ref.dart';
import 'service.dart';
import 'session.dart';

class EditingSessions {
  final _sessions = <EditingRef, EditingSession>{};
  EditingSession get(EditingProjects projects, String id) {
    final key = (work: projects.work, editingId: id);
    final previous = _sessions.remove(key);
    previous?.attach(projects);
    final session = previous ?? EditingSession(projects, id);
    _sessions[key] = session;
    prune(except: session);
    return session;
  }

  void prune({EditingSession? except}) {
    for (final entry in _sessions.entries.toList()) {
      if (_sessions.length <= 32) {
        break;
      }
      if (entry.value != except && entry.value.evictable) {
        _sessions.remove(entry.key);
        entry.value.dispose();
      }
    }
  }

  void dispose() {
    for (final session in _sessions.values) {
      session.dispose();
    }
    _sessions.clear();
  }
}
