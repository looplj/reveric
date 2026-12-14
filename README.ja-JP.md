<div align="center">

# Reveric | 幻界

### 作品全体を理解する AI ネイティブのデスクトップ スタジオ。最初の章から最終カットまで

<p align="center">
  <a href="https://qm.qq.com/q/Ap8pfOWHDO"><img src="https://img.shields.io/badge/QQ%20Group-924148054-12B7F5?style=for-the-badge&logo=qq&logoColor=white&labelColor=0E7FC9" alt="QQ グループに参加" height="40"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> •
  <a href="README.en-US.md">English</a> •
  <a href="README.ja-JP.md">日本語</a> ｜
  <a href="https://reveric.app">公式サイト</a> •
  <a href="https://reveric.app/#gallery">作品ショーケース</a> •
  <a href="#主な機能">機能</a> •
  <a href="#エンドツーエンドのワークフロー">ワークフロー</a> •
  <a href="#対応モデル">モデル</a> •
  <a href="#ダウンロードとインストール">ダウンロード</a> •
  <a href="#クイックスタート">クイックスタート</a> •
  <a href="#フィードバックとコミュニティ">コミュニティ</a> •
  <a href="#ライセンス">ライセンス</a>
</p>

</div>

---

## スポンサー

Revericを支援してくださるスポンサーの皆さまに感謝します。

<table width="100%">
  <tr>
    <td width="33.3%" align="center" valign="top">
      <a href="https://88api.net/sign-up?aff=5q8X">
        <img src=".github/images/88api-banner.png" alt="88APIトークン集約プラットフォーム" height="60"/>
        <br/>
        <strong>88APIトークン集約プラットフォーム</strong>
      </a>
      <p align="left">香港の企業が運営するマルチモデルAPIプラットフォームです。テキスト、画像、音声、動画のモデルを一つのAPIで利用できます。高品質な <strong>DeepSeek向け計算資源</strong>を提供し、主要な国際決済手段と請求書の発行に対応しています。企業向けにも安定したサービスを提供します。</p>
      <p align="left">🎁 <a href="https://88api.net/sign-up?aff=5q8X">専用リンクから登録</a>すると、限定のボーナスクレジットを受け取れます。</p>
      <p align="left">
        公式サイト：<a href="https://88api.net/">88api.net</a><br/>
        ドキュメント：<a href="https://88api.net/ja/docs/api/">88APIリファレンス</a>
      </p>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://metaso.cn/minimax-h3/?s=Reveric">
        <img src=".github/images/metaso-banner.png" alt="METASO" height="60"/>
        <br/>
        <strong>METASO · 動画生成 API</strong>
      </a>
      <p align="left">8,000 基の GPU で支える高コスパな MiniMax H3 動画生成：<strong>768P は 1 秒あたり 0.01 元から、1080P は 0.016 元から</strong>。最長 30 秒の動画出力、<strong>OpenAI互換API</strong>、<strong>ComfyUI</strong> に対応し、ローカル構築より低コストで利用できます。<strong>HappyWan</strong> は期間限定 <strong>42% OFF</strong>。</p>
      <p align="left">🎁 <a href="https://metaso.cn/minimax-h3/?s=Reveric">Revericの専用リンクから登録</a>すると、ボーナスクレジットと限定特典を受け取れます。</p>
      <p align="left">
        公式サイト：<a href="https://metaso.cn/minimax-h3/?s=Reveric">metaso.cn</a><br/>
        ドキュメント：<a href="https://metaso.cn/minimax-h3/api-docs">METASO API ドキュメント</a>
      </p>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">
        <img src=".github/images/compshare-logo.png" alt="UCloud CompShare" height="60"/>
        <br/>
        <strong>UCloud CompShare · MiniMax H3</strong>
      </a>
      <p align="left">MiniMax H3 で動画を生成でき、<strong>768Pは 1 秒あたり 0.08 元から</strong>です。テキスト、開始・終了フレーム、マルチモーダル参照に対応し、最長 30 秒の動画を最大 4Kにアップスケールできます。API経由での利用、企業向けの高い同時処理能力、セルフサービスでの請求書発行に対応しています。</p>
      <p align="left">🎁 <a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">Revericの専用リンクから登録</a>すると、無料クレジットを受け取れます。</p>
      <p align="left">
        公式サイト：<a href="https://www.compshare.cn/video-studio?ytag=GPU_YY_YX_git_reveric">compshare.cn</a><br/>
        ドキュメント：<a href="https://www.compshare.cn/docs/minimax-h3/api/minimax-h3-video-api">H3 動画APIドキュメント</a>
      </p>
    </td>
  </tr>
