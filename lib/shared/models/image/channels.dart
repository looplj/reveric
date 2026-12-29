// 职责: 组合图像渠道的型号映射、能力覆盖、请求默认值与协议要求，并按 provider 类型查找渠道型号。
// 关联文件:
//   lib/shared/models/image/catalog.dart
//   lib/shared/models/image/config.dart
//   lib/shared/services/ai/image.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json

import '../../localization/locale_keys.dart';
import '../ai_provider.dart'
    show AiProvider, AiProviderX, ModelIdSource, aiProviderTypeConfigFor;
import '../provider_model.dart';
import '../modelgo.dart';
import '../tokendance.dart';
import '../openrouter_media.dart';
import 'catalog.dart';
export 'catalog.dart';

enum ImageProtocol {
  comfyui,
  compshare_image,
  moss_image,
  agnes_image,
  qwen_image,
  ark_image,
  openrouter_image,
  atlascloud_image,
  openai_images,
  apibar_images,
  new_api_images,
  codex_image,
  gemini_image,
  purefox_media,
  minimax_image,
}

/// 只有对应协议才读取的渠道选项，每个协议一种类型。
sealed class ImageProtocolOptions {
  const ImageProtocolOptions();
}

enum MidjourneyProtocol { proxy, images, atlascloud }

class MidjourneyImageOptions extends ImageProtocolOptions {
  const MidjourneyImageOptions(this.protocol, {this.editModel});
  final MidjourneyProtocol protocol;

  /// 带参考图时改用的模型路由。只在 Atlas 登记。
  final String? editModel;
}

class AgnesImageOptions extends ImageProtocolOptions {
  const AgnesImageOptions({this.sizeTiersWithRatio = false});

  /// 尺寸按「档位 + 比例」两个参数发送，而不是像素值。
  final bool sizeTiersWithRatio;
}

class QwenImageOptions extends ImageProtocolOptions {
  const QwenImageOptions({this.usesImagesApi = false});

  /// 走 OpenAI 风格的 images/generations，否则走多模态生成接口。
  final bool usesImagesApi;
}

class ArkImageOptions extends ImageProtocolOptions {
  const ArkImageOptions({this.requiresSequentialDisabled = false});
  final bool requiresSequentialDisabled;
}

class AtlasCloudImageOptions extends ImageProtocolOptions {
  const AtlasCloudImageOptions({
    this.editModel,
    this.sizeSeparator = 'x',
    this.usesResolution = false,
    this.qualityLevels = const {},
  });

  /// 带参考图时改用的模型路由。
  final String? editModel;
  final String sizeSeparator;

  /// 用比例 + 分辨率档位代替像素尺寸。
  final bool usesResolution;
  final Set<String> qualityLevels;
}

class ImageChannelModel {
  const ImageChannelModel({
    required this.catalogId,
    this.discoveredCapabilities,
    this.includedInPresets = true,
    this._capabilities = const ImageModelCapabilities(),
    this._requestDefaults = const ImageRequestDefaults(),
    this.protocolOptions,
  });
  final String catalogId;
  final ImageModelCapabilities? discoveredCapabilities;
  final bool includedInPresets;
  final ImageModelCapabilities _capabilities;
  final ImageRequestDefaults _requestDefaults;
  final ImageProtocolOptions? protocolOptions;
  ImageModelCatalogEntry get model =>
      imageModelsCatalog[catalogId] ??
      const ImageModelCatalogEntry(
        capabilities: ImageModelCapabilities(unlimitedReferences: true),
      );
  ImageModelCapabilities get capabilities => model.capabilities
      .merge(discoveredCapabilities ?? const ImageModelCapabilities())
      .merge(_capabilities);
  ImageRequestDefaults get requestDefaults =>
      model.requestDefaults.merge(_requestDefaults);
}

// OpenRouter selects the output size and format unless explicitly requested.
const _openrouterDefaults = ImageRequestDefaults(
  size: ConfigValue(null),
  responseFormat: ConfigValue(null),
  outputFormat: ConfigValue(null),
);

/// APIBar 的公开模型目录按供应商实例登记，刷新时整份替换。
final apiBarImageModels = <String, Map<String, ImageChannelModel>>{};

