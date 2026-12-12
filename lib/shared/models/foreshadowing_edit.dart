// 职责: 表达一次伏笔编辑中真正修改的字段，区分未提供与清除位置。
// 关联文件:
//   lib/shared/models/optional.dart
//   lib/shared/services/foreshadowing_commands.dart
//   lib/shared/services/working_overlay.dart

import '../database/novel_content_database.dart' show Foreshadowing;
import 'optional.dart';

typedef ForeshadowingDraft = ({
  String title,
  String setup,
  String payoff,
  String status,
  String? setupChapterId,
  String? payoffChapterId,
  String? setupSceneId,
  String? payoffSceneId,
});

ForeshadowingDraft foreshadowingDraft(Foreshadowing entry) => (
  title: entry.title,
  setup: entry.setup,
  payoff: entry.payoff,
  status: entry.status,
  setupChapterId: entry.setupChapterId,
  payoffChapterId: entry.payoffChapterId,
  setupSceneId: entry.setupSceneId,
  payoffSceneId: entry.payoffSceneId,
);

final class ForeshadowingEdit {
  const ForeshadowingEdit({
    this.title = const Optional.absent(),
    this.setup = const Optional.absent(),
    this.payoff = const Optional.absent(),
    this.status = const Optional.absent(),
    this.setupChapterId = const Optional.absent(),
    this.payoffChapterId = const Optional.absent(),
    this.setupSceneId = const Optional.absent(),
    this.payoffSceneId = const Optional.absent(),
  });

  final Optional<String> title;
  final Optional<String> setup;
  final Optional<String> payoff;
  final Optional<String> status;
  final Optional<String?> setupChapterId;
  final Optional<String?> payoffChapterId;
  final Optional<String?> setupSceneId;
  final Optional<String?> payoffSceneId;

  factory ForeshadowingEdit.between(
    ForeshadowingDraft before,
    ForeshadowingDraft after,
  ) {
    Optional<T> change<T>(T a, T b) =>
        a == b ? Optional<T>.absent() : Optional.present(b);
    return ForeshadowingEdit(
      title: change(before.title, after.title),
      setup: change(before.setup, after.setup),
      payoff: change(before.payoff, after.payoff),
      status: change(before.status, after.status),
      setupChapterId: change(before.setupChapterId, after.setupChapterId),
      payoffChapterId: change(before.payoffChapterId, after.payoffChapterId),
      setupSceneId: change(before.setupSceneId, after.setupSceneId),
      payoffSceneId: change(before.payoffSceneId, after.payoffSceneId),
    );
  }

  /// 工具和审阅历史以空串表示清空位置。
  factory ForeshadowingEdit.fromFields(Map<String, String?> fields) {
    Optional<String?> position(String key) {
      if (!fields.containsKey(key)) {
        return const Optional.absent();
      }
      final value = fields[key];
      return Optional.present(value == '' ? null : value);
    }

    return ForeshadowingEdit(
      title: Optional.ofNullable(fields['title']),
      setup: Optional.ofNullable(fields['setup']),
      payoff: Optional.ofNullable(fields['payoff']),
      status: Optional.ofNullable(fields['status']),
      setupChapterId: position('setup_chapter_id'),
      payoffChapterId: position('payoff_chapter_id'),
      setupSceneId: position('setup_scene_id'),
      payoffSceneId: position('payoff_scene_id'),
    );
  }

  Map<String, String?> get positions => {
    if (setupChapterId case Present(:final value)) 'setup_chapter_id': value,
    if (payoffChapterId case Present(:final value)) 'payoff_chapter_id': value,
    if (setupSceneId case Present(:final value)) 'setup_scene_id': value,
    if (payoffSceneId case Present(:final value)) 'payoff_scene_id': value,
  };

  Map<String, String?> get fields => {
    if (title case Present(:final value)) 'title': value,
    if (setup case Present(:final value)) 'setup': value,
    if (payoff case Present(:final value)) 'payoff': value,
    if (status case Present(:final value)) 'status': value,
    ...positions,
  };
}
