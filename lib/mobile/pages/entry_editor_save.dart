// 职责: 串行保存条目编辑草稿，保留失败改动并安全冲刷退出前的最新输入。
// 关联文件:
//   lib/mobile/pages/entry_editor_page.dart
//   lib/mobile/pages/location_editor_save.dart

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../shared/logger/app_logger.dart';

typedef EntryEditorValues = ({String title, String content, String category});

final _log = AppLogger.forModule('EntryEditorSave');

class EntryEditorSaveController extends ChangeNotifier {
  EntryEditorSaveController({
    required this.onSave,
    required EntryEditorValues initialValues,
  }) : _draft = initialValues,
       _saved = initialValues;

  Future<void> Function(EntryEditorValues previous, EntryEditorValues draft)
  onSave;
  EntryEditorValues _draft;
  EntryEditorValues _saved;
  EntryEditorValues? _writing;
  Timer? _timer;
  Future<bool>? _pending;
  bool _disposed = false;
  bool failed = false;
  DateTime? savedAt;
  bool get isDirty => _draft != _saved;
  bool get isSaving => _pending != null;

  /// 接受其他入口更新的未编辑字段，保留尚未提交的输入及其原始基线。
  EntryEditorValues acceptExternal({
    String? title,
    String? content,
    String? category,
  }) {
    if (_disposed) {
      return _draft;
    }
    final writing = _writing;
    final titleChanged =
        _draft.title != _saved.title ||
        (writing != null && writing.title != _saved.title);
    final contentChanged =
        _draft.content != _saved.content ||
        (writing != null && writing.content != _saved.content);
    final categoryChanged =
        _draft.category != _saved.category ||
        (writing != null && writing.category != _saved.category);
    EntryEditorValues merge(EntryEditorValues values) => (
      title: titleChanged ? values.title : title ?? values.title,
      content: contentChanged ? values.content : content ?? values.content,
      category: categoryChanged ? values.category : category ?? values.category,
    );
    _saved = merge(_saved);
    _draft = merge(_draft);
    // 写入只提交改过的字段，完成时也要保留等待期间收到了的新基线。
    if (writing != null) {
      _writing = merge(writing);
    }
    return _draft;
  }

  void update(EntryEditorValues draft) {
    if (_disposed || draft == _draft) {
      return;
    }
    final wasDirty = isDirty;
    final hadFailure = failed;
    _draft = draft;
    failed = false;
    _timer?.cancel();
    if (isDirty) {
      _timer = Timer(
        const Duration(milliseconds: 800),
        () => unawaited(flush()),
      );
    }
    if (wasDirty != isDirty || hadFailure) {
      notifyListeners();
    }
  }

  Future<bool> flush() {
    _timer?.cancel();
    if (_pending case final pending?) {
      return pending;
    }
    if (!isDirty) {
      return Future.value(true);
    }
    failed = false;
    final run = _saveLatest().whenComplete(() {
      _pending = null;
      if (!_disposed) {
        notifyListeners();
      }
    });
    _pending = run;
    if (!_disposed) {
      notifyListeners();
    }
    return run;
  }

  Future<bool> _saveLatest() async {
    while (isDirty) {
      final saving = _draft;
      _writing = saving;
      try {
        await onSave(_saved, saving);
        _saved = _writing!;
        savedAt = DateTime.now();
      } catch (error, stackTrace) {
        _log.error('Entry save failed', error: error, stackTrace: stackTrace);
        if (_draft != _writing) {
          continue;
        }
        failed = true;
        return false;
      } finally {
        _writing = null;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    // 保存只持有值快照；即使页面已卸载，也不会读取 controller 或通知 UI。
    unawaited(flush());
    super.dispose();
  }
}
