// 职责: 编解码移动阅读所用的目录、章节、资料和剧本投影。
// 关联文件:
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/rpc.dart
//   lib/shared/models/chapter.dart
//   lib/shared/models/screenplay.dart
//   lib/shared/models/outline_draft.dart

import 'package:drift/drift.dart' show DataClass;

import '../../database/novel_content_database.dart';
import '../../models/entity_relation_history.dart' show RelationStateSnapshot;
import '../../models/map_studio_models.dart';
import '../../models/outline_draft.dart';
import '../../models/screenplay.dart';
import '../../models/screenplay_element.dart';
import 'rpc.dart';

RemoteMethod<List<T>> _list<T>(
  String name,
  Params Function(T) encode,
  T Function(Params) decode,
) => RemoteMethod(
  name,
  (items) => items.map(encode).toList(),
  (value) => (value as List).cast<Params>().map(decode).toList(),
);

RemoteMethod<List<T>> _rows<T extends DataClass>(
  String name,
  T Function(Params) decode,
) => _list<T>(name, (row) => row.toJson(), decode);

RemoteMethod<T?> _one<T>(
  String name,
  Params Function(T) encode,
  T Function(Params) decode,
) => RemoteMethod(
  name,
  (item) => item == null ? null : encode(item),
  (value) => value == null ? null : decode(value as Params),
);

// 书架只传落点与摘句，不传整章正文或整集剧本。
typedef ChapterResume = ({
  String id,
  int? number,
  String? title,
  String? excerpt,
});

final remoteChapterResume = _one<ChapterResume>(
  'reading.chapterResume',
  (point) => {
    'id': point.id,
    'number': ?point.number,
    'title': ?point.title,
    'excerpt': ?point.excerpt,
  },
  (row) => (
    id: row['id'],
    number: row['number'],
    title: row['title'],
    excerpt: row['excerpt'],
  ),
);

typedef ScreenplayResume = ({
  int? seasonNumber,
  String episodeId,
  int episodeNumber,
  String episodeTitle,
  ScreenplaySceneSummary? scene,
  String? excerpt,
});

final remoteScreenplayResume = _one<ScreenplayResume>(
  'screenplay.resume',
  (point) => {
    'seasonNumber': ?point.seasonNumber,
    'episodeId': point.episodeId,
    'episodeNumber': point.episodeNumber,
    'episodeTitle': point.episodeTitle,
    if (point.scene case final scene?)
      'scene': remoteSceneHeaders.encode([scene]),
    'excerpt': ?point.excerpt,
  },
  (row) => (
    seasonNumber: row['seasonNumber'],
    episodeId: row['episodeId'],
    episodeNumber: row['episodeNumber'],
    episodeTitle: row['episodeTitle'],
    scene: row['scene'] == null
        ? null
        : remoteSceneHeaders.decode(row['scene']).single,
    excerpt: row['excerpt'],
  ),
);

final remoteChapterTree = _list(
  'reading.chapters',
  _chapter,
  Chapter.fromViewRow,
);
final remoteChapterBody = _one('reading.body', _chapter, Chapter.fromViewRow);
final remoteChapter = _one('reading.chapter', _chapter, Chapter.fromViewRow);

Params _chapter(Chapter row) => {
  'id': row.id,
  'type': row.type,
  'parent_id': ?row.parentId,
  'sibling_order': row.siblingOrder,
  'title': ?row.title,
  'word_count': row.wordCount,
  'stat': row.stat,
  'volume_num': ?row.volumeNum,
  'chapter_num': ?row.chapterNum,
  'volume_chapter_num': ?row.volumeChapterNum,
  'created_at': row.createdAt.millisecondsSinceEpoch,
  'updated_at': row.updatedAt.millisecondsSinceEpoch,
  'deleted_at': row.deletedAt.millisecondsSinceEpoch,
  if (row.outline.isNotEmpty) 'outline': row.outline,
  if (row.content.isNotEmpty) 'content': row.content,
};

final remoteProfiles = _rows<CharacterProfile>(
  'reading.profiles',
  (row) => CharacterProfile.fromJson({
    ...row,
    'aliases': (row['aliases'] as List).cast<String>(),
    'tags': (row['tags'] as List).cast<String>(),
    'behaviorTags': (row['behaviorTags'] as List)
        .cast<Params>()
        .map(CharacterBehaviorTag.fromJson)
        .toList(),
  }),
);

