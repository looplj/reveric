// 职责: 持有一次剪辑会话的撤销历史、串行自动保存和失败后保留的内存修改。
// 关联文件:
//   lib/shared/services/editing/commands.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/widgets/editing/region.dart
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../database/novel_content_database.dart' show VideoEditingRow;
import '../../models/editing/document.dart';
import '../../models/optional.dart';
import 'service.dart';
import 'compose_sources.dart';
import '../production/ffmpeg_runner.dart';

class EditingSession extends ChangeNotifier {
  EditingSession(this._projects, this.editingId, {this.readOnly = false});
  EditingProjects _projects;
  EditingProjects get projects => _projects;

  /// 作品重新打开时，沿用撤销历史，但使用当前入口的内容库租约。
  void attach(EditingProjects projects) {
    if (_projects.work != projects.work) {
      throw StateError('editing.work_mismatch');
    }
    if (_idle) {
      _projects = projects;
    }
  }

  final String editingId;
  final bool readOnly;
  String title = '';
  EditingDocument? document;
  EditingDocument? _saved;
  String _savedTitle = '';
  Future<void>? _loading;
  bool commandBusy = false;
  int _leases = 0;
  void Function() retain() {
    _leases++;
    var released = false;
    return () {
      if (!released) {
        released = true;
        _leases--;
      }
    };
  }

  bool get _idle =>
      _leases == 0 &&
      !hasListeners &&
      _pending == null &&
      !commandBusy &&
      _loading == null;
  bool get evictable => _idle && !dirty;
  Future<void> ensureLoaded() => document != null ? Future.value() : load();

  /// 仅在入口打开时校准保存版本。同版本保留历史，迟到的读取不能覆盖本机草稿。
  Future<void> load([VideoEditingRow? snapshot]) =>
      _loading ??= _open(snapshot).whenComplete(() => _loading = null);

  Future<void> _open(VideoEditingRow? snapshot) async {
    final row = snapshot ?? await projects.read(editingId);
    if (row.id != editingId) {
      throw StateError('editing.project_mismatch');
    }
    if (document != null &&
        (dirty || commandBusy || row.revision <= revision)) {
      return;
    }
    await _load(row);
  }

  int revision = 0;
  String? selectedId;
  Object? error;
  EditingSourceProblem? _sourceProblem;
  EditingSourceProblem? get sourceProblem {
    final problem = _sourceProblem;
    if (problem == null || problem.ids.isNotEmpty) {
      return problem;
    }
    return document!.scripts.any(
          (entry) =>
              problem.scripts.contains((entry.$1.composeId, entry.$1.revision)),
        )
        ? problem
        : null;
  }

  final _sourceToken = MediaCancellation();
  bool saving = false;
  bool _disposed = false;
  Future<void>? _pending;
  final _past = <(EditingDocument, String)>[];
  final _future = <(EditingDocument, String)>[];
  bool get dirty =>
      !readOnly && (!identical(document, _saved) || title != _savedTitle);
  bool get canUndo => !readOnly && _past.isNotEmpty;
  bool get canRedo => !readOnly && _future.isNotEmpty;
  EditingClip? get selected =>
      document?.clips.where((c) => c.id == selectedId).firstOrNull;
  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _load(VideoEditingRow row) async {
    _past.clear();
    _future.clear();
    selectedId = null;
    title = _savedTitle = row.title;
    document = _saved = row.document;
    revision = row.revision;
    error = null;
    _sourceProblem = null;
    try {
      await projects.verify(row.document, _sourceToken);
    } on EditingSourceProblem catch (problem) {
      _sourceProblem = problem;
    }
    _notify();
  }

  void select(String? id) {
    selectedId = id;
    _notify();
  }