final imageChannelModels = <ImageProtocol, Map<String, ImageChannelModel>>{
  ..._listedImageChannels,
  ImageProtocol.compshare_image: {
    'Qwen-Image-2.1': const ImageChannelModel(
      catalogId: 'Qwen-Image-2.1',
      capabilities: ImageModelCapabilities(
        referenceTransport: ImageReferenceTransport.uploaded,
        ratios: {'1:1', '16:9', '9:16', '4:3', '3:4', '3:2', '2:3'},
        resolutions: {'1K', '2K'},
        maxReferences: 10,
        unlimitedReferences: false,
        sizes: {
          '1K': {
            '1:1': '1024x1024',
            '16:9': '1376x768',
            '9:16': '768x1376',
            '4:3': '1200x896',
            '3:4': '896x1200',
            '3:2': '1264x848',
            '2:3': '848x1264',
          },
          '2K': {
            '1:1': '2048x2048',
            '16:9': '2752x1536',
            '9:16': '1536x2752',
            '4:3': '2400x1792',
            '3:4': '1792x2400',
            '3:2': '2528x1696',
            '2:3': '1696x2528',
          },
        },
      ),
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    // https://www.compshare.cn/docs/minimax-h3/api/minimax-h3-image-api
    'MiniMax-H3-Image': const ImageChannelModel(
      catalogId: 'MiniMax-H3-Image',
      capabilities: ImageModelCapabilities(
        referenceTransport: ImageReferenceTransport.uploaded,
        ratios: {
          '1:1',
          '16:9',
          '9:16',
          '21:9',
          '5:4',
          '4:3',
          '3:2',
          '2:3',
          '3:4',
          '4:5',
        },
        maxReferences: 10,
        maxPixels: ConfigValue(null),
        sizes: {
          '1K': {
            '1:1': '1024x1024',
            '16:9': '1376x768',
            '9:16': '768x1376',
            '21:9': '1568x672',
            '5:4': '1152x928',
            '4:3': '1184x896',
            '3:2': '1248x832',
            '2:3': '832x1248',
            '3:4': '896x1184',
            '4:5': '928x1152',
          },
          '2K': {
            '1:1': '2048x2048',
            '16:9': '2720x1536',
            '9:16': '1536x2720',
            '21:9': '3136x1344',
            '5:4': '2304x1824',
            '4:3': '2368x1760',
            '3:2': '2496x1664',
            '2:3': '1664x2496',
            '3:4': '1760x2368',
            '4:5': '1824x2304',
          },
          '4K': {
            '1:1': '4096x4096',
            '16:9': '5472x3072',
            '9:16': '3072x5472',
            '21:9': '6272x2688',
            '5:4': '4576x3648',
            '4:3': '4736x3552',
            '3:2': '5024x3360',
            '2:3': '3360x5024',
            '3:4': '3552x4736',
            '4:5': '3648x4576',
          },
        },
      ),
      requestDefaults: ImageRequestDefaults(responseFormat: ConfigValue(null)),
    ),
  },
  ImageProtocol.moss_image: {
    for (final id in ['moss-image-base-1.0', 'moss-image-sft-1.0'])
      id: ImageChannelModel(catalogId: id),
  },
  ImageProtocol.new_api_images: {
    'mj_imagine': ImageChannelModel(
      catalogId: 'midjourney',
      protocolOptions: MidjourneyImageOptions(MidjourneyProtocol.proxy),
    ),
    for (final id in [
      'midjourney-v8.2',
      'midjourney-v8.2-fast',
      'midjourney-v8.2-turbo',
    ])
      id: ImageChannelModel(
        catalogId: 'midjourney-v8.2',
        protocolOptions: MidjourneyImageOptions(MidjourneyProtocol.images),
      ),
    ..._pixelSizeChannels,
    for (final id in imageModelsCatalog.keys.where(
      (id) => id.startsWith('gemini-'),
    ))
      id: ImageChannelModel(catalogId: id, includedInPresets: false),
    'doubao-seedream-5-5': ImageChannelModel(
      catalogId: 'seedream-5.5',
      includedInPresets: false,
    ),
    'doubao-seedream-5-0-pro': ImageChannelModel(
      catalogId: 'seedream-5.0-pro',
      includedInPresets: false,
    ),
  },
  ImageProtocol.openai_images: {
    ..._pixelSizeChannels,
    for (final id in imageModelsCatalog['gpt-image-2.6']!.aliases)
      id: const ImageChannelModel(
        catalogId: 'gpt-image-2.6',
        includedInPresets: false,
      ),
  },
  ImageProtocol.codex_image: _pixelSizeChannels,
  ImageProtocol.gemini_image: _geminiChannels,
  ImageProtocol.purefox_media: {
    for (final id in [
      'gpt-image-2.6',
      ...imageModelsCatalog['gpt-image-2.6']!.aliases,
    ])
      id: const ImageChannelModel(
        catalogId: 'gpt-image-2.6',
        includedInPresets: false,
        capabilities: _purefoxImageCapabilities,
        requestDefaults: ImageRequestDefaults(
          complexity: ConfigValue(null),
          size: ConfigValue(null),
        ),
      ),
    'gemini-nano-banana-3': const ImageChannelModel(
      catalogId: 'gemini-nano-banana-3',
      includedInPresets: false,
      capabilities: _purefoxImageCapabilities,
      requestDefaults: ImageRequestDefaults(
        complexity: ConfigValue(null),
        size: ConfigValue(null),
      ),
    ),
  },
  // https://platform.minimax.io/docs/api-reference/image-generation-h3-generations
  ImageProtocol.minimax_image: {
    for (final id in ['MiniMax-H3-Image', 'MiniMax-H3-Image-Highspeed'])
      id: ImageChannelModel(catalogId: id),
  },
};

const _listedImageChannels = <ImageProtocol, Map<String, ImageChannelModel>>{
  // https://www.atlascloud.ai/docs/openapi-index
  ImageProtocol.atlascloud_image: {
    // https://static.atlascloud.ai/model/schema/youchuan-v8.2-text-to-image.json
    // https://static.atlascloud.ai/model/schema/youchuan-v8.2-image-to-image.json
    'youchuan/v8.2/text-to-image': ImageChannelModel(
      catalogId: 'midjourney-v8.2',
      capabilities: ImageModelCapabilities(
        maxReferences: 1,
        resolutions: {'auto', '2K'},
        ratios: {
          'auto',
          '1:1',
          '16:9',
          '9:16',
          '4:3',
          '3:4',
          '3:2',
          '2:3',
          '21:9',
          '9:21',
        },
      ),
      protocolOptions: MidjourneyImageOptions(
        MidjourneyProtocol.atlascloud,
        editModel: 'youchuan/v8.2/image-to-image',
      ),
    ),
    // https://static.atlascloud.ai/model/schema/openai-gpt-image-2.6-sunburst-text-to-image.json
    'openai/gpt-image-2.6-sunburst/text-to-image': ImageChannelModel(
      catalogId: 'gpt-image-2.6',
      capabilities: _atlasGptImageCapabilities,
      requestDefaults: _atlasGptImageDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'openai/gpt-image-2.6-sunburst/edit',
        qualityLevels: {'auto', 'low', 'medium', 'high', 'xhigh', 'max'},
      ),
    ),
    'openai/gpt-image-2.6-flare/text-to-image': ImageChannelModel(
      catalogId: 'gpt-image-2.6',
      capabilities: _atlasGptImageCapabilities,
      requestDefaults: _atlasGptImageDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'openai/gpt-image-2.6-flare/edit',
        qualityLevels: {'auto', 'low', 'medium', 'high', 'xhigh', 'max'},
      ),
    ),
    // https://static.atlascloud.ai/model/schema/openai-gpt-image-2.5-sunburst-text-to-image.json
    'openai/gpt-image-2.5-sunburst/text-to-image': ImageChannelModel(
      catalogId: 'gpt-image-2.5-sunburst',
      capabilities: _atlasGptImageCapabilities,
      requestDefaults: _atlasGptImageDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'openai/gpt-image-2.5-sunburst/edit',
        qualityLevels: {'auto', 'low', 'medium', 'high', 'xhigh', 'max'},
      ),
    ),
    'openai/gpt-image-2.5-flare/text-to-image': ImageChannelModel(
      catalogId: 'gpt-image-2.5-flare',
      capabilities: _atlasGptImageCapabilities,
      requestDefaults: _atlasGptImageDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'openai/gpt-image-2.5-flare/edit',
        qualityLevels: {'auto', 'low', 'medium', 'high', 'xhigh', 'max'},
      ),
    ),
    'bytedance/seedream-v5.0-pro/text-to-image': ImageChannelModel(
      catalogId: 'seedream-5.0-pro',
      capabilities: ImageModelCapabilities(
        ratios: {'1:1', '4:3', '3:4', '16:9', '9:16'},
        resolutions: {'1.5K', '2K'},
        sizes: {
          '1.5K': {
            '1:1': '1536x1536',
            '4:3': '1776x1328',
            '3:4': '1328x1776',
            '16:9': '2048x1152',
            '9:16': '1152x2048',
          },
          '2K': {
            '1:1': '2048x2048',
            '4:3': '2368x1776',
            '3:4': '1776x2368',
            '16:9': '2816x1584',
            '9:16': '1584x2816',
          },
        },
        maxReferences: 10,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
      ),
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'bytedance/seedream-v5.0-pro/edit',
        sizeSeparator: '*',
      ),
    ),
    'bytedance/seedream-v5.0-lite': ImageChannelModel(
      catalogId: 'seedream-5.0-lite',
      capabilities: ImageModelCapabilities(
        sizes: {
          '2K': {
            '1:1': '2048x2048',
            '4:3': '2304x1728',
            '3:4': '1728x2304',
            '16:9': '2848x1600',
            '9:16': '1600x2848',
          },
          '3K': {
            '1:1': '3072x3072',
            '4:3': '3456x2592',
            '3:4': '2592x3456',
            '16:9': '4096x2304',
            '9:16': '2304x4096',
          },
        },
      ),
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'bytedance/seedream-v5.0-lite/edit',
        sizeSeparator: '*',
      ),
    ),
    'google/nano-banana-2/text-to-image': ImageChannelModel(
      catalogId: 'gemini-3.1-flash-image',
      capabilities: _atlasBananaCapabilities,
      requestDefaults: _atlasBananaDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'google/nano-banana-2/edit',
        usesResolution: true,
      ),
    ),
    'google/nano-banana-pro/text-to-image': ImageChannelModel(
      catalogId: 'gemini-3-pro-image',
      capabilities: ImageModelCapabilities(
        ratios: _atlasBananaRatios,
        resolutions: {'1K', '2K', '4K'},
        sizes: {},
        maxReferences: 10,
      ),
      requestDefaults: _atlasBananaDefaults,
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'google/nano-banana-pro/edit',
        usesResolution: true,
      ),
    ),
    'openai/gpt-image-2/text-to-image': ImageChannelModel(
      catalogId: 'gpt-image-2',
      capabilities: ImageModelCapabilities(
        ratios: {'1:1', '3:2', '2:3'},
        resolutions: {'1K'},
        sizes: {
          '1K': {'1:1': '1024x1024', '3:2': '1536x1024', '2:3': '1024x1536'},
        },
        maxReferences: 10,
      ),
      requestDefaults: ImageRequestDefaults(size: ConfigValue('1024x1024')),
      protocolOptions: AtlasCloudImageOptions(
        editModel: 'openai/gpt-image-2/edit',
        qualityLevels: {'low', 'medium', 'high'},
      ),
    ),
  },
  ImageProtocol.agnes_image: {
    'agnes-image-2.0-flash': ImageChannelModel(
      catalogId: 'agnes-image-2.0-flash',
    ),
    'agnes-image-2.1-flash': ImageChannelModel(
      catalogId: 'agnes-image-2.1-flash',
      protocolOptions: AgnesImageOptions(sizeTiersWithRatio: true),
    ),
    'agnes-image-2.5-flash': ImageChannelModel(
      catalogId: 'agnes-image-2.5-flash',
      protocolOptions: AgnesImageOptions(sizeTiersWithRatio: true),
    ),
  },
  ImageProtocol.qwen_image: {
    'qwen-image-3.0-pro': ImageChannelModel(
      catalogId: 'qwen-image-3.0-pro',
      protocolOptions: QwenImageOptions(usesImagesApi: true),
    ),
    'qwen-image-3.0': ImageChannelModel(
      catalogId: 'qwen-image-3.0',
      protocolOptions: QwenImageOptions(usesImagesApi: true),
    ),
    'qwen-image-2.1-pro': ImageChannelModel(
      catalogId: 'qwen-image-2.1-pro',
      includedInPresets: false,
      protocolOptions: QwenImageOptions(usesImagesApi: true),
    ),
    'qwen-image-2.1-turbo': ImageChannelModel(
      catalogId: 'qwen-image-2.1-turbo',
      includedInPresets: false,
      protocolOptions: QwenImageOptions(usesImagesApi: true),
    ),
    'qwen-image-2.0-pro': ImageChannelModel(
      catalogId: 'qwen-image-2.0-pro',
      includedInPresets: false,
    ),
    'qwen-image-2.0': ImageChannelModel(
      catalogId: 'qwen-image-2.0',
      includedInPresets: false,
    ),
    'wan2.7-image-pro': ImageChannelModel(catalogId: 'wan2.7-image-pro'),
  },
  ImageProtocol.ark_image: {
    'doubao-seedream-5-5-261028': ImageChannelModel(catalogId: 'seedream-5.5'),
    'doubao-seedream-5-0-pro-260628': ImageChannelModel(
      catalogId: 'seedream-5.0-pro',
    ),
    'doubao-seedream-5-0-flash-260915': ImageChannelModel(
      catalogId: 'seedream-5.0-flash',
    ),
    'doubao-seedream-5-0-260128': ImageChannelModel(
      catalogId: 'seedream-5.0-lite',
      protocolOptions: ArkImageOptions(requiresSequentialDisabled: true),
    ),
    'doubao-seedream-4-5-251128': ImageChannelModel(
      catalogId: 'seedream-4.5',
      protocolOptions: ArkImageOptions(requiresSequentialDisabled: true),
    ),
    'doubao-seedream-4-0-250828': ImageChannelModel(
      catalogId: 'seedream-4.0',
      protocolOptions: ArkImageOptions(requiresSequentialDisabled: true),
    ),
  },
  ImageProtocol.openrouter_image: {
    // https://openrouter.ai/api/v1/images/models
    'qwen/qwen-image-2.1-turbo': ImageChannelModel(
      catalogId: 'qwen-image-2.1-turbo',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '1:4',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:1',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
        },
        resolutions: {'1K', '2K'},
        sizes: {},
        maxReferences: 4,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'krea/k3-edit': ImageChannelModel(
      catalogId: 'k3-edit',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    // OpenRouter 的 Google 生图端点不支持透传 thinkingLevel，空集盖掉目录里的思考强度档位。
    'google/gemini-nano-banana-3': ImageChannelModel(
      catalogId: 'gemini-nano-banana-3',
      capabilities: ImageModelCapabilities(complexityLevels: {}),
      requestDefaults: ImageRequestDefaults(
        size: ConfigValue(null),
        responseFormat: ConfigValue(null),
        outputFormat: ConfigValue(null),
        complexity: ConfigValue(null),
      ),
    ),
    'google/gemini-nano-banana-2.1': ImageChannelModel(
      catalogId: 'gemini-nano-banana-2.1',
      requestDefaults: _openrouterDefaults,
    ),
    'tencent/hy-image-v3.5-preview': ImageChannelModel(
      catalogId: 'hy-image-v3.5-preview',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'bytedance-seed/seedream-5-0-flash': ImageChannelModel(
      catalogId: 'seedream-5.0-flash',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
          '9:19.5',
          '19.5:9',
          '9:20',
          '20:9',
          '9:21',
          '21:9',
          'auto',
        },
        resolutions: {'1K', '2K'},
        sizes: {},
        maxReferences: 14,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'black-forest-labs/flux-3-image': ImageChannelModel(
      catalogId: 'flux-3-image',
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4.1-flash': ImageChannelModel(
      catalogId: 'recraft-v4.1-flash',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'inclusionai/ming-image-0.1-design': ImageChannelModel(
      catalogId: 'ming-image-0.1-design',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'openai/gpt-image-2.6-sunburst': ImageChannelModel(
      catalogId: 'gpt-image-2.6',
      capabilities: _openrouterGptImageCapabilities,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-2.6-flare': ImageChannelModel(
      catalogId: 'gpt-image-2.6',
      capabilities: _openrouterGptImageCapabilities,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-2.5-sunburst': ImageChannelModel(
      catalogId: 'gpt-image-2.5-sunburst',
      capabilities: _openrouterGptImageCapabilities,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-2.5-flare': ImageChannelModel(
      catalogId: 'gpt-image-2.5-flare',
      capabilities: _openrouterGptImageCapabilities,
      requestDefaults: _openrouterDefaults,
    ),
    'microsoft/mai-image-2.6': ImageChannelModel(
      catalogId: 'mai-image-2.6',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'microsoft/mai-image-2.6-flash': ImageChannelModel(
      catalogId: 'mai-image-2.6-flash',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'meta/muse-image': ImageChannelModel(
      catalogId: 'muse-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4-styles-pro': ImageChannelModel(
      catalogId: 'recraft-v4-styles-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4-styles': ImageChannelModel(
      catalogId: 'recraft-v4-styles',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'bytedance-seed/seedream-5-0-lite': ImageChannelModel(
      catalogId: 'seedream-5.0-lite',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
          '9:19.5',
          '19.5:9',
          '9:20',
          '20:9',
          '9:21',
          '21:9',
          'auto',
        },
        resolutions: {'2K', '4K'},
        sizes: {},
        maxReferences: 14,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'bytedance-seed/seedream-5-0-pro': ImageChannelModel(
      catalogId: 'seedream-5.0-pro',
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
          '9:19.5',
          '19.5:9',
          '9:20',
          '20:9',
          '9:21',
          '21:9',
          'auto',
        },
        resolutions: {'1K', '2K'},
        sizes: {},
        maxReferences: 14,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'x-ai/grok-imagine-image-2.0': ImageChannelModel(
      catalogId: 'grok-imagine-image-2.0',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'qwen/qwen-image-3-pro': ImageChannelModel(
      catalogId: 'qwen-image-3.0-pro',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '1:4',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:1',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
        },
        resolutions: {'1K', '2K'},
        sizes: {},
        maxReferences: 4,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'qwen/qwen-image-3': ImageChannelModel(
      catalogId: 'qwen-image-3.0',
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '1:4',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:1',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
        },
        resolutions: {'1K', '2K'},
        sizes: {},
        maxReferences: 4,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'microsoft/mai-image-2.5-pro': ImageChannelModel(
      catalogId: 'mai-image-2.5-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'krea/krea-2-large': ImageChannelModel(
      catalogId: 'krea-2-large',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'krea/krea-2-medium': ImageChannelModel(
      catalogId: 'krea-2-medium',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'krea/krea-2-medium-turbo': ImageChannelModel(
      catalogId: 'krea-2-medium-turbo',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'google/gemini-3.1-flash-lite-image': ImageChannelModel(
      catalogId: 'gemini-3.1-flash-lite-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-2': ImageChannelModel(
      catalogId: 'gpt-image-2',
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '3:2',
          '2:3',
          '4:3',
          '3:4',
          '16:9',
          '9:16',
          '21:9',
          'auto',
        },
        resolutions: {'auto'},
        sizes: {},
        maxReferences: 16,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-1-mini': ImageChannelModel(
      catalogId: 'gpt-image-1-mini',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {'1:1', '3:2', '2:3', 'auto'},
        resolutions: {'auto'},
        sizes: {},
        maxReferences: 16,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-image-1': ImageChannelModel(
      catalogId: 'gpt-image-1',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {'1:1', '3:2', '2:3', 'auto'},
        resolutions: {'auto'},
        sizes: {},
        maxReferences: 16,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'google/gemini-3.1-flash-image': ImageChannelModel(
      catalogId: 'gemini-3.1-flash-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'google/gemini-3-pro-image': ImageChannelModel(
      catalogId: 'gemini-3-pro-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'sourceful/riverflow-v2.5-pro': ImageChannelModel(
      catalogId: 'riverflow-v2.5-pro',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'sourceful/riverflow-v2.5-fast': ImageChannelModel(
      catalogId: 'riverflow-v2.5-fast',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('jpeg')),
    ),
    'microsoft/mai-image-2.5': ImageChannelModel(
      catalogId: 'mai-image-2.5',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'x-ai/grok-imagine-image-quality': ImageChannelModel(
      catalogId: 'grok-imagine-image-quality',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4.1-utility-pro': ImageChannelModel(
      catalogId: 'recraft-v4.1-utility-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4.1-utility': ImageChannelModel(
      catalogId: 'recraft-v4.1-utility',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4.1-pro': ImageChannelModel(
      catalogId: 'recraft-v4.1-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4.1': ImageChannelModel(
      catalogId: 'recraft-v4.1',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4-pro': ImageChannelModel(
      catalogId: 'recraft-v4-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v4': ImageChannelModel(
      catalogId: 'recraft-v4',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'recraft/recraft-v3': ImageChannelModel(
      catalogId: 'recraft-v3',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-5.4-image-2': ImageChannelModel(
      catalogId: 'gpt-5.4-image-2',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'google/gemini-3.1-flash-image-preview': ImageChannelModel(
      catalogId: 'gemini-3.1-flash-image-preview',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'sourceful/riverflow-v2-pro': ImageChannelModel(
      catalogId: 'riverflow-v2-pro',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'sourceful/riverflow-v2-fast': ImageChannelModel(
      catalogId: 'riverflow-v2-fast',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'black-forest-labs/flux.2-klein-4b': ImageChannelModel(
      catalogId: 'flux.2-klein-4b',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'bytedance-seed/seedream-4.5': ImageChannelModel(
      catalogId: 'seedream-4.5',
      includedInPresets: false,
      capabilities: ImageModelCapabilities(
        ratios: {
          '1:1',
          '1:2',
          '2:1',
          '2:3',
          '3:2',
          '3:4',
          '4:3',
          '4:5',
          '5:4',
          '9:16',
          '16:9',
          '9:19.5',
          '19.5:9',
          '9:20',
          '20:9',
          '9:21',
          '21:9',
          'auto',
        },
        resolutions: {'1K', '2K', '4K'},
        sizes: {},
        maxReferences: 14,
        minPixels: ConfigValue(null),
        maxPixels: ConfigValue(null),
        maxAspectRatio: ConfigValue(null),
      ),
      requestDefaults: _openrouterDefaults,
    ),
    'black-forest-labs/flux.2-max': ImageChannelModel(
      catalogId: 'flux.2-max',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'black-forest-labs/flux.2-flex': ImageChannelModel(
      catalogId: 'flux.2-flex',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'black-forest-labs/flux.2-pro': ImageChannelModel(
      catalogId: 'flux.2-pro',
      includedInPresets: false,
      requestDefaults: ImageRequestDefaults(outputFormat: ConfigValue('png')),
    ),
    'google/gemini-3-pro-image-preview': ImageChannelModel(
      catalogId: 'gemini-3-pro-image-preview',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-5-image-mini': ImageChannelModel(
      catalogId: 'gpt-5-image-mini',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'openai/gpt-5-image': ImageChannelModel(
      catalogId: 'gpt-5-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
    'google/gemini-2.5-flash-image': ImageChannelModel(
      catalogId: 'gemini-2.5-flash-image',
      includedInPresets: false,
      requestDefaults: _openrouterDefaults,
    ),
  },
};

bool usesGatewayGeminiImage(AiProvider provider, String model) =>
    provider.type == 'tokendance'
    ? tokenDanceImageApi(model, tokenDanceModel(provider, model)) ==
          TokenDanceImageApi.gemini
    : usesModelGoGeminiImage(provider, model);

ImageChannelModel? _tokenDanceImage(String? id, TokenDanceImageApi? api) {
  if (id == null) {
    return null;
  }
  if (api == TokenDanceImageApi.kling || api == TokenDanceImageApi.kling_long) {
    final longImage = api == TokenDanceImageApi.kling_long;
    return ImageChannelModel(
      catalogId: id,
      capabilities: ImageModelCapabilities(
        referenceTransport: ImageReferenceTransport.url,
        resolutions: const {'1K', '2K'},
        maxReferences: longImage ? 3 : null,
        unlimitedReferences: !longImage,
      ),
    );
  }
  return _gatewayImage(id, gemini: api == TokenDanceImageApi.gemini);
}

// ModelGo 和 TokenDance 的 Seedream 和 Qwen 参考图走 generations 的 JSON image 字段。
// https://modelgo.ai/docs/models/images/seedream
// https://modelgo.ai/docs/models/images/qwen-image
ImageChannelModel? _gatewayImage(String? modelId, {required bool gemini}) {
  final catalogId = recognizeImageModel(modelId);
  if (gemini) {
    return _geminiChannels[modelId] ?? _geminiChannels[catalogId];
  }
  if (catalogId == null) {
    return null;
  }
  if (catalogId.startsWith('seedream-')) {
    return ImageChannelModel(
      catalogId: catalogId,
      protocolOptions: const ArkImageOptions(),
      requestDefaults: const ImageRequestDefaults(
        promptOptimization: ConfigValue(null),
        outputFormat: ConfigValue(null),
      ),
    );
  }
  final qwen = imageChannelModels[ImageProtocol.qwen_image]![catalogId];
  if (qwen?.protocolOptions case QwenImageOptions(usesImagesApi: true)) {
    return qwen;
  }
  final openai = imageChannelModels[ImageProtocol.openai_images]!;
  return openai[modelId] ?? openai[catalogId];
}

/// 实例查表时校验网关连接指纹，避免换密钥后沿用上一份图片协议。
ImageChannelModel? lookupProviderImageChannel(
  AiProvider provider,
  String modelId,
) {
  if (provider.type == 'tokendance') {
    return _tokenDanceImage(
      modelId.trim(),
      tokenDanceImageApi(modelId, tokenDanceModel(provider, modelId)),
    );
  }
  if (provider.type == 'modelgo') {
    return _gatewayImage(
      modelId.trim(),
      gemini: usesModelGoGeminiImage(provider, modelId),
    );
  }
  return lookupImageChannelModel(
    provider.type,
    modelId,
    providerId: provider.id,
  );
}

/// 按 provider 类型查找渠道型号：先精确匹配渠道 ID；可接中转站的渠道再从 ID
/// 中识别目录型号。找不到时返回 null，是否允许使用由业务层决定。
ImageChannelModel? lookupImageChannelModel(
  String providerType,
  String? modelId, {
  String? providerId,
}) {
  if (providerType == 'apibar') {
    return apiBarImageModels[providerId]?[modelId?.trim()];
  }
  if (providerType == 'tokendance') {
    return _tokenDanceImage(
      modelId?.trim(),
      tokenDanceChannelImageApi(providerId, modelId),
    );
  }
  if (providerType == 'modelgo') {
    return _gatewayImage(
      modelId?.trim(),
      gemini: isModelGoGeminiImageForChannel(providerId, modelId),
    );
  }
  final config = aiProviderTypeConfigFor(providerType);
  final models = imageChannelModels[config?.imageProtocol];
  if (config == null || models == null) {
    return null;
  }
  final exact = models[modelId?.trim()];
  if (config.imageProtocol == ImageProtocol.openrouter_image &&
      modelId != null) {
    final catalogId = exact?.catalogId ?? recognizeImageModel(modelId);
    final discovered = openRouterImages[providerId]?[modelId.trim()];
    if (catalogId != null || discovered != null) {
      return ImageChannelModel(
        catalogId: catalogId ?? modelId,
        discoveredCapabilities: discovered,
        includedInPresets: exact?.includedInPresets ?? false,
        capabilities: const ImageModelCapabilities(
          sizes: {},
        ).merge(exact?._capabilities ?? const ImageModelCapabilities()),
        requestDefaults: exact?._requestDefaults ?? _openrouterDefaults,
        protocolOptions: exact?.protocolOptions,
      );
    }
  }
  if (exact != null || config.modelIdSource == ModelIdSource.registered) {
    return exact;
  }
  final catalogId = recognizeImageModel(modelId);
  return models.values
      .where((channel) => channel.catalogId == catalogId)
      .firstOrNull;
}

({ImageModelCapabilities capabilities, ImageRequestDefaults defaults})?
_imageSpec(AiProvider provider, String? modelId) {
  final channel = resolveImageModel(provider, modelId);
  if (channel != null) {
    return (
      capabilities: channel.capabilities,
      defaults: channel.requestDefaults,
    );
  }
  if (provider.isPluginProvider) {
    return null;
  }
  final entry = lookupImageModel(modelId);
  if (entry == null) {
    return null;
  }
  return (capabilities: entry.capabilities, defaults: entry.requestDefaults);
}

Set<String> imageComplexityLevels(AiProvider provider, String? modelId) =>
    _imageSpec(provider, modelId)?.capabilities.complexityLevels ?? const {};

/// 型号没有复杂度档位时返回 null。有档位但没选中、或选中值不在目录里时，用目录默认值。
String? imageComplexityFor(
  AiProvider provider,
  String? modelId,
  String? selected,
) {
  final spec = _imageSpec(provider, modelId);
  if (spec == null || spec.capabilities.complexityLevels.isEmpty) {
    return null;
  }
  if (selected != null &&
      spec.capabilities.complexityLevels.contains(selected)) {
    return selected;
  }
  final fallback = spec.defaults.complexity;
  if (fallback != null &&
      spec.capabilities.complexityLevels.contains(fallback)) {
    return fallback;
  }
  return null;
}

/// 目录外的档位返回 null，由界面直接显示原值。
String? imageComplexityLabelKey(String level) => switch (level) {
  'minimal' => LocaleKeys.commonComplexityMinimal,
  'low' => LocaleKeys.commonComplexityLow,
  'medium' => LocaleKeys.commonComplexityMedium,
  'high' => LocaleKeys.commonComplexityHigh,
  _ => null,
};

List<String> imageModelsForProvider(String providerType) {
  // 自定义配置也只保留用户从密钥目录选择的型号。
  if (providerType == 'modelgo' || providerType == 'tokendance') {
    return const [];
  }
  return imageChannelModels[aiProviderTypeConfigFor(
            providerType,
          )?.imageProtocol]
          ?.entries
          .where((entry) => entry.value.includedInPresets)
          .map((entry) => entry.key)
          .toList(growable: false) ??
      const [];
}

// OpenAI Images 与 Codex 按像素尺寸编码；渠道为自动尺寸目录补充像素规格。
final _pixelSizeChannels = {
  'image-advance': ImageChannelModel(
    catalogId: 'gpt-image-2',
    includedInPresets: false,
  ),
  for (final entry in imageModelsCatalog.entries)
    if (entry.value.capabilities.sizes.isNotEmpty &&
        entry.key != 'gpt-image-2.6')
      entry.key: ImageChannelModel(
        catalogId: entry.key,
        includedInPresets: false,
      ),
};

const _openrouterGptImageCapabilities = ImageModelCapabilities(sizes: {});

// Gemini 直连与网关共用 generateContent 契约，直接沿用目录登记的 Gemini 能力。
final _geminiChannels = {
  for (final id in imageModelsCatalog.keys.where(
    (id) => id.startsWith('gemini-'),
  ))
    id: ImageChannelModel(catalogId: id, includedInPresets: false),
};

const _atlasBananaRatios = {
  '1:1',
  '3:2',
  '2:3',
  '3:4',
  '4:3',
  '4:5',
  '5:4',
  '9:16',
  '16:9',
  '21:9',
};
const _atlasBananaCapabilities = ImageModelCapabilities(
  ratios: _atlasBananaRatios,
  resolutions: {'1K', '2K', '4K'},
  sizes: {},
  maxReferences: 14,
);
const _atlasBananaDefaults = ImageRequestDefaults(
  size: ConfigValue(null),
  outputFormat: ConfigValue('png'),
);

const _atlasGptImageCapabilities = ImageModelCapabilities(
  maxReferences: 16,
  // 这组 schema 没有 complexity，空集盖掉目录里 2.6 的复杂度档位。
  complexityLevels: {},
);
const _atlasGptImageDefaults = ImageRequestDefaults(
  size: gptImageCustomDefaultSize,
  outputFormat: ConfigValue('png'),
);

/// PureFox 媒体网关按像素 `size` 决定画幅与清晰度档位；`quality` 传 1K/2K/4K
/// 时上游不识别，会回落 1:1。画幅取站点 `/v1/models` 声明的集合。
const _purefoxImageCapabilities = ImageModelCapabilities(
  ratios: {'1:1', '4:3', '3:4', '16:9', '9:16', '21:9'},
  resolutions: {'1K', '2K', '4K'},
  maxReferences: 4,
  minPixels: ConfigValue(null),
  maxPixels: ConfigValue(null),
  maxAspectRatio: ConfigValue(null),
  // 这组端点没有复杂度档位，空集盖掉目录里 2.6 的复杂度档位。
  complexityLevels: {},
  sizes: {
    '1K': {
      '1:1': '1024x1024',
      '4:3': '1024x768',
      '3:4': '768x1024',
      '16:9': '1536x864',
      '9:16': '864x1536',
      '21:9': '1536x658',
    },
    '2K': {
      '1:1': '2048x2048',
      '4:3': '2048x1536',
      '3:4': '1536x2048',
      '16:9': '2048x1152',
      '9:16': '1152x2048',
      '21:9': '3072x1316',
    },
    '4K': {
      '1:1': '4096x4096',
      '4:3': '4096x3072',
      '3:4': '3072x4096',
      '16:9': '4096x2304',
      '9:16': '2304x4096',
      '21:9': '6144x2632',
    },
  },
);
