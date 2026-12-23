// Settings dialog — modal overlay shown from sidebar gear icon.

function SettingsDialog({ onClose, section: sectionProp, setSection: setSectionProp, deepLink, remoteState, onRemoteConnectionChange }) {
  const [localSection, setLocalSection] = React.useState("appearance");
  const section = sectionProp || localSection;
  const setSection = setSectionProp || setLocalSection;

  return (
    <div className="m-dialog-scrim" onClick={onClose}>
      <div
        className="m-dialog m-dialog--settings"
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-modal="true"
      >
        <div className="m-dialog__head">
          <h2 className="m-heading">设置</h2>
          <button className="m-icon-btn" onClick={onClose} title="关闭">
            <Icon name="x" size={16} />
          </button>
        </div>

        <div className="m-dialog__body">
          <div className="m-settings-nav">
            {[
              { id: "appearance", icon: "palette", label: "外观" },
              { id: "usage", icon: "chart-bar", label: "用量" },
              { id: "providers", icon: "brain", label: "AI 提供商" },
              { id: "agents", icon: "robot", label: "智能体" },
              { id: "remoteAccess", icon: "device-mobile", label: "远程访问" },
              { id: "im", icon: "chat-centered", label: "IM 连接" },
              { id: "shortcuts", icon: "cursor-click", label: "快捷键" },
              { id: "data", icon: "floppy-disk", label: "数据" },
              { id: "about", icon: "info", label: "关于" },
            ].map((s) => (
              <button
                key={s.id}
                type="button"
                className={"m-settings-nav__row" + (section === s.id ? " is-selected" : "")}
                onClick={() => setSection(s.id)}
              >
                <Icon name={s.icon} size={14} />
                <span>{s.label}</span>
              </button>
            ))}
          </div>

          <div className={"m-settings-panel" + (section === "providers" ? " m-settings-panel--bleed" : "")}>
            {section === "appearance" && <AppearancePanel />}
            {section === "usage" && (
              <UsageSection
                key={deepLink ? deepLink.sessionId || deepLink.tab : "usage"}
                initialTab={deepLink && deepLink.tab}
                initialSessionId={deepLink && deepLink.sessionId}
              />
            )}
            {section === "providers" && <ProvidersSection />}
            {section === "agents" && <PlaceholderPanel name="智能体" />}
            {section === "remoteAccess" && (
              <RemoteAccessPanel initialState={remoteState} onConnectionChange={onRemoteConnectionChange} />
            )}
            {section === "im" && <RemotePanel />}
            {section === "shortcuts" && <PlaceholderPanel name="快捷键" />}
            {section === "data" && <PlaceholderPanel name="数据" />}
            {section === "about" && <AboutPanel />}
          </div>
        </div>
      </div>
    </div>
  );
}

// Mirrors lib/shared/widgets/settings/appearance_settings_section.dart:
// 主题模式 → 主题 → 应用背景. Palette / mode state lives in designs/theme.js.
const APPEARANCE_MODE_ICONS = { light: "sun-dim", dark: "moon-stars", system: "circle" };

function AppearanceSectionHeader({ title, desc }) {
  return (
    <div className="m-appearance__header">
      <div className="m-appearance__title">{title}</div>
      <div className="m-appearance__desc">{desc}</div>
    </div>
  );
}

function ThemePreview({ preview }) {
  return (
    <span className="m-theme-preview" style={{ background: preview.canvas }}>
      <span className="m-theme-preview__bar" style={{ background: preview.accent }} />
      <span className="m-theme-preview__body">
        <span className="m-theme-preview__surface" style={{ background: preview.surface }} />
        <span
          className="m-theme-preview__text"
          style={{ background: `color-mix(in srgb, ${preview.text} 30%, transparent)` }}
        />
      </span>
    </span>
  );
}

