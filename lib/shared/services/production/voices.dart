// 职责: 管理角色共用音色并校验视频输入选用的角色参考音频。
// 关联文件:
//   lib/shared/models/character_voice.dart
//   lib/shared/models/production/input.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/generate_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import 'package:drift/drift.dart';
import '../../database/novel_content_database.dart';
import '../../models/video/request.dart';
import '../../models/work_ref.dart';
import '../../models/production/builtin_voices.dart';
import '../../database/app_database.dart' show AssetRow;
import 'asset_queries.dart';
import 'asset_resources.dart';
import 'builtin_voice_orchestrator.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';

typedef VoiceInputNames = ({List<String?> audio, List<String?> voices});

abstract interface class ProductionVoiceQueries {
  Stream<CharacterProfile> watch(CharacterRef target);
  Stream<CharacterProfile?> watchInput(String canvasId, ProductionInput input);
  Future<VoiceInputNames> inputNames(
    String canvasId,
    List<ProductionInput> inputs,
  );
  Future<void> requireInputVoice(String canvasId, ProductionInput input);
  Future<AssetReadHandle> open(String assetId);
}

abstract interface class ProductionVoiceCommands {
  Future<AssetRow> ensureBuiltin(BuiltinVoice voice);
  Future<void> set(CharacterRef target, List<CharacterVoice> voices);
  Future<void> add(CharacterRef target, String assetId);
  Future<void> rename(CharacterRef target, String assetId, String name);
  Future<void> remove(CharacterRef target, String assetId);
}

String _characterId(ProductionCanvasService canvas, CharacterRef target) {
  if (target.work != localWorkRef(canvas.novelId)) {
    throw StateError('production_canvas.work_mismatch');
  }
  return target.characterId;
}

final class LocalProductionVoiceQueries implements ProductionVoiceQueries {
  const LocalProductionVoiceQueries(this._canvas);
  final ProductionCanvasService _canvas;

  @override
  Stream<CharacterProfile> watch(CharacterRef target) =>
      _canvas.watchVoiceCharacter(_characterId(_canvas, target));

  @override
  Stream<CharacterProfile?> watchInput(
    String canvasId,
    ProductionInput input,
  ) => _canvas.watchInputCharacter(input, canvasId: canvasId);

  @override
  Future<VoiceInputNames> inputNames(
    String canvasId,
    List<ProductionInput> inputs,
  ) => _canvas.audioInputNames(inputs, canvasId: canvasId);

  @override
  Future<void> requireInputVoice(String canvasId, ProductionInput input) =>
      _canvas.requireInputVoice(input, canvasId: canvasId);

  @override
  Future<AssetReadHandle> open(String assetId) async {
    final work = localWorkRef(_canvas.novelId);
    final row = await LocalWorkAssets(
      _canvas.library.database,
      work,
    ).get(assetId);
    if (row == null || row.type != 'audio' || row.path == null) {
      throw const StoryboardException('invalid_asset');
    }
    return LocalAssetResources(
      _canvas.library,
    ).open(libraryAssetFromRow(row, work.source).resource, work: work);
  }
}

final class LocalProductionVoiceCommands implements ProductionVoiceCommands {
  const LocalProductionVoiceCommands(this._canvas);
  final ProductionCanvasService _canvas;

  @override
  Future<AssetRow> ensureBuiltin(BuiltinVoice voice) =>
      BuiltinVoiceOrchestrator().ensureVoice(
        database: _canvas.library.database,
        root: _canvas.library.root,
        voice: voice,
      );

  @override
  Future<void> set(CharacterRef target, List<CharacterVoice> voices) =>
      _canvas.setCharacterVoices(_characterId(_canvas, target), voices);

  @override
  Future<void> add(CharacterRef target, String assetId) =>
      _canvas.addCharacterVoice(_characterId(_canvas, target), assetId);

  @override
  Future<void> rename(CharacterRef target, String assetId, String name) =>
      _canvas.renameCharacterVoice(
        _characterId(_canvas, target),
        assetId,
        name,
      );

  @override
  Future<void> remove(CharacterRef target, String assetId) =>
      _canvas.removeCharacterVoice(_characterId(_canvas, target), assetId);
}

extension ProductionVoices on ProductionCanvasService {
  CharacterRef voiceCharacter(String id) =>
      (work: localWorkRef(novelId), characterId: id);
  ProductionVoiceQueries get voiceQueries => LocalProductionVoiceQueries(this);
  ProductionVoiceCommands get voiceCommands =>
      LocalProductionVoiceCommands(this);

  Stream<CharacterProfile> watchVoiceCharacter(String characterId) =>
      (db.select(db.characterProfiles)..where(
            (t) =>
                t.id.equals(characterId) &
                t.deletedAt.equals(notDeletedSentinel),
          ))
          .watchSingle();

  Future<CharacterProfile?> inputCharacter(
    ProductionInput input, {
    String? canvasId,
  }) async {
    if (input.isPrompt ||
        input.refType != ProductionInputType.node ||
        input.role.kind != VideoMediaKind.image) {
      return null;
    }
    final node = await requireNode(input.refId);
    if (canvasId != null && node.canvasId != canvasId) {
      throw const StoryboardException('invalid_reference');
    }
    final clip = node.clipId == null ? null : await shots.getShot(node.clipId!);
    final id = clip?.characterId;
    return id == null ? null : db.characterProfileDao.getById(id);
  }

  Stream<CharacterProfile?> watchInputCharacter(
    ProductionInput input, {
    required String canvasId,
  }) => db
      .customSelect(
        'SELECT 1',
        readsFrom: {db.canvasNodes, db.productionClips, db.characterProfiles},
      )
      .watch()
      .asyncMap((_) => inputCharacter(input, canvasId: canvasId));

