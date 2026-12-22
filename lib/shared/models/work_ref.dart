// 职责: 定义跨来源定位作品及其对象的身份类型。
// 关联文件:
//   lib/shared/services/novel_queries.dart
//   lib/shared/providers/novel_providers.dart

/// 设备级来源身份：作品列表、可选模型、技能、Agent 配置都按来源装配。
typedef SourceRef = ({String sourceId});

/// 本机来源。
const SourceRef localSource = (sourceId: 'local');

/// 作品级身份：作品内容库中的对象都以它为前缀定位。
typedef WorkRef = ({SourceRef source, String workId});

WorkRef localWorkRef(String workId) => (source: localSource, workId: workId);

/// 素材登记在来源的应用库，分享时只改变归属，已有的引用仍指向同一个 ID。
typedef AssetRef = ({SourceRef source, String assetId});
typedef AssetResourceRef = ({AssetRef asset, String version});

AssetRef localAssetRef(String assetId) =>
    (source: localSource, assetId: assetId);

/// 会话身份随作品和来源隔离。
typedef SessionRef = ({WorkRef work, String sessionId});

typedef ScreenplayRef = ({WorkRef work, String screenplayId});
typedef SeasonRef = ({WorkRef work, String seasonId});
typedef EpisodeRef = ({WorkRef work, String episodeId});
typedef BeatRef = ({WorkRef work, String beatId});
typedef SceneRef = ({WorkRef work, String sceneId});
typedef StagingRef = ({WorkRef work, String stagingId});
typedef EditingRef = ({WorkRef work, String editingId});
typedef ProductionClipRef = ({WorkRef work, String clipId});

typedef MapRef = ({WorkRef work, String mapId});
typedef LocationRef = ({WorkRef work, String locationId});
typedef CanvasRef = ({WorkRef work, String canvasId});
typedef RelationRef = ({WorkRef work, String relationId});

typedef ChapterRef = ({WorkRef work, String chapterId});
typedef CharacterRef = ({WorkRef work, String characterId});
typedef ItemRef = ({WorkRef work, String itemId});
typedef ForeshadowingRef = ({WorkRef work, String foreshadowingId});
typedef OutlineRef = ({WorkRef work, String documentId});
typedef DocumentRef = ({WorkRef work, String documentId});
