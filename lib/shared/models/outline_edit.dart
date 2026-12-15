// 职责: 根据编辑前后的大纲生成字段差异，按节拍 ID 在最新内容上应用修改。
// 关联文件:
//   lib/shared/models/outline_draft.dart
//   lib/shared/models/optional.dart
//   lib/shared/services/outline_service.dart

import 'package:flutter/foundation.dart' show listEquals;

import 'optional.dart';
import 'outline_draft.dart';

Optional<T> _changed<T>(T before, T after) =>
    before == after ? Optional<T>.absent() : Optional.present(after);

final class OutlineEdit {
  const OutlineEdit({
    this.title = const Optional.absent(),
    this.content = const Optional.absent(),
    this.status = const Optional.absent(),
    this.startChapterNum = const Optional.absent(),
    this.beats = const Optional.absent(),
    this.beatEdits = const {},
    this.expectedOrder = const Optional.absent(),
  });

  final Optional<String> title;
  final Optional<String> content;
  final Optional<String> status;
  final Optional<int> startChapterNum;

  /// 显式替换整组节拍，或编辑器增删、排序后的结构。
  final Optional<List<OutlineBeatDraft>> beats;
  final Map<String, OutlineBeatEdit> beatEdits;
  final Optional<List<String>> expectedOrder;

  factory OutlineEdit.between(OutlineDraft before, OutlineDraft after) {
    if (before.documentId != after.documentId) {
      throw ArgumentError('outline.document_mismatch');
    }
    final previous = {for (final beat in before.beats) beat.id: beat};
    final order = previous.keys.toList();
    final structureChanged =
        after.beats.any((beat) => beat.isNew) ||
        !listEquals(order, after.beats.map((beat) => beat.id).toList());
    final edits = <String, OutlineBeatEdit>{};
    for (final beat in after.beats) {
      if (beat.isNew) {
        continue;
      }
      final old = previous[beat.id];
      if (old == null) {
        throw ArgumentError('outline.unknown_beat');
      }
      final edit = OutlineBeatEdit.between(old, beat);
      if (!edit.isEmpty) {
        edits[beat.id] = edit;
      }
    }
    return OutlineEdit(
      title: _changed(before.title, after.title),
      content: _changed(before.content, after.content),
      status: _changed(before.status, after.status),
      startChapterNum: _changed(before.startChapterNum, after.startChapterNum),
      beats: structureChanged
          ? Optional.present(after.beats)
          : const Optional.absent(),
      expectedOrder: structureChanged
          ? Optional.present(order)
          : const Optional.absent(),
      beatEdits: edits,
    );
  }

  bool get hasBeatChanges => beats.isPresent || beatEdits.isNotEmpty;
  bool get isEmpty =>
      !hasBeatChanges &&
      !title.isPresent &&
      !content.isPresent &&
      !status.isPresent &&
      !startChapterNum.isPresent;

  List<OutlineBeatDraft> applyBeats(List<OutlineBeatDraft> current) {
    final byId = {for (final beat in current) beat.id: beat};
    if (expectedOrder case Present(:final value)) {
      if (!listEquals(value, byId.keys.toList())) {
        throw StateError('outline.order_conflict');
      }
    }
    if (beatEdits.keys.any((id) => !byId.containsKey(id))) {
      throw StateError('outline.beat_unavailable');
    }
    return [
      for (final item in beats.orElse(current))
        if (item.isNew)
          item
        else if (expectedOrder.isPresent)
          beatEdits[item.id]?.apply(byId[item.id]!) ?? byId[item.id]!
        else
          beatEdits[item.id]?.apply(item) ?? item,
    ];
  }
}

final class OutlineBeatEdit {
  const OutlineBeatEdit({
    this.title = const Optional.absent(),
    this.content = const Optional.absent(),
    this.status = const Optional.absent(),
    this.chapterCount = const Optional.absent(),
  });

  final Optional<String> title;
  final Optional<String> content;
  final Optional<String> status;
  final Optional<int> chapterCount;

  factory OutlineBeatEdit.between(
    OutlineBeatDraft before,
    OutlineBeatDraft after,
  ) => OutlineBeatEdit(
    title: _changed(before.title, after.title),
    content: _changed(before.content, after.content),
    status: _changed(before.status, after.status),
    chapterCount: _changed(before.chapterCount, after.chapterCount),
  );

  bool get isEmpty =>
      !title.isPresent &&
      !content.isPresent &&
      !status.isPresent &&
      !chapterCount.isPresent;

  OutlineBeatDraft apply(OutlineBeatDraft beat) => beat.copyWith(
    title: title.orElse(beat.title),
    content: content.orElse(beat.content),
    status: status.orElse(beat.status),
    chapterCount: chapterCount.orElse(beat.chapterCount),
  );
}
