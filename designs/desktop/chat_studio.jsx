// Assistant-first Studio. Both shells use the same sample works, threads and regions.
// State stays in this prototype. Actions never call production services.
const { useState, useRef, useEffect } = React;

const FPS = 24;
const TOTAL_SEC = 58;

function formatTimecode(sec) {
  const whole = Math.floor(sec);
  const ff = Math.min(FPS - 1, Math.floor((sec - whole) * FPS));
  const pad = (n) => String(n).padStart(2, "0");
  return `00:${pad(Math.floor(whole / 60))}:${pad(whole % 60)}:${pad(ff)}`;
}

const CHAPTERS = {
  17: { title: "码头旧仓", words: "3,020 字", state: "已定稿" },
  18: { title: "玻璃房的回声", words: "2,680 字", state: "修订中" },
  19: { title: "解剖室对峙", words: "起草中", state: "后台起草" },
};

const CH17_PARAGRAPHS = [
  "码头旧仓的铁门锈死了一半，沈砚侧身挤进去时，衣角被翘起的铁皮划开一道口子。",
  "仓库最里面那排货架上，整整齐齐码着六年前的封存箱，只有一只的封条是新的。",
];

const INITIAL_PARAGRAPHS = [
  {
    id: "p1",
    label: "第 1 段",
    text: "解剖室的冷白灯管发出极轻的电流声。沈砚摘下手套，指节停在证物袋边缘，没有立刻掀开那张折了三次的病历单。",
  },
  {
    id: "p2",
    label: "第 2 段",
    text: "林微推门进来时愣了一瞬，脱口而出：“死者腕上的旧伤，居然和六年前码头那桩案子一模一样？”",
    revisedText:
      "林微推门进来时目光在证物袋上停顿了半秒，神色如常地拉上白大褂拉链：“死者腕上的旧伤，和六年前码头案的记录对得上——你打算把这份比对直接交上去？”",
  },
  {
    id: "p3",
    label: "第 3 段",
    text: "玻璃墙外雨势正急，倒映出两人错开的影子。沈砚抬头看她，第一次察觉她收起笔录的速度比平时快了半拍。",
  },
  {
    id: "p4",
    label: "第 4 段",
    text: "“先不急着上交，”沈砚把证物袋重新封口，“我想先确认一件事——第六章里那份失踪的化验底稿，当年是谁签收的。”",
  },
];

const CH19_DRAFT = {
  "opt-a": [
    "沈砚把那份比对报告推到林微面前，没有说话，只是看着她。",
    "林微低头扫了一眼，从口袋里取出另一只证物袋：“你漏了这个。码头案的原始样本，在我这里。”",
  ],
  "opt-b": [
    "那晚沈砚没有回宿舍。他在码头旧仓对面的便利店坐到凌晨两点，看着林微的车灯熄在第三排货架后面。",
    "雨停的时候，仓库里亮起一盏手电，光圈在封存箱之间来回移动，像在找一样早就知道位置的东西。",
  ],
};

const CANVAS_SHOTS = [
  {
    id: "shot-1",
    code: "S01",
    title: "空镜 · 灰雨落桥",
    desc: "24mm 广角缓慢推进，冷灰雾气覆盖断裂高架桥，环境风声渐入。",
    start: 0,
    dur: 5,
    status: "已成片",
    img: "s01",
  },
  {
    id: "shot-2",
    code: "S02",
    title: "近景 · 女孩抬头",
    desc: "浅景深 50mm，防风衣领口积灰，瞳孔映出远处信号塔红光。",
    start: 5,
    dur: 6,
    status: "已成片",
    img: "s02",
  },
  {
    id: "shot-3",
    code: "S03",
    title: "中景 · 逆光穿行隧道",
    desc: "人物脸部一致性待定，备选 4 组构图，推荐 35mm 低机位跟拍。",
    start: 11,
    dur: 7,
    status: "待挑选",
    img: "s03",
    subtitle: "“如果灰烬停在半空，我们还有最后六十秒。”",
  },
  {
    id: "shot-4",
    code: "S04",
    title: "特写 · 手表停摆",
    desc: "微距指针卡在 04:17，雨滴砸落表镜形成短促切黑转场。",
    start: 18,
    dur: 6,
    status: "已成片",
    img: "s04",
  },
];

const TIMELINE_CLIPS = [
  ...CANVAS_SHOTS,
  {
    id: "shot-rest",
    code: "S05–S12",
    title: "后续 8 镜",
    start: 24,
    dur: 34,
    status: "6/8 已成片",
    img: "rest",
  },
];

const NARRATION_CLIPS = [
  { id: "n1", start: 0, dur: 11, label: "旁白 · 开场独白（女声 · 低沉）" },
  { id: "n2", start: 11, dur: 13, label: "旁白 · 隧道穿行台词" },
  { id: "n3", start: 27, dur: 31, label: "旁白 · 后段独白" },
];

const MUSIC_CLIPS = [{ id: "m1", start: 0, dur: 58, label: "环境雨声 + 稀疏大提琴低音铺底" }];

const SHOT3_VARIANTS = [
  { id: "v1", code: "方案 A", label: "平视中景", note: "面部清晰，压抑感略轻", img: "v1" },
  {
    id: "v2",
    code: "方案 B",
    label: "35mm 低机位逆光",
    note: "轮廓硬朗，与 S02 一致性最高",
    img: "v2",
    recommended: true,
  },
  { id: "v3", code: "方案 C", label: "过肩长焦压缩", note: "空间逼仄，背景信号塔明显", img: "v3" },
  { id: "v4", code: "方案 D", label: "顶光剪影推移", note: "风格最冷冽，面部细节偏暗", img: "v4" },
];

const SCREENPLAY_SCENES = [
  {
    id: "sc-1",
    heading: "场 2-1 · 内 · 夜间 · 急诊观察室",
    action: "窗外雷声滚过。值班灯闪烁两下，程医生合上病历本，指尖在挂号单背面停住。",
    dialogue: [
      { speaker: "程医生", line: "你每次都是下暴雨才来，伤口却总是干的。" },
      { speaker: "来访者", line: "因为雨声够大，外面的人听不见。" },
    ],
  },
  {
    id: "sc-2",
    heading: "场 2-2 · 外 · 夜间 · 诊所后巷",
    action: "霓虹招牌在水洼里碎成冷青色。一辆黑色厢式车熄了灯，停在巷口三十米处。",
    dialogue: [{ speaker: "护士小周（画外音）", line: "程医生，三号床的监护仪刚才断了三秒。" }],
  },
];

const ASK_OPTIONS = [
  {
    id: "opt-a",
    title: "A. 沈砚当场试探，但林微用假证物反将一军",
    short: "当场试探",
    desc: "节奏紧凑，适合把冲突直接推向第 20 章高潮。",
  },
  {
    id: "opt-b",
    title: "B. 沈砚按兵不动，暗中跟踪林微去码头旧仓",
    short: "按兵不动",
    desc: "悬疑感更克制，给双胞胎兄弟出场留出铺垫空间。",
  },
];

const WORKS = [
  {
    id: "fog",
    title: "雾港法医",
    kind: "小说",
    icon: "book-open",
    home: "18",
    cover: "distant_mountains",
    meta: "18 章 · 82,400 字",
  },
  {
    id: "clinic",
    title: "雨夜诊所",
    kind: "剧本",
    icon: "article",
    home: "script",
    cover: "withered_tree",
    meta: "第 2 集 · 14 场",
  },
  {
    id: "ash",
    title: "灰烬一分钟",
    kind: "画布",
    icon: "flow-arrow",
    home: "board",
    cover: "solitary_boat",
    meta: "12 镜 · 58 秒",
  },
];
const scenes = SCREENPLAY_SCENES.map((s) =>
  [s.heading, s.action, ...s.dialogue.map((d) => d.speaker + "：" + d.line)].join("\n"),
).join("\n\n");
const origin = INITIAL_PARAGRAPHS[1];
const ch18 =
  INITIAL_PARAGRAPHS.map((p) => p.text).join("\n\n") +
  "\n\n林微没有回答。她把手套翻过来，指尖捏住那道被剪开的缝。雨水顺着玻璃往下滑，模糊了墙上那只慢了七分钟的钟。\n\n“签收的人已经死了。”\n\n走廊里传来推车的声音。她绕过解剖台，把桌上的病历单翻到了最后一页。";