function AppearancePanel() {
  const RT = window.RevericTheme;
  const current = RT.useTheme();

  return (
    <div className="m-form m-appearance">
      <div className="m-appearance__section">
        <AppearanceSectionHeader title="主题模式" desc="选择浅色、深色或跟随系统。" />
        <div className="m-theme-list">
          {RT.MODES.map((m) => {
            const on = current.mode === m.key;
            return (
              <button
                key={m.key}
                type="button"
                className={"m-theme-card" + (on ? " is-active" : "")}
                onClick={() => RT.set({ mode: m.key })}
              >
                <Icon name={APPEARANCE_MODE_ICONS[m.key]} size={24} className="m-theme-card__icon" />
                <span className="m-theme-card__label">{m.label}</span>
                {on && <Icon name="check-circle" size={20} className="m-theme-card__check" />}
              </button>
            );
          })}
        </div>
      </div>

      <div className="m-appearance__section">
        <AppearanceSectionHeader title="主题" desc="选择应用主题风格。" />
        <div className="m-theme-list">
          {RT.PALETTES.map((p) => {
            const on = current.palette === p.key;
            return (
              <button
                key={p.key}
                type="button"
                className={"m-theme-card" + (on ? " is-active" : "")}
                onClick={() => RT.set({ palette: p.key })}
              >
                <ThemePreview preview={p.preview} />
                <span className="m-theme-card__meta">
                  <span className="m-theme-card__label">{p.label}</span>
                  <span className="m-theme-card__desc">{p.desc}</span>
                </span>
                {on && <Icon name="check-circle" size={20} className="m-theme-card__check" />}
              </button>
            );
          })}
        </div>
      </div>

      <div className="m-appearance__section">
        <AppearanceSectionHeader title="应用背景" desc="为整个应用设置互斥的纯色或图片背景。" />
        <div className="m-bg-grid">
          {[
            "distant_mountains",
            "plum_blossom",
            "solitary_boat",
            "withered_tree",
          ].map((k, i) => (
            <button key={k} type="button" className={"m-bg-tile" + (i === 0 ? " is-active" : "")}>
              <img src={`assets/images/background/${k}.webp`} alt={k} />
            </button>
          ))}
        </div>
      </div>
    </div>
  );
}

function ProvidersPanel() {
  const providers = [
    { name: "Anthropic", model: "Claude 3.5 Sonnet", state: "已连接", state_kind: "ok" },
    { name: "OpenAI", model: "GPT‑4o", state: "已连接", state_kind: "ok" },
    { name: "Google", model: "Gemini 1.5 Pro", state: "未配置密钥", state_kind: "warn" },
    { name: "Local · Ollama", model: "Qwen2.5 32B", state: "已连接", state_kind: "ok" },
  ];
  return (
    <div className="m-form">
      <h3 className="m-heading" style={{ fontSize: 18 }}>AI 提供商</h3>
      <p className="m-body-small">主笔智能体会从下列已连接的提供商中按你设定的优先级选择模型。</p>

      <div className="m-provider-list">
        {providers.map((p) => (
          <div key={p.name} className="m-provider-row">
            <div className="m-provider-row__l">
              <div className="m-avatar m-avatar--brand">
                <Icon name="brain" size={16} />
              </div>
              <div>
                <div className="m-ui-medium" style={{ color: "var(--text-primary)" }}>{p.name}</div>
                <div className="m-ui-tiny">{p.model}</div>
              </div>
            </div>
            <div className="m-provider-row__r">
              <span className={"m-pill m-pill--" + p.state_kind}>{p.state}</span>
              <button className="m-btn m-btn--secondary m-btn--sm">配置</button>
            </div>
          </div>
        ))}
      </div>

      <button className="m-btn m-btn--secondary" style={{ marginTop: 16 }}>
        <Icon name="plus" size={14} />
        添加自定义提供商
      </button>
    </div>
  );
}

