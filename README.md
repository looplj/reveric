<div align="center">

# Reveric | 幻界

### AI Native 桌面创作工作台，读懂整部作品，和你一起从小说写到成片

<p align="center">
  <a href="https://qm.qq.com/q/Ap8pfOWHDO"><img src="https://img.shields.io/badge/QQ%20%E4%BA%A4%E6%B5%81%E7%BE%A4-924148054-12B7F5?style=for-the-badge&logo=qq&logoColor=white&labelColor=0E7FC9" alt="加入 QQ 交流群" height="40"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> •
  <a href="README.en-US.md">English</a> •
  <a href="README.ja-JP.md">日本語</a> ｜
  <a href="https://reveric.app">官网</a> •
  <a href="https://reveric.app/#gallery">作品展映</a> •
  <a href="#核心特性">核心特性</a> •
  <a href="#全流程展示">全流程展示</a> •
  <a href="#模型支持">模型支持</a> •
  <a href="#下载安装">下载安装</a> •
  <a href="#快速开始">快速开始</a> •
  <a href="#反馈与交流">反馈与交流</a> •
  <a href="#许可证">许可证</a>
</p>

</div>

---

## 赞助

感谢以下团队对 Reveric 项目的支持：

<table width="100%">
  <tr>
    <td width="33.3%" align="center" valign="top">
      <a href="https://88api.net/sign-up?aff=5q8X">
        <img src=".github/images/88api-banner.png" alt="88API Token 聚合平台" height="60"/>
        <br/>
        <strong>88API Token 聚合平台</strong>
      </a>
      <p align="left">香港企业运营的一站式多模型 API 平台，统一接入文本、图片、语音与视频模型。提供高质量 <strong>DeepSeek 算力</strong>，支持国际主流付款、开票及企业级稳定服务。</p>
      <p align="left">🎁 <a href="https://88api.net/sign-up?aff=5q8X">通过专属链接注册</a>，领取专属赠送额度。</p>
      <p align="left">
        官网：<a href="https://88api.net/">88api.net</a><br/>
        文档：<a href="https://88api.net/zh/docs/api/">88API 接口文档</a>
      </p>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://metaso.cn/minimax-h3/?s=Reveric">
        <img src=".github/images/metaso-banner.png" alt="秘塔科技" height="60"/>
        <br/>
        <strong>秘塔科技 · 视频生成 API</strong>
      </a>
      <p align="left">8000 张 GPU 支撑 MiniMax H3：<strong>768P 低至 0.01 元/秒，1080P 低至 0.016 元/秒</strong>，直出 30 秒，兼容 <strong>OpenAI 协议</strong>与 <strong>ComfyUI</strong>；<strong>HappyWan</strong> 限时 <strong>5.8 折</strong>。</p>
      <p align="left">🎁 <a href="https://metaso.cn/minimax-h3/?s=Reveric">通过 Reveric 专属链接注册</a>，即可领取赠送额度及专属优惠。</p>
      <p align="left">
        官网：<a href="https://metaso.cn/minimax-h3/?s=Reveric">metaso.cn</a><br/>
        文档：<a href="https://metaso.cn/minimax-h3/api-docs">秘塔 API 文档</a>
      </p>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">
        <img src=".github/images/compshare-logo.png" alt="优云智算" height="60"/>
        <br/>
        <strong>优云智算 · MiniMax H3</strong>
      </a>
      <p align="left">提供 MiniMax H3 视频生成，<strong>768P 低至 0.08 元/秒</strong>。支持文生视频、首尾帧和全能参考，最长 30 秒、最高超分至 4K，支持 API 调用、企业高并发与自助开票。</p>
      <p align="left">🎁 <a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">通过 Reveric 专属链接注册</a>，领取免费额度。</p>
      <p align="left">
        官网：<a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">compshare.cn</a><br/>
        文档：<a href="https://www.compshare.cn/docs/minimax-h3/api/minimax-h3-video-api">H3 视频 API 文档</a>
      </p>
    </td>
  </tr>
</table>


---

## 项目简介

**Reveric（幻界）是一个本地优先、以智能体为核心的桌面创作工作台，覆盖长篇小说、剧本改编与短剧/漫剧制片。** 整部作品保存在你的设备上，同时也是智能体的工作区：写章节、改剧本、铺分镜、调机位、剪成片，说一句话，它就在作品里动手完成。

