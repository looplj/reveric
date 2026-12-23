// Desktop 首页 — mirrors lib/desktop/widgets/home/start_panel.dart HomeStartPanel.
// 标题 + 创作形态切换（小说 / 短剧 / 图像 / 视频）→ 一句话创作输入框 → 灵感胶囊 → 最近作品。
// 输入框、胶囊与最近作品卡片对应 lib/shared/widgets/home/ 下的 start_composer / recent_work_card，
// 移动端首页复用同一套组件（m_home.jsx 的 MHomeScreen）。
//
// 深链（截图用）：?mode=novel|short_drama|image|video 选中形态；&models=missing 显示未配置模型提示条。

const HOME_MODES = [
  {
    key: "novel", label: "小说", icon: "book-open", upload: "上传文本",
    placeholder: "输入一句故事灵感、人物或开篇冲突，立刻开始开书…",
    starters: ["赛博修仙退婚流", "规则怪谈无限流", "古代种田科举日常", "蒸馏小说"],
    missing: ["聊天模型"],
  },
  {
    key: "short_drama", label: "短剧", icon: "film-strip", upload: "上传文本",
    placeholder: "描述你想拍的短剧题材、核心人设或反转冲突，立即创建剧本…",
    starters: ["闪婚隐富甜宠", "重生复仇爽剧", "悬疑密室反转", "职场逆袭黑马"],
    missing: ["聊天模型", "图像模型", "视频模型"],
  },
  {
    key: "image", label: "图像", icon: "image", upload: "上传图片",
    placeholder: "描述画面主体、光影风格或构图灵感，也可以上传参考图直接创建画布…",
    starters: ["国风角色立绘", "赛博城市概念", "治愈绘本插画", "极简产品海报"],
    missing: ["聊天模型", "图像模型"],
  },
  {
    key: "video", label: "视频", icon: "video-camera", upload: "上传素材",
    placeholder: "描述画面场景、镜头氛围或你想制作的视频创意，立即创建画布…",
    starters: ["赛博雨夜追逐", "国风水墨武侠", "产品质感广告", "科幻废土预告"],
    missing: ["聊天模型", "图像模型", "视频模型"],
  },
];

// 画布作品的 mock：真实数据里画布和小说、剧本同表，contentKind = canvas。
const HOME_CANVASES = [
  { id: "cv1", title: "嘉兴码头 · 开场分镜", updated: "今天 10:58", status: "writing" },
  { id: "cv2", title: "运河夜航概念图", updated: "2 天前", status: "writing" },
  { id: "cv3", title: "夜航船 · 30 秒预告", updated: "8 天前", status: "writing" },
  { id: "cv4", title: "未命名画布 4", updated: "12 天前", status: "planning", draft: true },
].map((work) => ({ ...work, canvas: true }));

const HOME_KIND_META = {
  novel: { label: "小说", icon: "book-open" },
  screenplay: { label: "剧本", icon: "film-strip" },
  canvas: { label: "画布", icon: "flow-arrow" },
};

// 最近作品按最近编辑取前 6 部，不分类型（mock 的 updated 是展示文案，顺序在这里写死）。
const HOME_RECENT = [
  ["screenplay", "sp1"],
  ["novel", "n1"],
  ["canvas", "cv1"],
  ["screenplay", "sp3"],
  ["novel", "n2"],
  ["canvas", "cv2"],
];

function homeWorksOf(kind) {
  const novels = window.REVERIC_DATA.novels;
  if (kind === "canvas") return HOME_CANVASES;
  return novels.filter((novel) => (kind === "screenplay" ? Boolean(novel.screenplay) : !novel.screenplay));
}

function HomeModeSwitcher({ mode, onChange }) {
  return (
    <div className="m-hs-modes" role="tablist">
      {HOME_MODES.map((item) => (
        <button
          key={item.key}
          type="button"
          role="tab"
          aria-selected={item.key === mode.key}
          className={"m-hs-mode" + (item.key === mode.key ? " is-on" : "")}
          onClick={() => onChange(item)}
        >
          <Icon name={item.icon} size={16} />
          {item.label}
        </button>
      ))}
    </div>
  );
}