function PlaceholderPanel({ name }) {
  return (
    <div className="m-form">
      <h3 className="m-heading" style={{ fontSize: 18 }}>{name}</h3>
      <p className="m-body-small">
        本设计系统恢复的设置项仅展示外观与提供商部分，其他面板可参考 Reveric 源码 lib/desktop/pages/settings/ 进一步实现。
      </p>
    </div>
  );
}

function AboutPanel() {
  return (
    <div className="m-form" style={{ alignItems: "center", textAlign: "center" }}>
      <div style={{ marginTop: 12, marginBottom: 12 }}>
        <Mark size={64} />
      </div>
      <h3 className="m-heading">Reveric</h3>
      <p className="m-body-small" style={{ maxWidth: 360 }}>
        AI 辅助小说创作软件。让 AI 承担可自动化的生成与润色工作，让作者专注于创意决策与质量把控。
      </p>
      <div className="m-ui-tiny" style={{ marginTop: 12 }}>版本 0.4.2 · build 1126</div>
    </div>
  );
}

function RemotePanel() {
  const [remoteState, setRemoteState] = React.useState("idle"); // idle | qr | connected
  const [isRunning, setIsRunning] = React.useState(true);

  const handleLogin = () => setRemoteState("qr");
  const handleLogout = () => { setRemoteState("idle"); setIsRunning(false); };
  const handleToggle = () => setIsRunning(!isRunning);

  return (
    <div className="m-form">
      <div className="section-header">
        <div className="section-header__title">IM 连接</div>
        <div className="section-header__desc">连接微信，即可在微信里与助手对话、查看任务进度。</div>
      </div>

      {remoteState === "idle" && (
        <div className="remote-feature-card">
          <div className="remote-feature-card__hero">
            <div className="remote-feature-card__icon-group">
              <div className="remote-feature-card__device">
                <div className="remote-feature-card__device-screen">
                  <Icon name="gear-six" size={16} />
                </div>
              </div>
              <div className="remote-feature-card__connection-line"></div>
              <div className="remote-feature-card__wechat-icon">
                <Icon name="chat-centered" size={28} color="white" />
              </div>
            </div>
          </div>
          <div className="remote-feature-card__body">
            <div className="remote-feature-card__title">微信登录</div>
            <div className="remote-feature-card__desc">扫描二维码，将电脑端助手连接到你的微信，随时随地接收消息。</div>
            <div className="remote-feature-card__actions">
              <button className="m-btn m-btn--primary" onClick={handleLogin}>
                <Icon name="chat-centered" size={14} />
                微信登录
              </button>
            </div>
          </div>
        </div>
      )}

      {remoteState === "qr" && (
        <div className="remote-qr-card">
          <div className="remote-qr-card__qr">
            <div className="remote-qr-card__qr-pattern">
              {Array.from({ length: 64 }).map((_, i) => (
                <div key={i} className={Math.random() > 0.5 ? "remote-qr-cell" : "remote-qr-cell--empty"} />
              ))}
            </div>
          </div>
          <div className="remote-qr-card__info">
            <div className="remote-qr-card__title">
              微信扫码登录
              <span className="remote-qr-card__badge">扫码连接</span>
            </div>
            <div className="remote-qr-card__steps">
              <div className="remote-step">
                <span className="remote-step__num">1</span>
                打开手机微信
              </div>
              <div className="remote-step">
                <span className="remote-step__num">2</span>
                扫描左侧二维码
              </div>
              <div className="remote-step">
                <span className="remote-step__num">3</span>
                在手机上确认登录
              </div>
            </div>
            <div style={{ marginTop: "var(--space-2xl)" }}>
              <button className="m-btn m-btn--secondary m-btn--sm" onClick={() => setRemoteState("connected")}>
                模拟连接成功
              </button>
            </div>
          </div>
        </div>
      )}

      {remoteState === "connected" && (
        <div className="remote-connected-card">
          <div className="remote-connected-card__status">
            <div className={"remote-connected-card__dot" + (isRunning ? " is-active" : "")}></div>
            <div className="remote-connected-card__meta">
              <div className="remote-connected-card__label">已连接</div>
              <div className="remote-connected-card__sub">
                {isRunning ? "远程桥接运行中" : "桥接已停止"}
              </div>
            </div>
            <button type="button" className={"m-switch" + (isRunning ? " is-on" : "")} onClick={handleToggle}>
              <span className="m-switch__knob" />
            </button>
          </div>
          <div className="remote-connected-card__detail">
            <div className="remote-connected-card__info-row">
              <Icon name="clock" size={14} />
              <span>上次同步：</span>
              <span className="remote-connected-card__info-value">2 分钟前</span>
            </div>
            <div className="remote-connected-card__info-row">
              <Icon name="gear-six" size={14} />
              <span>设备：</span>
              <span className="remote-connected-card__info-value">iPhone 15 Pro</span>
            </div>
          </div>
          <div className="remote-connected-card__footer">
            <button className="m-btn m-btn--text" style={{ color: "var(--text-muted)" }} onClick={handleLogout}>
              退出登录
            </button>
          </div>
        </div>
      )}
    </div>
  );
}