const production = [
  ["board", "制片画布", "flow-arrow"],
  ["shots", "分镜列表", "grid-nine"],
  ["director", "导演台", "video-camera"],
  ["edit", "剪辑台", "scissors"],
  ["media", "媒体素材", "image"],
];
const sections = {
  fog: [
    ["overview", "作品概览", "book-open"],
    [
      "intro",
      "作品简介",
      "article",
      "一张迟到六年的病历单，把法医沈砚带回旧港。每找到一件证物，身边就少一个可信的人。",
    ],
    [
      "6",
      "第 6 章",
      "file-text",
      "林微把一张泛黄的化验单按在台灯下。六年前那道旧伤的形状，她早在码头的封存报告里见过。\n\n她把报告折成三折，重新塞进信封。",
      "封存的报告",
    ],
    ["17", "第 17 章", "file-text", CH17_PARAGRAPHS.join("\n\n"), CHAPTERS[17].title],
    ["18", "第 18 章", "file-text", ch18, CHAPTERS[18].title],
    ["19", "第 19 章", "file-text", "沈砚把报告放回物证台。门外是林微的脚步声。", CHAPTERS[19].title],
    [
      "outline",
      "第三卷大纲",
      "tree-structure",
      "01　证物复现\n旧港再次出现六年前的伤痕。林微主动要求参加尸检。\n\n02　玻璃房的回声\n沈砚发现病历的签收日期比失踪时间晚了一天。\n\n03　旧仓里的灯\n沈砚跟踪林微至码头，发现第二份封存记录。",
    ],
    [
      "lin",
      "林微",
      "user",
      "29 岁 · 法医助理\n\n人物小传\n六年前参与旧港区的证据整理工作。她极少主动谈论那段经历，只有说谎时才会反复整理袖口。\n\n当前动机\n藏起原始样本，留给沈砚一条能独自找到的线索。",
    ],
    ["shen", "沈砚", "user", "34 岁 · 主检法医\n\n对物证有近乎执拗的信任。旧港案是他唯一没有签字的报告。"],
    ["lore", "世界观", "globe", "旧港由内外两片码头组成。六月进入漫长的梅雨季，外港封航，只有一趟夜班渡轮。"],
    [
      "clue",
      "伏笔",
      "flag",
      "失踪的底稿\n\n铺垫 · 第 6 章\n林微看过原始报告。\n\n回收 · 第 19 章\n底稿上的时间揭开签收人身份。",
    ],
    ["notes", "素材", "stack", "码头走访记录\n\n夜潮的声音盖过了铁门的摩擦声。"],
    ["items", "图鉴", "book", "物品 · 封存箱 017\n\n封条上的火漆与当年码头用印不同。"],
    ["graph", "关系图谱", "circles-three"],
    ["map", "地图", "map-trifold"],
    [
      "progress",
      "剧情进度",
      "trend-up",
      "第一卷　旧港来信　已完成\n第二卷　遗失的证词　已完成\n第三卷　玻璃房的回声　修订中",
    ],
  ],
  clinic: [
    ["overview", "剧本概览", "article"],
    ["script", "剧本正文", "article", scenes, "第 2 集 · 失约"],
    [
      "outline",
      "剧本大纲",
      "tree-structure",
      "第一幕　雨夜来访\n一个没有挂号记录的病人来访。\n\n第二幕　监护空白\n追查缺失的三秒。",
    ],
    ["scene", "场景", "map-pin", "急诊观察室 · 内景 · 夜\n\n主光从左侧照入，窗外持续落雨。"],
    ...production,
  ],
  ash: [["overview", "作品概览", "film-strip"], ...production],
};
// New works use the same lookup and editors as the preloaded examples.
function registerWork(work) {
  if (WORKS.some((w) => w.id === work.id)) return;
  WORKS.unshift(work);
  const basic = [
    ["overview", "作品概览", "book-open"],
    ["intro", "作品简介", "article", ""],
  ];
  const start =
    work.kind === "小说"
      ? [
          ["1", "第 1 章", "file-text", "", "第一章"],
          ["outline", "大纲", "tree-structure", ""],
        ]
      : work.kind === "剧本"
        ? [
            ["script", "剧本正文", "article", "", "第一场"],
            ["outline", "剧本大纲", "tree-structure", ""],
          ]
        : production.slice(0, 1);
  sections[work.id] = [...basic, ...start];
}
// Jobs are mirrored here each render so task tabs resolve like any other resource.
const TASKS = {};
function resource(id) {
  if (id.startsWith("task:")) {
    const job = TASKS[id.slice(5)];
    const base = resource(job.target);
    return { id, work: base.work, key: "task", name: job.title, icon: "list-checks", job, label: base.work.title + " · " + job.title };
  }
  const [wid, key] = id.split(":");
  const work = WORKS.find((w) => w.id === wid);
  const [, name, icon, body, heading] = sections[wid].find((s) => s[0] === key);
  return { id, work, key, name, icon, body, heading, label: work.title + " · " + name };
}
const homeId = (w) => w.id + ":" + w.home;
const thread = (title, tabs = [], messages = []) => ({
  title,
  tabs,
  active: tabs[0],
  refs: [],
  draft: "",
  messages,
  width: 454,
});
const primary = "primary";
const SENT_SUMMARY = "第 6 章让林微主动递出封存报告，第 18 章再用签收时间试探沈砚。她提前知道真相这件事先保留。";
// A message sent from another chat is handled like the user's own turn: the receiving chat replies right away.
const SENT_REPLY = "收到。第 18 章签收时间那段可以直接用来试探沈砚；第 6 章还没有递报告的情节，要我先写一版候选吗？";
function sample() {
  return {
    chats: {
      primary: thread(
        "小幻",
        ["fog:18", "fog:lin", "fog:outline", "ash:board"],
        [
          { user: true, text: "帮我核对一下林微在第 18 章的反应，再看看短片第 3 镜的构图。" },
          { type: "report" },
          { type: "shots" },
          { user: true, text: SENT_SUMMARY, source: "motive" },
          { text: SENT_REPLY, target: "fog:6" },
        ],
      ),
      motive: thread(
        "第三卷反转推演",
        ["fog:outline", "fog:6", "fog:lin"],
        [
          { user: true, text: "如果林微在暗中推动调查，应该从哪里埋线？" },
          {
            text: "先让她在第 6 章主动递出封存报告，到了第 18 章再用签收时间试探沈砚。提前知道真相这件事可以保留。",
            target: "fog:6",
          },
          { user: true, text: "把这个埋线方案发给小幻。" },
          { tool: "send", to: primary, text: SENT_SUMMARY },
        ],
      ),
      style: thread(
        "短片的色彩与配乐",
        ["ash:board", "ash:edit"],
        [{ text: "保留雨声和远处的信号灯。剪到第三镜时，让低音提琴慢慢进入。", target: "ash:edit" }],
      ),
      ideas: thread("新书灵感笔记", [], [{ text: "先聊一个场景吧。这个故事从什么地方开始？" }]),
    },
    documents: {},
    recentWorks: ["fog", "ash", "clinic"],
    boards: {},
    last: {},
    selectedSession: {},
    jobs: [
      { id: "draft", title: "第 19 章 · 对峙走向", target: "fog:19", owner: primary, status: "等你确认" },
      { id: "draw", title: "重绘 S03、S07", target: "ash:board", owner: primary, status: "进行中", progress: 58 },
      { id: "check", title: "核对前 18 章伏笔", target: "fog:18", owner: primary, status: "已完成" },
    ],
  };
}
function Btn({ icon, title, children, active, primary: strong, ...props }) {
  return (
    <button
      type="button"
      title={title}
      aria-label={title}
      className={
        (children ? "cs-btn" : "cs-icon-btn") + (strong ? " cs-btn--primary" : "") + (active ? " selected" : "")
      }
      {...props}
    >
      {icon && <Icon name={icon} size={children ? 15 : 17} />}
      {children}
    </button>
  );
}
function CoverArt({ work }) {
  return (
    <span
      className="book-art"
      style={{ backgroundImage: "url(assets/images/background/" + work.cover + ".webp)" }}
    />
  );
}
function ResourceRow({ id, open, active, extra }) {
  const r = resource(id);
  return (
    <button className={"resource-row " + (active ? "selected" : "")} onClick={() => open(id)}>
      <Icon name={r.icon} />
      <span>{r.name}</span>
      <small>{extra || r.heading}</small>
      <Icon name="caret-right" size={13} />
    </button>
  );
}
// Resolve only commands supported by the sample data, never switch a named work.
function routeText(text, current) {
  const named = WORKS.find((w) => text.includes(w.title));
  const chapter = text.match(/第?\s*(\d+)\s*章/);
  const shortcuts = [
    ["沈砚", "shen"],
    ["林微", "lin"],
    ["关系", "graph"],
    ["人物", "lin"],
    ["大纲", "outline"],
    ["简介", "intro"],
    ["概览", "overview"],
    ["剪辑", "edit"],
    ["导演", "director"],
    ["分镜列表", "shots"],
    ["画布", "board"],
    ["镜头", "board"],
    ["镜", "board"],
    ["剧本", "script"],
  ];
  const key = chapter?.[1] || shortcuts.find(([word]) => text.includes(word))?.[1];
  function find(w) {
    if (!w) return null;
    const section = sections[w.id].find((s) => (key ? s[0] === key : text.includes(s[1])));
    return section ? w.id + ":" + section[0] : null;
  }
  if (named) return find(named) || (!key ? named.id + ":overview" : null);
  const here = find(current?.work);
  if (here) return here;
  const options = WORKS.map(find).filter(Boolean);
  if (options.length === 1) return options[0];
  if (["board", "shots", "edit", "director"].includes(key)) return "ash:" + key;
  return options.includes("fog:outline") ? "fog:outline" : null;
}
const Studio = React.createContext(null);
const useStudio = () => React.useContext(Studio);
const waiting = (j) => j.status === "等你确认";
const running = (j) => j.status === "进行中";
const pending = (j) => waiting(j) || running(j);
// Steps finish at an internal progress value; the UI shows the step name, never a percentage.
const TASK_PLANS = {
  draw: [
    ["读取 S03、S07 的提示词和参考图", 10],
    ["画第 1/2 镜（S03）", 50],
    ["画第 2/2 镜（S07）", 95],
    ["放入候选，当前采用版本不变", 100],
  ],
  draft: [
    ["读取第 18 章和第三卷大纲", 0],
    ["等你确认对峙走向", 20],
    ["起草第 19 章", 90],
    ["写入第 19 章", 100],
  ],
};
function taskSteps(j) {
  const plan = TASK_PLANS[j.id] || [
    ["读取相关内容", 20],
    ["处理", 90],
    ["整理结果", 100],
  ];
  const p = j.status === "已完成" ? 101 : (j.progress ?? 0);
  const steps = plan.map(([label, until]) => ({ label, done: p >= until && (until < 100 || p > 100) }));
  const current = steps.findIndex((s) => !s.done);
  return steps.map((s, i) => ({ ...s, current: i === current }));
}
function stageOf(j) {
  if (!running(j)) return j.status;
  const step = taskSteps(j).find((s) => s.current);
  return step ? "正在" + step.label : j.status;
}
function ChatStudioApp({ mobile = false }) {
  // Each demo tab has a separate sandbox. Reload restores only prototype state.
  const storageKey = "studio-demo-v7-" + (mobile ? "phone" : "desktop");
  const [data, setData] = useState(() => {
    try {
      const saved = JSON.parse(sessionStorage.getItem(storageKey));
      saved?.created?.forEach(registerWork);
      return saved || sample();
    } catch {
      return sample();
    }
  });
  useEffect(() => {
    try {
      sessionStorage.setItem(storageKey, JSON.stringify(data));
    } catch {
      setToast("浏览器未保存本次演示，刷新将重置");
    }
  }, [data]);
  const [topic, setTopic] = useState(primary);
  const [page, setPage] = useState("小幻");
  const [sheet, setSheet] = useState(null);
  const [full, setFull] = useState(false);
  const [float, setFloat] = useState(false);
  // null follows the window width; true/false is the user's manual choice.
  const [collapsed, setCollapsed] = useState(null);
  const [drawer, setDrawer] = useState(false);
  const [width, setWidth] = useState(innerWidth);
  const [workspace, setWorkspace] = useState(
    !mobile && innerWidth >= 940 && !data.chats.primary.hidden && !!data.chats.primary.active,
  );
  const [book, setBook] = useState(null);
  const [toast, setToast] = useState("");
  const [locate, setLocate] = useState(null);
  const [filter, setFilter] = useState("全部");
  const positions = useRef({});
  const input = useRef(null);
  const timer = useRef();
  const { chats, documents, jobs } = data;
  jobs.forEach((j) => (TASKS[j.id] = j));
  const tid = book?.session || topic;
  const chat = chats[tid] || chats[primary];
  const active = book?.id || chat.active;
  const r = active && resource(active);
  const visible = page === "小幻" && (!!book || (workspace && !!active));
  const maximized = visible && (mobile || full || width < 940 || !!book);
  const narrow = width < 1280;
  const slim = collapsed ?? narrow;
  const showChat = page === "小幻" && (!maximized || float);
  const doc = (id) => documents[id]?.value ?? resource(id).body;
  const update = (fn) =>
    setData((prev) => {
      const copy = structuredClone(prev);
      fn(copy);
      return copy;
    });
  const change = (fn, id = tid) => update((d) => fn(d.chats[id]));
  const note = (msg) => {
    setToast(msg);
    clearTimeout(timer.current);
    timer.current = setTimeout(() => setToast(""), 2350);
  };
  useEffect(() => {
    const resize = () => setWidth(innerWidth);
    addEventListener("resize", resize);
    return () => {
      removeEventListener("resize", resize);
      clearTimeout(timer.current);
    };
  }, []);
  // A manual expand lasts until the next breakpoint crossing; a manual collapse stays.
  useEffect(() => setCollapsed((c) => (c === false ? null : c)), [narrow]);
  function back() {
    if (sheet) setSheet(null);
    else if (drawer) setDrawer(false);
    else if (float) setFloat(false);
    else if (book) {
      setBook(null);
      setPage(book.from);
      setWorkspace(book.restore);
      setFull(book.full);
    } else if (maximized && full && !mobile && width >= 940) setFull(false);
    else if (visible) {
      setWorkspace(false);
      setFull(false);
    } else setPage("小幻");
  }
  // Android back dismisses one layer without leaving the mockup.
  const backAction = useRef();
  backAction.current = back;
  const layered = !!(sheet || drawer || visible || page !== "小幻");
  useEffect(() => {
    if (!mobile) return;
    if (!layered) {
      if (history.state?.studio) history.back();
      return;
    }
    if (!history.state?.studio) history.pushState({ studio: true }, "");
    function pop() {
      backAction.current();
      history.pushState({ studio: true }, "");
    }
    window.addEventListener("popstate", pop);
    return () => window.removeEventListener("popstate", pop);
  }, [mobile, layered]);
  useEffect(() => {
    function key(e) {
      if (e.isComposing || sheet) return;
      if (e.key === "Escape") {
        e.preventDefault();
        back();
      }
      if (maximized && (e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "j") {
        e.preventDefault();
        setFloat((v) => !v);
      }
    }
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  });
  function go(id) {
    setLocate(null);
    setTopic(id);
    setBook(null);
    setPage("小幻");
    setFloat(false);
    setSheet(null);
    setDrawer(false);
    setFull(false);
    setWorkspace(!mobile && width >= 940 && !!chats[id]?.active && !chats[id]?.hidden);
  }
  function createWork(title, kind, inWorkspace = false) {
    const template = WORKS.find((w) => w.kind === kind);
    const w = {
      ...template,
      id: "created-" + Date.now(),
      title,
      meta: "刚刚创建",
      home: kind === "小说" ? "1" : template.home,
    };
    registerWork(w);
    update((d) => {
      d.created ??= [];
      d.created.push(w);
    });
    setFilter("全部");
    if (inWorkspace) open(homeId(w));
    else enter(homeId(w));
    return homeId(w);
  }
  // New chats start at once; the first message names them.
  function newTopic() {
    const id = "topic-" + Date.now();
    update((d) => (d.chats[id] = { ...thread("新对话"), untitled: true }));
    go(id);
    requestAnimationFrame(() => input.current?.focus());
  }
  function touchWork(d, wid) {
    d.recentWorks = [wid, ...(d.recentWorks || []).filter((x) => x !== wid)];
  }
  function open(id, anchor = null) {
    setSheet(null);
    setPage("小幻");
    setFloat(false);
    setLocate({ id, anchor, at: Date.now() });
    if (book && book.id.split(":")[0] === id.split(":")[0]) {
      setBook({ ...book, id });
      update((d) => {
        d.last[resource(id).work.id] = id;
        touchWork(d, resource(id).work.id);
      });
      return;
    }
    if (book) setBook(null);
    update((d) => touchWork(d, resource(id).work.id));
    change((c) => {
      if (!c.tabs.includes(id)) c.tabs.push(id);
      c.active = id;
      c.hidden = false;
      c.recent = [id, ...(c.recent || []).filter((k) => k !== id)];
    }, topic);
    setWorkspace(true);
  }
  function close(id) {
    change((c) => {
      c.tabs = c.tabs.filter((k) => k !== id);
      if (id === c.active) c.active = c.recent?.find((k) => c.tabs.includes(k)) || c.tabs[0];
    });
    if (chat.tabs.length === 1) {
      setWorkspace(false);
      setFull(false);
    }
  }
  function enter(id, job) {
    if (id.startsWith("task:")) id = resource(id).job.target;
    setLocate(null);
    const w = resource(id).work;
    const sid = job?.id || data.selectedSession[w.id] || "work-" + w.id;
    update((d) => {
      d.last[w.id] = id;
      touchWork(d, w.id);
      d.selectedSession[w.id] = sid;
      if (!d.chats[sid])
        d.chats[sid] = {
          ...thread(
            job?.title || w.title + " · 作品会话",
            [],
            [{ text: "在这里讨论《" + w.title + "》的内容。", target: id }],
          ),
          work: w.id,
        };
    });
    setBook({
      id,
      session: sid,
      from: book?.from || page,
      restore: book?.restore ?? workspace,
      full: book?.full ?? full,
    });
    setPage("小幻");
    setSheet(null);
    setFloat(!!job);
  }
  function setupModel() {
    if (mobile) setSheet({ kind: "model" });
    else setPage("供应商");
  }
  function toggleWorkspace() {
    if (visible) {
      change((c) => (c.hidden = true));
      setWorkspace(false);
      setFull(false);
      setFloat(false);
    } else if (active) open(active);
    else setSheet({ kind: "picker" });
  }
  function reference(id, text = "") {
    const item = { id, text };
    change((c) => {
      if (!c.refs.some((x) => x.id === id && x.text === text)) c.refs.push(item);
    });
    setSheet(null);
    if (maximized) setFloat(true);
    requestAnimationFrame(() => input.current?.focus());
  }
  function edit(id, value) {
    update((d) => {
      const prev = d.documents[id];
      const old = prev?.value ?? resource(id).body;
      if (old === value) return;
      const group = prev && Date.now() - prev.time < 800;
      d.documents[id] = {
        value,
        undo: group ? prev.undo : [...(prev?.undo || []), old].slice(-32),
        time: Date.now(),
      };
    });
  }
  function undo(id) {
    update((d) => {
      const item = d.documents[id];
      if (item?.undo.length) {
        item.value = item.undo.pop();
        item.time = 0;
      }
    });
  }
  function send() {
    const text = chat.draft.trim();
    if (!text || data.noModel) return;
    if (chat.untitled)
      change((c) => {
        c.title = text.length > 16 ? text.slice(0, 16) + "…" : text;
        c.untitled = false;
      });
    // Writes into another chat happen only when the user asks for it.
    if (!book && /发|同步|转|告诉/.test(text)) {
      const targetChat = Object.entries(chats).find(([id, c]) => id !== tid && !c.work && text.includes(c.title));
      if (targetChat) {
        const [toId] = targetChat;
        const summary = chat.messages.filter((m) => !m.user && !m.tool && m.text).at(-1)?.text || text;
        update((d) => {
          d.chats[toId].messages.push(
            { user: true, text: summary, source: tid },
            { text: "收到「" + chat.title + "」发来的内容，我先对照作品的当前版本，看看哪些可以直接用。" },
          );
        });
        change((c) => {
          c.messages.push({ user: true, text, refs: c.refs }, { tool: "send", to: toId, text: summary });
          c.refs = [];
          c.draft = "";
          c.follow = true;
        });
        return;
      }
    }
    const context = chat.refs.length === 1 ? resource(chat.refs[0].id) : visible ? r : null;
    const target = routeText(text, context);
    if (!book && /新建|创建/.test(text) && text.includes("画布")) {
      const id = createWork(text.match(/《(.+?)》/)?.[1] || "未命名画布", "画布", true);
      change((c) => {
        c.messages.push(
          { user: true, text, refs: c.refs },
          { text: "已创建空白画布。添加第一个镜头，或告诉我想画什么。", target: id },
        );
        c.refs = [];
        c.draft = "";
        c.follow = true;
      });
      return;
    }
    const delegates = [];
    if (!book && /检查|核对|通读/.test(text) && /伏笔|章节|雾港|章/.test(text)) {
      const chapter = text.includes("雾港法医")
        ? target?.startsWith("fog:")
          ? target
          : "fog:18"
        : target || context?.id;
      if (chapter && resource(chapter).work.kind === "小说") delegates.push(["核对章节伏笔", chapter]);
    }
    if (!book && /重绘|生成/.test(text) && /灰烬|镜头|镜/.test(text)) {
      const canvas = text.includes("灰烬一分钟")
        ? "ash"
        : chat.refs.find((ref) => ref.id.endsWith(":board"))?.id.split(":")[0] ||
          (visible && r.key === "board" ? r.work.id : null);
      if (canvas) delegates.push(["重绘分镜", canvas + ":board"]);
    }
    if (delegates.length) {
      const ids = delegates.map(([title, target]) => run(title, target));
      change((c) => {
        c.messages.push(
          { user: true, text, refs: c.refs },
          { text: "已开始处理，进度会更新在下面的卡片里。你可以继续在这里聊。", jobs: ids },
        );
        c.refs = [];
        c.draft = "";
        c.follow = true;
      });
      return;
    }
    const navigate = /打开|看看|定位|带我|展示|调出/.test(text);
    const allowed = target && (!book || resource(target).work.id === r.work.id);
    const auto = allowed && navigate && (!mobile || /打开|定位|带我/.test(text));
    const shot = text.match(/(?:S0?|第\s*)([1-4])\s*镜?/i);
    const paragraph = text.match(/第\s*(\d+)\s*段/);
    const quote = target && paragraph ? doc(target)?.split(/\n\n/)[Number(paragraph[1]) - 1] : null;
    const anchor = target?.endsWith(":board") && shot ? "S0" + shot[1] : quote;
    const reply = allowed
      ? {
          text: auto
            ? "已打开「" + resource(target).label + "」。"
            : "可以从这里查看「" + resource(target).label + "」。",
          target,
          anchor,
        }
      : {
          text: book
            ? "已把指令加入「" + chat.title + "」。"
            : "当前为交互原型。试试「打开第 18 章」「打开林微的人物资料」或「打开制片画布」。",
        };
    change((c) => {
      c.messages.push({ user: true, text, refs: c.refs }, reply);
      c.draft = "";
      c.refs = [];
      c.follow = true;
    });
    if (auto) open(target, anchor);
  }
  function run(title, target, owner = tid) {
    const id = "job-" + Date.now() + "-" + target;
    update((d) => d.jobs.unshift({ id, title, target, owner, status: "进行中", progress: 0 }));
    setSheet(null);
    note("已开始任务 · " + title);
    return id;
  }
  function answer(choice) {
    update((d) => {
      const j = d.jobs.find((j) => j.id === "draft");
      if (!waiting(j)) return;
      Object.assign(j, { choice, status: "进行中", progress: 20 });
    });
  }
  useEffect(() => {
    const timer = setInterval(
      () =>
        setData((prev) => {
          if (!prev.jobs.some(running)) return prev;
          const d = structuredClone(prev);
          d.jobs.filter(running).forEach((j) => {
            j.progress = Math.min(100, j.progress + 2);
            if (j.progress < 100) return;
            j.status = "已完成";
            if (j.id === "draft") {
              const draft = CH19_DRAFT[j.choice].join("\n\n");
              if (d.documents[j.target]) j.candidate = draft;
              else d.documents[j.target] = { value: draft, undo: [resource(j.target).body], time: 0 };
            }
            const result = {
              text:
                j.title +
                "已完成。" +
                (j.candidate ? "原文已更新，候选草稿保留在这里。\n" + j.candidate : "") +
                (j.id === "draw" ? "新版本已放入候选，当前采用版本未变。" : ""),
              target: j.target,
            };
            d.chats[j.owner].messages.push(result);
            if (d.chats[j.id] && j.id !== j.owner) d.chats[j.id].messages.push(result);
          });
          return d;
        }),
      1500,
    );
    return () => clearInterval(timer);
  }, []);
  const ctx = {
    ...data,
    tid,
    chat,
    topic,
    book,
    r,
    visible,
    maximized,
    showChat,
    slim,
    mobile,
    float,
    width,
    page,
    sheet,
    filter,
    positions,
    input,
    locate,
    doc,
    change,
    update,
    back,
    go,
    newTopic,
    drawer,
    setDrawer,
    createWork,
    open,
    enter,
    close,
    edit,
    undo,
    toggleWorkspace,
    setupModel,
    reference,
    send,
    answer,
    run,
    note,
    setFilter,
    setPage,
    setSheet,
    setFull,
    setFloat,
    setCollapsed,
  };
  return (
    <Studio.Provider value={ctx}>
      <div className={"studio" + (mobile ? " phone" : "") + (maximized ? " zoomed" : "")}>
        {!mobile && !maximized && <Navigation />}
        {book && !mobile && width >= 1000 && <WorkIndex />}
        {page === "小幻" ? (
          <>
            {showChat && maximized && (
              <button className="shade" aria-label="收起对话" onClick={() => setFloat(false)} />
            )}
            {showChat && <Conversation key={tid} />}
            {visible && !maximized && <Splitter />}
            {visible && <Workspace />}
            {maximized && !float && (
              <button className="orb" onClick={() => setFloat(true)}>
                <Icon name="sparkle" />
                {/* The work page keeps its existing AI chat in v1, so it is not labelled 小幻. */}
                <span>{book ? "AI · " + chat.title : chat.title}</span>
                {jobs.some(waiting) && (
                  <em>
                    <Icon name="warning-circle" size={12} />
                    {jobs.filter(waiting).length} {mobile ? "待确认" : "项等你确认"}
                  </em>
                )}
              </button>
            )}
          </>
        ) : (
          <Library />
        )}
        {mobile && !visible && <MobileTabs page={page} onSelect={setPage} />}
        {sheet && <Dialog key={sheet.kind} />}
        {toast && (
          <div role="status" className="notice">
            {toast}
          </div>
        )}
      </div>
    </Studio.Provider>
  );
}

function Splitter() {
  const { change, width, slim } = useStudio();
  function resize(x) {
    change(
      (c) => (c.width = Math.min(620, width - (slim ? 48 : 280) - 465, Math.max(355, x - (slim ? 48 : 280)))),
    );
  }
  return (
    <div
      role="separator"
      title="拖动调整对话宽度"
      className="divider"
      onPointerDown={(e) => e.currentTarget.setPointerCapture(e.pointerId)}
      onPointerMove={(e) => {
        if (e.currentTarget.hasPointerCapture(e.pointerId)) resize(e.clientX);
      }}
    />
  );
}
// Mirrors lib/desktop/pages/home.dart _buildSidebar(); only the 小幻 entry is new.
const HOME_NAV = [
  ["作品", [["小说", "book-open"], ["剧本", "film-strip"], ["画布", "flow-arrow"], ["素材库", "folder"]]],
  ["模型", [["供应商", "sliders-horizontal"], ["用量", "chart-bar"]]],
  ["智能体", [["AI 助手", "robot"], ["技能", "sparkle"], ["专家团", "users-three"], ["MCP", "link"]]],
  ["系统", [["设置", "gear-six"], ["插件", "stack"]]],
];
const KIND_PAGES = ["小说", "剧本", "画布"];
function TopicDrawer() {
  const { chats, go, tid, setSheet, setDrawer, newTopic } = useStudio();
  const others = Object.entries(chats).filter(([id, c]) => id !== primary && !c.work);
  return (
    <>
      <button className="drawer-shade" aria-label="收起对话列表" onClick={() => setDrawer(false)} />
      <nav className="topic-drawer" aria-label="对话列表">
        <header className="line">
          <Btn icon="list" title="收起对话列表" onClick={() => setDrawer(false)} />
          <div className="talk-title">
            <span>对话</span>
          </div>
          <div className="spacer" />
          <Btn icon="note-pencil" title="新对话" onClick={() => newTopic()} />
        </header>
        <div className="scroll">
          <div className={"pair " + (tid === primary ? "selected" : "")}>
            <button onClick={() => go(primary)}>
              <Icon name="sparkle" />
              <span>{chats[primary].title}</span>
            </button>
          </div>
          <div className="drawer-sep" />
          {others.map(([id, c]) => (
            <div className={"pair " + (tid === id ? "selected" : "")} key={id}>
              <button onClick={() => go(id)}>
                <Icon name="chat-circle-text" />
                <span>{c.title}</span>
              </button>
              <Btn icon="dots-three" title={"管理 " + c.title} onClick={() => setSheet({ kind: "manage", id })} />
            </div>
          ))}
          {!others.length && <p className="drawer-hint">点 ✎ 开一条新对话。</p>}
        </div>
      </nav>
    </>
  );
}
function NavItem({ icon, title, selected, badge, slim, onClick }) {
  return (
    <button
      type="button"
      title={slim ? title : undefined}
      className={"m-sb-nav" + (selected ? " is-selected" : "")}
      onClick={onClick}
    >
      <Icon name={icon} size={16} className="m-sb-nav__icon" />
      <span className="m-sb-nav__title">{title}</span>
      {badge > 0 && (
        <span className="cs-nav-badge" title={badge + " 项等你确认"}>
          {badge}
        </span>
      )}
      <Icon name="caret-right" size={16} className="m-sb-nav__go" />
    </button>
  );
}
function Navigation() {
  const { slim, setCollapsed, go, topic, page, setPage, jobs } = useStudio();
  return (
    <aside className={"m-sidebar cs-home-nav" + (slim ? " is-collapsed" : "")}>
      <div className="cs-home-nav__top">
        <button
          type="button"
          className="m-icon-btn"
          title={slim ? "展开侧栏" : "收起侧栏"}
          onClick={() => setCollapsed(!slim)}
        >
          <SidebarCollapseIcon color={slim ? "var(--accent)" : "var(--text-muted)"} />
        </button>
      </div>
      <div className="m-sidebar__scroll">
        <div className="m-sb-nav-group">
          <NavItem
            icon="chats-circle"
            title="小幻"
            slim={slim}
            selected={page === "小幻"}
            badge={jobs.filter(waiting).length}
            onClick={() => go(topic)}
          />
        </div>
        {HOME_NAV.map(([group, items]) => (
          <React.Fragment key={group}>
            <div className="m-sb-group-header">{group}</div>
            <div className="m-sb-nav-group">
              {items.map(([title, icon]) => (
                <NavItem
                  key={title}
                  icon={icon}
                  title={title}
                  slim={slim}
                  selected={page === title}
                  onClick={() => setPage(title)}
                />
              ))}
            </div>
          </React.Fragment>
        ))}
      </div>
      <div className="m-sb-foot">
        {!slim && <CommunityRow />}
        <div title={slim ? "林清" : undefined} onClick={() => setPage("个人资料")}>
          <ProfileBar name="林清" />
        </div>
      </div>
    </aside>
  );
}function WorkIndex() {
  const { r, back } = useStudio();
  return (
    <aside className="rail">
      <div className="brand">
        <Btn icon="arrow-left" title="返回首页" onClick={back} />
        <span>{r.work.title}</span>
      </div>
      <p className="placeholder-note">沿用现有作品页的侧栏和目录。本原型只演示进入、返回和作品页里的 AI 对话。</p>
    </aside>
  );
}
function Library() {
  const { page, mobile, open, last, enter, filter, setFilter, setSheet, chat, noModel, update, go, topic } = useStudio();
  const mine = page === "我的";
  const kind = mobile ? filter : page;
  const theme = RevericTheme.useTheme();
  if (!mobile && !KIND_PAGES.includes(page))
    return (
      <section className="library scroll">
        <h2>{page}</h2>
        <p className="placeholder-note">沿用现有「{page}」页面。本原型只演示导航落点，不重画页面内容。</p>
        {page === "供应商" && noModel && (
          <div className="actions">
            <Btn
              primary
              onClick={() => {
                update((d) => (d.noModel = false));
                go(topic);
              }}
            >
              演示：完成配置并回到对话
            </Btn>
          </div>
        )}
      </section>
    );
  return (
    <section className="library scroll">
      <div className="line">
        <h2>{page}</h2>
        {!mine && (
          <Btn icon="plus" primary onClick={() => setSheet({ kind: "create" })}>
            新建作品
          </Btn>
        )}
      </div>
      {mine ? (
        <>
          <div className="identity">
            <DefaultAvatar name="林清" size={54} variant="ink" />
            <div>
              <h3>林清</h3>
              <small>个人工作室 · 本地</small>
            </div>
          </div>
          <div className="preferences">
            <button onClick={() => setSheet({ kind: "model" })}>
              <Icon name="brain" />
              对话模型<small>{noModel ? "未配置" : chat.model || "Claude Opus 4.6"}</small>
              <Icon name="caret-right" />
            </button>
          </div>
          <p>主题</p>
          <div className="actions">
            {RevericTheme.PALETTES.map((p) => (
              <Btn
                key={p.key}
                active={theme.palette === p.key}
                onClick={() => RevericTheme.set({ palette: p.key })}
              >
                {p.label}
              </Btn>
            ))}
          </div>
          <p>外观</p>
          <div className="actions">
            {RevericTheme.MODES.map((p) => (
              <Btn key={p.key} active={theme.mode === p.key} onClick={() => RevericTheme.set({ mode: p.key })}>
                {p.label}
              </Btn>
            ))}
          </div>
          <p className="demo-info">
            Chat Studio 交互原型 · 编辑内容仅保存在当前标签页，生成和任务进度为模拟数据。
          </p>
        </>
      ) : (
        <>
          {mobile && (
            <div className="actions filters">
              {["全部", ...KIND_PAGES].map((f) => (
                <Btn key={f} active={filter === f} onClick={() => setFilter(f)}>
                  {f}
                </Btn>
              ))}
            </div>
          )}
          {WORKS.filter((w) => kind === "全部" || kind === w.kind).map((w) => (
            <div className="library-item" key={w.id}>
              <CoverArt work={w} />
              <div>
                <h3>{w.title}</h3>
                <small>{w.meta}</small>
                <div className="actions">
                  <Btn primary onClick={() => enter(last[w.id] || homeId(w))}>
                    打开作品
                  </Btn>
                  <Btn onClick={() => open(homeId(w))}>在工作区打开</Btn>
                </div>
              </div>
            </div>
          ))}
        </>
      )}
    </section>
  );
}
function Job({ job: j, compact = false }) {
  const { open, update, chats, answer, go, r, visible, tid } = useStudio();
  const otherOwner = j.owner !== tid && chats[j.owner] && !chats[j.owner].work;
  return (
    <div className="job">
      <small>
        {resource(j.target).work.title}
        {otherOwner ? " · " + chats[j.owner].title : ""}
      </small>
      <div className="line">
        <strong>{j.title}</strong>
        <small>{stageOf(j)}</small>
      </div>
      {!compact &&
        waiting(j) &&
        ASK_OPTIONS.map((opt) => (
          <button key={opt.id} className="choice" onClick={() => answer(opt.id)}>
            {opt.title}
            <small>{opt.desc}</small>
          </button>
        ))}
      {!compact && j.choice && <p>已选「{ASK_OPTIONS.find((o) => o.id === j.choice).short}」</p>}
      <div className="actions">
        {compact && waiting(j) ? (
          <Btn primary onClick={() => open("task:" + j.id)}>
            去处理
          </Btn>
        ) : (
          <>
            {!running(j) && <Btn onClick={() => open(j.target)}>查看内容</Btn>}
            {!(visible && r?.id === "task:" + j.id) && <Btn onClick={() => open("task:" + j.id)}>查看过程</Btn>}
          </>
        )}
        {otherOwner && <Btn onClick={() => go(j.owner)}>来源对话</Btn>}
        {(running(j) || j.status === "已停止") && (
          <Btn
            onClick={() =>
              update((d) => (d.jobs.find((x) => x.id === j.id).status = running(j) ? "已停止" : "进行中"))
            }
          >
            {running(j) ? "停止" : "继续"}
          </Btn>
        )}
      </div>
    </div>
  );
}
function Dialog() {
  const {
    sheet: { kind, id, from },
    createWork,
    filter,
    chats,
    tid,
    topic,
    chat,
    book,
    r,
    jobs,
    page,
    recentWorks,
    setSheet,
    update,
    change,
    open,
    reference,
    go,
    enter,
    edit,
    doc,
    note,
    noModel,
  } = useStudio();
  // Opening from the path lists the current work right away. Whether the real app keeps this picker is still open.
  const [work, setWork] = useState(book || from === "path" ? r.work.id : null);
  const rank = (w) => {
    const i = (recentWorks || []).indexOf(w.id);
    return i < 0 ? Infinity : i;
  };
  const [text, setText] = useState(kind === "manage" ? chats[id].title : "");
  const [newKind, setNewKind] = useState(
    KIND_PAGES.includes(page) ? page : filter === "全部" ? "小说" : filter,
  );
  const names = {
    create: "新建作品",
    manage: "管理对话",
    picker: "打开内容",
    tabs: "工作区",
    attach: "引用作品内容",
    model: "选择模型",
    activity: "任务",
    variant: "比较构图 · 第 3 镜",
    changes: "第 18 章 · 修订对比",
    sessions: "作品会话",
    more: "更多",
  };
  const [showDone, setShowDone] = useState(false);
  const dismiss = () => setSheet(null);
  function submit(e) {
    e.preventDefault();
    if (!text.trim()) return;
    if (kind === "create") createWork(text.trim(), newKind);
    if (kind === "manage") change((c) => (c.title = text.trim()), id);
    dismiss();
  }
  const current = doc("fog:18");
  const revised = current.includes(origin.revisedText);
  const preview = SHOT3_VARIANTS.find((v) => v.id === id);
  const [variant, setVariant] = useState(preview?.id || "v2");
  const panel = useRef();
  useEffect(() => {
    const el = panel.current;
    if (!el.open) el.showModal();
    // showModal() focuses the first control, which is the close button. Prefer the field, else the dialog itself.
    (el.querySelector("input, textarea") || el).focus();
  }, []);
  return (
    <dialog
      className={"popup popup-" + kind}
      ref={panel}
      tabIndex={-1}
      onCancel={(e) => {
        e.preventDefault();
        dismiss();
      }}
      onClick={(e) => {
        if (e.target === e.currentTarget) dismiss();
      }}
    >
      <div className="pop-body">
        <div className="line">
          <h3>{names[kind]}</h3>
          <Btn title="关闭" icon="x" onClick={dismiss} />
        </div>
        <div className="scroll">

          {kind === "more" && (
            <>
              <button className="navline" onClick={() => enter(r.id)}>
                <Icon name="arrow-square-out" />
                在完整作品页打开
              </button>
              <button className="navline" onClick={() => setSheet({ kind: "tabs" })}>
                <Icon name="stack" />
                所有标签
              </button>
            </>
          )}
          {kind === "sessions" && (
            <>
              {Object.entries(chats)
                .filter(([k, c]) => c.work === r.work.id)
                .map(([k, c]) => (
                  <button className="navline" key={k} onClick={() => enter(r.id, { id: k, title: c.title })}>
                    {c.title}
                  </button>
                ))}
              <Btn
                icon="plus"
                onClick={() => enter(r.id, { id: "work-" + Date.now(), title: r.work.title + " · 新会话" })}
              >
                新建作品会话
              </Btn>
            </>
          )}
          {["manage", "create"].includes(kind) && (
            <form onSubmit={submit}>
              {kind === "create" && (
                <div className="actions">
                  {["小说", "剧本", "画布"].map((k) => (
                    <Btn active={newKind === k} key={k} onClick={() => setNewKind(k)}>
                      {k}
                    </Btn>
                  ))}
                </div>
              )}
              <input
                autoFocus
                placeholder={kind === "create" ? "作品名称" : "对话名称"}
                maxLength="54"
                value={text}
                onChange={(e) => setText(e.target.value)}
              />
              <div className="actions">
                {kind === "manage" && (
                  <Btn
                    onClick={() => {
                      if (topic === id) go(primary);
                      update((d) => {
                        delete d.chats[id];
                      });
                      dismiss();
                    }}
                  >
                    删除
                  </Btn>
                )}
                <button className="cs-btn cs-btn--primary" type="submit" disabled={!text.trim()}>
                  {kind === "create" ? "创建" : "保存"}
                </button>
              </div>
            </form>
          )}
          {kind === "model" &&
            ["Claude Opus 4.6", "Gemini 2.5 Pro", "DeepSeek"].map((m) => (
              <button
                key={m}
                className="navline"
                onClick={() => {
                  change((c) => (c.model = m));
                  update((d) => (d.noModel = false));
                  dismiss();
                }}
              >
                {m}
                {!noModel && (chat.model || "Claude Opus 4.6") === m && <Icon name="check" />}
              </button>
            ))}
          {kind === "model" && (
            <button
              className="navline"
              onClick={() => {
                update((d) => (d.noModel = true));
                dismiss();
              }}
            >
              演示：未配置模型
              {noModel && <Icon name="check" />}
            </button>
          )}
          {kind === "activity" && (
            <>
              {[
                ["等你确认", waiting],
                ["进行中", running],
              ].map(
                ([label, match]) =>
                  jobs.some(match) && (
                    <React.Fragment key={label}>
                      <div className="label">{label}</div>
                      {jobs.filter(match).map((j) => (
                        <Job key={j.id} job={j} compact />
                      ))}
                    </React.Fragment>
                  ),
              )}
              {jobs.some((j) => !pending(j)) && (
                <>
                  <button className="label tasks-toggle" onClick={() => setShowDone(!showDone)}>
                    已完成 · {jobs.filter((j) => !pending(j)).length}
                    <Icon name={showDone ? "caret-down" : "caret-right"} size={13} />
                  </button>
                  {showDone &&
                    jobs
                      .filter((j) => !pending(j))
                      .map((j) => <Job key={j.id} job={j} compact />)}
                </>
              )}
            </>
          )}
          {kind === "tabs" && (
            <>
              {chat.tabs.map((k) => (
                <div className="pair" key={k}>
                  <ResourceRow id={k} open={open} active={k === chat.active} extra={resource(k).work.title} />
                  <TabActions id={k} />
                </div>
              ))}
              <Btn icon="plus" onClick={() => setSheet({ kind: "picker" })}>
                打开内容
              </Btn>
            </>
          )}
          {["picker", "attach"].includes(kind) &&
            (work ? (
              <>
                {!book && (
                  <button className="text-action picker-back" onClick={() => setWork(null)}>
                    <Icon name="arrow-left" size={13} />
                    {WORKS.find((w) => w.id === work).title}
                  </button>
                )}
                {from === "path" && (
                  <p className="placeholder-note picker-note">原型示意：点路径直接列出当前作品的内容。是否保留这个选择器，实现时再定。</p>
                )}
                {sections[work].map(([k]) => (
                  <ResourceRow
                    key={k}
                    id={work + ":" + k}
                    active={from === "path" && work === r.work.id && k === r.key}
                    open={kind === "attach" ? reference : open}
                  />
                ))}
              </>
            ) : (
              <>
                <div className="label">最近作品</div>
                {[...WORKS]
                  .sort((a, b) => rank(a) - rank(b))
                  .map((w) => (
                    <button className="resource-row work-row" key={w.id} onClick={() => setWork(w.id)}>
                      <CoverArt work={w} />
                      <span>{w.title}</span>
                      <small>
                        {w.kind} · {w.meta}
                      </small>
                      <Icon name="caret-right" size={13} />
                    </button>
                  ))}
              </>
            ))}
          {kind === "changes" && (
            <>
              <small>雾港法医 · 玻璃房的回声</small>
              <p className="old">{origin.text}</p>
              <p className="new">{origin.revisedText}</p>
              {current.includes(origin.text) || revised ? (
                <Btn
                  primary
                  onClick={() => {
                    edit(
                      "fog:18",
                      revised
                        ? current.replace(origin.revisedText, origin.text)
                        : current.replace(origin.text, origin.revisedText),
                    );
                    open("fog:18", revised ? origin.text : origin.revisedText);
                    note(revised ? "已回退" : "已写入第 18 章");
                  }}
                >
                  {revised ? "回退改动" : "采用到第 18 章"}
                </Btn>
              ) : (
                <p>原段已更新，请重新对比。</p>
              )}
            </>
          )}
          {kind === "variant" && (
            <>
              <div className="large-frame">
                <Frame index={Number(variant[1]) - 1} />
              </div>
              <div className="variations">
                {SHOT3_VARIANTS.map((v, i) => (
                  <button
                    key={v.id}
                    className={variant === v.id ? "selected" : ""}
                    onClick={() => setVariant(v.id)}
                  >
                    <Frame index={i} />
                    {v.code}
                  </button>
                ))}
              </div>
              <p>{SHOT3_VARIANTS.find((v) => v.id === variant).label}</p>
              <Btn
                primary
                onClick={() => {
                  update((d) => (d.picked = variant));
                  dismiss();
                  note("已同步到《灰烬一分钟》S03 和初剪");
                }}
              >
                采用到 S03 和初剪
              </Btn>
            </>
          )}
        </div>
      </div>
    </dialog>
  );
}

// Two heights on Android: drag up to expand, drag down to shrink or close; tap toggles.
function SheetGrip({ tall, setTall, onClose }) {
  const startY = useRef(null);
  return (
    <button
      type="button"
      className="sheet-grip"
      aria-label={tall ? "降低对话高度" : "升高对话高度"}
      onPointerDown={(e) => {
        startY.current = e.clientY;
        e.currentTarget.setPointerCapture(e.pointerId);
      }}
      onPointerUp={(e) => {
        const dy = e.clientY - (startY.current ?? e.clientY);
        startY.current = null;
        if (dy < -30) setTall(true);
        else if (dy > 30) tall ? setTall(false) : onClose();
        else setTall(!tall);
      }}
      onClick={(e) => {
        if (e.detail === 0) setTall(!tall);
      }}
    />
  );
}
function Conversation() {
  const {
    tid,
    chat,
    book,
    change,
    mobile,
    slim,
    jobs,
    visible,
    maximized,
    setSheet,
    setFloat,
    open,
    go,
    send,
    input,
    positions,
    toggleWorkspace,
    width,
    chats,
    picked,
    doc,
    drawer,
    setDrawer,
    newTopic,
    noModel,
    setupModel,
  } = useStudio();
  const feed = useRef();
  const [jump, setJump] = useState(false);
  const [tall, setTall] = useState(false);
  const before = useRef(chat.messages.length);
  const busy = jobs.filter((j) => pending(j) && (!book || j.id === tid || j.owner === tid));
  const modal = (kind) => () => setSheet({ kind });
  const scroll = () => {
    const node = feed.current;
    node.scrollTop = node.scrollHeight;
    setJump(false);
  };
  React.useLayoutEffect(() => {
    const node = feed.current;
    const remember = () => {
      positions.current[tid] = node.scrollTop;
      setJump(node.scrollHeight - node.clientHeight - node.scrollTop > 80);
    };
    node.scrollTop = positions.current[tid] ?? 0;
    node.addEventListener("scroll", remember);
    return () => node.removeEventListener("scroll", remember);
  }, [tid]);
  React.useLayoutEffect(() => {
    if (chat.follow) {
      scroll();
      change((c) => (c.follow = false));
    } else if (before.current < chat.messages.length) {
      if (feed.current.scrollHeight - feed.current.clientHeight - feed.current.scrollTop > 120) setJump(true);
      else scroll();
    }
    before.current = chat.messages.length;
  }, [chat.messages.length]);
  const max = width - (slim ? 48 : 280) - 465;
  const current = doc("fog:18");
  return (
    <section
      className={"talk " + (maximized ? "floating" : visible ? "split" : "solo") + (tall ? " tall" : "")}
      style={visible && !maximized ? { width: Math.min(chat.width, max) } : null}
    >
      {drawer && !book && <TopicDrawer />}
      {mobile && maximized && <SheetGrip tall={tall} setTall={setTall} onClose={() => setFloat(false)} />}
      <header className="line">
        {!book && <Btn icon="list" title="对话列表" onClick={() => setDrawer(true)} />}
        {book ? (
          <button className="talk-title" title={chat.title} onClick={modal("sessions")}>
            <span>{chat.title}</span>
            <Icon name="caret-down" size={13} />
          </button>
        ) : (
          <div className="talk-title" title={chat.title}>
            <span>{chat.title}</span>
          </div>
        )}
        {!mobile && !maximized && book && <small>作品会话</small>}
        <div className="spacer" />
        {maximized ? (
          <Btn title="收起对话" icon="minus" onClick={() => setFloat(false)} />
        ) : (
          <>
            {!book && <Btn title="新对话" icon="note-pencil" onClick={() => newTopic()} />}
            <Btn
              title={mobile ? "工作区" : visible ? "收起工作区" : "展开工作区"}
              icon="squares-four"
              active={visible}
              onClick={mobile ? modal("tabs") : toggleWorkspace}
            />
          </>
        )}
      </header>
      {busy.length > 0 && (
        <button className="activity-strip" onClick={modal("activity")}>
          <Icon name="list-checks" size={17} />
          任务 · {busy.length}
          {busy.some(waiting) && <em>{busy.filter(waiting).length} 项等你确认</em>}
          <span>{busy.some(running) && busy.find(running).title + " · " + stageOf(busy.find(running))}</span>
          <Icon name="caret-right" size={13} />
        </button>
      )}
      <div className="feed scroll" ref={feed}>
        <div className="measure">
          {!chat.messages.length && (
            <div className="blank">
              <Mark size={36} />
              <h2>{chat.title}</h2>
              <p>从一个想法开始，或引用已有作品。</p>
              <Btn icon="paperclip" onClick={modal("attach")}>
                引用内容
              </Btn>
            </div>
          )}
          {chat.messages.map((msg, i) =>
            msg.user ? (
              <div key={i} className="user-msg">
                {msg.source && (
                  <small>
                    {chats[msg.source] ? (
                      <button className="text-action" onClick={() => go(msg.source)}>
                        来自「{chats[msg.source].title}」
                      </button>
                    ) : (
                      "来自已删除对话"
                    )}
                  </small>
                )}
                {msg.refs?.map((ref, n) => (
                  <small key={n}>
                    {resource(ref.id).label} {ref.text}
                  </small>
                ))}
                {msg.text}
              </div>
            ) : (
              <article className="answer" key={i}>
                {(!i || chat.messages[i - 1]?.user) && (
                  <div className="by">
                    <span>
                      <Icon name="sparkle" size={15} />
                    </span>
                    {book ? "AI" : "小幻"}
                  </div>
                )}
                {msg.type === "report" ? (
                  <>
                    <p>
                      林微在第 6 章就见过这道旧伤。第 18
                      章的惊讶来得太直白，换成一个停顿，读者会先于沈砚察觉她在隐瞒。
                    </p>
                    <div className="evidence">
                      <button onClick={() => open("fog:6")}>
                        <small>
                          <Icon name="book-open" size={14} />
                          雾港法医 · 第 6 章<Icon name="arrow-square-out" size={13} />
                        </small>
                        <span>六年前那道旧伤的形状，她早在码头的封存报告里见过。</span>
                      </button>
                      <button
                        onClick={() =>
                          open("fog:18", current.includes(origin.revisedText) ? origin.revisedText : origin.text)
                        }
                      >
                        <small>
                          <Icon name="quotes" size={14} />第 18 章 · 第 2 段
                          {!current.includes(origin.text) && " · 原文已更新"}
                          <Icon name="arrow-square-out" size={13} />
                        </small>
                        <span>{origin.text}</span>
                      </button>
                    </div>
                    <div className="actions">
                      <Btn primary icon="pencil-line" onClick={modal("changes")}>
                        {current.includes(origin.revisedText) ? "查看变更" : "对比改法"}
                      </Btn>
                      <Btn icon="user" onClick={() => open("fog:lin")}>
                        林微
                      </Btn>
                      <Btn icon="tree-structure" onClick={() => open("fog:outline")}>
                        大纲
                      </Btn>
                    </div>
                  </>
                ) : msg.type === "shots" ? (
                  <>
                    <div className="line">
                      <strong>灰烬一分钟 · S03</strong>
                      <button className="text-action" onClick={() => open("ash:board", "S03")}>
                        打开画布 <Icon name="arrow-right" size={14} />
                      </button>
                    </div>
                    <div className="variations">
                      {SHOT3_VARIANTS.map((v, i) => (
                        <button key={v.id} title={v.label} onClick={() => setSheet({ kind: "variant", id: v.id })}>
                          <Frame index={i} />
                          {picked === v.id ? "已采用" : v.code}
                        </button>
                      ))}
                    </div>
                    <p>我倾向于方案 B。低机位逆光让人物轮廓更清楚，接上前一镜的背影也更自然。</p>
                  </>
                ) : (
                  <>
                    {msg.tool === "send" ? (
                      <div className="tool-card">
                        <div className="line">
                          <Icon name="paper-plane-tilt" size={14} />
                          <span>已发送到「{chats[msg.to]?.title || "对话"}」</span>
                          <span className="spacer" />
                          {chats[msg.to] && (
                            <button className="text-action" onClick={() => go(msg.to)}>
                              查看
                            </button>
                          )}
                        </div>
                        <p>{msg.text}</p>
                      </div>
                    ) : (
                      <p>{msg.text}</p>
                    )}
                    {msg.jobs?.map((id) => (
                      <Job key={id} job={jobs.find((j) => j.id === id)} />
                    ))}
                    {msg.target && (
                      <Btn icon="arrow-square-out" onClick={() => open(msg.target, msg.anchor)}>
                        {resource(msg.target).label}
                      </Btn>
                    )}
                  </>
                )}
              </article>
            ),
          )}
        </div>
      </div>
      <footer className="compose">
        <div className="measure">
          {jump && (
            <button className="latest" title="回到最新" onClick={scroll}>
              <Icon name="caret-down" size={14} />
              回到最新
            </button>
          )}
          <div className="inputbox">
            {noModel && (
              <div className="setup-note">
                <Icon name="warning-circle" size={14} />
                <span>还没有配置模型。草稿会保留，作品仍可以手动编辑。</span>
                <button className="text-action" onClick={setupModel}>
                  去配置
                </button>
              </div>
            )}
            {chat.refs.map((ref, i) => (
              <button
                key={i}
                className="ref"
                title={"移除引用 " + ref.text}
                onClick={() => change((c) => c.refs.splice(i, 1))}
              >
                <Icon name="quotes" size={13} />
                <span>
                  {resource(ref.id).label} {ref.text}
                </span>
                <Icon name="x" size={13} />
              </button>
            ))}
            <textarea
              ref={input}
              rows="2"
              placeholder={book ? "给作品会话追加指令…" : "输入想法，或让小幻打开作品内容…"}
              value={chat.draft}
              onChange={(e) => change((c) => (c.draft = e.target.value))}
              onKeyDown={(e) => {
                if (e.key === "Enter" && !mobile && !e.shiftKey && !e.nativeEvent.isComposing) {
                  e.preventDefault();
                  send();
                }
              }}
            />
            <div className="line">
              <Btn title="引用作品内容" icon="paperclip" onClick={modal("attach")} />
              <button className="text-action" onClick={modal("model")}>
                {noModel ? "未配置模型" : chat.model || "Claude Opus 4.6"} <Icon name="caret-down" size={12} />
              </button>
              <span className="spacer" />
              <button className="send" title="发送" disabled={!chat.draft.trim() || noModel} onClick={send}>
                <Icon name="arrow-up" size={18} />
              </button>
            </div>
          </div>
        </div>
      </footer>
    </section>
  );
}
function TabActions({ id }) {
  const { close } = useStudio();
  return <Btn title={"关闭 " + resource(id).name} icon="x" onClick={() => close(id)} />;
}
function Workspace() {
  const {
    mobile,
    book,
    tid,
    chat,
    r,
    open,
    enter,
    back,
    maximized,
    width,
    setSheet,
    setFull,
    toggleWorkspace,
    positions,
  } = useStudio();
  const scroller = useRef();
  const currentTab = useRef();
  const picker = () => setSheet({ kind: "picker" });
  const screen = book ? "full-" + r.work.id : tid;
  const key = screen + "/" + r.id;
  React.useLayoutEffect(() => {
    currentTab.current?.scrollIntoView({ block: "nearest", inline: "nearest" });
    const el = scroller.current;
    el.scrollTop = positions.current[key] || 0;
    const remember = () => (positions.current[key] = el.scrollTop);
    el.addEventListener("scroll", remember);
    return () => el.removeEventListener("scroll", remember);
  }, [key, mobile]);
  const view = ["board", "edit", "director"].includes(r.key);
  return (
    <section className="workspace" key={screen}>
      {!book && !mobile && (
        <header className="tabs">
          <div
            className="tablist"
            onWheel={(e) => {
              if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) e.currentTarget.scrollLeft += e.deltaY;
            }}
          >
            {chat.tabs.map((id) => (
              <div
                key={id}
                className={"tabitem " + (id === r.id ? "current" : "")}
                ref={id === r.id ? currentTab : null}
              >
                <button title={resource(id).label} onClick={() => open(id)}>
                  <Icon name={resource(id).icon} size={15} />
                  {chat.tabs.some((k) => k !== id && resource(k).name === resource(id).name)
                    ? resource(id).label
                    : resource(id).name}
                </button>
                <TabActions id={id} />
              </div>
            ))}
          </div>
          <Btn icon="plus" title="打开内容" onClick={picker} />
          <span className="spacer" />
          {width >= 940 && (
            <Btn
              title={maximized ? "恢复分屏" : "最大化工作区"}
              icon={maximized ? "arrows-in" : "arrows-out"}
              onClick={() => setFull(!maximized)}
            />
          )}
          <Btn title="隐藏工作区" icon="x" onClick={toggleWorkspace} />
        </header>
      )}
      <div className="crumb line">
        {(mobile || (book && width < 1000)) && <Btn icon="arrow-left" title="返回" onClick={back} />}
        <button className="path" title="切换内容" onClick={() => setSheet({ kind: "picker", from: "path" })}>
          <Icon name={r.work.icon} />
          <span>{r.work.title}</span>
          <Icon name="caret-right" size={12} />
          <strong>{r.name}</strong>
          <Icon name="caret-down" size={12} />
        </button>
        <span className="spacer" />
        {!book && !mobile && (
          <Btn icon="arrow-square-out" title="打开作品" onClick={() => enter(r.id)}>
            {width > 1280 ? "打开作品" : null}
          </Btn>
        )}
        {book && <Btn icon="chats" title="作品会话" onClick={() => setSheet({ kind: "sessions" })} />}
        {mobile && !book && <Btn icon="dots-three" title="更多" onClick={() => setSheet({ kind: "more" })} />}
      </div>
      <div className={"region " + (view ? "visual" : "scroll")} ref={scroller}>
        <Region key={key} viewKey={key} />
      </div>
    </section>
  );
}
function Region({ viewKey }) {
  const { r, open, reference, doc, picked, boards } = useStudio();
  const w = r.work,
    target = (key) => w.id + ":" + key;
  if (r.key === "task") return <TaskDetail />;
  if (r.key === "board" || r.key === "director") return <Board viewKey={viewKey} />;
  if (r.key === "edit") return <Timeline />;
  if (r.body != null) return <Editor />;
  if (r.key === "overview")
    return (
      <div className="paper">
        <div className="intro">
          <CoverArt work={w} />
          <div>
            <small>
              {w.kind} · {w.meta}
            </small>
            <h2>{w.title}</h2>
            <Btn primary onClick={() => open(homeId(w))}>
              继续创作
            </Btn>
          </div>
        </div>
        {w.id === "fog" && <p>{doc("fog:intro")}</p>}
        {sections[w.id].slice(1).map(([k]) => (
          <ResourceRow key={k} id={target(k)} open={open} />
        ))}
      </div>
    );
  if (r.key === "map")
    return (
      <div className="paper">
        <h2>雾港 · 旧港区</h2>
        <div className="world">
          <Btn icon="map-pin" onClick={() => open("fog:17")}>
            码头旧仓 · 第 17 章
          </Btn>
        </div>
      </div>
    );
  if (r.key === "graph")
    return (
      <div className="paper">
        <h2>人物关系</h2>
        <div className="relations">
          <Btn icon="user" onClick={() => open("fog:lin")}>
            林微
          </Btn>
          <span>共同调查</span>
          <Btn icon="user" onClick={() => open("fog:shen")}>
            沈砚
          </Btn>
        </div>
        <ResourceRow id="fog:clue" open={open} />
      </div>
    );
  return (
    <div className="paper">
      <h2>{r.name}</h2>
      {(boards[w.id]?.nodes || shotsOf(w.id)).map((s, i) => (
        <div className="media-row" key={s.code}>
          <Frame index={frameIndex(w.id, i, picked)} />
          <div>
            <strong>
              {s.code} · {s.title}
            </strong>
            <p>{s.desc}</p>
            <div className="actions">
              <Btn onClick={() => open(target("board"), s.code)}>定位节点</Btn>
              <Btn onClick={() => reference(r.id, s.code)}>引用</Btn>
            </div>
          </div>
        </div>
      ))}
    </div>
  );
}
function TaskDetail() {
  const { r, answer, update, note, open } = useStudio();
  const j = r.job;
  const [text, setText] = useState("");
  const steps = taskSteps(j);
  function submit(e) {
    e.preventDefault();
    const value = text.trim();
    if (!value) return;
    update((d) => {
      const job = d.jobs.find((x) => x.id === j.id);
      job.notes = [...(job.notes || []), value];
      // A finished task picks up the request as one more round.
      if (!pending(job)) Object.assign(job, { status: "进行中", progress: 90 });
    });
    setText("");
    note(pending(j) ? "已加入任务，下一步会按这条执行" : "任务已继续");
  }
  return (
    <div className="paper task-detail">
      <small>
        {r.work.title} · {stageOf(j)}
      </small>
      <h2>{j.title}</h2>
      <ol className="task-steps">
        {steps.map((s) => (
          <li key={s.label} className={s.done ? "done" : s.current ? "current" : ""}>
            <Icon name={s.done ? "check" : s.current ? (waiting(j) ? "warning-circle" : "circle-notch") : "clock"} size={14} />
            {s.label}
          </li>
        ))}
      </ol>
      {waiting(j) &&
        ASK_OPTIONS.map((opt) => (
          <button key={opt.id} className="choice" onClick={() => answer(opt.id)}>
            {opt.title}
            <small>{opt.desc}</small>
          </button>
        ))}
      {j.choice && <p>已选「{ASK_OPTIONS.find((o) => o.id === j.choice).short}」</p>}
      {j.notes?.length > 0 && (
        <>
          <div className="label">你补充的要求</div>
          {j.notes.map((n, i) => (
            <p key={i} className="task-note">
              {n}
            </p>
          ))}
        </>
      )}
      <div className="actions">
        <Btn icon="arrow-square-out" onClick={() => open(j.target)}>
          查看内容
        </Btn>
      </div>
      <form className="task-follow line" onSubmit={submit}>
        <input
          placeholder={pending(j) ? "补充要求，例如「别动第 6 章」" : "让它继续做点什么…"}
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
        <button className="cs-btn cs-btn--primary" type="submit" disabled={!text.trim()}>
          发送
        </button>
      </form>
    </div>
  );
}
function Editor() {
  const { r, doc, edit, undo, reference, documents, locate, positions, tid, note, update } = useStudio();
  const field = useRef();
  const value = doc(r.id);
  const [quote, setQuote] = useState("");
  const [saved, setSaved] = useState(true);
  const [outline, setOutline] = useState(false);
  const chapter = /^\d+$/.test(r.key);
  const rangeKey = tid + "-range-" + r.id;
  React.useLayoutEffect(() => {
    const el = field.current;
    const anchor = locate?.id === r.id && locate.anchor;
    const range = positions.current[rangeKey];
    if (!anchor && range && range.value === value) {
      el.setSelectionRange(range.a, range.b);
      setQuote(value.slice(range.a, range.b));
    }
    el.scrollTop = positions.current[rangeKey + "scroll"] || 0;
    if (!anchor) return;
    const start = value.indexOf(anchor);
    if (start < 0 || start !== value.lastIndexOf(anchor)) {
      note("原文已变化，请重新定位");
      return;
    }
    el.focus({ preventScroll: true });
    el.setSelectionRange(start, start + anchor.length);
    setQuote(anchor);
    el.scrollTop = Math.max(0, value.slice(0, start).split("\n").length * 32 - 140);
  }, [locate?.at]);
  useEffect(() => {
    if (saved) return;
    const timeout = setTimeout(() => setSaved(true), 500);
    return () => clearTimeout(timeout);
  }, [value, saved]);
  const select = (e) => {
    const { selectionStart: a, selectionEnd: b } = e.target;
    positions.current[rangeKey] = { a, b, value };
    setQuote(value.slice(a, b));
  };
  return (
    <div className="paper writing">
      <div className="line">
        <small>{chapter ? r.name + "　·　正文" : r.work.title + "　/　" + r.name}</small>
        <span className="spacer" />
        <small>{saved ? "已保存" : "保存中…"}</small>
        <Btn
          title="撤销"
          disabled={!documents[r.id]?.undo?.length}
          icon="arrow-counter-clockwise"
          onClick={() => {
            undo(r.id);
            setQuote("");
          }}
        />
        <Btn icon="quotes" onClick={() => reference(r.id, quote)}>
          {quote ? "引用选区" : "引用到对话"}
        </Btn>
      </div>
      <h2>{r.heading || r.name}</h2>
      {chapter && (
        <>
          <button className="outline-toggle" onClick={() => setOutline(!outline)}>
            <Icon name="tree-structure" size={15} />
            章节细纲 <Icon name={outline ? "caret-up" : "caret-down"} size={12} />
          </button>
          {outline && (
            <textarea
              className="outline-note"
              rows="3"
              aria-label="章节细纲"
              value={
                documents[r.id + "-outline"] ??
                (r.work.id === "fog" ? "从现场细节揭示林微对旧案的了解，保留签收人的疑点。" : "")
              }
              onChange={(e) => {
                const outline = e.target.value;
                update((d) => (d.documents[r.id + "-outline"] = outline));
              }}
            />
          )}
        </>
      )}
      <textarea
        aria-label={r.name + "内容"}
        className="manuscript"
        ref={field}
        placeholder="在这里开始写作…"
        value={value}
        onSelect={select}
        onScroll={(e) => (positions.current[rangeKey + "scroll"] = e.target.scrollTop)}
        onChange={(e) => {
          edit(r.id, e.target.value);
          setSaved(false);
          setQuote("");
        }}
      />
      <div className="status line">
        <small>{value.replace(/\s/g, "").length} 字</small>
      </div>
    </div>
  );
}