- **按需读取整部作品**：智能体自己检索需要的章节和设定，不用把人物小传复制进对话框。
- **智能体操作所有模块**：小说、剧本、画布、3D 导演台、剪辑台，智能体都能直接上手操作。
- **素材自动生成**：角色定妆、分镜参考图、视频片段与音频，由智能体调用模型直接生成到画布上。
- **本地优先，模型自选（BYOK）**：作品数据保存在本地 SQLite，模型直连 OpenAI、Anthropic、Gemini、DeepSeek、Seedance、HappyWan、H3、MAGI-2、Bach 或自建网关。

![Reveric 主界面](.github/images/home.png)

---

## 作品展映 · 画布画廊

桌面端内置**画布画廊**，创作者可以上传自己的画布工程（含剧本、定妆设定、分镜节点、音视频素材与 AI 对话记录），也能浏览并一键复制到本地书架直接复用或二创。

前往官网 **[reveric.app/#gallery](https://reveric.app/#gallery)** 可在线试映精选作品成片，并切换查看背后的画布节点与设定：

<table width="100%">
  <tr>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/duantianhe_poster.webp" alt="断天河" />
      </a>
      <br />
      <strong>断天河（29s 成片）</strong>
      <br />
      <sub>仙侠动作 · 14 节点 · 完整剧本、定妆四视图与三段直剪</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/shuangshu_board.webp" alt="双姝之战画布节点图" />
      </a>
      <br />
      <strong>双姝之战（51s 成片）</strong>
      <br />
      <sub>奇幻哥特 · 24 节点 · 含全套画布拓扑与三幕连剪</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/mori_poster.webp" alt="末日圣母回收指南" />
      </a>
      <br />
      <strong>末日圣母回收指南（81s 成片）</strong>
      <br />
      <sub>末世短剧 · 36 节点 · 多机位分镜与多轨成片剪辑</sub>
    </td>
  </tr>
</table>

---

## 核心特性

| 阶段 / 模块 | 工作台能力 | 智能体在这里做什么 |
| :--- | :--- | :--- |
| **小说创作** | 章节大纲、自动保存、历史版本对比、多维设定库（人物/势力/伏笔/地图）、实体关系图谱 | 基于完整设定扩写、润色、改写章节；提取章节事实、核验连续性，维护人物与关系变化 |
| **剧本改编** | 专业剧本排版，场次、角色、对话、动作与转场等核心元素 | 对照原著提炼场景、拆分剧集、编写台词与动作指示 |
| **无限画布** | 节点式铺展分镜段落、角色定妆、音视频资产与生图流 | 从剧本生成分镜节点，编写提示词，调用图像 / 视频模型产出素材 |
| **3D 导演台** | 3D 布景、角色摆位、机位与运镜调度、时间轴预演 | 布置机位、切镜与运镜，抽帧检查构图，作为视频生成参考 |
| **多轨剪辑** | 6 轨时间线（视频、叠加、对白、音效、音乐、字幕），分割与成片导出 | 自动剪辑：素材上轨、分割修剪、加字幕、分离音频、调整画幅，渲染预览 |

---

## 全流程展示

### 1. 智能体：整部作品都能交给它

作品里的每个模块，智能体都能直接操作。说一句话，它就在对应的编辑器里动手。

- **小说**：读前文和设定，写章节、改章节，创建人物、势力与伏笔，维护关系图谱，核对前后连续性。
- **剧本**：对照原著改编，拆分剧集与场次，编写对白与动作。
- **画布**：按剧本铺开分镜节点，编写提示词，生成角色定妆、参考图与视频片段。
- **3D 导演台**：布置机位、切镜与运镜，抽帧检查画面构图。
- **剪辑台**：自动剪辑与素材处理，把素材排上时间线，分割、修剪、排序片段，添加字幕、分离音频、替换素材、调整画幅，渲染预览并抽帧检查。

文风、视角、禁忌写法可以写成规则让它长期遵守，也可以安装或导入技能扩展它的能力。

![AI 聊天与智能体](.github/images/chat.png)

---

### 2. 小说创作：深度世界观与动态关系图谱

章节、大纲、人物、伏笔、素材、世界观设定、地图和图鉴放在同一个作品工作区里，彼此关联，也全部向智能体开放。作者负责把握节奏、取舍与定稿。

- **章节编辑**：树状大纲导航、自动保存、历史版本快照、一键专业排版。
- **故事资产**：人物、势力、技能、伏笔、地点与地图，关系图谱记录角色关系的演变与重要节点。
- **AI 协作**：让智能体读完前文和设定再扩写、润色或改写情节；写完一章后，还能让它提取关键事实、核验前后连续性，避免设定吃书。

![小说编辑器](.github/images/novel_editor.png)

---

### 3. 剧本改编：专业剧本编辑器

支持以已有小说为原著创建改编剧本。编辑器遵循影视行业标准，包含场次、动作、角色、括号、对话、转场、字幕等核心元素：

- **标准化排版**：自如流转场次、动作、角色、对话与转场，写作思路不被打断。
- **原著对照**：左侧阅读小说原著，右侧编写剧本；智能体可以跨作品读取原著，提炼场景、台词与动作指示。

![剧本编辑器](.github/images/screenplay.png)

---

### 4. 短剧制片 · 无限画布：视觉化分镜与多模态资产

将剧本转换为视听语言的创作中枢。角色定妆照、场次节拍、分镜段落和生成的图片、音频、视频，均以节点形式在无限画布上铺开：

- **节点流转**：镜头上下游引用关系与生图提示词一目了然。
- **智能体生成**：让智能体按剧本拆分镜、写提示词、批量生成参考图与视频片段。
- **多模态管理**：集中管理参考图、定妆形象与镜头批次，告别散落的本地文件夹。

![无限画布](.github/images/canvas.png)

---

### 5. 短剧制片 · 3D 导演台：镜头调度与空间预演

内置 3D 空间预演引擎，像真正的导演一样在现场调度：

- **空间布景与角色站位**：在三维场景中摆放角色与道具，确认视线关系与空间构图。
- **机位与运镜设计**：自由设置特写、全景、正反打机位，规划推拉摇移运镜轨迹。
- **时间轴预演**：按时间轴切镜预演整场戏，导出构图参考图或预演动图，作为视频生成的参考。
- **交给智能体**：让智能体按剧本布置机位、安排切镜与运镜，并抽帧检查构图。

![3D 导演台](.github/images/director.png)

---

### 6. 短剧制片 · 剪辑台：多轨音视频一体化导出

专为短剧与漫剧打造的多轨非线性剪辑环境：

- **6 轨专业时间线**：涵盖视频主轨、画面叠加轨、角色对白轨、环境音效轨、背景音乐轨与多语言字幕轨。
- **精准编辑操作**：支持剪刃分割、波纹删除与多段吸附。
- **一键成片输出**：剪辑完成后直接导出成片视频，无需外部软件中转。
- **交给智能体**：智能体自动把画布上的素材排进时间线，完成分割修剪、字幕与音频处理，并渲染预览。

![剪辑台](.github/images/editing.png)

---

## 模型支持

Reveric 坚持 Local-First 与 BYOK（Bring Your Own Key）理念。无论是文学创作还是短剧制片，创作者对模型选择拥有完全自主权。

### 1. 文本与推理模型 (LLM & Reasoning)

| 提供商 / 渠道 | 支持能力 | 接入协议 | 适用场景 |
| :--- | :--- | :--- | :--- |
| **Anthropic** | 文本生成、对话、工具调用 | 官方 API 协议 | 长篇小说推演、细腻文学润色、剧本对白创作（推荐 Claude 3.5 Sonnet） |
| **OpenAI** | 文本生成、多模态、工具调用 | 官方 API 协议 | 剧情大纲架构、角色推演、智能体调度（GPT-4o, o1, GPT-4 Turbo） |
| **Google Gemini** | 文本生成、超长上下文、多模态 | 官方 API 协议 | 超长篇小说全景分析、分镜视觉参考解析（Gemini 1.5 Pro / Flash） |
| **DeepSeek** | 文本生成、深度推理 | OpenAI 兼容协议 | 高性价比剧情逻辑推理、伏笔设计与反转构思（DeepSeek-V3 / R1） |
| **国内主流厂商** | 文本生成、中文理解 | OpenAI 兼容协议 | 智谱 GLM、阿里通义千问、月之暗面 Kimi、MiniMax 等 |
| **本地 / 自建网关** | 离线推理、模型聚合分发 | OpenAI / Anthropic 兼容协议 | Ollama、LocalAI、AxonHub、OneAPI、NewAPI 等 |

### 2. 图像生成模型 (Image Generation)

Reveric 在无限画布与故事图鉴中深度支持主流图像生成模型，用于角色定妆、分镜视觉参考、场景道具与概念插画创作：

| 图像模型 / 厂商 | 代表型号 | 核心控制能力 | 接入方式 |
| :--- | :--- | :--- | :--- |
| **字节豆包 / 即梦 (Seedream)** | Seedream 5.5, 5.0 (Pro/Flash/Lite), 4.5, 4.0 | 2K-4K 高清分辨率、最高 14+ 图参考、多种画幅比例自适应 | 火山引擎 Ark 官方渠道 / API |
| **阿里通义万相 & 通义千问** | Wan 2.7 Image Pro, Qwen Image 3.0 (Pro) / 2.1 | 最高 4K 输出、多图参考融合、高精度图像重绘与局部编辑 | 阿里云百炼 / DashScope / 优云智算 / 兼容接口 |
| **OpenAI** | GPT Image (gpt-image-2.6 / 2.5 / 2 / 1.5), DALL-E 3 | 2K-4K 渲染、概念插画设计、角色一致性参考 | 官方 API 协议 |
| **Google Gemini** | Gemini 3.1 Flash Image, Gemini 3 Pro Image, Gemini Nano Banana 2.1 | 极速生图、多模态参考解析、丰富构图比例 | 官方 API 协议 |
| **MiniMax / Agnes / 其他图像模型** | MiniMax-H3-Image, Agnes Image 2.5 / 2.1 Flash, FLUX 3 / FLUX.2, Midjourney v8.2 | 1K-4K 输出、多图参考融合与风格化插画 | MiniMax / 优云智算 / Agnes AI / OpenRouter / AtlasCloud |
| **聚合网关与自建服务** | 支持以上各类图像模型调度 | 统一请求封装、动态负载分发与故障转移 | OpenRouter, AtlasCloud, 88API, PureFox, AxonHub, OneAPI |

### 3. 视频生成模型 (Video Generation)

Reveric 为短剧制片与无限画布深度集成了主流视频生成大模型，支持首尾帧锁定、多模态参考、视频编辑与续写、多画幅比例与运镜调度：

| 视频模型 / 厂商 | 代表型号 | 核心控制能力 | 接入方式 |
| :--- | :--- | :--- | :--- |
| **字节豆包 / 即梦 (Seedance)** | Doubao Seedance 2.5 / 2.5 Flash / 2.0 (Fast/Mini) | 首尾帧驱动、多模态参考（最高 50 个素材，含最多 30 图）、最长 30 秒、音画同步 | 火山引擎 Ark 官方渠道 / AtlasCloud / OpenRouter / 88API / 秘塔科技 |
| **阿里通义万相 (HappyWan / Wan)** | HappyWan / HappyWan Prime, Wan 3.0 / 3.0 Prime, Wan 2.7 / 2.6, HappyHorse 1.1 | 最长 45 秒（HappyWan）、视频编辑与视频续写、多模态参考（最高 70 个素材）、音画同步 | 千问 / 阿里云百炼 (DashScope) / AtlasCloud / 88API / 秘塔科技 |
| **Bach** | Bach-1.0-Pro, Bach-1.0-Pro-Ads | 1080P / 4K 超清、5–16 秒、首尾帧、多模态参考（最多 12 个）、视频编辑与原生音画同步 | Bach 官方 API |
| **Sand AI (MAGI-2)** | MAGI-2 | 1080P、4–30 秒、首尾帧、多模态参考（最多 20 个图/视频/音频）、原生音画同步 | Sand AI 官方 API / AtlasCloud / 88API |
| **MiniMax 海螺 (H3 / Hailuo)** | MiniMax H3 (Max/Fast), Hailuo 2.3 | 原生 2K 与 4K 超分、最长 30 秒、音画同步、首尾帧与多模态参考（最多 12 个） | MiniMax 官方 API / 秘塔科技 / 优云智算 / AtlasCloud / OpenRouter |
| **快手可灵 (Kling)** | Kling v4.0, Kling v3.0 (Pro/Std/4K/Turbo), Kling O3 / O1 | 4K 超清、最长 30 秒（v4.0）、首尾帧与中间帧控制、多图/视频参考、多种画幅比例 | AtlasCloud / OpenRouter / 兼容网关 |
| **其他主流视频模型** | Google Veo 3.1, Vidu Q4 Preview / Q3, Agnes Video 2.5, Grok Imagine Video 1.5, Runway Gen-4.5, PixVerse V6 / C1 | 覆盖 2K-4K 生成、首尾帧锁定、多图参考与多种风格化视频生成 | Agnes AI / OpenRouter / AtlasCloud / 88API / 兼容网关 |
| **聚合网关与自建服务** | 支持以上各类视频模型调度 | 一套协议统一调度多种视频模型，自动故障切换 | OpenRouter, AtlasCloud, 88API, 91Token, PureFox, AxonHub, OneAPI |

---

## 下载安装

在 [Releases](https://github.com/looplj/reveric/releases/latest) 页面获取对应平台的预编译安装包：

| 操作系统 | 推荐环境 | 安装包格式 | 说明 |
| :--- | :--- | :--- | :--- |
| **macOS** | macOS 12.0 及以上（Apple Silicon arm64，或 Intel x86_64） | `.dmg` | 拖拽至 Applications 即可运行 |
| **Windows** | Windows 10 / 11 64-bit | `-setup.exe` | 运行安装向导即可完成配置 |
| **Android** | Android 8.0 及以上 (ARM64) | `.apk` | 移动端随行阅读与灵感速记 |

> **提示**：应用数据完全存储在本地（SQLite 数据库与本地工程文件夹）。升级新版本时直接覆盖安装即可，历史作品与设定会自动安全保留。

---

## 快速开始

只需四步，开启你的 AI 协同创作之旅：

1. **配置模型服务**
   打开左侧底部「设置」➔「模型设置」，添加你常用的 AI 供应商并填入 API Key 与 Base URL，测试连通后启用。
2. **创建你的作品**
   在首页点击「新建作品」，可选择小说或剧本；也可以通过「快速开书」输入灵感由 AI 协助生成开篇设定，或直接导入已有的 TXT 原稿。
3. **和智能体聊出设定**
   进入作品后，内置的创作向导会在聊天中询问题材、文风与核心设定，并把写作约束保存为智能体规则、把人物与世界观写入设定库。你也可以随时手动补充。
4. **把任务交给智能体**
   直接在聊天中说"写第三章"、"把第一卷改编成剧本"、"给这场戏拆分镜并生成参考图"，智能体会自己查资料、动手执行。随后进入 3D 导演台编排镜头，在剪辑台完成配乐与成片导出。

---

## 反馈与交流

### 问题反馈

遇到缺陷或有功能建议，请提交到 [GitHub Issues](https://github.com/looplj/reveric/issues)。

### QQ 交流群

扫码或[点击链接](https://qm.qq.com/q/Ap8pfOWHDO)加入（群号：924148054），交流 AI 小说与短剧创作、分享使用心得。

<p>
  <a href="https://qm.qq.com/q/Ap8pfOWHDO"><img src="assets/images/qq-group.jpg" alt="QQ 群二维码" width="240"/></a>
</p>

### 其他社区

- [LINUX DO 社区](https://linux.do/)：学 AI、交流创作经验

---

## 许可证

本项目采用 [Reveric Source Available License 1.0](./LICENSE)（源码可用协议，非 OSI 定义的开源协议），第三方依赖声明与署名要求详见 [NOTICES](./NOTICES)。

- **免费允许**：个人及团队/工作室内部免费直接使用（自部署）未修改的 Reveric、基于本协议公开修改后源码的开源二次开发，以及使用 Reveric 创作、导出并商业化变现小说、剧本、分镜、成片等作品。
- **需商业授权**：未经书面授权，禁止闭源/私有二次开发（修改后不公开源码），以及以任何形式转卖、套壳/换皮销售、打包收费分发、收费代部署/定制交付，或对外提供托管/SaaS 服务。
- **历史版本**：此前按 AGPLv3 发布的版本仍适用原 AGPLv3 协议。

商业授权请联系 [bababaa261@gmail.com](mailto:bababaa261@gmail.com)。

---

<div align="center">

**Reveric | 幻界** · 让智能体成为你的创作搭档

[主页](https://github.com/looplj/reveric) • [发行版](https://github.com/looplj/reveric/releases) • [问题反馈](https://github.com/looplj/reveric/issues) • [QQ 群](https://qm.qq.com/q/Ap8pfOWHDO)

</div>
