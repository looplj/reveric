// 职责: 以修订比较保存独立剪辑工程，核验素材可读性与源区间并计算运行时缓存指纹。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/production/library_service.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import 'dart:io';
import 'package:drift/drift.dart';
import '../../models/content_kind.dart';
import '../../models/asset_purpose.dart';
import '../../database/app_database.dart' show AssetRow;
import 'package:crypto/crypto.dart';
export '../../database/novel_content_daos/editing_dao.dart'
    show EditingConflict;
import '../../models/optional.dart';
import '../../models/work_ref.dart';
import 'commands.dart';
import 'nesting.dart';
import 'compose_sources.dart';
import '../compose/library.dart';
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../production/library_service.dart';
import '../production/media_file.dart';
import '../production/ffmpeg_runner.dart';
import '../storyboard/service.dart';

final _log = AppLogger.forModule('Editing');

class EditingSourceProblem implements Exception {
  const EditingSourceProblem(this.ids, {this.scripts = const {}});
  final List<String> ids;
  final Set<(String, int?)> scripts;

  bool affects(EditingClip clip) {
    bool broken(EditingComposeRef ref) =>
        scripts.contains((ref.composeId, ref.revision));
    final content = clip.content;
    return ids.contains(clip.id) ||
        clip.effects.any(broken) ||
        (content is EditingVideoContent &&
            content.compose != null &&
            broken(content.compose!));
  }
}

typedef EditingAdoptedClip = ({String id, String title, String? assetId});

typedef EditingSummary = ({
  String id,
  String title,
  int revision,
  String ratio,
  int updatedAt,
});

/// 一次装配绑定一个作品。轨道与片段操作在内存完成，保存整次编辑的快照。
abstract interface class EditingProjects {
  WorkRef get work;
  ComposeLibrary get composeLibrary;
  Future<List<EditingSummary>> list({required int offset, required int limit});
  Future<VideoEditingRow> read(String editingId);
  Future<int> save(
    String editingId,
    EditingDocument document,
    int expectedRevision, {
    Optional<String> title = const Optional.absent(),
  });
  Future<CanvasNode> nodeForEditing(String editingId);
  Future<AssetRow> importMedia(
    File file,
    String name,
    MediaCancellation cancellation,
  );
  Stream<List<EditingAdoptedClip>> watchCanvasAdopted(String editingId);
  Future<(EditingDocument, List<String>)> fromCanvasAdopted(
    String editingId,
    String ratio,
  );
  Future<(EditingDocument, List<String>)> fromAdopted(
    String episodeId,
    String ratio,
  );
  Future<EditingSource> source(String assetId);
  Future<void> verify(EditingDocument doc, MediaCancellation token);
}

extension EditingCanvasId on EditingProjects {
  Future<String> canvasForEditing(String editingId) async =>
      (await nodeForEditing(editingId)).canvasId;
}

typedef _SubjectVisual = ({
  String id,
  String path,
  String? hash,
  int size,
  DateTime modified,
  DateTime changed,
});

class EditingService implements EditingProjects {
  EditingService(this.database, this.library, {this.novelId});
  final NovelContentDatabase database;
  final MediaLibraryService library;
  final String? novelId;

  @override
  WorkRef get work =>
      localWorkRef(novelId ?? (throw StateError('Editing requires a work')));

  @override
  Future<List<EditingSummary>> list({
    required int offset,
    required int limit,
  }) async {
    final rows = await database
        .customSelect(
          "SELECT id, title, revision, updated_at, json_extract(document, '\$.ratio') AS ratio "
          'FROM video_editings WHERE deleted_at = 0 ORDER BY updated_at DESC, id LIMIT ? OFFSET ?',
          variables: [Variable(limit), Variable(offset)],
        )
        .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>('id'),
          title: row.read<String>('title'),
          revision: row.read<int>('revision'),
          ratio: row.read<String>('ratio'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ];
  }

  @override
  Future<VideoEditingRow> read(String editingId) async {
    final editing = await database.editingDao.get(editingId);
    if (editing == null) {
      throw const StoryboardException(
        'source_missing',
        'Editing project not found.',
      );
    }
    return editing;
  }