final remoteDocuments = _rows('reading.documents', Document.fromJson);
final remoteItems = _rows('reading.items', Item.fromJson);
final remoteForeshadowings = _rows(
  'reading.foreshadowings',
  Foreshadowing.fromJson,
);
final remoteLocations = _rows('reading.locations', Location.fromJson);
final remoteMarkers = _rows('reading.markers', MapLocation.fromJson);
final remoteSnapshot = _one<NovelStateSnapshot>(
  'reading.snapshot',
  (item) => item.toJson(),
  NovelStateSnapshot.fromJson,
);

final remoteMaps = _list<NovelMap>('reading.maps', (map) {
  final settings = MapStudioSettings.fromMap(map.settings);
  return {
    ...map.toJson(),
    'settings': {
      'studioVersion': settings.version,
      if (settings.hasImage) 'image': map.id,
      'canvasWidth': ?settings.canvasWidth,
      'canvasHeight': ?settings.canvasHeight,
    },
  };
}, NovelMap.fromJson);

DateTime _date(int value) => DateTime.fromMillisecondsSinceEpoch(value);

final remoteOutlines = _list<OutlineDraft>(
  'reading.outlines',
  (draft) => {
    'id': draft.documentId,
    'title': draft.title,
    'content': draft.content,
    'status': draft.status,
    'start': draft.startChapterNum,
    'beats': [for (final beat in draft.beats) beat.toJson()],
    'order': draft.sortOrder,
    'created': draft.createdAt.millisecondsSinceEpoch,
    'updated': draft.updatedAt.millisecondsSinceEpoch,
    'deleted': draft.deletedAt.millisecondsSinceEpoch,
  },
  (row) => OutlineDraft(
    documentId: row['id'],
    title: row['title'],
    content: row['content'],
    status: row['status'],
    startChapterNum: row['start'],
    beats: (row['beats'] as List)
        .cast<Params>()
        .map(OutlineBeatDraft.fromJson)
        .toList(),
    sortOrder: row['order'],
    createdAt: _date(row['created']),
    updatedAt: _date(row['updated']),
    deletedAt: _date(row['deleted']),
  ),
);

// 只有打开关系详情才订阅历史，图谱与列表继续共用摘要。
final remoteRelationDetail = _one<EntityRelation>(
  'reading.relation',
  (row) => {
    ...row.toJson(),
    'changeLogs': [for (final change in row.changeLogs) change.toJson()],
  },
  (row) => EntityRelation.fromJson({
    ...row,
    'changeLogs': (row['changeLogs'] as List)
        .cast<Params>()
        .map(RelationStateSnapshot.fromJson)
        .toList(),
  }),
);

final remoteRelations = _list<RelationSummary>(
  'reading.relations',
  (item) => item.toJson(),
  (row) => RelationSummary(
    id: row['id'],
    sourceType: row['sourceType'],
    sourceId: row['sourceId'],
    targetType: row['targetType'],
    targetId: row['targetId'],
    relationType: row['relationType'],
    status: row['status'],
    proof: row['proof'],
    chapterId: row['chapterId'],
    sceneId: row['sceneId'],
    properties: row['properties'],
    sortOrder: row['sortOrder'],
    createdAt: _date(row['createdAt']),
    updatedAt: _date(row['updatedAt']),
  ),
);

final remoteRoot = _one<ScreenplayRow>(
  'screenplay.root',
  (row) => row.toJson(),
  ScreenplayRow.fromJson,
);
final remoteSeasons = _rows('screenplay.seasons', ScreenplaySeasonRow.fromJson);
final remoteEpisodes = _rows(
  'screenplay.episodes',
  ScreenplayEpisodeRow.fromJson,
);

final remoteSeriesEpisodes = _rows(
  'screenplay.seriesEpisodes',
  ScreenplayEpisodeRow.fromJson,
);

// 复用剧本格式，不为分镜标题传输场次正文。
final remoteSceneHeaders = RemoteMethod<List<ScreenplaySceneSummary>>(
  'production.scenes',
  (rows) => remoteScript.encode([
    for (final row in rows)
      EpisodeScriptScenePreview(scene: row, elements: const []),
  ]),
  (v) => [for (final row in remoteScript.decode(v)) row.scene],
);

