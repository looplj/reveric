// 职责: 登记 AtlasCloud 语音型号的预设音色与文本上限，并解析已保存的旧音色 ID。
// 关联文件:
//   lib/shared/models/audio/config.dart
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/services/ai/audio/atlascloud.dart
import 'dart:collection';
import 'config.dart';

const atlasCloudElevenLabsTtsModel = 'elevenlabs/v3/text-to-speech';

// AtlasCloud 预设顺序及 ElevenLabs Default voices 的官方替换映射。
// https://elevenlabs.io/docs/help-center/product/voices/my-voices/what-are-default-voices
const _elevenLabsVoiceIds = <String, String>{
  'hpp4J3VqNfWAUOO0d1Us': 'hpp4J3VqNfWAUOO0d1Us', // Bella
  'CwhRBWXzGAHq8TQ4Fs17': 'gOupLcAkjEnguROwi4oS', // Roger → Darian
  'EXAVITQu4vr4xnSDxMaL': 'OZ0L6eISlOejga3XjDFt', // Sarah → Talia
  'FGY2WhTYpPnrIDTdsKH5': 'WQP7cQUF5aAS6Axh5yaa', // Laura → Elara
  'IKne3meq5aSn9XLyUdCD': 'jSuBIjxMKhqIfb0wCK1F', // Charlie → Baxter
  'JBFqnCBsd6RMkjVDRZzb': '6WwXjDDEMyNmFG95zycZ', // George → Eldrin
  'N2lVS1w4EtoT3dr4eOWO': 'fs2OqxduwXgp9foh2xjK', // Callum → Callum
  'SAz9YHcvj6GT2YYXdXww': 'dvbL7qkNGZY1IqPGZAjM', // River → Elowen
  'SOYHLrjzK2X1ezoPC6cr': '10NkTYmU7tSz3Kkl3Lex', // Harry → Kaelen
  'TX3LPaxmHKxFdv7VOQHJ': 'ktkP7Nsj67dw2zcplQYt', // Liam → Lawrence
  'Xb7hH8MSUJpSbSDYk0k2': 'BFd5oBc2DDna33pSi4Gf', // Alice → Alicia
  'XrExE9yKIg1WjnnlVkGX': 'QtY3JBOUKEB5xzrRfOKc', // Matilda → Maisie
  'bIHbv24MWmeRgasZH58o': '7QN34D2r3hCNwbOYIeK0', // Will → Warren
  'cgSgspJ2msm6clMCkdW9': 'g7LVvkPWALzPxOQbF6OE', // Jessica → Jade
  'cjVigY5qzO86Huf0OWal': 'l7kNoIfnJKPg7779LI2t', // Eric → Eddie
  'iP95p4xoKVk53GoZ742B': 'AaOhDHYJ1XLZk74lXhdE', // Chris → Caleb
  'nPczCjzI2devNBz1zQrb': '8dEUmyPMdDdK91vboYih', // Brian → Sawyer
  'onwK4e9ZLuTAKqWW03F9': 'fnYMz3F5gMEDGMWcH1ex', // Daniel → Finley
  'pFZP5JQG7iQjIQuC4Bku': '22N9cF8z0o7y23njdyaY', // Lily → Florence
  'pNInz6obpgDQGcFmaJgB': 'pNInz6obpgDQGcFmaJgB', // Adam
  'pqHfZKP75CvOlQylNhV4': 'FrS6cKLB1wg4WYgPa9GW', // Bill → Wyatt
};

String resolveAtlasCloudElevenLabsVoice(String voiceId) =>
    _elevenLabsVoiceIds[voiceId] ?? voiceId;

