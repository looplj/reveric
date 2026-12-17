// 职责: 串行保存移动地点编辑草稿，冲刷最新改动并保留失败状态。
// 关联文件:
//   lib/mobile/pages/location_editor_page.dart
//   lib/shared/services/maps_service.dart
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/optional.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/services/map_commands.dart';
import '../../shared/services/maps_service.dart';

final _log = AppLogger.forModule('LocationEditorSave');

typedef LocationEditorValues = ({
  String name,
  String description,
  String type,
  String? parentId,
});

enum LocationEditorSaveFailure { duplicate_name, save_failed }

class LocationEditorSaveController extends ChangeNotifier {
  LocationEditorSaveController({
    required this.commands,
    required this.target,
    required LocationEditorValues initialValues,
    required this.savedAt,
  }) : _draft = initialValues,
       _saved = initialValues;

  final Future<MapCommands> Function() commands;
  final LocationRef target;
  LocationEditorValues? _writing;
  LocationEditorValues _draft;
  LocationEditorValues _saved;
  DateTime? savedAt;
  LocationEditorSaveFailure? failure;
  Timer? _timer;
  Future<bool>? _pending;
  bool _disposed = false;
  bool get isDirty => _draft != _saved;
  bool get isSaving => _pending != null;

  /// 未触碰的字段接收外部更新。在途写入也更新基线，避免完成时恢复旧值。
  LocationEditorValues acceptExternal({
    String? name,
    String? description,
    String? type,
    Optional<String?> parentId = const Optional.absent(),
  }) {
    final writing = _writing;
    bool changed<T>(T current, T saved, T? pending) =>
        current != saved || (writing != null && pending != saved);
    final keepName = changed(_draft.name, _saved.name, writing?.name);
    final keepDescription = changed(
      _draft.description,
      _saved.description,
      writing?.description,
    );
    final keepType = changed(_draft.type, _saved.type, writing?.type);
    final keepParent = changed(
      _draft.parentId,
      _saved.parentId,
      writing?.parentId,
    );
    LocationEditorValues merge(LocationEditorValues row) => (
      name: keepName ? row.name : name ?? row.name,
      description: keepDescription
          ? row.description
          : description ?? row.description,
      type: keepType ? row.type : type ?? row.type,
      parentId: !keepParent && parentId is Present<String?>
          ? parentId.value
          : row.parentId,
    );
    _saved = merge(_saved);
    _draft = merge(_draft);
    if (writing != null) {
      _writing = merge(writing);
    }
    return _draft;
  }

  void update(LocationEditorValues draft) {
    if (_disposed || draft == _draft) {
      return;
    }
    final wasDirty = isDirty;
    final hadFailure = failure != null;
    _draft = draft;
    failure = null;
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
    failure = null;
    late final Future<bool> run;
    run = _saveLatest().whenComplete(() {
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
    Optional<T> change<T>(T initial, T next) =>
        initial == next ? Optional<T>.absent() : Optional<T>.present(next);
    while (isDirty) {
      final previous = _saved;
      final saving = _draft;
      _writing = saving;
      try {
        final writer = await commands();
        await writer.updateLocation(
          target,
          name: change(previous.name, saving.name),
          description: change(previous.description, saving.description),
          type: change(previous.type, saving.type),
          parentId: change(previous.parentId, saving.parentId),
        );
        _saved = _writing!;
        savedAt = DateTime.now();
      } catch (error, stackTrace) {
        _log.error(
          '[DB] table=locations operation=UPDATE id=${target.locationId}',
          error: error,
          stackTrace: stackTrace,
        );
        // 旧请求失败时若输入已变化，继续保存最新草稿，不把旧错误盖到新输入上。
        if (_draft != _writing) {
          continue;
        }
        failure = error is DuplicateLocationNameException
            ? LocationEditorSaveFailure.duplicate_name
            : LocationEditorSaveFailure.save_failed;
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
    unawaited(flush());
    super.dispose();
  }
}
