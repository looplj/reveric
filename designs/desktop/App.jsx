// Top-level app — routes between Library, Editor, and inline content panels.
// Content selection mirrors Flutter's _HomeContentSelection sealed class.

const CONTENT = {
  HOME: "home",                // 首页：一句话创作 + 最近作品
  // 「创作」：三个作品库各占一项，另有资产页。
  NOVELS: "novels",
  SCREENPLAYS: "screenplays",
  CANVASES: "canvases",
  ASSETS: "assets",
  // 「模型」
  PROVIDERS: "providers",
  USAGE: "usage",
  // 「智能体」里的 MCP，「插件」分组里的插件页，「系统」里的插件管理。
  MCP: "mcp",
  PLUGIN_PAGE: "pluginPage",
  PLUGINS: "plugins",
  // Edit-panel selections (a single entity).
  SUBAGENT: "subagent",
  SKILL: "skill",
  AGENT_PROFILE: "agentProfile",
  SHORTCUT: "shortcut",
  // Management-grid selections (a flat AI nav target).
  AGENT_PROFILE_LIST: "agentProfileList",
  SUBAGENT_LIST: "subagentList",
  SKILL_LIST: "skillList",
  SHORTCUT_LIST: "shortcutList",
  // AgentSkill 技能库(Home 入口)— 复用 SkillSetup 的 home 模式。
  SKILL_LIBRARY: "skillLibrary",
  // 「智能体」拆分:模型设置(内置对话 subagent 配模型) + 专家团(官方/自定义/广场)。
  MODEL_SETTINGS: "modelSettings",
  EXPERT_TEAM: "expertTeam",
};

// nav kind ↔ the list type its grid opens, and the entity type its cards open.
const NAV_KINDS = {
  agentProfile: { list: CONTENT.AGENT_PROFILE_LIST, entity: CONTENT.AGENT_PROFILE },
  subagent: { list: CONTENT.SUBAGENT_LIST, entity: CONTENT.SUBAGENT },
  skill: { list: CONTENT.SKILL_LIST, entity: CONTENT.SKILL },
  shortcut: { list: CONTENT.SHORTCUT_LIST, entity: CONTENT.SHORTCUT },
};

// Which sidebar nav owns a given content selection (highlights the nav item).
function navKindOf(type) {
  switch (type) {
    case CONTENT.AGENT_PROFILE_LIST:
    case CONTENT.AGENT_PROFILE:
      return "agentProfile";
    case CONTENT.SUBAGENT_LIST:
    case CONTENT.SUBAGENT:
      return "subagent";
    case CONTENT.SKILL_LIST:
    case CONTENT.SKILL:
    case CONTENT.SKILL_LIBRARY:
      return "skill";
    case CONTENT.SHORTCUT_LIST:
    case CONTENT.SHORTCUT:
      return "shortcut";
    default:
      return null;
  }
}

// ?novel=n1 直接落到该作品的编辑器 —— 独立路由页(画布 / 剧本制作)返回时用,
// 免得从整页跳回来只能回到作品库。
const DEEP_NOVEL = new URLSearchParams(window.location.search).get("novel");
// ?nav=script 再指定编辑器落在哪个栏目（剧本项目分区多，单独看某一屏时用）。
const DEEP_NAV = new URLSearchParams(window.location.search).get("nav");