function Timeline() {
  const { r, reference, picked, positions, tid, boards } = useStudio();
  const key = tid + r.id + "head";
  const [playing, setPlaying] = useState(false);
  const [playhead, setPlayhead] = useState(positions.current[key] || 0);
  const [captureTick, setCaptureTick] = useState(0);
  const clips = [...(boards[r.work.id]?.nodes.slice(0, 4) || shotsOf(r.work.id)), TIMELINE_CLIPS[4]];
  const currentClip = clips.find((c) => c.start <= playhead && c.start + c.dur > playhead) || clips[0];
  useEffect(() => {
    positions.current[key] = playhead;
  }, [playhead]);
  useEffect(() => {
    if (!playing) return;
    const t = setInterval(() => setPlayhead((p) => (p + 0.1) % TOTAL_SEC), 100);
    return () => clearInterval(t);
  }, [playing]);
  function seekTracks(e) {
    const box = e.currentTarget.getBoundingClientRect();
    setPlayhead(Math.min(57.98, (58 * (e.clientX - box.left)) / box.width));
  }
  const cur = currentClip;
  const index = frameIndex(r.work.id, clips.indexOf(cur), picked);
  const pct = (playhead / TOTAL_SEC) * 100;
  const ticks = [0, 10, 20, 30, 40, 50];
  const lanes = [
    {
      id: "v1",
      label: "视频 V1",
      clips: clips.map((c) => ({ ...c, label: c.code, hint: `${c.code} ${c.title}` })),
      video: true,
    },
    { id: "a1", label: "旁白 A1", clips: NARRATION_CLIPS },
    { id: "a2", label: "配乐 A2", clips: MUSIC_CLIPS },
  ];
  const prevClip = [...clips].reverse().find((c) => c.start < cur.start) || clips[0];
  const nextClip = clips.find((c) => c.start > cur.start) || cur;

  return (
    <div className="cs-timeline-wrap">
      <div className="cs-monitor-stage">
        <div className="cs-monitor">
          <Frame index={index} />
          <div className="cs-monitor__hud">
            <span className="cs-monitor__pill">
              {cur.code} · {cur.title}
            </span>
            <span className="cs-monitor__pill">
              {formatTimecode(playhead)} / {formatTimecode(TOTAL_SEC)}
            </span>
          </div>
          {cur.subtitle ? <div className="cs-monitor__subtitle">{cur.subtitle}</div> : <span />}
          {captureTick ? (
            <>
              <span className="cs-monitor__flash" key={`f-${captureTick}`} />
              <span className="cs-monitor__stamp" key={`s-${captureTick}`}>
                <Icon name="frame-corners" size={12} />
                已截取到对话
              </span>
            </>
          ) : null}
        </div>

        <div className="cs-transport">
          <button type="button" className="cs-icon-btn" title="上一镜" onClick={() => setPlayhead(prevClip.start)}>
            <Icon name="skip-back" size={16} />
          </button>
          <button type="button" className="cs-btn cs-btn--primary" onClick={() => setPlaying((p) => !p)}>
            <Icon name={playing ? "pause" : "play"} size={14} />
            {playing ? "暂停" : "播放初剪"}
          </button>
          <button type="button" className="cs-icon-btn" title="下一镜" onClick={() => setPlayhead(nextClip.start)}>
            <Icon name="skip-forward" size={16} />
          </button>
          <span className="cs-transport__sep" />
          <button
            type="button"
            className="cs-btn cs-btn--jade"
            onClick={() => {
              setPlaying(false);
              setCaptureTick((n) => n + 1);
              reference(r.id, cur.code + " · " + formatTimecode(playhead));
            }}
          >
            <Icon name="frame-corners" size={14} />
            抓当前帧到对话
          </button>
        </div>
      </div>

      <div className="cs-tracks">
        <div className="cs-tracks__labels">
          <span className="cs-tracks__ruler-label" />
          {lanes.map((l) => (
            <span key={l.id} className="cs-track__label">
              {l.label}
            </span>
          ))}
        </div>
        <div className="cs-tracks__area" onClick={seekTracks}>
          <div className="cs-ruler">
            {ticks.map((t) => (
              <span key={t} className="cs-ruler__tick" style={{ left: `${(t / TOTAL_SEC) * 100}%` }}>
                {`00:${String(t).padStart(2, "0")}`}
              </span>
            ))}
          </div>
          {lanes.map((lane) => (
            <div key={lane.id} className="cs-lane">
              {lane.clips.map((c) => {
                const active = lane.video && c.id === cur.id;
                return (
                  <span
                    key={c.id}
                    className={
                      "cs-clip" +
                      (lane.video ? " cs-clip--video" : " cs-clip--audio") +
                      (active ? " is-active" : "")
                    }
                    title={c.hint || c.label}
                    style={{ left: `${(c.start / TOTAL_SEC) * 100}%`, width: `${(c.dur / TOTAL_SEC) * 100}%` }}
                  >
                    {c.label}
                  </span>
                );
              })}
            </div>
          ))}
          <span className="cs-playhead" style={{ left: `${pct}%` }}>
            <span className="cs-playhead__knob" />
          </span>
        </div>
      </div>
    </div>
  );
}