// ---- 远程访问 ---------------------------------------------------------------
// 被访问端（这台电脑）的设置页。演示态只用于评审对照：
// 关闭 / 未配对 / 扫码配对 / 等待确认 / 已连接。
const RA_STATES = [
  { id: "off", label: "关闭" },
  { id: "empty", label: "未配对" },
  { id: "pairing", label: "扫码配对" },
  { id: "confirm", label: "等待确认" },
  { id: "connected", label: "已连接" },
];

const RA_PAIRED = [
  { id: "pixel", name: "Pixel 8", platform: "Android", last: "今天 21:04" },
  { id: "tab", name: "Galaxy Tab S9", platform: "Android", last: "6月18日 22:40" },
];

const RA_INVITE_SECONDS = 300;

// 确定性的二维码占位：三个定位角 + 伪随机模块，避免每次重渲染图案闪变。
function FakeQr({ size = 148 }) {
  const n = 25;
  const cells = React.useMemo(() => {
    let seed = 11;
    const rnd = () => (seed = (seed * 9301 + 49297) % 233280) / 233280;
    const finder = (r, c) => {
      for (const [fr, fc] of [[0, 0], [0, n - 7], [n - 7, 0]]) {
        const y = r - fr;
        const x = c - fc;
        if (y >= 0 && y < 7 && x >= 0 && x < 7) {
          const edge = y === 0 || y === 6 || x === 0 || x === 6;
          const core = y >= 2 && y <= 4 && x >= 2 && x <= 4;
          return edge || core ? 1 : 0;
        }
        if (y >= -1 && y <= 7 && x >= -1 && x <= 7) return 0;
      }
      return null;
    };
    const out = [];
    for (let r = 0; r < n; r++) {
      for (let c = 0; c < n; c++) {
        const f = finder(r, c);
        out.push(f === null ? (rnd() > 0.52 ? 1 : 0) : f);
      }
    }
    return out;
  }, []);
  return (
    <svg width={size} height={size} viewBox={`0 0 ${n} ${n}`} shapeRendering="crispEdges" aria-label="配对二维码">
      {cells.map((v, i) =>
        v ? <rect key={i} x={i % n} y={Math.floor(i / n)} width="1" height="1" fill="currentColor" /> : null
      )}
    </svg>
  );
}

function RaDeviceIcon({ online }) {
  return (
    <span className={"ra-device-icon" + (online ? " is-online" : "")}>
      <Icon name="device-mobile" size={16} />
    </span>
  );
}

