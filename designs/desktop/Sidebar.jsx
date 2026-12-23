// Home sidebar — mirrors lib/desktop/pages/home.dart _buildSidebar().
// 首页单独一项，下面按 创作 / 模型 / 智能体 / 插件 / 系统 分组；小说、剧本、画布各是一个作品库。
// 「插件」分组只在装了带页面的插件时出现（这里用「创作记忆」示意）。
// Footer: community links (QQ 群 / 微信群 / GitHub) above the local profile bar.

function SectionGroupHeader({ children }) {
  return <div className="m-sb-group-header">{children}</div>;
}

function LeafItem({ icon, title, active, onClick }) {
  return (
    <button
      type="button"
      className={"m-sb-nav" + (active ? " is-selected" : "")}
      onClick={onClick}
    >
      <Icon name={icon} size={16} className="m-sb-nav__icon" />
      <span className="m-sb-nav__title">{title}</span>
      <Icon name="caret-right" size={16} className="m-sb-nav__go" />
    </button>
  );
}

// 与 lib/shared/app_config.dart revericGitHubRepoUrl 一致。
const GITHUB_REPO_URL = "https://github.com/looplj/reveric";

// 对齐 lib/desktop/widgets/community_row.dart：两个等宽的紧凑次级按钮 + GitHub 图标按钮。
// 点 QQ 群 / 微信群在真实应用里打开群列表对话框，这里不展开。
function CommunityRow() {
  return (
    <div className="m-sb-community">
      <button type="button" className="m-btn m-btn--secondary m-btn--sm m-sb-community__btn" title="加入 QQ 群">
        <QqMark size={14} />QQ 群
      </button>
      <button type="button" className="m-btn m-btn--secondary m-btn--sm m-sb-community__btn" title="加入微信群">
        <Icon name="wechat" size={14} />微信群
      </button>
      <button
        type="button"
        className="m-icon-btn"
        title="GitHub 开源仓库"
        onClick={() => window.open(GITHUB_REPO_URL, "_blank")}
      >
        <Icon name="github-logo" size={16} />
      </button>
    </div>
  );
}

function ProfileBar({ name }) {
  return (
    <button type="button" className="m-sb-profile">
      <DefaultAvatar name={name} size={32} />
      <span className="m-sb-profile__name">{name}</span>
      <Icon name="caret-right" size={16} className="m-sb-profile__go" />
    </button>
  );
}

// 每个导航项对应的 selection；active 里列出会让它高亮的全部 selection（列表页 + 详情页）。
const SIDEBAR_GROUPS = [
  { items: [{ key: "home", icon: "house", title: "首页" }] },
  {
    header: "创作",
    items: [
      { key: "novels", icon: "book-open", title: "小说" },
      { key: "screenplays", icon: "film-strip", title: "剧本" },
      { key: "canvases", icon: "flow-arrow", title: "画布" },
      { key: "assets", icon: "folder", title: "资产" },
    ],
  },
  {
    header: "模型",
    items: [
      { key: "providers", icon: "circles-three", title: "模型配置" },
      { key: "usage", icon: "chart-bar", title: "用量" },
    ],
  },
  {
    header: "智能体",
    items: [
      { key: "agentProfileList", icon: "robot", title: "AI 助手", active: ["agentProfileList", "agentProfile"] },
      { key: "skillLibrary", icon: "sparkle", title: "智能体技能", active: ["skillLibrary", "skillList", "skill"] },
      { key: "expertTeam", icon: "users-three", title: "子智能体", active: ["expertTeam", "subagentList", "subagent"] },
      { key: "mcp", icon: "link", title: "MCP" },
    ],
  },
  { header: "插件", items: [{ key: "pluginPage", icon: "brain", title: "创作记忆" }] },
  {
    header: "系统",
    items: [
      { key: "settings", icon: "gear-six", title: "设置" },
      { key: "plugins", icon: "stack", title: "插件" },
    ],
  },
];

function Sidebar({ activeContent, onSelect, onOpenSettings }) {
  return (
    <aside className="m-sidebar">
      <div className="m-sidebar__scroll m-sb-nav-group">
        {SIDEBAR_GROUPS.map((group, index) => (
          <React.Fragment key={group.header || index}>
            {group.header && <SectionGroupHeader>{group.header}</SectionGroupHeader>}
            {group.items.map((item) => (
              <LeafItem
                key={item.key}
                icon={item.icon}
                title={item.title}
                active={(item.active || [item.key]).includes(activeContent)}
                onClick={() => (item.key === "settings" ? onOpenSettings() : onSelect(item.key))}
              />
            ))}
          </React.Fragment>
        ))}
      </div>
      <div className="m-sb-foot">
        <CommunityRow />
        <ProfileBar name="怀素" />
      </div>
    </aside>
  );
}

Object.assign(window, { Sidebar });
