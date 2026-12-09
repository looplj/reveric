// 职责: 登记语音合成模型的音色、演绎能力和制作文本上限。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/config.dart
import 'config.dart';

const mimoSpeechModel = 'mimo-v2.5-tts';
const mimoVoiceDesignModel = 'mimo-v2.5-tts-voicedesign';
const mimoVoiceCloneModel = 'mimo-v2.5-tts-voiceclone';

// The encoded reference must fit in 10 MB of Base64.
const mimoVoiceSampleMaxBytes = 7500000;
const mimoSpeechModels = <String, AudioModelCapabilities>{
  mimoSpeechModel: AudioModelCapabilities(
    speech: true,
    supportsInstructions: true,
    voices: [
      'mimo_default',
      '冰糖',
      '茉莉',
      '苏打',
      '白桦',
      'Mia',
      'Chloe',
      'Milo',
      'Dean',
    ],
  ),
  mimoVoiceDesignModel: AudioModelCapabilities(
    speech: true,
    requiresVoice: false,
    requiresInstructions: true,
    supportsInstructions: true,
  ),
  mimoVoiceCloneModel: AudioModelCapabilities(
    speech: true,
    requiresVoice: false,
    requiresAudioReference: true,
    supportsInstructions: true,
    references: {
      'audio': AudioReferenceLimits(
        maxCount: 1,
        maxBytes: mimoVoiceSampleMaxBytes,
        mimeTypes: {'audio/wav', 'audio/x-wav', 'audio/mpeg', 'audio/mp3'},
      ),
    },
  ),
};

// https://www.volcengine.com/docs/6561/1257544
const doubaoTtsVoices = {
  'seed-tts-2.0': [
    'zh_female_vv_uranus_bigtts',
    'zh_female_xiaohe_uranus_bigtts',
    'zh_male_m191_uranus_bigtts',
  ],
  'seed-tts-1.0': [
    'zh_female_meilinvyou_moon_bigtts',
    'zh_male_shenyeboke_moon_bigtts',
  ],
};

// 模型与预设音色来源：https://openrouter.ai/api/v1/models?output_modalities=speech
// 单次制作正文限制为 4000 字符；更长内容由用户拆成独立片段。
const speechModels = <String, AudioModelCapabilities>{
  'heygen/heygen-voice-1-turbo:free': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'nadine',
      'tabitha',
      'bram',
      'gareth',
      'noelle',
      'meredith',
      'sabrina',
      'lucian',
      'weston',
      'vincent',
    ],
  ),
  'qwen/qwen-audio-3.0-tts-plus': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: ['longanlingxin', 'longanlufeng'],
  ),
  'qwen/qwen-audio-3.0-tts-flash': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: ['loongjohn', 'longanhuan_v3.6'],
  ),
  'minimax/speech-2.8-hd': AudioModelCapabilities(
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
      'English_PlayfulGirl',
      'English_ManWithDeepVoice',
      'English_MaturePartner',
      'English_FriendlyPerson',
      'English_MatureBoss',
      'English_Debator',
      'English_LovelyGirl',
      'English_Steadymentor',
      'English_Deep-VoicedGentleman',
      'English_Wiselady',
      'English_CaptivatingStoryteller',
      'English_DecentYoungMan',
      'English_SentimentalLady',
      'English_ImposingManner',
      'English_SadTeen',
      'English_PassionateWarrior',
      'English_WiseScholar',
      'English_Soft-spokenGirl',
      'English_SereneWoman',
      'English_ConfidentWoman',
      'English_PatientMan',
      'English_Comedian',
      'English_BossyLeader',
      'English_Strong-WilledBoy',
      'English_StressedLady',
      'English_AssertiveQueen',
      'English_AnimeCharacter',
      'English_Jovialman',
      'English_WhimsicalGirl',
      'English_Kind-heartedGirl',
    ],
  ),
  'google/gemini-3.8-flash-tts': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    supportsInstructions: true,
    voices: [
      'Zephyr',
      'Puck',
      'Charon',
      'Kore',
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
  'elevenlabs/eleven-v4': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    voices: [
      'george',
      'sarah',
      'adam',
      'alice',
      'bella',
      'bill',
      'brian',
      'callum',
      'charlie',
      'chris',
      'daniel',
      'eric',
      'harry',
      'jessica',
      'laura',
      'liam',
      'lily',
      'matilda',
      'river',
      'roger',
      'will',
    ],
  ),
  'fish-audio/s2.1-pro': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    supportsInstructions: true,
    references: {
      'audio': AudioReferenceLimits(
        maxCount: 1,
        maxBytes: 15 * 1024 * 1024,
        mimeTypes: {'audio/wav', 'audio/x-wav', 'audio/mpeg'},
      ),
    },
  ),
  'fish-audio/drama-3': AudioModelCapabilities(
    speech: true,
    maxPromptCharacters: 4000,
    supportsInstructions: true,
    references: {
      'audio': AudioReferenceLimits(
        maxCount: 1,
        maxBytes: 15 * 1024 * 1024,
        mimeTypes: {'audio/wav', 'audio/x-wav', 'audio/mpeg'},
      ),
    },
  ),
};