// https://static.atlascloud.ai/model/schema/<model-id-with-slashes-replaced-by-hyphens>.json
final atlasCloudSpeechModels = UnmodifiableMapView({
  'minimax/speech-2.6-turbo': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'English_expressive_narrator',
      'English_radiant_girl',
      'English_magnetic_voiced_man',
      'English_compelling_lady1',
      'English_Aussie_Bloke',
      'English_captivating_female1',
      'English_Upbeat_Woman',
      'English_Trustworth_Man',
      'English_CalmWoman',
      'English_UpsetGirl',
      'English_Gentle-voiced_man',
      'English_Whispering_girl',
      'English_Diligent_Man',
      'English_Graceful_Lady',
      'English_ReservedYoungMan',
    ],
  ),
  'minimax/speech-2.6-hd': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'English_expressive_narrator',
      'English_radiant_girl',
      'English_magnetic_voiced_man',
      'English_compelling_lady1',
      'English_Aussie_Bloke',
      'English_captivating_female1',
      'English_Upbeat_Woman',
      'English_Trustworth_Man',
      'English_CalmWoman',
      'English_UpsetGirl',
      'English_Gentle-voiced_man',
      'English_Whispering_girl',
      'English_Diligent_Man',
      'English_Graceful_Lady',
      'English_ReservedYoungMan',
    ],
  ),
  atlasCloudElevenLabsTtsModel: AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: List.unmodifiable(_elevenLabsVoiceIds.values),
  ),
  'xai/tts-v1': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'eve',
      'ara',
      'leo',
      'rex',
      'sal',
      'jpi39icg',
      'd18jlf6v',
      '33g9t0jl',
      '26w6ihxi',
      'dr8gqysu',
      'wy0m9l5w',
      'om17cury',
      'x7avnu1k',
      'bcs7l2c3',
      'hqxr4yub',
      'h27ltdnz',
      '89q2pnko',
      '73xd5dum',
      '0p0rt7o1',
      'hbxkrnwm',
      '69smp8rm',
      'yis75yfp',
      'ekhwx401',
      'jupvcf34',
      '0hhfxxqq',
      '0ih5oi34',
      'gwnexu6y',
      '97zmdc6s',
      'fc7de6afcf6c',
      '7a9ee820b342',
      '0895a5b8ce5c',
      'f8cf5c2c78d4',
      '96819d0bd28d',
      '79f3a8b96d43',
      '78a495fdbb39',
      'e22152e06fd8',
      '490ea3be50b1',
      '1f046a033914',
      'dfe7b9e7d217',
      'c3a2c594479e',
      '83c6f4fea98e',
      '34fd4dce1ba3',
      'd634b6da3d3b',
      '670a0c3ac005',
      '182a91893636',
      'd0cb9ff07d95',
      'b1a7441b97a1',
      'bf9fe5b5f981',
      'b5ae17439907',
      'a0401c9101f8',
      '23be42535a45',
      'abfbdf26f115',
      '6da5baee46d0',
      '3d030bc92a87',
      'a13662ba951c',
      '58d27475085e',
      '247783ebdd51',
      '244e27b39200',
      '97fabd54445f',
      '37329fd8895a',
      '2badb5f46b1e',
      '1b12d5daee6b',
      '908c4626660f',
      '4ff93971bfdc',
      '70013edeb8e8',
      '35c8d7f60dc8',
      '23468361b4ef',
      '458705c07139',
      '41321eb41295',
      '40f31906b23d',
      '3a7889066fa2',
    ],
  ),
  'google/gemini-3.1-flash-tts': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'Kore',
      'Zephyr',
      'Puck',
      'Charon',
      'Fenrir',
      'Leda',
      'Orus',
      'Aoede',
      'Callirrhoe',
      'Autonoe',
      'Enceladus',
      'Iapetus',
      'Umbriel',
      'Algieba',
      'Despina',
      'Erinome',
      'Algenib',
      'Rasalgethi',
      'Laomedeia',
      'Achernar',
      'Alnilam',
      'Schedar',
      'Gacrux',
      'Pulcherrima',
      'Achird',
      'Zubenelgenubi',
      'Vindemiatrix',
      'Sadachbia',
      'Sadaltager',
      'Sulafat',
    ],
  ),
  'google/gemini-2.5-flash-tts': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'Kore',
      'Zephyr',
      'Puck',
      'Charon',
      'Fenrir',
      'Leda',
      'Orus',
      'Aoede',
      'Callirrhoe',
      'Autonoe',
      'Enceladus',
      'Iapetus',
      'Umbriel',
      'Algieba',
      'Despina',
      'Erinome',
      'Algenib',
      'Rasalgethi',
      'Laomedeia',
      'Achernar',
      'Alnilam',
      'Schedar',
      'Gacrux',
      'Pulcherrima',
      'Achird',
      'Zubenelgenubi',
      'Vindemiatrix',
      'Sadachbia',
      'Sadaltager',
      'Sulafat',
    ],
  ),
  'google/gemini-2.5-pro-tts': const AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'Kore',
      'Zephyr',
      'Puck',
      'Charon',
      'Fenrir',
      'Leda',
      'Orus',
      'Aoede',
      'Callirrhoe',
      'Autonoe',
      'Enceladus',
      'Iapetus',
      'Umbriel',
      'Algieba',
      'Despina',
      'Erinome',
      'Algenib',
      'Rasalgethi',
      'Laomedeia',
      'Achernar',
      'Alnilam',
      'Schedar',
      'Gacrux',
      'Pulcherrima',
      'Achird',
      'Zubenelgenubi',
      'Vindemiatrix',
      'Sadachbia',
      'Sadaltager',
      'Sulafat',
    ],
  ),
});
