// Android mounts the same workspace and session model with a route-based shell.
function MobileTabs({ page, onSelect }) {
  const tabs = [
    ["作品", "作品", I.books],
    ["小幻", "小幻", I.spark],
    ["我的", "我的", I.user],
  ];
  return (
    <nav className="mobile-tabs" aria-label="主导航">
      {tabs.map(([id, label, Glyph]) => (
        <button key={id} aria-current={page === id ? "page" : undefined} onClick={() => onSelect(id)}>
          <Glyph s={23} sw={page === id ? 2 : 1.6} />
          {label}
        </button>
      ))}
    </nav>
  );
}
Object.assign(window, { MobileTabs });

function MobileChatStudioApp() {
  return (
    <div className="stage">
      <div className="device">
        <div className="notch" />
        <StatusBar />
        <ChatStudioApp mobile />
      </div>
    </div>
  );
}

ReactDOM.createRoot(document.getElementById("root")).render(<MobileChatStudioApp />);