</table>

---

## 概要

**Reveric (幻界) は、長編小説、脚本への翻案、ショートドラマ / アニメ漫画の制作のための、ローカルファーストでエージェントを中心に据えたデスクトップ クリエイティブ スタジオです。** 作品全体はお使いのデバイス上にあり、それがそのままエージェントの作業場所にもなります。章の執筆、脚本の翻案、絵コンテの配置、カメラの設定、最終動画の編集まで。必要なことを伝えるだけで、エージェントが作品の中で作業します。

- **必要に応じて作品全体を読む**: エージェントが必要な章や設定を自分で探すので、キャラクター設定をチャットに貼り付ける必要はありません。
- **エージェントがすべてのモジュールを操作**: 小説、脚本、キャンバス、3D Director Stage、Editing Suite のすべてで、エージェントが直接作業します。
- **アセットを自動生成**: キャラクターのビジュアル、絵コンテの参考画像、動画クリップ、音声をエージェントが生成し、そのままキャンバスに配置します。
- **ローカルファースト、自分の API キーを使用**: 作品はローカルの SQLite データベースに保存されます。OpenAI、Anthropic、Gemini、DeepSeek、Seedance、HappyWan、H3、MAGI-2、Bach、またはセルフホストのゲートウェイに直接接続できます。

![Reveric のホーム画面](.github/images/home.png)

---

## 作品ショーケース · キャンバス ギャラリー

デスクトップ版には**キャンバス ギャラリー**が内蔵されており、脚本・キャラクター設定図・絵コンテ ノード・メディア素材・AI チャット履歴を含むキャンバス全体を投稿したり、ワンクリックで自分の本棚に複製して再利用したりできます。

