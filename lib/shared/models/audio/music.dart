// 职责: 分离音乐渠道与可选型号，声明纯音乐、歌词及音频文件规格。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/request.dart
import 'catalog.dart';

enum MusicProtocol {
  minimax({'music-3.0': MusicModel.minimax, 'music-2.6': MusicModel.minimax}),
  atlascloud({
    'minimax/music-3.0': MusicModel.minimax,
    'minimax/music-2.6': MusicModel.minimax,
    'mureka/mureka-v9.6/text-to-instrumental': MusicModel.mureka_instrumental,
    'mureka/mureka-v9.6/text-to-song': MusicModel.mureka_song,
  }),
  bailian({'happyshrimp-2.0': MusicModel.happyshrimp}),
  gemini({'lyria-4': MusicModel.lyria}),
  openrouter({'google/lyria-4': MusicModel.lyria});

  const MusicProtocol(this.models);
  final Map<String, MusicModel> models;

  MusicModel? lookup(String? id) {
    if (id == null) {
      return null;
    }
    final key = id.trim();
    final registered = models[key];
    if (registered != null) {
      return registered;
    }
    // 保留用户在 MiniMax 和 AtlasCloud 中配置的自定义音乐版本。
    if ((this == minimax && key.startsWith('music-')) ||
        (this == atlascloud && key.startsWith('minimax/music-'))) {
      return MusicModel.minimax;
    }
    return null;
  }
}

enum MusicModel {
  minimax(2000, 3500),
  mureka_instrumental(1024, 0),
  mureka_song(2000, 5000),
  happyshrimp(5000, 5000),
  lyria(null, null);

  const MusicModel(this.maxPrompt, this.maxLyrics);
  final int? maxPrompt;
  final int? maxLyrics;
  bool get requiresLyrics => this == mureka_song;
  bool get acceptsLyrics => this != mureka_instrumental;

  // 文生音乐时，Lyria 将歌词放在提示词内，百炼用独立 lyrics 字段。
  String prompt(String description, String? lyrics) => switch (this) {
    lyria when lyrics != null =>
      '$description\n\nSing these lyrics verbatim:\n$lyrics',
    lyria || happyshrimp when lyrics == null =>
      '$description\n\nInstrumental only, no vocals.',
    _ => description,
  };

  AudioModelCatalogEntry get entry => AudioModelCatalogEntry(
    capabilities: AudioModelCapabilities(maxPromptCharacters: maxPrompt),
    requestDefaults: this == minimax
        ? const AudioRequestDefaults(
            responseFormat: ConfigValue('mp3'),
            sampleRate: ConfigValue(44100),
            bitrate: ConfigValue(256000),
          )
        : const AudioRequestDefaults(responseFormat: ConfigValue('mp3')),
  );
}

bool isHappyShrimpWorkspace(Uri? url) =>
    url != null &&
    url.scheme == 'https' &&
    url.userInfo.isEmpty &&
    !url.hasQuery &&
    !url.hasFragment &&
    RegExp(r'^[a-z0-9-]+\.cn-beijing\.maas\.aliyuncs\.com$').hasMatch(url.host);