function shotsOf(work) {
  if (work === "ash") return CANVAS_SHOTS;
  return CANVAS_SHOTS.map((s, i) => ({
    ...s,
    title: ["诊所门口", "程医生", "来访者", "诊所后巷"][i],
    desc: SCREENPLAY_SCENES[i < 3 ? 0 : 1].action,
    subtitle: null,
  }));
}
function frameIndex(work, i, picked) {
  return work === "ash" && i === 2 && picked ? Number(picked[1]) - 1 : i % 4;
}
// Storyboard studies. Separate crops, vanishing points and subject scales.
function Frame({ index }) {
  const i = index % 4;
  return (
    <span className={"frame f" + i}>
      <svg viewBox="0 0 300 166" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
        <g fill="currentColor">
          <path opacity=".35" d="M0 118L44 83L70 100L116 65L158 93L202 58L256 85L300 41V166H0Z" />
          <path opacity=".56" d="M0 104L66 117L103 101L155 118L224 90L300 101V166H0Z" />
          <path d="M0 131L300 121V166H0Z" />
          {i === 0 ? (
            <path d="M0 33L159 89L152 94L61 69L58 135H48L43 65L0 53ZM300 54L196 91L199 97L255 82V137H266V78L300 72Z" />
          ) : (
            <path
              fillRule="evenodd"
              d={
                [
                  "",
                  "M0 0H300V136H0ZM33 131V103Q47 6 160 12Q267 18 278 103V128Z",
                  "M0 0H300V134H0ZM149 129V86Q209 14 272 79V130Z",
                  "M0 0H300V131H0ZM96 130V22H206V129Z",
                ][i]
              }
            />
          )}
          <g
            transform={
              [
                "translate(166 101) scale(.52)",
                "translate(133 54) scale(1.34)",
                "translate(56 18) scale(2.65)",
                "translate(159 79) scale(.83)",
              ][i]
            }
          >
            <circle cy="5" r="6" />
            <path d="M-7 10Q-2 7 9 11L16 36L10 37L8 29L12 49L6 48L5 65H1L0 46L-4 66H-9L-7 44L-15 45L-10 26L-14 36L-18 34Z" />
          </g>
        </g>
        <path d="M18 166L142 130L100 166M261 166L182 129L215 166" fill="var(--canvas)" opacity=".23" />
      </svg>
    </span>
  );
}
function Board({ viewKey }) {
  const { r, boards, picked, open, reference, run, positions, locate, setSheet, update } = useStudio();
  const work = r.work.id;
  const custom = work.startsWith("created-");
  const initial = () =>
    custom
      ? { nodes: [], edges: [] }
      : {
          nodes: shotsOf(work).map((s, i) => ({
            ...s,
            x: (i % 2) * 310,
            y: Math.floor(i / 2) * 230,
            w: 242,
            h: 186,
          })),
          edges: [
            [0, 1],
            [1, 3],
            [2, 3],
          ],
        };
  const { nodes, edges } = boards[work] || initial();
  const patch = (fn) =>
    update((d) => {
      const board = (d.boards[work] ??= initial());
      fn(board);
    });
  const [selected, select] = useState(positions.current[viewKey]?.selected ?? (custom ? 0 : 2));
  const [link, setLink] = useState(false);
  const [size, setSize] = useState({ w: 0, h: 0 });
  const [view, setView] = useState(positions.current[viewKey]?.view);
  const panel = useRef(),
    drag = useRef();
  const pose = view || cvFitView(nodes, size);
  const node = nodes[selected];
  const director = r.key === "director";
  React.useLayoutEffect(() => {
    const ro = new ResizeObserver(([e]) => setSize({ w: e.contentRect.width, h: e.contentRect.height }));
    ro.observe(panel.current);
    return () => ro.disconnect();
  }, []);
  useEffect(() => {
    positions.current[viewKey] = { view, selected };
  }, [view, selected]);
  useEffect(() => {
    const idx = nodes.findIndex((n) => n.code === locate?.anchor);
    if (idx >= 0 && locate?.id === r.id) {
      select(idx);
      setView(undefined);
    }
  }, [locate?.at]);
  function zoom(factor) {
    const k = Math.min(2, Math.max(0.28, pose.k * factor)),
      ratio = k / pose.k;
    setView({ k, x: pose.x * ratio + (size.w * (1 - ratio)) / 2, y: pose.y * ratio + (size.h * (1 - ratio)) / 2 });
  }
  function pick(i) {
    if (link && selected !== i) {
      patch((b) => {
        const found = b.edges.findIndex(([a, z]) => a === selected && z === i);
        if (found >= 0) b.edges.splice(found, 1);
        else b.edges.push([selected, i]);
      });
      setLink(false);
    }
    select(i);
  }
  function start(e, i) {
    e.stopPropagation();
    e.currentTarget.setPointerCapture(e.pointerId);
    if (i != null) pick(i);
    const obj = nodes[i] || pose;
    drag.current = { x: obj.x, y: obj.y, left: e.clientX, top: e.clientY, i };
  }
  function move(e) {
    const a = drag.current;
    if (!a) return;
    const dx = e.clientX - a.left,
      dy = e.clientY - a.top;
    if (a.i == null) setView({ ...pose, x: a.x + dx, y: a.y + dy });
    else patch((b) => Object.assign(b.nodes[a.i], { x: a.x + dx / pose.k, y: a.y + dy / pose.k }));
  }
  function addNode() {
    patch((b) =>
      b.nodes.push({
        w: 242,
        h: 186,
        code: "N" + (nodes.length + 1),
        title: "新镜头",
        desc: "",
        x: (nodes.length % 2) * 310,
        y: Math.floor(nodes.length / 2) * 230,
      }),
    );
    select(nodes.length);
    setView(undefined);
  }
  return (
    <div className="board-view">
      <div className="tools">
        {!custom && (
          <>
            <Btn
              title="制片画布"
              active={!director}
              icon="flow-arrow"
              onClick={() => open(work + ":board", node.code)}
            />
            <Btn
              title="导演台"
              active={director}
              icon="video-camera"
              onClick={() => open(work + ":director", node.code)}
            />
            <Btn title="剪辑台" icon="scissors" onClick={() => open(work + ":edit")} />
          </>
        )}
        {!director && (
          <>
            <Btn icon="plus" title="添加节点" onClick={addNode} />
            <Btn icon="link" title="连接或断开节点" active={link} onClick={() => setLink(!link)} />
            <Btn icon="minus" title="缩小" onClick={() => zoom(0.8)} />
            <button onClick={() => setView(undefined)} title="适应画布">
              {Math.round(pose.k * 100)}%
            </button>
            <Btn icon="plus" title="放大" onClick={() => zoom(1.25)} />
          </>
        )}
      </div>
      <div
        ref={panel}
        className="board"
        onWheel={(e) => zoom(e.deltaY > 0 ? 0.9 : 1.1)}
        onPointerDown={(e) => start(e)}
        onPointerMove={move}
        onLostPointerCapture={() => (drag.current = null)}
      >
        {!nodes.length && (
          <div className="empty-board" onPointerDown={(e) => e.stopPropagation()}>
            <h3>{r.work.title}</h3>
            <Btn icon="plus" primary onClick={addNode}>
              添加第一个镜头
            </Btn>
          </div>
        )}
        {director ? (
          <div className="director">
            <Frame index={frameIndex(work, selected, picked)} />
          </div>
        ) : (
          <div
            className="world-space"
            style={{ transform: "translate(" + pose.x + "px," + pose.y + "px) scale(" + pose.k + ")" }}
          >
            <svg className="wires">
              {edges.map(([a, b]) => (
                <path
                  key={a + "-" + b}
                  d={cvWire(nodes[a], nodes[b]).d}
                  stroke="var(--accent-amber)"
                  strokeWidth={2}
                  fill="none"
                />
              ))}
            </svg>
            {nodes.map((n, i) => (
              <button
                className={"node " + (selected === i ? "focused" : "")}
                key={n.code}
                onPointerDown={(e) => start(e, i)}
                onClick={(e) => {
                  if (e.detail === 0) pick(i);
                }}
                style={{ left: n.x, top: n.y, width: n.w, height: n.h }}
              >
                <Frame index={frameIndex(work, i, picked)} />
                <span>
                  {n.code}　{n.title}
                </span>
              </button>
            ))}
          </div>
        )}
      </div>
      {node && (
        <div className="inspector">
          <div className="line">
            <strong>{link ? "选择另一节点以连接或断开" : node.code + " · " + node.title}</strong>
            <Btn icon="quotes" onClick={() => reference(r.id, node.code + " " + node.title)}>
              问小幻
            </Btn>
          </div>
          <textarea
            aria-label="镜头提示词"
            placeholder="描述这个镜头…"
            rows="2"
            value={node.desc}
            onChange={(e) => {
              const text = e.target.value;
              patch((b) => (b.nodes[selected].desc = text));
            }}
          />
          <div className="actions">
            {selected === 2 && work === "ash" && (
              <Btn onClick={() => setSheet({ kind: "variant", id: picked })}>比较构图</Btn>
            )}
            <Btn primary onClick={() => run("重新生成 " + node.code, r.id)}>
              {custom ? "生成画面" : "重新生成"}
            </Btn>
          </div>
        </div>
      )}
    </div>
  );
}
window.ChatStudioApp = ChatStudioApp;