公式サイト **[reveric.app/#gallery](https://reveric.app/#gallery)** では、厳選された完成映像のオンライン再生と、裏側のキャンバス構成・設定ボードを切り替えながらご覧いただけます：

<table width="100%">
  <tr>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/duantianhe_poster.webp" alt="断天河" />
      </a>
      <br />
      <strong>断天河（29秒 本編）</strong>
      <br />
      <sub>仙侠アクション · 14 ノード · 脚本・四面図・3幕編集</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/shuangshu_board.webp" alt="双姝之战 キャンバス図" />
      </a>
      <br />
      <strong>双姝之战（51秒 本編）</strong>
      <br />
      <sub>ゴシックファンタジー · 24 ノード · 全体トポロジーと3幕連戦</sub>
    </td>
    <td width="33.3%" align="center" valign="top">
      <a href="https://reveric.app/#gallery">
        <img src="https://gallery.reveric.app/showcase/mori_poster.webp" alt="末日圣母回收指南" />
      </a>
      <br />
      <strong>末日圣母回收指南（81秒 本編）</strong>
      <br />
      <sub>終末ショートドラマ · 36 ノード · マルチカメラ絵コンテと本編編集</sub>
    </td>
  </tr>
</table>

---

## 主な機能

| ステージ / モジュール | ワークスペースの機能 | エージェントがここで行うこと |
| :--- | :--- | :--- |
| **小説の執筆** | 階層型のアウトライン、自動保存、バージョンの差分、充実した設定資料 (キャラクター、勢力、伏線、地図)、エンティティの関係グラフ | 物語全体の文脈を踏まえて章を加筆、推敲、書き直しします。章の事実を抽出し、整合性をチェックし、キャラクターや関係の変化を追跡します |
| **脚本への翻案** | 柱 (シーン見出し)、登場人物、セリフ、ト書き、トランジションのプロフェッショナルな書式 | 原作小説からシーンを抽出し、エピソードに分割し、セリフとト書きを書きます |
| **無限キャンバス** | ノードベースの絵コンテ、キャラクターのビジュアル、映像・音声アセット、画像生成フロー | 脚本から絵コンテのノードを生成し、プロンプトを書き、画像 / 動画モデルを呼び出します |
| **3D Director Stage** | セットの配置、俳優の立ち位置、カメラの設置と動き、タイムラインでのプリビズ | カメラを配置し、カットと動きを計画し、フレームを書き出して構図を確認し、動画生成の参考にします |
| **マルチトラック編集** | 6 トラックのタイムライン (動画、オーバーレイ、セリフ、効果音、BGM、字幕)、分割と書き出し | 自動で編集します: クリップの配置、分割とトリミング、字幕の追加、音声の抽出、アスペクト比の設定、プレビューのレンダリング |

---

## エンドツーエンドのワークフロー

### 1. エージェント: 作品全体を任せる

エージェントは作品内のすべてのモジュールを操作できます。やりたいことを伝えると、対応するエディターで作業します。

- **小説**: 前の章や設定を読み、章を執筆・修正し、キャラクター、勢力、伏線を作成し、関係グラフを管理し、整合性をチェックします。
- **脚本**: 原作小説から翻案し、エピソードとシーンに分割し、セリフとト書きを書きます。
- **キャンバス**: 脚本から絵コンテのノードを配置し、プロンプトを書き、キャラクターのビジュアル、参考画像、動画クリップを生成します。
- **3D Director Stage**: カメラを配置し、カットとカメラワークを計画し、フレームを書き出して構図を確認します。
- **Editing Suite**: 自動編集とアセット処理: タイムラインへの素材の配置、クリップの分割・トリミング・並べ替え、字幕の追加、音声の抽出、素材の差し替え、アスペクト比の設定、プレビューのレンダリングとフレームの書き出しによる確認を行います。

文体、視点、避けたいことを常に守るルールとして保存できます。スキルをインストールまたはインポートして、できることを増やすこともできます。

![AI チャットとエージェント](.github/images/chat.png)

---

### 2. 小説の執筆: 緻密な世界観構築と関係グラフ

章、アウトライン、キャラクター、伏線、参考資料、世界観、地図、イラスト付きの資料が、つながった 1 つのワークスペースにまとまっており、そのすべてをエージェントが参照できます。ペース配分、何を残すか、最終的な本文は作者が決めます。

- **章エディター**: ツリー形式のアウトライン ナビゲーション、自動保存、バージョンのスナップショット、ワンクリックの体裁整え。
- **設定資料集**: キャラクター、勢力、能力、伏線、場所、地図。関係グラフで、キャラクター同士の関係の変化と重要な節目を追跡できます。
- **AI との共同創作**: 加筆、推敲、書き直しの前に、エージェントに前の章や設定を読ませます。章を書き終えたら、重要な事実を抽出して整合性をチェックさせれば、設定との矛盾を防げます。

![小説エディター](.github/images/novel_editor.png)

---

### 3. 脚本への翻案: プロフェッショナルな脚本執筆

既存の小説から翻案した脚本を作成できます。エディターは映画・テレビの脚本の慣習に沿っており、柱 (シーン見出し)、ト書き、登場人物、括弧書き、セリフ、トランジション、字幕を扱えます:

- **標準的な書式**: 流れを止めることなく、柱、ト書き、登場人物、セリフ、トランジションの間をスムーズに移動できます。
- **原作を並べて表示**: 左側で原作小説を読みながら、右側で脚本を書けます。エージェントは作品をまたいで原作を読み、シーン、セリフ、ト書きを抽出します。

![脚本エディター](.github/images/screenplay.png)

---

### 4. 制作 · 無限キャンバス: ビジュアル絵コンテとマルチモーダル アセット

脚本を映像と音声の言語に変換するための中心となる場所です。キャラクターのビジュアル、シーンの展開、絵コンテのセグメント、生成された画像・音声・動画が、無限キャンバス上にノードとして配置されます:

- **ノード フロー**: 前後のショットの参照関係や画像プロンプトがひと目でわかります。
- **エージェントによる生成**: エージェントに脚本を絵コンテに分解させ、プロンプトを書かせ、参考画像や動画クリップを一括生成させます。
- **マルチモーダルな管理**: 参考画像、キャラクターのビジュアル、ショットのバッチを、ばらばらのフォルダーではなく 1 か所で管理できます。

![無限キャンバス](.github/images/canvas.png)

---

### 5. 制作 · 3D Director Stage: 空間での立ち位置とカメラの設置

内蔵の 3D プリビズ エンジンで、撮影現場にいるように演出できます:

- **セットの配置と立ち位置**: キャラクターや小道具を 3D 空間に配置し、視線や空間の構図を確認できます。
- **カメラ設計**: クローズアップ、ロングショット、切り返しのアングルを設定し、ドリー、パン、ティルトの動きを計画できます。
- **タイムラインでのプリビズ**: タイムライン上でシーン全体をカットし、構図のフレームやプリビズ アニメーションを動画生成の参考として書き出せます。
- **演出をエージェントに任せる**: エージェントに脚本からカメラを配置させ、カットとカメラワークを計画させ、フレームを書き出して構図を確認させます。

![3D Director Stage](.github/images/director.png)

---

### 6. 制作 · Editing Suite: マルチトラックのタイムラインと最終書き出し

ショートドラマやアニメ漫画のために作られた、マルチトラックのノンリニア エディターです:

- **6 トラックのタイムライン**: メイン動画、オーバーレイ、キャラクターのセリフ、環境効果音、BGM、多言語字幕。
- **精密な編集**: ブレードでの分割、リップル削除、スナップ。
- **ワンクリックで書き出し**: 外部ソフトウェアを介さずに、完成した動画を直接書き出せます。
- **編集をエージェントに任せる**: エージェントがキャンバスのアセットをタイムラインに配置し、分割、トリミング、字幕、音声を処理し、プレビューをレンダリングします。

![Editing Suite](.github/images/editing.png)

---

## 対応モデル

Reveric は、ローカルファーストで自分の API キーを使う (BYOK) アーキテクチャを採用しています。長編文学の執筆でもショートドラマの制作でも、モデルの選択はクリエイターが完全に自分で決められます。

### 1. LLM と推論モデル

| プロバイダー / チャネル | 機能 | インターフェース プロトコル | 最適な用途 |
| :--- | :--- | :--- | :--- |
| **Anthropic** | テキスト生成、対話、ツール呼び出し | 公式 API | 長編小説の執筆、繊細な文章、文学的なセリフ (Claude 3.5 Sonnet 推奨) |
| **OpenAI** | テキスト生成、マルチモーダル、ツール呼び出し | 公式 API | プロットの構成、キャラクターの関係性、マルチエージェントの連携 (GPT-4o、o1、GPT-4 Turbo) |
| **Google Gemini** | テキスト生成、長いコンテキスト、マルチモーダル | 公式 API | 小説全体の分析、絵コンテの参考資料の解析 (Gemini 1.5 Pro / Flash) |
| **DeepSeek** | テキスト生成、深い推論 | OpenAI 互換 API | コスパの高い論理的推論、伏線の設計、どんでん返しの発見 (DeepSeek-V3 / R1) |
| **中国の主要プロバイダー** | テキスト生成、中国語の理解 | OpenAI 互換 API | Zhipu GLM、Alibaba Qwen、Moonshot Kimi、MiniMax など |
| **ローカル モデル / セルフホストのゲートウェイ** | オフライン推論、モデルの集約ルーティング | OpenAI / Anthropic 互換 | Ollama、LocalAI、AxonHub、OneAPI、NewAPI など |

### 2. 画像生成モデル

Reveric は無限キャンバスと設定資料集で主要な画像生成モデルにネイティブ対応しており、キャラクターの設定画、絵コンテの参考画像、背景美術、コンセプト小道具に利用できます:

| モデル / ファミリー | 主なモデル | 主な機能 | 連携チャネル |
| :--- | :--- | :--- | :--- |
| **ByteDance Seedream** | Seedream 5.5、5.0 (Pro/Flash/Lite)、4.5、4.0 | 2K-4K 解像度、複数画像による条件付け (14 枚以上の参照)、アスペクト比の自動調整 | Volcengine Ark 公式 API |
| **Alibaba Wan & Qwen Image** | Wan 2.7 Image Pro、Qwen Image 3.0 (Pro) / 2.1 | 最大 4K 出力、参考画像のブレンド、高精度なインペインティングと画像編集 | Alibaba DashScope / UCloud CompShare / 互換エンドポイント |
| **OpenAI** | GPT Image (gpt-image-2.6 / 2.5 / 2 / 1.5)、DALL-E 3 | 2K-4K のレンダリング、コンセプト デザインのイラスト、キャラクターのビジュアル参考 | 公式 API |
| **Google Gemini** | Gemini 3.1 Flash Image、Gemini 3 Pro Image、Gemini Nano Banana 2.1 | 高速な生成、マルチモーダルな参照の解析、動的なアスペクト比 | 公式 API |
| **MiniMax / Agnes / その他の画像モデル** | MiniMax-H3-Image、Agnes Image 2.5 / 2.1 Flash、FLUX 3 / FLUX.2、Midjourney v8.2 | 1K-4K 出力、複数参考画像のブレンド、多彩なスタイルのイラスト生成 | MiniMax / UCloud CompShare / Agnes AI / OpenRouter / AtlasCloud |
| **ゲートウェイとカスタム リレー** | 上記すべてのモデルを統合して振り分け | 統一されたリクエスト スキーマ、負荷分散、自動フェイルオーバー | OpenRouter、AtlasCloud、88API、PureFox、AxonHub、OneAPI |

### 3. 動画生成モデル

Reveric は主要な動画生成モデルをショートドラマの制作と無限キャンバスに統合しており、最初 / 最後のフレームの制御、マルチモーダル参照、動画の編集・延長、柔軟なアスペクト比、カメラワークの制御に対応しています:

| モデル / ファミリー | 主なモデル | 主な機能 | 連携チャネル |
| :--- | :--- | :--- | :--- |
| **ByteDance Seedance** | Doubao Seedance 2.5 / 2.5 Flash / 2.0 (Fast/Mini) | 最初 / 最後のフレーム制御、マルチモーダル参照 (最大 50 素材・画像最大 30 枚)、最長 30 秒、音声同期 | Volcengine Ark / AtlasCloud / OpenRouter / 88API / METASO |
| **Alibaba Wan (HappyWan / Wan)** | HappyWan / HappyWan Prime、Wan 3.0 / 3.0 Prime、Wan 2.7 / 2.6、HappyHorse 1.1 | 最長 45 秒 (HappyWan)、動画編集・延長、マルチモーダル参照 (最大 70 素材)、音声同期 | Qwen / Alibaba DashScope / AtlasCloud / 88API / METASO |
| **Bach** | Bach-1.0-Pro、Bach-1.0-Pro-Ads | 1080P / 4K 出力、5–16 秒、最初 / 最後のフレーム、マルチモーダル参照 (最大 12 素材)、動画編集・ネイティブ音声同期 | Bach 公式 API |
| **Sand AI (MAGI-2)** | MAGI-2 | 1080P、4–30 秒、最初 / 最後のフレーム、マルチモーダル参照 (画像 / 動画 / 音声 最大 20 素材)、ネイティブ音声同期 | Sand AI 公式 API / AtlasCloud / 88API |
| **MiniMax Hailuo (H3 / Hailuo)** | MiniMax H3 (Max/Fast)、Hailuo 2.3 | ネイティブ 2K・4K アップスケーリング、最長 30 秒、音声同期、最初 / 最後のフレーム、マルチモーダル参照 (最大 12 素材) | MiniMax 公式 API / METASO / UCloud CompShare / AtlasCloud / OpenRouter |
| **Kuaishou Kling** | Kling v4.0、Kling v3.0 (Pro/Std/4K/Turbo)、Kling O3 / O1 | 4K 解像度、最長 30 秒 (v4.0)、最初 / 中間 / 最後のフレーム制御、画像・動画参照、複数のアスペクト比 | AtlasCloud / OpenRouter / 互換ゲートウェイ |
| **その他の主要動画モデル** | Google Veo 3.1、Vidu Q4 Preview / Q3、Agnes Video 2.5、Grok Imagine Video 1.5、Runway Gen-4.5、PixVerse V6 / C1 | 2K-4K 生成、最初 / 最後のフレーム固定、複数画像参照、多彩なスタイルの動画生成 | Agnes AI / OpenRouter / AtlasCloud / 88API / 互換ゲートウェイ |
| **ゲートウェイとカスタム リレー** | 上記すべてのモデルを統合して振り分け | 1 つのプロトコルで複数の動画モデルを利用でき、自動フェイルオーバーに対応 | OpenRouter、AtlasCloud、88API、91Token、PureFox、AxonHub、OneAPI |

---

## ダウンロードとインストール

対応 OS 向けのビルド済みバイナリは [Releases](https://github.com/looplj/reveric/releases/latest) ページから入手できます:

| プラットフォーム | 推奨環境 | 形式 | 備考 |
| :--- | :--- | :--- | :--- |
| **macOS** | macOS 12.0+ (Apple Silicon / Intel) | `.dmg` | アプリケーション フォルダーにドラッグします |
| **Windows** | Windows 10 / 11 64 ビット | `-setup.exe` | 標準的な Windows のセットアップ ウィザード |
| **Android** | Android 8.0+ (ARM64) | `.apk` | モバイルでの閲覧や外出先でのアイデア出しに |

> **注**: アプリケーションのデータは、ローカルの SQLite データベースとプロジェクト フォルダーに保存されます。既存のバージョンの上から新しいリリースをインストールすると、作品と物語の設定は自動的に保持されます。

---

## クイックスタート

4 つの簡単なステップで、AI との共同制作スタジオを始められます:

1. **モデル プロバイダーの設定**
   左下の **Settings** ➔ **Model Settings** を開きます。AI プロバイダーを追加し、API キーとベース URL を入力したら、接続をテストしてプロバイダーを有効にします。
2. **プロジェクトの作成**
   ホーム画面で **New Project** をクリックして、小説または脚本を始めます。または、**Quick Start** を使って AI とアイデアを最初の物語設定に発展させたり、既存の TXT 原稿をインポートしたりできます。
3. **チャットで設定を作る**
   新しい作品を開くと、内蔵のオンボーディング ガイドがチャットでジャンル、文体、核となる設定を尋ね、執筆上の制約をエージェントのルールとして保存し、キャラクターと世界観を設定資料集に書き込みます。いつでも手動で追加できます。
4. **エージェントにタスクを任せる**
   「第 3 章を書いて」「第 1 巻を脚本に翻案して」「このシーンの絵コンテを作って参考画像を生成して」と伝えるだけです。エージェントが調べて実行します。その後、3D Director Stage でショットを演出し、Editing Suite で音楽と書き出しを仕上げます。

---

## フィードバックとコミュニティ

### フィードバック

バグを見つけた場合や機能のリクエストがある場合は、[GitHub Issues](https://github.com/looplj/reveric/issues) で issue を作成してください。

### QQ グループ

QR コードを読み取るか、[リンクから参加](https://qm.qq.com/q/Ap8pfOWHDO) (グループ番号: 924148054) して、AI による小説やショートドラマの創作について話し合い、コツを共有しましょう。

<p>
  <a href="https://qm.qq.com/q/Ap8pfOWHDO"><img src="assets/images/qq-group.jpg" alt="QQ グループの QR コード" width="240"/></a>
</p>

### その他のコミュニティ

- [LINUX DO コミュニティ](https://linux.do/): AI について学び、創作の経験を共有できます

---

## ライセンス

Reveric は [Reveric Source Available License 1.0](./LICENSE)（ソース利用可能ライセンスであり、OSI 承認のオープンソースライセンスではありません）のもとで提供されています。帰属表示およびサードパーティの通知については [NOTICES](./NOTICES) をご覧ください。

- **無料で許可される利用**: 未改変の Reveric の個人利用・チーム/スタジオ内での利用（セルフホスト）、本ライセンスに基づき改変後のソースコード全体を公開するオープンソースとしての二次開発、および Reveric で制作した作品（小説、脚本、絵コンテ、動画など）の商用利用・販売。
- **商用ライセンスが必要な行為**: 事前の書面による許諾なしに、非公開・クローズドソースでの改変（ソースコード非公開の二次開発）を行うこと、ならびに本ソフトウェア自体を再販・リブランド販売・有料配布すること、有料での導入・受託納品を行うこと、または外部向けホスティング / SaaS サービスとして提供することは禁止されています。
- **過去のバージョン**: 以前 AGPLv3 で公開されたバージョンには、引き続き AGPLv3 が適用されます。

商用ライセンスについてのお問い合わせは [bababaa261@gmail.com](mailto:bababaa261@gmail.com) までご連絡ください。

---

<div align="center">

**Reveric | 幻界** · あなたと一緒に創作するエージェント

[ホーム](https://github.com/looplj/reveric) • [Releases](https://github.com/looplj/reveric/releases) • [Issues](https://github.com/looplj/reveric/issues) • [QQ グループ](https://qm.qq.com/q/Ap8pfOWHDO)

</div>
