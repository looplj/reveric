// 职责: 维护供应商公开品牌资源和渠道入口。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/widgets/settings/provider_overview.dart
//   lib/shared/widgets/settings/provider_logo.dart

const apiBarOrigin = 'https://apibar.net';

const providerChannelUrls = {
  'apibar': '$apiBarOrigin/console/#/keys',
  'mimo': 'https://mimo.mi.com/platform/console',
  'metaso': 'https://metaso.cn/minimax-h3/?s=Reveric',
  'compshare':
      'https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric',
  'purefox': 'https://purefox.org/keys',
  'purefox_media': 'https://img.purefox.org/',
  'api88': 'https://88api.net/sign-up?aff=5q8X',
  'apikey': 'https://apikey.fun/register?aff=axonhub',
  'noonoo': 'https://noonoo.ai/login?aff=Y3u6',
  'infistar': 'https://infistar.cc/register?aff=FQHYXMMS&ref_source=link',
  'ooki': 'https://ookiapi.com/',
  'token91': 'https://91token.com/keys',
  'openai': 'https://platform.openai.com/api-keys',
  'tokendance': 'https://tokendance.space/keys',
  'modelgo':
      'https://modelgo.ai/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
  'openrouter': 'https://openrouter.ai/settings/keys',
  'aiapi_network': 'https://aiapi.network/keys',
  'xai': 'https://console.x.ai/',
  'anthropic': 'https://platform.claude.com/settings/keys',
  'qwen': 'https://platform.qianwenai.com/api-keys',
  'qwen_token_plan':
      'https://www.qianwenai.com/benefits/tokenplan?shareCode=subTask..12980046..10274..,subTask..12980046..10274..',
  'gemini': 'https://aistudio.google.com/apikey',
  'deepseek': 'https://platform.deepseek.com/api_keys',
  'moonshot': 'https://platform.kimi.com/console/api-keys',
  'zhipu': 'https://z.ai/manage-apikey/apikey-list',
  'doubao': 'https://console.volcengine.com/ark/region:cn-beijing/apiKey',
  'volcengine': 'https://console.volcengine.com/ark/region:cn-beijing/apiKey',
  'doubao_audio':
      'https://console.volcengine.com/speech/new/setting/apikeys?projectName=default',
  'minimax': 'https://platform.minimax.io/console/access',
  'agnes': 'https://platform.agnes-ai.com/',
  'bach': 'https://www.bach.art/api/keys',
  'atlascloud': 'https://www.atlascloud.ai?ref=6MQKFA',
  'sand_ai': 'https://platform.sand.ai/',
};

const providerLogoAssets = <String, String>{
  'apibar': 'assets/icons/providers/apibar.svg',
  'openai': 'assets/icons/providers/openai.png',
  'openai_compatible': 'assets/icons/providers/openai.png',
  'anthropic': 'assets/icons/providers/anthropic.png',
  'deepseek': 'assets/icons/providers/deepseek.png',
  'qwen': 'assets/icons/providers/qwen.png',
  'qwen_token_plan': 'assets/icons/providers/qwen.png',
  'gemini': 'assets/icons/providers/gemini.png',
  'moonshot': 'assets/icons/providers/moonshot.png',
  'zhipu': 'assets/icons/providers/zhipu.svg',
  'doubao': 'assets/icons/providers/doubao.png',
  'volcengine': 'assets/icons/providers/volcengine.png',
  'doubao_audio': 'assets/icons/providers/doubao.png',
  'minimax': 'assets/icons/providers/minimax.png',
  'mimo': 'assets/icons/providers/mimo.png',
  'tokendance': 'assets/icons/providers/tokendance.svg',
  'modelgo': 'assets/icons/providers/modelgo.png',
  'openrouter': 'assets/icons/providers/openrouter.png',
  'aiapi_network': 'assets/icons/providers/aiapi_network.svg',
  'xai': 'assets/icons/providers/xai.png',
  'agnes': 'assets/icons/providers/agnes.png',
  'bach': 'assets/icons/providers/bach.png',
  'atlascloud': 'assets/icons/providers/atlascloud.png',
  'sand_ai': 'assets/icons/providers/sand_ai.png',
  'api88': 'assets/icons/providers/api88.png',
  'apikey': 'assets/icons/providers/apikey.png',
  'noonoo': 'assets/icons/providers/noonoo.svg',
  'infistar': 'assets/icons/providers/infistar.png',
  'ooki': 'assets/icons/providers/ooki.png',
  'token91': 'assets/icons/providers/token91.png',
  'metaso': 'assets/icons/providers/metaso.png',
  'compshare': 'assets/icons/providers/compshare.png',
  'purefox': 'assets/icons/providers/purefox.png',
  'purefox_media': 'assets/icons/providers/purefox_media.png',
  'comfyui': 'assets/icons/providers/comfyui.svg',
};

String? providerLogoAsset(String type) =>
    providerLogoAssets[type == 'codex' ? 'openai' : type];
