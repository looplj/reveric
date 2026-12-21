export interface SponsorItem {
  id: string;
  tier: 'featured' | 'partner';
  name: string;
  tagline: string;
  logo: string;
  logoAlt: string;
  description: string;
  perk: string;
  ctaLabel: string;
  ctaUrl: string;
  websiteLabel: string;
  websiteUrl: string;
  docsLabel: string;
  docsUrl: string;
}

export const SPONSORS: SponsorItem[] = [
  {
    id: 'modelgo',
    tier: 'featured',
    name: 'ModelGo',
    tagline: '大模型聚合平台',
    logo: '/assets/sponsors/modelgo-logo.svg',
    logoAlt: 'ModelGo',
    description:
      '一站式 AI 模型聚合平台，一个 API Key 畅连 Claude、GPT、Gemini、DeepSeek 及图片、语音、视频最新多模态模型。提供 7×24 小时技术支持，费用逐笔可查，支持可视化看板与预算消费上限管理。',
    perk: '通过专属链接注册，享 3.4 折 Seedance、GPT / Claude / Gemini / DeepSeek 5 折，首充最高赠 25 美金。',
    ctaLabel: '通过专属链接注册',
    ctaUrl:
      'https://modelgo.ai/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
    websiteLabel: 'modelgo.ai',
    websiteUrl:
      'https://modelgo.ai/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
    docsLabel: 'ModelGo 文档',
    docsUrl:
      'https://modelgo.ai/zh/docs/quickstart/overview/?utm_source=reveric&utm_medium=sponsorship&utm_content=readme&campaign_id=reveric&ad_group_id=readme',
  },
  {
    id: '88api',
    tier: 'featured',
    name: '88API',
    tagline: 'Token 聚合平台',
    logo: '/assets/sponsors/88api-banner.png',
    logoAlt: '88API Token 聚合平台',
    description:
      '香港企业运营的一站式多模型 API 平台，统一接入文本、图片、语音与视频模型，覆盖内容创作、配音、生图与视频生成等工作流。提供高质量 DeepSeek 算力，支持国际主流付款、开票及企业级稳定服务。',
    perk: '通过专属链接注册，领取专属赠送额度，享 DeepSeek V4.1 Flash 官方五折与 Nano Banana 2 / Seedance 2.0 优惠直连。',
    ctaLabel: '通过专属链接注册',
    ctaUrl: 'https://88api.net/sign-up?aff=5q8X',
    websiteLabel: '88api.net',
    websiteUrl: 'https://88api.net/',
    docsLabel: '88API 接口文档',
    docsUrl: 'https://88api.net/zh/docs/api/',
  },
  {
    id: 'metaso',
    tier: 'partner',
    name: '秘塔科技',
    tagline: '视频生成 API',
    logo: '/assets/sponsors/metaso-banner.png',
    logoAlt: '秘塔科技',
    description:
      '8000 张 GPU 支撑 MiniMax H3：768P 低至 0.01 元/秒，1080P 低至 0.016 元/秒，直出 30 秒，兼容 OpenAI 与 ComfyUI；HappyWan 限时 5.8 折。',
    perk: '通过 Reveric 专属链接注册，领赠额及优惠。',
    ctaLabel: '领取专属优惠',
    ctaUrl: 'https://metaso.cn/minimax-h3/?s=Reveric',
    websiteLabel: 'metaso.cn',
    websiteUrl: 'https://metaso.cn/minimax-h3/?s=Reveric',
    docsLabel: '秘塔 API 文档',
    docsUrl: 'https://metaso.cn/minimax-h3/api-docs',
  },
  {
    id: 'compshare',
    tier: 'partner',
    name: '优云智算',
    tagline: 'MiniMax H3',
    logo: '/assets/sponsors/compshare-logo.png',
    logoAlt: '优云智算',
    description:
      '提供 MiniMax H3 视频生成，768P 低至 0.08 元/秒。支持文生视频、首尾帧和全能参考，最长 30 秒、最高超分至 4K，支持 API 调用、企业高并发与自助开票。',
    perk: '通过 Reveric 专属链接注册，领取免费额度。',
    ctaLabel: '领取免费额度',
    ctaUrl: 'https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric',
    websiteLabel: 'compshare.cn',
    websiteUrl: 'https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric',
    docsLabel: 'H3 视频 API 文档',
    docsUrl: 'https://www.compshare.cn/docs/minimax-h3/api/minimax-h3-video-api',
  },
  {
    id: '91token',
    tier: 'partner',
    name: '91Token',
    tagline: '多模态模型 API',
    logo: '/assets/sponsors/token91-logo.png',
    logoAlt: '91Token',
    description:
      '一站式 AI 大模型聚合与 API 服务平台，汇集 OpenAI、Claude、Gemini 等全球主流 AI 模型，支持生图和视频创作，为个人开发者、企业及团队提供便捷的 AI 接入服务。',
    perk: '前往 91Token 创建密钥，免费领取 5 刀体验金。',
    ctaLabel: '免费领取体验金',
    ctaUrl: 'https://91token.com/keys',
    websiteLabel: '91token.com',
    websiteUrl: 'https://91token.com/',
    docsLabel: '获取 API Key',
    docsUrl: 'https://91token.com/keys',
  },
];