  /// 按当前内容库登记与持有该工程的节点验证归属，不接受其他作品或游离工程。
  @override
  Future<CanvasNode> nodeForEditing(String editingId) async {
    final workId = novelId;
    final work = workId == null
        ? null
        : await library.database.novelDao.get(workId);
    if (work == null ||
        (work.contentKind != contentKindCanvas &&
            work.contentKind != contentKindScreenplay)) {
      throw StateError('Editing requires a production work');
    }
    final active = database.selectOnly(database.videoEditings)
      ..addColumns([database.videoEditings.id])
      ..where(
        database.videoEditings.id.equals(editingId) &
            database.videoEditings.deletedAt.equals(notDeletedSentinel),
      );
    final node =
        await (database.select(database.canvasNodes)..where(
              (t) =>
                  t.type.equals(canvasNodeTypeEditing) &
                  t.refType.equals(canvasNodeRefTypeEditing) &
                  t.refId.equals(editingId) &
                  t.refId.isInQuery(active) &
                  t.deletedAt.equals(notDeletedSentinel),
            ))
            .getSingleOrNull();
    final canvas = node == null
        ? null
        : await database.canvasDao.getCanvasById(node.canvasId);
    if (canvas == null || canvas.kind != canvasKindProduction) {
      throw StateError('Editing canvas node is missing');
    }
    if (work.contentKind == contentKindScreenplay) {
      final episode =
          await (database.select(database.screenplayEpisodes)..where(
                (t) =>
                    t.canvasId.equals(canvas.id) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
              .getSingleOrNull();
      if (episode == null) {
        throw StateError('Editing canvas does not belong to an episode');
      }
      await StoryboardService(
        database,
        contentKind: work.contentKind,
      ).requireEpisode(episode.id);
    }
    return node!;
  }

  /// 子工程可以来自同作品的另一集，打开它时按自身画布解析素材列表。
  Future<String?> owningEpisode(String id) async {
    final node = await nodeForEditing(id);
    final table = database.screenplayEpisodes;
    final query = database.selectOnly(table)
      ..addColumns([table.id])
      ..where(
        table.canvasId.equals(node.canvasId) &
            table.deletedAt.equals(notDeletedSentinel),
      );
    return (await query.getSingleOrNull())?.read(table.id);
  }

  @override
  Future<AssetRow> importMedia(
    File file,
    String name,
    MediaCancellation cancellation,
  ) => library.importFile(
    file,
    name: name,
    novelId: work.workId,
    purpose: AssetPurpose.editing_upload,
    addToLibrary: true,
    cancellation: cancellation,
  );

  Future<List<EditingAdoptedClip>> canvasAdopted(String editingId) async {
    final canvasId = await canvasForEditing(editingId);
    final nodes = database.canvasNodes, clips = database.productionClips;
    final query =
        database.select(nodes).join([
            leftOuterJoin(
              clips,
              clips.id.equalsExp(nodes.refId) &
                  clips.kind.equals('video') &
                  clips.deletedAt.equals(notDeletedSentinel),
            ),
          ])
          ..where(
            nodes.canvasId.equals(canvasId) &
                nodes.type.equals(canvasNodeTypeVideo) &
                nodes.refType.equals(canvasNodeRefTypeProductionClip) &
                nodes.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([
            OrderingTerm.asc(nodes.createdAt),
            OrderingTerm.asc(nodes.id),
          ]);
    return [
      for (final row in await query.get())
        (
          id: row.readTableOrNull(clips)?.id ?? row.readTable(nodes).id,
          title:
              row.readTableOrNull(clips)?.title ?? row.readTable(nodes).title,
          assetId: row.readTableOrNull(clips)?.adoptedAssetId,
        ),
    ];
  }

  @override
  Stream<List<EditingAdoptedClip>> watchCanvasAdopted(String editingId) =>
      database
          .customSelect(
            'SELECT 1',
            readsFrom: {
              database.canvasNodes,
              database.canvases,
              database.productionClips,
            },
          )
          .watch()
          .asyncMap((_) => canvasAdopted(editingId));

  @override
  Future<(EditingDocument, List<String>)> fromCanvasAdopted(
    String editingId,
    String ratio,
  ) async => _fromAdopted(await canvasAdopted(editingId), ratio);

  Future<(EditingDocument, int)> load(String editingId) async {
    final editing = await read(editingId);
    return (editing.document, editing.revision);
  }

  @override
  Future<int> save(
    String editingId,
    EditingDocument document,
    int expectedRevision, {
    Optional<String> title = const Optional.absent(),
  }) {
    Future<int> persist() => database.editingDao.save(
      editingId,
      document: document,
      title: title is Present<String> ? title.value : null,
      expectedRevision: expectedRevision,
    );
    if (!document.clips.any((c) => c.origin?.type == 'timeline')) {
      return persist();
    }
    return database.transaction(() async {
      await checkTimelineLinks(
        editingId,
        document,
        (id) async => (await database.editingDao.get(id))?.document,
      );
      return persist();
    });
  }

  @override
  Future<EditingSource> source(
    String assetId, {
    MediaCancellation? cancellation,
  }) async {
    final media = await ProductionMediaFile.read(
      library,
      await sourcePath(assetId),
    );
    final info = await library.probePath(media.path);
    if ((media.type == 'video' && !info.hasVideo) ||
        (media.type == 'audio' && !info.hasAudio) ||
        (media.type != 'image' && info.duration <= Duration.zero)) {
      throw EditingSourceProblem([assetId]);
    }
    return EditingSource(
      assetId: assetId,
      mediaType: media.type,
      durationUs: info.duration.inMicroseconds,
      hasAudio: info.hasAudio,
    );
  }

  /// 只解析本作品和共享素材，沿用已有的登记记录核对归属。
  Future<String> sourcePath(String assetId) async {
    final asset = await library.database.assetDao.getAsset(assetId);
    if (asset == null ||
        asset.path == null ||
        (asset.novelId != null && asset.novelId != novelId)) {
      throw EditingSourceProblem([assetId]);
    }
    return asset.path!;
  }

  Future<String> _hash(String path, MediaCancellation? token) async {
    Stream<List<int>> bytes() async* {
      await for (final chunk in File(library.resolvePath(path)).openRead()) {
        if (token?.cancelled ?? false) {
          throw StateError('Cancelled');
        }
        yield chunk;
      }
    }

    return (await sha256.bind(bytes()).first).toString();
  }

  @override
  late final ComposeLibrary composeLibrary = ComposeLibrary(
    work.workId,
    database,
  );

  final timelineSnapshots = <String, EditingSource>{};

  // 已导入的派生视频只在当前作品内复用，命中时核对登记和文件状态。
  final _subjectVisuals = <(String, String, String), _SubjectVisual>{};

  Future<_SubjectVisual?> _visualStamp(AssetRow? asset) async {
    final path = asset?.path;
    if (asset == null || asset.novelId != novelId || path == null) {
      return null;
    }
    final stat = await FileStat.stat(library.resolvePath(path));
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
      return null;
    }
    return (
      id: asset.id,
      path: path,
      hash: asset.sha256,
      size: stat.size,
      modified: stat.modified,
      changed: stat.changed,
    );
  }

  Future<String> subjectVisual({
    required String trackId,
    required String maskId,
    required String effect,
    required MediaCancellation token,
    required Future<AssetRow> Function() render,
  }) async {
    void checkCancelled() {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
    }

    checkCancelled();
    final key = (trackId, maskId, effect);
    final cached = _subjectVisuals[key];
    if (cached != null) {
      final asset = await library.database.assetDao.getAsset(cached.id);
      final current = await _visualStamp(asset);
      checkCancelled();
      _subjectVisuals.remove(key);
      if (current == cached) {
        _subjectVisuals[key] = cached;
        return cached.id;
      }
    }
    final asset = await render();
    final visual = await _visualStamp(asset);
    checkCancelled();
    if (visual == null) {
      throw EditingSourceProblem([asset.id]);
    }
    _subjectVisuals[key] = visual;
    if (_subjectVisuals.length > 32) {
      _subjectVisuals.remove(_subjectVisuals.keys.first);
    }
    return asset.id;
  }

  Future<EditingDocument> pinCompose(
    EditingDocument document, {
    MediaCancellation? cancellation,
    String resolution = '1080p',
  }) async {
    final pinned = await document.pinned(() => composeLibrary);
    if (!pinned.clips.any((c) => c.origin?.follow == true)) {
      return pinned;
    }
    return NestedTimelineOrchestrator(
      this,
      cancellation ?? MediaCancellation(),
      resolution: resolution,
    ).freeze(pinned);
  }

  @override
  Future<void> verify(EditingDocument doc, MediaCancellation token) =>
      verifyWithScripts(doc, token);

  Future<void> verifyWithScripts(
    EditingDocument doc,
    MediaCancellation token, {
    EditingScripts? scripts,
  }) async {
    late final registry = scripts ?? EditingScripts(composeLibrary);
    final dependencies = <String, Set<(String, int?)>>{};
    for (final (ref, role) in doc.scripts) {
      final script = await registry.read(ref);
      script.validate(ref, role);
      for (final id in script.assets) {
        (dependencies[id] ??= {}).add((ref.composeId, ref.revision));
      }
    }
    final checked = <String, MediaInfo>{};
    final broken = <String>[];
    for (final c in doc.clips.where((c) => c.media != null)) {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final source = c.media!.source;
      if (c.content case EditingVideoContent(:final compose?)) {
        final script = await registry.read(compose);
        if (c.sourceEndUsAt(doc.fps)! >
            (script.config.durationSeconds * 1000000).ceil() + 1) {
          broken.add(c.id);
        }
        continue;
      }
      try {
        if (c.content case EditingVideoContent(:final subject?)) {
          for (final id in [subject.maskId, ?subject.visualId]) {
            final extra = checked[id] ??= await library.media.probe(
              library.resolvePath(await sourcePath(id)),
              cancellation: token,
            );
            if (!extra.hasVideo) {
              broken.add(c.id);
            }
          }
        }
        final info = checked[source.assetId] ??= await library.media.probe(
          library.resolvePath(await sourcePath(source.assetId)),
          cancellation: token,
        );
        if ((source.mediaType == 'video' && !info.hasVideo) ||
            (source.mediaType == 'audio' && !info.hasAudio) ||
            (source.mediaType == 'image' &&
                (info.width == null || info.height == null)) ||
            (source.hasAudio && !info.hasAudio) ||
            (source.mediaType != 'image' &&
                c.sourceEndUsAt(doc.fps)! > info.duration.inMicroseconds + 1)) {
          broken.add(c.id);
        }
      } catch (error, stack) {
        _log.error(
          'source verification failed clip=${c.id}',
          error: error,
          stackTrace: stack,
        );
        broken.add(c.id);
      }
    }
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final brokenScripts = <(String, int?)>{};
    for (final entry in dependencies.entries) {
      if (checked.containsKey(entry.key)) {
        continue;
      }
      try {
        final file = File(library.resolvePath(await sourcePath(entry.key)));
        if (await file.exists() && await file.length() > 0) {
          continue;
        }
      } on EditingSourceProblem {
        // 未登记的依赖与丢失的文件都归属到引用它的脚本。
      } on FileSystemException catch (error, stack) {
        _log.error(
          'script asset verification failed id=${entry.key}',
          error: error,
          stackTrace: stack,
        );
      }
      brokenScripts.addAll(entry.value);
    }
    if (broken.isNotEmpty || brokenScripts.isNotEmpty) {
      throw EditingSourceProblem(broken, scripts: brokenScripts);
    }
  }

  Future<Map<String, String>> fingerprints(
    EditingDocument document,
    MediaCancellation token, {
    EditingScripts? scripts,
  }) async {
    final ids = document.clips
        .where((c) => c.media?.source.mediaType != 'compose')
        .map((c) => c.media?.source.assetId)
        .whereType<String>()
        .toSet();
    late final registry = scripts ?? EditingScripts(composeLibrary);
    for (final clip in document.clips) {
      if (clip.content case EditingVideoContent(:final subject?)) {
        ids.addAll([subject.maskId, ?subject.visualId]);
      }
    }
    final hashes = {
      for (final id in ids) id: await _hash(await sourcePath(id), token),
    };
    final result = {...hashes};
    for (final (ref, _) in document.scripts) {
      final script = await registry.read(ref);
      final key = 'compose:${script.key}';
      if (result.containsKey(key)) {
        continue;
      }
      final parts = [script.fingerprint];
      for (final id in script.assets) {
        parts.add(hashes[id] ??= await _hash(await sourcePath(id), token));
      }
      result[key] = parts.join('/');
    }
    return result;
  }

  /// 按成片顺序把采用结果导入主轨；未采用的片段跳过，返回跳过的片段 id。
  @override
  Future<(EditingDocument, List<String>)> fromAdopted(
    String episodeId,
    String ratio,
  ) async {
    final rows = (await StoryboardService(
      database,
    ).episodeShots(episodeId)).where((r) => r.kind == 'video').toList();
    return _fromAdopted([
      for (final row in rows)
        (id: row.id, title: row.title, assetId: row.adoptedAssetId),
    ], ratio);
  }

  Future<(EditingDocument, List<String>)> _fromAdopted(
    List<EditingAdoptedClip> rows,
    String ratio,
  ) async {
    var doc = EditingDocument.empty(ratio);
    final skipped = <String>[];
    final broken = <String>[];
    final sources = <String, EditingSource>{};
    for (final row in rows) {
      if (row.assetId == null) {
        skipped.add(row.id);
        continue;
      }
      try {
        final media = sources[row.assetId!] ??= await source(row.assetId!);
        if (media.mediaType != 'video') {
          throw StateError('Not video');
        }
        doc = doc.copyWith(
          clips: [
            ...doc.clips,
            EditingCommands.clipFor(
              media,
              doc.mainTrack,
              frame: doc.totalFrames,
              name: row.title,
              origin: EditingOrigin(type: 'production_clip', id: row.id),
            ),
          ],
        );
      } catch (error, stack) {
        _log.error(
          'import failed clip=${row.id}',
          error: error,
          stackTrace: stack,
        );
        broken.add(row.id);
      }
    }
    if (broken.isNotEmpty) {
      throw EditingSourceProblem(broken);
    }
    doc.validate();
    return (doc, skipped);
  }
}
