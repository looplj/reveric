// macOS-style desktop window frame — traffic lights on the left, draggable
// titlebar inset. This matches DesktopWindowFrame from
// lib/desktop/widgets/desktop_window_frame.dart, which the Reveric app
// requires for every page root.
//
// When a phone is connected through Remote Access, a status chip sits at the
// trailing edge of the titlebar. On Windows it must stay inside the frame's
// trailingInset so it never overlaps the window buttons.
function WindowFrame({ children, title, remote, onRemoteDisconnect, onOpenRemoteSettings }) {
  return (
    <div className="reveric-window">
      <div className="reveric-titlebar">
        <div className="reveric-traffic">
          <span className="tl tl-close"></span>
          <span className="tl tl-min"></span>
          <span className="tl tl-zoom"></span>
        </div>
        <div className="reveric-titlebar-spacer"></div>
        {remote && (
          <RemoteTitlebarChip
            path={remote}
            onDisconnect={onRemoteDisconnect}
            onOpenSettings={onOpenRemoteSettings}
          />
        )}
      </div>
      {children}
    </div>
  );
}

function RemoteTitlebarChip({ path, onDisconnect, onOpenSettings }) {
  const [open, setOpen] = React.useState(false);
  const relay = path === "relay";
  return (
    <div className="ra-chip-wrap">
      <button
        type="button"
        className={"ra-chip" + (open ? " is-open" : "")}
        onClick={() => setOpen(!open)}
        title="远程访问"
      >
        <span className="ra-dot" />
        <Icon name="device-mobile" size={13} />
        <span>Pixel 8 · {relay ? "中转" : "局域网"}</span>
      </button>
      {open && (
        <React.Fragment>
          <div className="ra-pop__backdrop" onClick={() => setOpen(false)} />
          <div className="ra-pop" role="dialog" aria-label="远程访问">
            <div className="ra-pop__title">Pixel 8 正在访问这台电脑</div>
            <div className="ra-pop__rows">
              <div className="ra-pop__kv">
                <span>连接方式</span>
                <span>
                  <Icon name={relay ? "cloud" : "wifi-high"} size={12} />
                  {relay ? "经官方中转，端到端加密" : "局域网直连"}
                </span>
              </div>
              <div className="ra-pop__kv"><span>已连接</span><span>12 分钟</span></div>
              <div className="ra-pop__kv"><span>运行中的任务</span><span>1 个</span></div>
            </div>
            <div className="ra-pop__note">断开不会停止正在运行的任务。</div>
            <div className="ra-pop__actions">
              <button
                type="button"
                className="m-btn m-btn--text m-btn--sm"
                onClick={() => { setOpen(false); onOpenSettings && onOpenSettings(); }}
              >
                远程访问设置
              </button>
              <button
                type="button"
                className="m-btn m-btn--secondary m-btn--sm"
                onClick={() => { setOpen(false); onDisconnect && onDisconnect(); }}
              >
                断开
              </button>
            </div>
          </div>
        </React.Fragment>
      )}
    </div>
  );
}

Object.assign(window, { WindowFrame });
