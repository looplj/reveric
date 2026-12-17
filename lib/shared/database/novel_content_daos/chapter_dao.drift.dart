// dart format width=80
// ignore_for_file: type=lint
part of 'chapter_dao.dart';

mixin _$ChapterDaoMixin on DatabaseAccessor<NovelContentDatabase> {
  $ChaptersTable get chapters => attachedDatabase.chapters;
  $ChapterHighlightsTable get chapterHighlights =>
      attachedDatabase.chapterHighlights;
  ChapterDaoManager get managers => ChapterDaoManager(this);
}

class ChapterDaoManager {
  final _$ChapterDaoMixin _db;
  ChapterDaoManager(this._db);
  $$ChaptersTableTableManager get chapters =>
      $$ChaptersTableTableManager(_db.attachedDatabase, _db.chapters);
  $$ChapterHighlightsTableTableManager get chapterHighlights =>
      $$ChapterHighlightsTableTableManager(
        _db.attachedDatabase,
        _db.chapterHighlights,
      );
}