  void commit(EditingDocument next) {
    if (readOnly) {
      throw StateError('Editing session is read-only');
    }
    if (commandBusy) {
      throw const EditingConflict();
    }
    next.validate();
    if (document != null) {
      _past.add((document!, title));
    }
    if (_past.length > 100) {
      _past.removeAt(0);
    }
    _future.clear();
    if (_sourceProblem case final problem? when problem.ids.isNotEmpty) {
      final remaining = problem.ids.where((id) {
        final old = document?.clips.where((c) => c.id == id).firstOrNull;
        final replacement = next.clips.where((c) => c.id == id).firstOrNull;
        return old != null &&
            replacement != null &&
            mapEquals(
              old.media?.source.toJson(),
              replacement.media?.source.toJson(),
            ) &&
            old.media?.sourceInUs == replacement.media?.sourceInUs &&
            old.media?.speed == replacement.media?.speed &&
            old.durationFrames == replacement.durationFrames;
      }).toList();
      _sourceProblem = remaining.isEmpty && problem.scripts.isEmpty
          ? null
          : EditingSourceProblem(remaining, scripts: problem.scripts);
    }
    document = next;
    _notify();
    if (error == null) {
      unawaited(flush().catchError((Object _) {}));
    }
  }

  void undo() {
    if (readOnly) {
      return;
    }
    if (commandBusy) {
      throw const EditingConflict();
    }
    if (!canUndo) {
      return;
    }
    _future.add((document!, title));
    final previous = _past.removeLast();
    document = previous.$1;
    title = previous.$2;
    _notify();
    if (error == null) {
      unawaited(flush().catchError((Object _) {}));
    }
  }

  void redo() {
    if (readOnly) {
      return;
    }
    if (commandBusy) {
      throw const EditingConflict();
    }
    if (!canRedo) {
      return;
    }
    _past.add((document!, title));
    final next = _future.removeLast();
    document = next.$1;
    title = next.$2;
    _notify();
    if (error == null) {
      unawaited(flush().catchError((Object _) {}));
    }
  }

  Future<void> flush() {
    if (readOnly) {
      return Future.value();
    }
    if (_pending != null) {
      return _pending!;
    }
    if (!dirty) {
      return Future.value();
    }
    final completer = Completer<void>();
    _pending = completer.future;
    Future<void>(() async {
      saving = true;
      _notify();
      try {
        while (dirty && document != null) {
          final snapshot = document!;
          final name = title;
          revision = await projects.save(
            editingId,
            snapshot,
            revision,
            title: name == _savedTitle
                ? const Optional.absent()
                : Optional.present(name),
          );
          _saved = snapshot;
          _savedTitle = name;
        }
        error = null;
        completer.complete();
      } catch (e, stack) {
        error = e;
        completer.completeError(e, stack);
      } finally {
        saving = false;
        _pending = null;
        _notify();
      }
    });
    return completer.future;
  }

  Future<T> transact<T>(
    int expectedRevision,
    Future<({EditingDocument document, String title, T result})> Function(
      EditingDocument,
      String,
    )
    action, {
    String? history,
  }) async {
    if (readOnly) {
      throw StateError('Editing session is read-only');
    }
    await ensureLoaded();
    if (commandBusy) {
      throw const EditingConflict();
    }
    await flush();
    if (revision != expectedRevision || error != null || commandBusy) {
      throw const EditingConflict();
    }
    commandBusy = true;
    _notify();
    try {
      final before = (document!, title);
      final result = await action(document!, title);
      result.document.validate();
      final nextRevision = await projects.save(
        editingId,
        result.document,
        expectedRevision,
        title: result.title == _savedTitle
            ? const Optional.absent()
            : Optional.present(result.title),
      );
      if (history == 'undo') {
        _past.removeLast();
        _future.add(before);
      } else if (history == 'redo') {
        _future.removeLast();
        _past.add(before);
      } else {
        _past.add(before);
        _future.clear();
      }
      if (_past.length > 100) {
        _past.removeAt(0);
      }
      revision = nextRevision;
      document = _saved = result.document;
      title = _savedTitle = result.title;
      error = null;
      return result.result;
    } finally {
      commandBusy = false;
      _notify();
    }
  }

  Future<void> travel(int expected, {required bool redo}) =>
      transact<void>(expected, (doc, name) async {
        final history = redo ? _future : _past;
        if (history.isEmpty) {
          throw StateError('Editing history is unavailable');
        }
        final next = history.last;
        return (document: next.$1, title: next.$2, result: null);
      }, history: redo ? 'redo' : 'undo');

  Future<void> reload() async {
    if (_pending != null) {
      await _pending!.catchError((Object _) {});
    }
    await _load(await projects.read(editingId));
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sourceToken.cancel());
    super.dispose();
  }
}