function App() {
  // ?screen=cover 直接落到封面工作台，方便单独看这一屏。
  const coverDemo = React.useMemo(
    () => new URLSearchParams(window.location.search).get("screen") === "cover",
    []
  );
  // ?screen=comments 直接落到章节正文，看选区批注这一条链路。
  const commentsDemo = React.useMemo(
    () => new URLSearchParams(window.location.search).get("screen") === "comments",
    []
  );
  // ?screen=map 直接落到地图工作台；再加 &state=empty 看还没有底图的空态。
  const mapDemo = React.useMemo(
    () => new URLSearchParams(window.location.search).get("screen") === "map",
    []
  );
  const [view, setView] = React.useState(
    coverDemo || commentsDemo || mapDemo || DEEP_NOVEL ? "editor" : "library"
  );
  const [openNovel, setOpenNovel] = React.useState(() => {
    if (coverDemo || commentsDemo || mapDemo) return window.REVERIC_DATA.novels[0];
    if (!DEEP_NOVEL) return null;
    return (
      window.REVERIC_DATA.novels.find((n) => n.id === DEEP_NOVEL) ||
      window.REVERIC_DATA.novels[0]
    );
  });
  // ?screen=settings&section=subscription 直接打开设置的某一页，沿用上面的深链约定。
  const settingsDemo = React.useMemo(() => {
    const q = new URLSearchParams(window.location.search);
    return q.get("screen") === "settings" ? (q.get("section") || "appearance") : null;
  }, []);
  const [showSettings, setShowSettings] = React.useState(!!settingsDemo);
  const [settingsSection, setSettingsSection] = React.useState(settingsDemo || "appearance");
  // ?screen=settings&section=remoteAccess&state=pairing 指定远程访问页的演示态。
  const settingsState = React.useMemo(
    () => new URLSearchParams(window.location.search).get("state"),
    []
  );
  // ?remote=lan|relay 直接在标题栏显示手机连接状态。
  const [remoteConn, setRemoteConn] = React.useState(() => {
    const v = new URLSearchParams(window.location.search).get("remote");
    return v === "lan" || v === "relay" ? v : null;
  });
  const onRemoteConnectionChange = (on) =>
    setRemoteConn((prev) => (on ? prev || "lan" : null));
  // 深链到某个 section 内部的初始状态（用量页的 tab / 选中的会话）。
  const [settingsDeepLink, setSettingsDeepLink] = React.useState(null);

  // 入口既可能是「设置」按钮（收到 click 事件），也可能是聊天面板的用量 chip
  // （收到 {section, tab, sessionId}）。
  const openSettings = (target) => {
    if (target && typeof target === "object" && target.section) {
      setSettingsSection(target.section);
      setSettingsDeepLink(target);
    } else {
      setSettingsDeepLink(null);
    }
    setShowSettings(true);
  };

  // Mirrors home.dart's _HomeContentSelection sealed class.
  // ?page=<侧栏项> 直接落到对应页（novels / screenplays / canvases / providers / usage …），默认首页。
  const [selection, setSelection] = React.useState(() => {
    const page = new URLSearchParams(window.location.search).get("page");
    return { type: Object.values(CONTENT).includes(page) ? page : CONTENT.HOME, tag: null, entity: null };
  });

  const selectContent = (next) => {
    setSelection((prev) => {
      if (prev.type === next.type && prev.entity?.id === next.entity?.id && prev.tag === next.tag) {
        return prev;
      }
      return next;
    });
  };

  const onOpenNovel = (n) => {
    setOpenNovel(n);
    setView("editor");
  };
  const onBackToLibrary = () => setView("library");

  // Sidebar callbacks
  const onSelectHomeContent = (type) =>
    selectContent({ type, tag: null, entity: null });
  // Sidebar AI nav → open the kind's management grid.
  // “智能体技能”改为打开 AgentSkill 技能库(Home 模式的 SkillSetup)。
  const onOpenList = (kind) => {
    if (kind === "skill") {
      selectContent({ type: CONTENT.SKILL_LIBRARY, tag: null, entity: null });
      return;
    }
    selectContent({ type: NAV_KINDS[kind].list, tag: null, entity: null });
  };
  // Grid card tap / 新建 → open the entity edit panel.
  const onOpenEntity = (sel) => selectContent(sel);
  // Edit-panel back → return to the kind's grid (mirrors onBack in home.dart).
  const backToList = (entityType) => {
    const kind = navKindOf(entityType);
    selectContent({ type: NAV_KINDS[kind].list, tag: null, entity: null });
  };

  // Main content rendering — mirrors Flutter's switch expression
  const LIBRARY_KIND = { novels: "novel", screenplays: "screenplay", canvases: "canvas" };
  const KIND_PAGE = { novel: CONTENT.NOVELS, screenplay: CONTENT.SCREENPLAYS, canvas: CONTENT.CANVASES };
  // 设计稿没有展开的导航页：只占位，说明这一页在真实应用里管什么。
  const PLACEHOLDER_PAGES = {
    assets: { icon: "folder", title: "资产", desc: "跨作品复用的图片、音频、视频与参考素材。" },
    mcp: { icon: "link", title: "MCP", desc: "连接外部 MCP 服务器，把它们的工具交给智能体使用。" },
    pluginPage: { icon: "brain", title: "创作记忆", desc: "由插件提供的页面。只有装了带页面的插件，侧栏才会出现「插件」分组。" },
    plugins: { icon: "stack", title: "插件", desc: "安装、启用和更新插件。" },
  };

  let mainContent;
  if (selection.type === CONTENT.HOME) {
    mainContent = (
      <HomeStartView
        onOpenWork={(kind, work) => (kind === "canvas" ? window.open("canvas/Canvas.html", "_self") : onOpenNovel(work))}
        onShowKind={(kind) => selectContent({ type: KIND_PAGE[kind], tag: null, entity: null })}
        onOpenModelSettings={() => selectContent({ type: CONTENT.PROVIDERS, tag: null, entity: null })}
      />
    );
  } else if (LIBRARY_KIND[selection.type]) {
    mainContent = <LibraryView key={selection.type} kind={LIBRARY_KIND[selection.type]} onOpenNovel={onOpenNovel} />;
  } else if (selection.type === CONTENT.PROVIDERS) {
    mainContent = (
      <div className="m-main m-main--panel">
        <div className="m-settings-panel m-settings-panel--bleed m-page-panel--fill"><ProvidersSection /></div>
      </div>
    );
  } else if (selection.type === CONTENT.USAGE) {
    mainContent = (
      <div className="m-main m-main--panel">
        <div className="m-page-panel"><UsageSection /></div>
      </div>
    );
  } else if (PLACEHOLDER_PAGES[selection.type]) {
    const page = PLACEHOLDER_PAGES[selection.type];
    mainContent = (
      <div className="m-main">
        <div className="m-page-placeholder">
          <span className="m-page-placeholder__icon"><Icon name={page.icon} size={24} /></span>
          <span className="m-page-placeholder__title">{page.title}</span>
          <span className="m-page-placeholder__desc">{page.desc}</span>
        </div>
      </div>
    );
  } else if (selection.type === CONTENT.MODEL_SETTINGS) {
    mainContent = (
      <div className="m-main">
        <ModelSettingsPage
          onGotoExperts={() =>
            selectContent({ type: CONTENT.EXPERT_TEAM, tag: null, entity: null })
          }
        />
      </div>
    );
  } else if (selection.type === CONTENT.EXPERT_TEAM) {
    mainContent = (
      <div className="m-main">
        <ExpertTeamPage />
      </div>
    );
  } else if (selection.type === CONTENT.SKILL_LIBRARY) {
    // Home 的“智能体技能”入口 → AgentSkill 技能库(SkillSetup home 模式)。
    mainContent = (
      <div className="m-main">
        <SkillSetup />
      </div>
    );
  } else if (
    selection.type === CONTENT.AGENT_PROFILE_LIST ||
    selection.type === CONTENT.SUBAGENT_LIST ||
    selection.type === CONTENT.SKILL_LIST ||
    selection.type === CONTENT.SHORTCUT_LIST
  ) {
    mainContent = (
      <div className="m-main">
        <ManagementGridView
          kind={navKindOf(selection.type)}
          onOpen={(entity) =>
            selectContent({ type: NAV_KINDS[navKindOf(selection.type)].entity, entity })
          }
          onCreate={onOpenEntity}
        />
      </div>
    );
  } else if (selection.type === CONTENT.SUBAGENT && selection.entity) {
    mainContent = (
      <div className="m-main">
        <SubagentEditPanel
          entity={selection.entity}
          onBack={() => backToList(CONTENT.SUBAGENT)}
        />
      </div>
    );
  } else if (selection.type === CONTENT.SKILL && selection.entity) {
    mainContent = (
      <div className="m-main">
        <SkillEditPanel
          entity={selection.entity}
          onBack={() => backToList(CONTENT.SKILL)}
        />
      </div>
    );
  } else if (selection.type === CONTENT.AGENT_PROFILE && selection.entity) {
    mainContent = (
      <div className="m-main">
        <AgentEditPanel
          entity={selection.entity}
          variant="agentProfile"
          onBack={() => backToList(CONTENT.AGENT_PROFILE)}
        />
      </div>
    );
  } else if (selection.type === CONTENT.SHORTCUT && selection.entity) {
    mainContent = (
      <div className="m-main">
        <AgentEditPanel
          entity={selection.entity}
          variant="shortcut"
          onBack={() => backToList(CONTENT.SHORTCUT)}
        />
      </div>
    );
  } else {
    mainContent = (
      <HomeStartView
        onOpenWork={(kind, work) => (kind === "canvas" ? window.open("canvas/Canvas.html", "_self") : onOpenNovel(work))}
        onShowKind={(kind) => selectContent({ type: KIND_PAGE[kind], tag: null, entity: null })}
        onOpenModelSettings={() => selectContent({ type: CONTENT.PROVIDERS, tag: null, entity: null })}
      />
    );
  }

  return (
    <WindowFrame
      remote={remoteConn}
      onRemoteDisconnect={() => setRemoteConn(null)}
      onOpenRemoteSettings={() => openSettings({ section: "remoteAccess" })}
    >
      <div className="m-app">
        {view === "library" ? (
          <React.Fragment>
            <Sidebar
              activeContent={selection.type}
              onSelect={onSelectHomeContent}
              onOpenSettings={openSettings}
            />
            {mainContent}
          </React.Fragment>
        ) : (
          <EditorView
            novel={openNovel}
            onBack={onBackToLibrary}
            onOpenSettings={openSettings}
            initialSection={
              coverDemo ? "cover" : mapDemo ? "map" : commentsDemo ? "chapters" : DEEP_NAV
            }
          />
        )}
        {showSettings && (
          <SettingsDialog
            onClose={() => setShowSettings(false)}
            section={settingsSection}
            setSection={(sec) => { setSettingsSection(sec); setSettingsDeepLink(null); }}
            deepLink={settingsDeepLink}
            remoteState={settingsState}
            onRemoteConnectionChange={onRemoteConnectionChange}
          />
        )}
      </div>
    </WindowFrame>
  );
}

const root = ReactDOM.createRoot(document.getElementById("root"));
root.render(<App />);