final remoteSeriesScenes =
    RemoteMethod<Map<String, List<ScreenplaySceneSummary>>>(
      'screenplay.seriesScenes',
      (byEpisode) => byEpisode.map(
        (id, scenes) => MapEntry(id, remoteSceneHeaders.encode(scenes)),
      ),
      (data) => (data as Params).map(
        (id, scenes) => MapEntry(id, remoteSceneHeaders.decode(scenes)),
      ),
    );

final remoteCounts = RemoteMethod<({int seasonCount, int episodeCount})>(
  'screenplay.counts',
  (counts) => {'seasons': counts.seasonCount, 'episodes': counts.episodeCount},
  (value) {
    final row = value as Params;
    return (
      seasonCount: row['seasons'] as int,
      episodeCount: row['episodes'] as int,
    );
  },
);

final remoteOverview = RemoteMethod<ScreenplayOverview>(
  'screenplay.overview',
  (row) => {
    'scenes': row.sceneCount,
    'pages': row.pageEighths,
    'lines': row.dialogueLineCount,
    'words': row.wordCount,
    'characters': row.characterCount,
    'locations': row.locationCount,
    'beats': row.beatCount,
  },
  (value) {
    final row = value as Params;
    return ScreenplayOverview(
      sceneCount: row['scenes'],
      pageEighths: row['pages'],
      dialogueLineCount: row['lines'],
      wordCount: row['words'],
      characterCount: row['characters'],
      locationCount: row['locations'],
      beatCount: row['beats'],
    );
  },
);

final remoteScript = _list<EpisodeScriptScenePreview>(
  'screenplay.script',
  (preview) {
    final row = preview.scene;
    return {
      'id': row.id,
      'episodeId': row.episodeId,
      'number': row.sceneNumber,
      'beatId': ?row.beatId,
      'locationId': ?row.locationId,
      'interiorExterior': ?row.interiorExterior,
      'timeLabel': row.timeLabel,
      'title': row.title,
      'emotion': row.emotion,
      'synopsis': row.synopsis,
      'stage': row.stage,
      'pages': row.pageEighths,
      'lines': row.dialogueLineCount,
      'words': row.wordCount,
      'elements': [
        for (final e in preview.elements)
          {
            'id': ?e.id,
            'type': e.type.name,
            'text': e.text,
            'interiorExterior': ?e.interiorExterior,
            'locationId': ?e.locationId,
            'timeLabel': ?e.timeLabel,
            'characterId': ?e.characterId,
            'extension': e.extension,
          },
      ],
    };
  },
  (row) => EpisodeScriptScenePreview(
    scene: ScreenplaySceneSummary(
      id: row['id'],
      episodeId: row['episodeId'],
      sceneNumber: row['number'],
      beatId: row['beatId'],
      locationId: row['locationId'],
      interiorExterior: row['interiorExterior'],
      timeLabel: row['timeLabel'],
      title: row['title'],
      emotion: (row['emotion'] as List).cast<String>(),
      synopsis: row['synopsis'],
      stage: row['stage'],
      pageEighths: row['pages'],
      dialogueLineCount: row['lines'],
      wordCount: row['words'],
    ),
    elements: [
      for (final e in (row['elements'] as List).cast<Params>())
        ScreenplayElement(
          id: e['id'],
          episodeId: row['episodeId'],
          sceneId: row['id'],
          type: screenplayElementTypeFromName(e['type']),
          text: e['text'],
          interiorExterior: e['interiorExterior'],
          locationId: e['locationId'],
          timeLabel: e['timeLabel'],
          characterId: e['characterId'],
          extension: e['extension'],
        ),
    ],
  ),
);

// 场次列表和剧本正文不携带事件，仅在用户查看属性或从外部按场次跳转时取一场。
typedef SceneDetails = ({
  String episodeId,
  List<String?> cast,
  List<Params> events,
});

final remoteSceneDetails = _one<SceneDetails>(
  'screenplay.sceneDetails',
  (value) => {
    'episodeId': value.episodeId,
    'cast': value.cast,
    'events': value.events,
  },
  (row) => (
    episodeId: row['episodeId'] as String,
    cast: (row['cast'] as List).cast<String?>(),
    events: (row['events'] as List).cast<Params>(),
  ),
);