  /// 新接入视频的角色图片默认使用角色的首个音色；没有角色或音色时原样返回。
  Future<ProductionInput> withDefaultVoice(ProductionInput input) async {
    if (input.voiceAssetId != null) {
      return input;
    }
    final voices = (await inputCharacter(input))?.voices ?? const [];
    return voices.isEmpty ? input : input.withVoice(voices.first.assetId);
  }

  /// 列出视频输入里占用音频参考名额的条目，供超限提示区分自连音频与角色音色。
  /// 名称取不到（如音频节点尚未生成）时为 null，由界面显示占位文案。
  Future<VoiceInputNames> audioInputNames(
    List<ProductionInput> inputs, {
    String? canvasId,
  }) async {
    final assets = LocalWorkAssets(library.database, localWorkRef(novelId));
    final audio = <String?>[];
    final voices = <String?>[];
    for (final input in inputs.where((input) => !input.isPrompt)) {
      if (input.role.kind == VideoMediaKind.audio) {
        try {
          audio.add((await inputAsset(input, canvasId: canvasId)).name);
        } on StoryboardException {
          final node = input.sourceNodeId == null
              ? null
              : await db.canvasDao.getNodeById(input.sourceNodeId!);
          final clip =
              node?.clipId == null ||
                  (canvasId != null && node?.canvasId != canvasId)
              ? null
              : await shots.getShot(node!.clipId!);
          audio.add(clip?.title.trim().isEmpty ?? true ? null : clip!.title);
        }
      }
      if (input.voiceAssetId != null) {
        final character = await inputCharacter(input, canvasId: canvasId);
        final voice = (character?.voices ?? const <CharacterVoice>[])
            .where((v) => v.assetId == input.voiceAssetId)
            .firstOrNull;
        final name = voice?.name.isNotEmpty == true
            ? voice!.name
            : (await assets.get(input.voiceAssetId!))?.name;
        voices.add(
          character == null || name == null
              ? name
              : '${character.name} · $name',
        );
      }
    }
    return (audio: audio, voices: voices);
  }

  Future<void> setCharacterVoices(
    String characterId,
    List<CharacterVoice> voices,
  ) => _editCharacterVoices(characterId, (_) async {
    if (voices.map((voice) => voice.assetId).toSet().length != voices.length) {
      throw const StoryboardException('invalid_reference');
    }
    for (final voice in voices) {
      final asset = await requireAsset(voice.assetId, type: 'audio');
      await requireFile(asset.path!, type: 'audio');
    }
    return voices;
  });

  Future<void> addCharacterVoice(String characterId, String assetId) =>
      _editCharacterVoices(characterId, (voices) async {
        final asset = await requireAsset(assetId, type: 'audio');
        await requireFile(asset.path!, type: 'audio');
        if (voices.any((v) => v.assetId == assetId)) {
          return voices;
        }
        final name = asset.source == 'bundled' && asset.name.endsWith('.wav')
            ? asset.name.substring(0, asset.name.length - 4)
            : asset.name;
        return [...voices, CharacterVoice(assetId: assetId, name: name)];
      });

  Future<void> renameCharacterVoice(
    String characterId,
    String assetId,
    String name,
  ) => _editCharacterVoices(characterId, (voices) async {
    if (!voices.any((v) => v.assetId == assetId)) {
      throw const StoryboardException('source_missing');
    }
    return [
      for (final voice in voices)
        voice.assetId == assetId ? voice.copyWith(name: name.trim()) : voice,
    ];
  });

  /// 只解除角色关联，已保存的镜头选择和音频资产仍保留。
  Future<void> removeCharacterVoice(String characterId, String assetId) =>
      _editCharacterVoices(
        characterId,
        (voices) async => voices.where((v) => v.assetId != assetId).toList(),
      );

  Future<void> _editCharacterVoices(
    String characterId,
    Future<List<CharacterVoice>> Function(List<CharacterVoice>) edit,
  ) => shots.write('UPDATE character_profiles.voices', characterId, () async {
    final character = await db.characterProfileDao.getById(characterId);
    if (character == null) {
      throw const StoryboardException('source_missing');
    }
    final voices = await edit(character.voices ?? const []);
    await (db.update(
      db.characterProfiles,
    )..where((t) => t.id.equals(characterId))).write(
      CharacterProfilesCompanion(
        voices: Value(voices),
        updatedAt: Value(DateTime.now()),
      ),
    );
  });

  Future<void> requireInputVoice(
    ProductionInput input, {
    bool requireBinding = false,
    String? canvasId,
  }) async {
    final character = await inputCharacter(input, canvasId: canvasId);
    if (character == null) {
      throw StoryboardException(
        'invalid_reference',
        'Input "${input.id}" cannot use voice_asset_id because image node '
            '"${input.refId}" is not linked to a valid character profile. '
            'Use an image node linked to the intended character.',
      );
    }

    final voiceAssetId = input.voiceAssetId;
    if (voiceAssetId == null) {
      throw const StoryboardException('invalid_reference');
    }
    if (requireBinding &&
        !(character.voices ?? const []).any((v) => v.assetId == voiceAssetId)) {
      throw StoryboardException(
        'invalid_reference',
        'The voice_asset_id "$voiceAssetId" on input "${input.id}" is not '
            'registered in characters/${character.id}/voices. '
            'Register the audio asset there or select an existing voice.',
      );
    }
    await requireAsset(voiceAssetId, type: 'audio');
  }
}