function HomeComposer({ mode, missingModels, onOpenModelSettings }) {
  const [text, setText] = React.useState("");
  const [focused, setFocused] = React.useState(false);
  const missing = missingModels ? mode.missing : [];
  return (
    <div className="m-hs-composer-wrap">
      <div className={"m-hs-composer" + (focused ? " is-focused" : "")}>
        <textarea
          className="m-hs-composer__input"
          rows={3}
          value={text}
          placeholder={mode.placeholder}
          onChange={(e) => setText(e.target.value)}
          onFocus={() => setFocused(true)}
          onBlur={() => setFocused(false)}
        />
        <div className="m-hs-composer__bar">
          <button type="button" className="m-btn m-btn--text m-btn--sm" title={mode.upload}>
            <Icon name="paperclip" size={14} />{mode.upload}
          </button>
          <span className="m-hs-composer__spacer" />
          <button type="button" className="m-hs-model" title="选择模型">
            <Icon name="sparkle" size={13} />
            <span className="m-hs-model__name">workbuddy/glm-5.3-flash</span>
            <span className="m-hs-model__effort"><Icon name="lightning" size={11} />高</span>
            <Icon name="caret-down" size={12} />
          </button>
          <button type="button" className="m-hs-send" disabled={!text.trim()} title="开始创作">
            <Icon name="arrow-up" size={16} />
          </button>
        </div>
        {missing.length > 0 && (
          <div className="m-hs-missing">
            <span className="m-hs-missing__dot" />
            <span className="m-hs-missing__text">还未配置{missing.join("、")}</span>
            <button type="button" className="m-hs-missing__go" onClick={onOpenModelSettings}>
              去模型配置<Icon name="arrow-right" size={13} />
            </button>
          </div>
        )}
      </div>
      <div className="m-hs-starters">
        {mode.starters.map((label) => (
          <button key={label} type="button" className="m-hs-starter" onClick={() => setText(label)}>
            <Icon name="sparkle" size={13} />{label}
          </button>
        ))}
      </div>
    </div>
  );
}

function HomeRecentThumb({ kind, work }) {
  if (work.coverImage) {
    return <span className="m-hs-card__thumb" style={{ backgroundImage: `url(${work.coverImage})` }} />;
  }
  return (
    <span className="m-hs-card__thumb m-hs-card__thumb--icon">
      <Icon name={HOME_KIND_META[kind].icon} size={18} />
    </span>
  );
}

// 对齐 HomeRecentWorkCard：左缩略图（有封面用封面，没有用类型图标），标题，下面一行 类型 · 草稿 · 时间，右侧箭头。
function HomeRecentWorkCard({ kind, work, time, onOpen }) {
  return (
    <button type="button" className="m-hs-card" onClick={onOpen}>
      <HomeRecentThumb kind={kind} work={work} />
      <span className="m-hs-card__meta">
        <span className="m-hs-card__title">{work.title}</span>
        <span className="m-hs-card__sub">
          <span className="m-hs-badge">{HOME_KIND_META[kind].label}</span>
          {work.draft && <span className="m-hs-badge m-hs-badge--draft">草稿</span>}
          <span className="m-hs-card__time">{time || work.updated}</span>
        </span>
      </span>
      <Icon name="caret-right" size={16} className="m-hs-card__go" />
    </button>
  );
}

function HomeStartView({ onOpenWork, onShowKind, onOpenModelSettings }) {
  const qs = new URLSearchParams(window.location.search);
  const [mode, setMode] = React.useState(() => HOME_MODES.find((m) => m.key === qs.get("mode")) || HOME_MODES[0]);
  const missingModels = qs.get("models") === "missing";
  const [ref, width] = useWidth();
  const columns = width >= 820 ? 3 : width >= 520 ? 2 : 1;

  const recent = HOME_RECENT.map(([kind, id]) => {
    const work = homeWorksOf(kind).find((item) => item.id === id);
    return work && { kind, work };
  }).filter(Boolean);
  const counts = ["novel", "screenplay", "canvas"].map((kind) => [kind, homeWorksOf(kind).length]);

  return (
    <main className="m-main">
      <div className={"m-hs" + (recent.length ? " m-hs--with-recent" : "")}>
        <section className="m-hs-hero">
          <div className="m-hs-headline">
            <span className="m-hs-headline__title">
              <Icon name="sparkle" size={26} style={{ color: "var(--accent-amber)" }} />
              和 Reveric 一起创作
            </span>
            <HomeModeSwitcher mode={mode} onChange={setMode} />
          </div>
          <HomeComposer mode={mode} missingModels={missingModels} onOpenModelSettings={onOpenModelSettings} />
        </section>

        {recent.length > 0 && (
          <section className="m-hs-recent" ref={ref}>
            <div className="m-hs-recent__head">
              <span className="m-hs-recent__title">最近作品</span>
              <span className="m-hs-recent__links">
                {counts.filter(([, n]) => n > 0).map(([kind, n]) => (
                  <button key={kind} type="button" className="m-hs-link" onClick={() => onShowKind(kind)}>
                    {HOME_KIND_META[kind].label} ({n})
                  </button>
                ))}
              </span>
            </div>
            <div className="m-hs-grid" style={{ gridTemplateColumns: `repeat(${columns}, minmax(0, 1fr))` }}>
              {recent.map(({ kind, work }) => (
                <HomeRecentWorkCard key={work.id} kind={kind} work={work} onOpen={() => onOpenWork(kind, work)} />
              ))}
            </div>
          </section>
        )}
      </div>
    </main>
  );
}

Object.assign(window, { HomeStartView, HOME_CANVASES, homeWorksOf });