function RemoteAccessPanel({ initialState, onConnectionChange }) {
  const [demo, setDemo] = React.useState(
    RA_STATES.some((s) => s.id === initialState) ? initialState : "connected"
  );
  const [relay, setRelay] = React.useState("official");
  const [lanDiscovery, setLanDiscovery] = React.useState(true);
  const [revoking, setRevoking] = React.useState(null);
  const [dropped, setDropped] = React.useState(false);
  const [secondsLeft, setSecondsLeft] = React.useState(RA_INVITE_SECONDS - 8);

  const switchDemo = (id) => {
    setDemo(id);
    setRevoking(null);
    setDropped(false);
  };

  const enabled = demo !== "off";
  const connected = demo === "connected" && !dropped;
  const paired = demo === "connected" || demo === "off" ? RA_PAIRED : [];
  const pairingFlow = demo === "pairing" || demo === "confirm";

  React.useEffect(() => {
    if (onConnectionChange) onConnectionChange(connected);
  }, [connected]);

  React.useEffect(() => {
    if (demo !== "pairing") return undefined;
    setSecondsLeft(RA_INVITE_SECONDS - 8);
    const t = setInterval(() => setSecondsLeft((s) => Math.max(0, s - 1)), 1000);
    return () => clearInterval(t);
  }, [demo]);

  const mm = Math.floor(secondsLeft / 60);
  const ss = String(secondsLeft % 60).padStart(2, "0");

  return (
    <div className="m-form ra">
      {/* mockup 专用：切换远程访问的几种状态 */}
      <div className="m-demoswitch ra-demo">
        <span className="m-demoswitch__tag">演示态</span>
        {RA_STATES.map((s) => (
          <button
            type="button"
            key={s.id}
            className={"m-demoswitch__btn" + (demo === s.id ? " is-on" : "")}
            onClick={() => switchDemo(s.id)}
          >
            {s.label}
          </button>
        ))}
      </div>

      <div className="section-header">
        <div className="section-header__title">远程访问</div>
        <div className="section-header__desc">
          用手机浏览这台电脑上的作品，并指挥这里的智能体。作品仍只保存在这台电脑上。
        </div>
      </div>

      <div className="ra-card">
        <div className="ra-row">
          <div className="ra-row__main">
            <div className="ra-row__title">允许远程访问</div>
            <div className="ra-row__sub">
              {enabled
                ? "已配对的设备可以连接这台电脑。电脑睡眠或退出 Reveric 后无法访问。"
                : "开启后，可以添加手机，并从手机连接这台电脑。"}
            </div>
          </div>
          <button
            type="button"
            className={"m-switch" + (enabled ? " is-on" : "")}
            onClick={() => switchDemo(enabled ? "off" : "connected")}
            aria-label="允许远程访问"
          >
            <span className="m-switch__knob" />
          </button>
        </div>
        {enabled && (
          <React.Fragment>
            <div className="ra-row">
              <div className="ra-row__main">
                <div className="ra-row__title">设备名称</div>
                <div className="ra-row__sub">手机上会显示这个名称。</div>
              </div>
              <span className="ra-row__value">怀素的 MacBook Pro</span>
              <button type="button" className="m-btn m-btn--text m-btn--sm">修改</button>
            </div>
          </React.Fragment>
        )}
      </div>

      {demo === "connected" && (
        <div className="ra-section">
          <div className="ra-section__head">
            <span className="ra-section__title">当前连接</span>
          </div>
          {connected ? (
            <div className="ra-card">
              <div className="ra-row">
                <RaDeviceIcon online />
                <div className="ra-row__main">
                  <div className="ra-row__title">Pixel 8</div>
                  <div className="ra-row__sub ra-row__sub--inline">
                    <Icon name="wifi-high" size={12} />
                    局域网直连 · 已连接 12 分钟 · 1 个任务运行中
                  </div>
                </div>
                <button type="button" className="m-btn m-btn--secondary m-btn--sm" onClick={() => setDropped(true)}>
                  断开
                </button>
              </div>
            </div>
          ) : (
            <div className="ra-card ra-card--quiet">
              <div className="ra-row">
                <div className="ra-row__sub">当前没有设备连接。Pixel 8 之后仍可重新连接。</div>
              </div>
            </div>
          )}
          <div className="ra-note">断开只结束这次连接，不会停止正在运行的任务。</div>
        </div>
      )}

      {demo === "pairing" && (
        <div className="ra-pair">
          <div className={"ra-pair__qr" + (secondsLeft === 0 ? " is-expired" : "")}>
            <FakeQr size={148} />
            {secondsLeft === 0 && (
              <div className="ra-pair__expired">
                <span>二维码已失效</span>
                <button type="button" className="m-btn m-btn--secondary m-btn--sm" onClick={() => setSecondsLeft(RA_INVITE_SECONDS)}>
                  <Icon name="arrows-clockwise" size={14} />
                  刷新
                </button>
              </div>
            )}
          </div>
          <div className="ra-pair__info">
            <div className="ra-pair__title">用手机扫码添加设备</div>
            <div className="remote-qr-card__steps">
              <div className="remote-step"><span className="remote-step__num">1</span>在手机上打开 Reveric</div>
              <div className="remote-step"><span className="remote-step__num">2</span>点书架顶部的设备名，选择「连接电脑」</div>
              <div className="remote-step"><span className="remote-step__num">3</span>扫描二维码，然后回到这台电脑确认</div>
            </div>
            <div className="ra-pair__meta">
              <Icon name="clock" size={13} />
              {secondsLeft > 0 ? `${mm}:${ss} 后失效` : "已失效"}
              <button type="button" className="ra-link" onClick={() => setSecondsLeft(RA_INVITE_SECONDS)}>刷新</button>
            </div>
            <div className="ra-pair__actions">
              <button type="button" className="m-btn m-btn--text m-btn--sm" onClick={() => switchDemo("empty")}>取消</button>
            </div>
          </div>
        </div>
      )}

      {demo === "confirm" && (
        <div className="ra-request">
          <div className="ra-request__head">
            <RaDeviceIcon />
            <div className="ra-row__main">
              <div className="ra-request__title">Pixel 8（Android）请求连接这台电脑</div>
              <div className="ra-row__sub">刚刚扫码 · 通过局域网。请确认这是你的设备。</div>
            </div>
          </div>
          <ul className="ra-request__scope">
            <li><Icon name="check" size={14} />浏览这台电脑上的全部作品</li>
            <li><Icon name="check" size={14} />查看和发起会话，停止回复，处理智能体的确认和提问</li>
            <li className="is-no"><Icon name="prohibit" size={14} />不能直接编辑作品内容</li>
          </ul>
          <div className="ra-request__actions">
            <button type="button" className="m-btn m-btn--secondary m-btn--sm" onClick={() => switchDemo("empty")}>拒绝</button>
            <button type="button" className="m-btn m-btn--primary m-btn--sm" onClick={() => switchDemo("connected")}>允许</button>
          </div>
        </div>
      )}

      {!pairingFlow && (
        <div className="ra-section">
          <div className="ra-section__head">
            <span className="ra-section__title">已配对的设备</span>
            {enabled && paired.length > 0 && (
              <button type="button" className="m-btn m-btn--secondary m-btn--sm" onClick={() => switchDemo("pairing")}>
                <Icon name="plus" size={14} />
                添加设备
              </button>
            )}
          </div>
          {paired.length === 0 ? (
            <div className="ra-empty">
              <span className="ra-empty__icon"><Icon name="device-mobile" size={22} /></span>
              <div className="ra-row__title">还没有配对的设备</div>
              <div className="ra-row__sub">在手机上打开 Reveric 扫码，就能连接这台电脑。</div>
              <button type="button" className="m-btn m-btn--primary m-btn--sm" onClick={() => switchDemo("pairing")}>
                <Icon name="qr-code" size={14} />
                添加设备
              </button>
            </div>
          ) : (
            <div className={"ra-card" + (enabled ? "" : " ra-card--dim")}>
              {paired.map((d) => {
                const online = connected && d.id === "pixel";
                return (
                  <div key={d.id} className="ra-row ra-row--device">
                    <div className="ra-row__line">
                      <RaDeviceIcon online={online} />
                      <div className="ra-row__main">
                        <div className="ra-row__title">{d.name}</div>
                        <div className="ra-row__sub">
                          {d.platform} · {online ? "已连接" : `上次连接 ${d.last}`}
                        </div>
                      </div>
                      {revoking !== d.id && (
                        <button type="button" className="m-btn m-btn--text m-btn--sm" onClick={() => setRevoking(d.id)}>
                          撤销
                        </button>
                      )}
                    </div>
                    {revoking === d.id && (
                      <div className="ra-revoke">
                        <span>撤销后，{d.name} 需要重新扫码才能连接{online ? "，当前连接会立即断开" : ""}。</span>
                        <button type="button" className="m-btn m-btn--text m-btn--sm" onClick={() => setRevoking(null)}>取消</button>
                        <button type="button" className="m-btn m-btn--danger m-btn--sm" onClick={() => setRevoking(null)}>撤销访问</button>
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          )}
          {!enabled && paired.length > 0 && (
            <div className="ra-note">远程访问已关闭，这些设备暂时无法连接。配对关系会保留。</div>
          )}
        </div>
      )}
      {enabled && (
        <div className="ra-section">
          <div className="ra-section__head">
            <span className="ra-section__title">连接方式</span>
          </div>
          <div className="ra-card">
            <div className="ra-row">
              <div className="ra-row__main">
                <div className="ra-row__title">局域网直连</div>
                <div className="ra-row__sub">
                  手机和这台电脑在同一网络时优先直连，2 秒内连不上再走中转。直连同样端到端加密。
                </div>
              </div>
              <span className="ra-row__value ra-row__value--ok">本机 192.168.1.8</span>
            </div>
            <div className="ra-row">
              <div className="ra-row__main">
                <div className="ra-row__title">在局域网中可被发现</div>
                <div className="ra-row__sub">
                  {lanDiscovery
                    ? "已配对的手机可以在同一网络里自动找到这台电脑。广播不含作品名和凭据。"
                    : "不再广播本机。手机仍可用最近连过的地址直连，找不到时走中转。"}
                </div>
              </div>
              <button
                type="button"
                className={"m-switch" + (lanDiscovery ? " is-on" : "")}
                onClick={() => setLanDiscovery(!lanDiscovery)}
                aria-label="在局域网中可被发现"
              >
                <span className="m-switch__knob" />
              </button>
            </div>
            <div className="ra-row ra-row--stack">
              <div className="ra-row__main">
                <div className="ra-row__title">跨网络中转</div>
                <div className="ra-row__sub">
                  不在同一网络时经中转服务器转发。内容端到端加密，中转服务器无法读取。
                </div>
              </div>
              <div className="ra-seg" role="radiogroup">
                {[
                  { id: "official", icon: "cloud", title: "官方中转", desc: "无需配置" },
                  { id: "custom", icon: "shield-check", title: "自建中转", desc: "使用你自己部署的中转服务" },
                ].map((o) => (
                  <button
                    key={o.id}
                    type="button"
                    role="radio"
                    aria-checked={relay === o.id}
                    className={"ra-seg__opt" + (relay === o.id ? " is-on" : "")}
                    onClick={() => setRelay(o.id)}
                  >
                    <Icon name={o.icon} size={16} />
                    <span className="ra-seg__text">
                      <span className="ra-seg__title">{o.title}</span>
                      <span className="ra-seg__desc">{o.desc}</span>
                    </span>
                  </button>
                ))}
              </div>
              {relay === "custom" && (
                <div className="ra-relay">
                  <input className="m-input" defaultValue="wss://relay.example.com" aria-label="中转服务地址" />
                  <div className="ra-row__sub">使用自建中转时，不会再经过官方中转。中转不可用时只能在局域网内连接。</div>
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

Object.assign(window, { SettingsDialog });
