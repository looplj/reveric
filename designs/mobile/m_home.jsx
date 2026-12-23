/* ============================================================
   首页 tab 与作品 tab —— 对齐 lib/mobile/pages/home_page.dart、works_page.dart、library_page.dart。
   首页：标题 → 创作形态（小说 / 短剧 / 图像 / 视频）→ 一句话输入框 → 灵感胶囊 → 最近作品。首页只读本机。
   作品：顶部 小说 / 剧本 / 画布 子 tab，下面是该类型的书架：
   问候（设备切换 + 日期）→ 继续写 → 最近（不少于 3 部才出现）→ 作品：搜索 → 集合行（吸顶）→ 两列网格。
   书架按能力显示入口：远程电脑上不能改内容，草稿箱、继续写和长按操作不出现，但可以新建作品。
   ============================================================ */

/* ---------- 最近编辑排序 ----------
   mock 里的 updated 是展示文案（今天 14:32 / 昨天 / 3 天前 / 06/14），这里折算成「多少分钟前」排序。
   「今天」按 6月21日 21:00 算，和问候栏的日期一致。 */
function mMinutesAgo(updated){
  const u = String(updated || '');
  let m;
  if((m = /^今天\s*(\d+):(\d+)/.exec(u))) return (21*60) - (Number(m[1])*60 + Number(m[2]));
  if((m = /^昨天(?:\s*(\d+):(\d+))?/.exec(u))) return 21*60 + (m[1] ? (24*60 - Number(m[1])*60 - Number(m[2])) : 12*60);
  if((m = /^(\d+)\s*天前/.exec(u))) return Number(m[1]) * 1440;
  if(u === '上周') return 7 * 1440;
  if((m = /^(\d+)\/(\d+)/.exec(u))) return (21 - Number(m[2])) * 1440 + 60;
  return 365 * 1440;
}

/* 作品条目统一成一个形状：小说直接用 NOVELS，剧本用 m_screenplay.jsx 的 SP_MOBILE（带 proj），画布用 M_CANVASES。 */
const mIsScreenplay = (w)=> Boolean(w.proj);
const mIsCanvas = (w)=> Boolean(w.canvas);
const mKindOf = (w)=> mIsCanvas(w) ? 'canvas' : mIsScreenplay(w) ? 'screenplay' : 'novel';

/* 画布作品：真实数据里和小说、剧本同表（contentKind = canvas），标题与桌面 HomeStart.jsx 的 HOME_CANVASES 一致。 */
const M_CANVASES = [
  {id:'cv1', title:'嘉兴码头 · 开场分镜', updated:'今天 10:58', status:'创作中'},
  {id:'cv2', title:'运河夜航概念图', updated:'2 天前', status:'创作中'},
  {id:'cv3', title:'夜航船 · 30 秒预告', updated:'8 天前', status:'创作中'},
  {id:'cv4', title:'未命名画布 4', updated:'12 天前', status:'创作中', draft:true},
].map(w=>({...w, canvas:true}));

const M_KINDS = [
  {k:'novel', label:'小说', icon:'books'},
  {k:'screenplay', label:'剧本', icon:'film'},
  {k:'canvas', label:'画布', icon:'flow'},
];

const mByRecent = (list)=> list.slice().sort((x, y)=> mMinutesAgo(x.updated) - mMinutesAgo(y.updated));

/* 某类作品：works 进书架，drafts 走顶栏的草稿箱。 */
function mWorksOf(kind){
  if(kind === 'screenplay') return {works: mByRecent(SP_MOBILE), drafts: []};
  if(kind === 'canvas') return {works: mByRecent(M_CANVASES.filter(w=>!w.draft)), drafts: M_CANVASES.filter(w=>w.draft)};
  return {works: mByRecent(NOVELS.filter(n=>n.status!=='草稿')), drafts: NOVELS.filter(n=>n.status==='草稿')};
}

/* 画布没有书封，封面位是流程图标占位。 */
function MCanvasCover({w, h, s=22}){
  return (
    <div style={{width:w, height:h, borderRadius:'var(--r-lg)', background:'var(--surface-dim)', border:'1px solid var(--border-subtle)',
      display:'flex', alignItems:'center', justifyContent:'center', color:'var(--text-subtle)', boxSizing:'border-box'}}>
      <I.flow s={s}/>
    </div>
  );
}

/* 继续写的落点：小说是「第 N 章 · 章名」+ 正文末句；剧本是「第 N 季 · 第 N 集 · 第 N 场」+ 场次说明；画布只有上次编辑时间。
   单季剧本不显示季这一层，和剧本工作台的约定一致。 */
function mResumeOf(w){
  if(mIsCanvas(w)) return { where: `上次编辑于 ${w.updated}`, excerpt: '' };
  if(!mIsScreenplay(w)){
    if(w.id === 'n1'){
      // 只取正文最后一句：够认出停在哪，又不至于在书架上读起正文来。
      const para = ACTIVE_CHAPTER.body[ACTIVE_CHAPTER.body.length - 1];
      const sentences = para.split(/(?<=。)/).filter(Boolean);
      return { where: w.last, excerpt: sentences[sentences.length - 1] };
    }
    return { where: w.last || `共 ${w.chapters} 章 · ${mWordsLabel(w.words)}`, excerpt: w.desc || '' };
  }
  const p = w.proj;
  const seasons = spSeasonsOf(p.id);
  const seasonId = SP_CURRENT_SEASON[p.id] || (seasons[0] && seasons[0].id);
  const season = seasons.find(s=>s.id===seasonId);
  const eps = SP_EPISODES.filter(e=>e.proj===p.id && (!seasonId || e.season===seasonId));
  const scenes = SP_SCENES.filter(s=>s.proj===p.id && eps.some(e=>e.id===s.ep));
  const scene = scenes.find(s=>s.state!=='定稿') || scenes[scenes.length - 1];
  if(!scene) return { where: w.meta, excerpt: p.logline || '' };
  const epIndex = eps.findIndex(e=>e.id===scene.ep) + 1;
  const parts = [];
  if(seasons.length > 1 && season) parts.push(`第 ${season.no} 季`);
  if(p.kind === 'series') parts.push(`第 ${epIndex} 集`);
  parts.push(`第 ${scene.no} 场${scene.title ? ' · ' + scene.title : ''}`);
  return { where: parts.join(' · '), excerpt: scene.desc };
}

/* ---------- 继续写：该类型最近编辑的一部 ---------- */
function MResumeCard({work, onContinue}){
  const r = mResumeOf(work);
  const canvas = mIsCanvas(work);
  return (
    <div className="card press fade-in" onClick={()=>onContinue(work)}
      style={{padding:16, display:'flex', gap:14, alignItems:canvas?'center':'stretch', marginBottom:20}}>
      <div style={{flex:'0 0 auto'}}>{canvas ? <MCanvasCover w={72} h={45} s={20}/> : <Cover n={work} w={72} h={98} fs={13}/>}</div>
      <div className="col" style={{flex:1, gap:6, minWidth:0}}>
        <div className="row gap6" style={{color:'var(--accent-warm)'}}>
          {canvas ? <><I.flow s={13}/><span style={{fontSize:11.5, fontWeight:600}}>继续制作</span></>
            : <><I.clock s={13}/><span style={{fontSize:11.5, fontWeight:600}}>上次写于 · {work.updated}</span></>}
        </div>
        <div className="display" style={{fontSize:18, fontWeight:700, color:'var(--text-primary)', lineHeight:1.2, letterSpacing:'-0.01em',
          whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{work.title}</div>
        <div style={{fontSize:12, color:'var(--text-muted)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{r.where}</div>
        {r.excerpt && (
          <div className="serif" style={{fontSize:12.5, lineHeight:1.65, color:'var(--text-secondary)',
            display:'-webkit-box', WebkitLineClamp:2, WebkitBoxOrient:'vertical', overflow:'hidden'}}>{r.excerpt}</div>
        )}
        <button className="btn-accent press" style={{height:34, alignSelf:'flex-start', padding:'0 16px', marginTop:canvas?4:'auto'}}
          onClick={(e)=>{ e.stopPropagation(); onContinue(work); }}>
          {canvas ? <><I.chat s={15}/>对话</> : <><I.pencil s={15}/>继续写作</>}</button>
      </div>
    </div>
  );
}

/* ---------- 最近：继续写之外的几部，横滑小封面；不足 3 部时不出现 ---------- */
function MRecentStrip({works, onOpen}){
  if(works.length < 3) return null;
  return (
    <div style={{marginBottom:20}}>
      <SectionLabel text="最近"/>
      <div className="viewport" style={{display:'flex', gap:12, overflowX:'auto', overflowY:'hidden', margin:'0 -20px', padding:'2px 20px 4px'}}>
        {works.map(w=>{
          const canvas = mIsCanvas(w);
          const width = canvas ? 112 : 76;
          return (
            <div key={w.id} className="press" onClick={()=>onOpen(w)} style={{flex:'0 0 auto', width, display:'flex', flexDirection:'column', gap:6}}>
              {canvas ? <MCanvasCover w={112} h={70}/> : <Cover n={w} w={76} h={102} fs={11}/>}
              <span style={{fontSize:12, fontWeight:600, color:'var(--text-primary)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{w.title}</span>
              <span style={{fontSize:10.5, color:'var(--text-subtle)', marginTop:-3, whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{w.updated}</span>
            </div>
          );
        })}
      </div>
    </div>
  );
}

/* ---------- 画布网格：16:10 封面，没有字数行 ---------- */
function MCanvasGridItem({w, onOpen, onLongPress}){
  const press = useLongPress(onLongPress, ()=>onOpen(w));
  return (
    <div className="press fade-in" {...press} style={{display:'flex', flexDirection:'column', minWidth:0, userSelect:'none', WebkitUserSelect:'none'}}>
      <div style={{aspectRatio:'16/10'}}><MCanvasCover w="100%" h="100%" s={24}/></div>
      <span style={{marginTop:8, fontSize:13.5, fontWeight:600, color:'var(--text-primary)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{w.title}</span>
      <span style={{marginTop:4, display:'flex'}}><MStatusDot status={w.status}/></span>
    </div>
  );
}

function MCanvasGrid({works, onOpen, onLongPress}){
  return (
    <div style={{display:'grid', gridTemplateColumns:'1fr 1fr', columnGap:16, rowGap:18}}>
      {works.map(w=><MCanvasGridItem key={w.id} w={w} onOpen={onOpen} onLongPress={()=>onLongPress(w)}/>)}
    </div>
  );
}

/* 书架空态，按类型给文案（对应 library_page.dart 的空态）。 */
function MLibraryEmpty({kind, canCreate, onCreate}){
  if(kind === 'canvas'){
    return (
      <div className="col" style={{alignItems:'center', gap:10, padding:'64px 0', textAlign:'center'}}>
        <I.flow s={30} c="var(--text-subtle)"/>
        <span style={{fontSize:15, fontWeight:600, color:'var(--text-secondary)'}}>新建画布</span>
        <span style={{fontSize:13, color:'var(--text-muted)'}}>从剧本、提示词或素材开始</span>
        {canCreate && <button className="btn-accent press" onClick={onCreate} style={{marginTop:6, height:40, padding:'0 18px'}}><I.plus s={16}/>新建画布</button>}
      </div>
    );
  }
  return (
    <div className="col" style={{alignItems:'center', gap:8, padding:'64px 0', textAlign:'center'}}>
      <I.books s={30} c="var(--text-subtle)"/>
      <span style={{fontSize:15, fontWeight:600, color:'var(--text-secondary)'}}>{kind==='screenplay' ? '还没有剧本' : '还没有作品'}</span>
      {kind==='novel' && <span style={{fontSize:13, color:'var(--text-muted)'}}>从第一本开始建立你的写作空间。</span>}
    </div>
  );
}

const M_KIND_NOUN = {novel:'小说', screenplay:'剧本', canvas:'画布'};

/* 新建面板：新建 + 导入 + 蒸馏（只有小说）。导入要读这台手机上的文件，连着电脑时只留新建。 */
function mCreateOptions(kind, remote){
  const rows = [{k:'new', icon:'plus', label:`新建${M_KIND_NOUN[kind]}`}];
  if(remote) return rows;
  if(kind==='novel') rows.push({k:'import', icon:'upload', label:'导入 TXT'}, {k:'distill', icon:'magic', label:'蒸馏小说'});
  if(kind==='screenplay') rows.push({k:'import', icon:'upload', label:'导入剧本'});
  return rows;
}

/* 深链（截图用）：?kind=novel|screenplay|canvas 选子 tab；?collection=<id> 选中集合；&q=<词> 预填搜索；&hero=<作品 id> 指定继续写那一部；
   &empty=1 看空态；&sheet=new|filter|cmenu|actions|add|devices 打开对应面板（cmenu 针对当前集合，actions/add 针对第一部作品）。 */
function LibraryScreen({kind='novel', embedded, onOpen, onContinue, initialCollection,
                        remote, onSwitchDevice, onOpenDevices, onPair}){
  const [ref, scrolled] = useScrolled();
  const qs = new URLSearchParams(window.location.search);
  const [collections, api] = useMCollections();
  const [scope, setScope] = useState(()=> initialCollection || qs.get('collection') || collections[0].id);
  const [query, setQuery] = useState(qs.get('q') || '');
  const [category, setCategory] = useState(null);
  const [sort, setSort] = useState('updated');
  const [toast, setToast] = useMToast();
  const current = collections.find(c=>c.id===scope) || collections[0];
  const isCanvas = kind === 'canvas';

  // 能力：远程电脑上内容只读（canEdit = false），但可以新建作品（canCreate = true），导入只在本机。
  const canEdit = !remote;
  const canCreate = true;

  const all = mWorksOf(kind);
  const library = qs.get('empty') ? [] : all.works;
  const drafts = qs.get('empty') ? [] : all.drafts;
  const hero = canEdit ? (library.find(w=>w.id===qs.get('hero')) || library[0]) : null;
  const recent = library.filter(w=>w!==hero).slice(0, 5);

  // 字数只对小说有意义。
  const sorts = kind==='novel' ? M_SORTS : M_SORTS.filter(([k])=>k!=='words');
  const effectiveSort = sorts.some(([k])=>k===sort) ? sort : 'updated';
  const counts = Object.fromEntries(collections.map(c=>[c.id, mCollectionWorks(c, library).length]));
  const base = mCollectionWorks(current, library);
  const categoryOf = (n)=> (n.cat || n.genre || '').split(' · ')[0] || null;
  const catMap = {};
  base.forEach(n=>{ const k = categoryOf(n); if(k) catMap[k] = (catMap[k]||0)+1; });
  const categories = Object.entries(catMap).map(([key, count])=>({key, count}));
  const q = query.trim().toLowerCase();
  let visible = base.filter(n=>(!category || categoryOf(n)===category) && (!q || [n.title, n.en, ...(n.tags||[])].join(' ').toLowerCase().includes(q)));
  if(effectiveSort==='title') visible = visible.slice().sort((a,b)=>a.title.localeCompare(b.title,'zh'));
  if(effectiveSort==='words') visible = visible.slice().sort((a,b)=>parseFloat(b.words||0)-parseFloat(a.words||0));
  if(effectiveSort==='created') visible = visible.slice().reverse();

  const createOptions = mCreateOptions(kind, remote);
  // null | {t:'new'} | {t:'filter'} | {t:'cmenu', c} | {t:'rename', c} | {t:'delete', c} | {t:'create'} | {t:'picker'}
  //      | {t:'actions', novel} | {t:'add', workIds} | {t:'devices'}
  const [sheet, setSheet] = useState(()=>{
    const s = qs.get('sheet');
    if(s==='new' && !isCanvas && createOptions.length > 1) return {t:'new'};
    if(s==='filter') return {t:'filter'};
    if(s==='devices') return {t:'devices'};
    if(s==='cmenu') return {t:'cmenu', c:current};
    if(s==='actions' && visible[0] && canEdit) return {t:'actions', novel:visible[0]};
    if(s==='add' && visible[0] && canEdit) return {t:'add', workIds:[visible[0].id]};
    return null;
  });
  const close = ()=>setSheet(null);

  const created = ()=> setToast(`已新建${M_KIND_NOUN[kind]}`);
  // 画布的 + 直接新建；只剩「新建」一项时也不再弹面板。
  const onPlus = ()=> (isCanvas || createOptions.length === 1) ? created() : setSheet({t:'new'});

  // 切集合清掉分类筛选，搜索和排序沿用。
  const select = (id)=>{ if(id===current.id) return; setScope(id); setCategory(null); };
  const longPress = (w)=>{ if(canEdit) setSheet({t:'actions', novel:w}); };

  let body;
  if(!library.length){
    body = <MLibraryEmpty kind={kind} canCreate={canCreate} onCreate={onPlus}/>;
  } else if(!base.length && mIsManual(current)){
    body = (
      <div className="col" style={{alignItems:'center', gap:12, padding:'72px 0', color:'var(--text-muted)'}}>
        <I.books s={30} c="var(--text-subtle)"/>
        <span style={{fontSize:15, fontWeight:600, color:'var(--text-secondary)'}}>集合里还没有作品</span>
        <button className="press" onClick={()=>setSheet({t:'picker'})} style={{marginTop:6, height:40, padding:'0 18px', borderRadius:'var(--r-pill)', border:'none',
          background:'var(--accent)', color:'var(--on-accent)', fontSize:14, fontWeight:600}}>添加作品</button>
      </div>
    );
  } else if(!base.length){
    body = <div className="col" style={{alignItems:'center', gap:10, padding:'72px 0', color:'var(--text-muted)', fontSize:14}}><I.books s={28} c="var(--text-subtle)"/>没有作品</div>;
  } else if(!visible.length){
    body = (
      <div className="col" style={{alignItems:'center', gap:12, padding:'72px 0', color:'var(--text-muted)', fontSize:14}}>
        <I.search s={28} c="var(--text-subtle)"/>没有找到匹配的作品
        <button className="press" onClick={()=>{ setQuery(''); setCategory(null); }} style={{height:38, padding:'0 16px', borderRadius:'var(--r-pill)',
          border:'1px solid var(--border)', background:'var(--surface)', color:'var(--text-secondary)', fontSize:13.5}}>清除搜索和筛选</button>
      </div>
    );
  } else if(isCanvas){
    body = <MCanvasGrid works={visible} onOpen={onOpen} onLongPress={longPress}/>;
  } else {
    body = <MNovelGrid novels={visible} onOpen={onOpen} onLongPress={longPress}/>;
  }

  const index = sheet && sheet.c ? collections.findIndex(c=>c.id===sheet.c.id) : -1;
  // 搜索时收起上半部分，结果直接顶到搜索框下面。
  const showTop = !q && library.length > 0;
  const iconBtn = {width:40, height:40, borderRadius:'50%', display:'flex', alignItems:'center', justifyContent:'center'};
  return (
    <div className="screen" data-screen-label={'works-'+kind}>
      <div className={"appbar"+(scrolled?' scrolled':'')} style={{paddingTop: embedded ? 0 : 54}}>
        <div className="row" style={{justifyContent:'space-between', padding:'12px 20px 12px'}}>
          <div className="col" style={{minWidth:0, gap:6}}>
            <div className="row gap8">
              <MDevicePill remote={remote} onClick={()=>setSheet({t:'devices'})}/>
              <span style={{fontSize:11, color:'var(--text-subtle)', fontWeight:600, whiteSpace:'nowrap'}}>6月21日</span>
            </div>
            <span className="display" style={{fontSize:22, fontWeight:700, color:'var(--text-primary)', letterSpacing:'-0.01em'}}>晚上好，怀素</span>
          </div>
          <div className="row gap8">
            {canEdit && drafts.length > 0 && (
              <button className="press" aria-label="草稿箱" onClick={()=>setToast(`草稿箱里有 ${drafts.length} 部`)}
                style={{...iconBtn, background:'var(--surface)', border:'1px solid var(--card-border)', color:'var(--text-secondary)'}}><I.inbox s={19}/></button>
            )}
            {canCreate && (
              <button className="press" aria-label={isCanvas ? '新建画布' : '新建'} onClick={onPlus}
                style={{...iconBtn, background:'var(--accent)', border:'none', color:'var(--on-accent)'}}><I.plus s={22}/></button>
            )}
          </div>
        </div>
        {remote && remote.link==='reconnecting' && <MRemoteStrip/>}
      </div>
      {remote && <DemoBar label="连接" value={remote.link} onChange={remote.setLink}
        options={[{id:'lan', label:'局域网直连'}, {id:'relay', label:'中转（第二阶段）'}, {id:'reconnecting', label:'重连中'}, {id:'offline', label:'无法连接'}]}/>}

      {remote && remote.link==='offline' ? (
        <MRemoteOffline remote={remote} onBackLocal={()=>onSwitchDevice('local')}/>
      ) : (
      <div className="viewport" ref={ref} style={{paddingBottom:24,
        opacity: remote && remote.link==='reconnecting' ? .5 : 1, pointerEvents: remote && remote.link==='reconnecting' ? 'none' : 'auto'}}>
        {showTop && (
          <div style={{padding:'4px 20px 0'}}>
            {hero && <MResumeCard work={hero} onContinue={onContinue}/>}
            <MRecentStrip works={recent} onOpen={onOpen}/>
            <SectionLabel text="作品"/>
          </div>
        )}
        {library.length > 0 && <>
          <div style={{padding:'0 20px 6px'}}>
            <label className="row gap8" style={{height:42, padding:'0 14px', background:'var(--surface)', borderRadius:'var(--r-pill)',
              border:'1px solid '+(query?'var(--accent)':'var(--border-input)'), color:query?'var(--accent)':'var(--text-subtle)'}}>
              <I.search s={18}/>
              <input value={query} onChange={e=>setQuery(e.target.value)} placeholder="搜索作品…"
                style={{flex:1, minWidth:0, border:'none', outline:'none', background:'transparent', fontSize:14.5, color:'var(--text-primary)'}}/>
              {query && <span className="press" onClick={()=>setQuery('')} style={{display:'flex', color:'var(--text-subtle)'}}><I.x s={16}/></span>}
            </label>
          </div>
          <MCollectionRow collections={collections} counts={counts} currentId={current.id}
            filterActive={Boolean(category) || effectiveSort!=='updated'}
            onSelect={select}
            onLongPress={(c)=>setSheet({t:'cmenu', c})}
            onCreate={()=>setSheet({t:'create'})}
            onFilter={()=>setSheet({t:'filter'})}/>
        </>}
        <div style={{padding:'16px 20px 0'}}>{body}</div>
      </div>
      )}

      {sheet && sheet.t==='new' && (
        <MPortalSheet onClose={close}>
          <SheetHeader title={`新建${M_KIND_NOUN[kind]}`}/>
          <div style={{padding:'6px 0 28px'}}>
            {createOptions.map(o=>(
              <MSheetRow key={o.k} icon={o.icon} label={o.label} onClick={()=>{ close(); if(o.k==='new') created(); }}/>
            ))}
          </div>
        </MPortalSheet>
      )}
      {sheet && sheet.t==='devices' && (
        <MDeviceSheet currentId={remote ? remote.host.id : 'local'} link={remote && remote.link} onClose={close}
          onPick={(id)=>{ close(); onSwitchDevice(id); }}
          onPair={()=>{ close(); onPair(); }}
          onManage={()=>{ close(); onOpenDevices(); }}/>
      )}
      {sheet && sheet.t==='filter' && (
        <MFilterSheet categories={categories} category={category} onCategory={setCategory} sort={effectiveSort} onSort={setSort} sorts={sorts} onClose={close}/>
      )}
      {sheet && sheet.t==='cmenu' && (
        <MCollectionMenuSheet collection={sheet.c} index={index} total={collections.length} onClose={close}
          onRename={()=>setSheet({t:'rename', c:sheet.c})}
          onMove={(dir)=>{ api.move(sheet.c.id, dir); close(); }}
          onDelete={()=>setSheet({t:'delete', c:sheet.c})}/>
      )}
      {sheet && sheet.t==='rename' && (
        <MNameSheet title="重命名集合" initial={sheet.c.name} confirm="保存" onClose={close}
          onSubmit={(name)=>{ api.rename(sheet.c.id, name); close(); }}/>
      )}
      {sheet && sheet.t==='delete' && (
        <MConfirmDeleteSheet collection={sheet.c} count={counts[sheet.c.id]} onClose={close}
          onConfirm={()=>{ const c = sheet.c; api.drop(c.id); setToast(`已删除集合「${c.name}」`); close(); if(c.id===current.id) setScope(collections[0].id); }}/>
      )}
      {sheet && sheet.t==='create' && (
        <MNameSheet title="新建集合" confirm="创建" onClose={close}
          onSubmit={(name)=>{ const id = api.create(name); close(); setScope(id); setCategory(null); }}/>
      )}
      {sheet && sheet.t==='picker' && (
        <MWorkPickerSheet collection={current} novels={library} onClose={close}
          onAdd={(ids)=>{ api.add(current.id, ids); setToast(`已加入 ${ids.length} 部作品`); close(); }}/>
      )}
      {sheet && sheet.t==='actions' && (
        <MWorkActionsSheet novel={sheet.novel} inCollection={mIsManual(current) ? current : null} onClose={close}
          onAddToCollection={()=>setSheet({t:'add', workIds:[sheet.novel.id]})}
          onRemoveFromCollection={()=>{ api.remove(current.id, [sheet.novel.id]); setToast(`已从「${current.name}」移出`); close(); }}/>
      )}
      {sheet && sheet.t==='add' && (
        <MAddToCollectionSheet workIds={sheet.workIds} onToast={setToast} onClose={close}/>
      )}
      <MToast text={toast}/>
    </div>
  );
}

/* ---------- 作品 tab：小说 / 剧本 / 画布 子 tab + 对应书架 ---------- */
function WorksScreen({kind, onKind, ...rest}){
  return (
    <div className="screen" data-screen-label="works">
      <div style={{flex:'0 0 auto', paddingTop:54, background:'var(--canvas)'}}>
        <div className="row" style={{height:44, padding:'0 8px', borderBottom:'1px solid var(--border-subtle)'}}>
          {M_KINDS.map(k=>{
            const on = k.k===kind;
            const Icon = I[k.icon];
            return (
              <div key={k.k} className="press" onClick={()=>onKind(k.k)}
                style={{flex:1, height:'100%', position:'relative', display:'flex', alignItems:'center', justifyContent:'center', gap:6,
                  fontSize:14, fontWeight:600, color:on?'var(--text-primary)':'var(--text-muted)'}}>
                <Icon s={17}/>{k.label}
                {on && <span style={{position:'absolute', left:'24%', right:'24%', bottom:-1, height:2, borderRadius:1, background:'var(--accent)'}}></span>}
              </div>
            );
          })}
        </div>
      </div>
      <div style={{flex:1, position:'relative', minHeight:0}}>
        <LibraryScreen key={kind} kind={kind} embedded {...rest}/>
      </div>
    </div>
  );
}

/* ---------- 首页：一句话开始创作 ---------- */
const M_HOME_MODES = [
  {key:'novel', label:'小说', icon:'books', kind:'novel', upload:'上传文本',
    placeholder:'输入一句故事灵感、人物或开篇冲突，立刻开始开书…',
    starters:['赛博修仙退婚流', '规则怪谈无限流', '古代种田科举日常', '蒸馏小说']},
  {key:'short_drama', label:'短剧', icon:'film', kind:'screenplay', upload:'上传文本',
    placeholder:'描述你想拍的短剧题材、核心人设或反转冲突，立即创建剧本…',
    starters:['闪婚隐富甜宠', '重生复仇爽剧', '悬疑密室反转', '职场逆袭黑马']},
  {key:'image', label:'图像', icon:'image', kind:'canvas', upload:'上传图片',
    placeholder:'描述画面主体、光影风格或构图灵感，也可以上传参考图直接创建画布…',
    starters:['国风角色立绘', '赛博城市概念', '治愈绘本插画', '极简产品海报']},
  {key:'video', label:'视频', icon:'video', kind:'canvas', upload:'上传素材',
    placeholder:'描述画面场景、镜头氛围或你想制作的视频创意，立即创建画布…',
    starters:['赛博雨夜追逐', '国风水墨武侠', '产品质感广告', '科幻废土预告']},
];

/* 最近作品行：缩略图（类型图标）+ 标题 + 类型 / 草稿标 + 更新时间。对应 shared/widgets/home/recent_work_card.dart。 */
function MHomeRecentRow({work, onOpen}){
  const kind = mKindOf(work);
  const meta = M_KINDS.find(k=>k.k===kind);
  const Icon = I[meta.icon];
  const badge = (label, c)=>(
    <span style={{flex:'0 0 auto', height:18, padding:'0 6px', borderRadius:'var(--r-sm)', display:'inline-flex', alignItems:'center',
      background:`color-mix(in srgb, ${c} 13%, transparent)`, color:c, fontSize:10.5, fontWeight:600}}>{label}</span>
  );
  return (
    <div className="card press" onClick={()=>onOpen(work)} style={{padding:12, display:'flex', alignItems:'center', gap:12}}>
      <div style={{width:44, height:44, flex:'0 0 auto', borderRadius:'var(--r-md)', background:'var(--surface-dim)', display:'flex', alignItems:'center', justifyContent:'center', color:'var(--text-muted)'}}>
        <Icon s={20}/>
      </div>
      <div className="col" style={{flex:1, minWidth:0, gap:6}}>
        <span style={{fontSize:13.5, fontWeight:600, color:'var(--text-primary)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{work.title}</span>
        <div className="row gap6" style={{minWidth:0}}>
          {badge(meta.label, 'var(--text-muted)')}
          {(work.draft || work.status==='草稿') && badge('草稿', 'var(--accent-amber)')}
          <span style={{fontSize:11, color:'var(--text-subtle)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis', marginLeft:2}}>{work.updated}</span>
        </div>
      </div>
      <I.chevR s={16} c="var(--text-subtle)"/>
    </div>
  );
}

/* 深链（截图用）：?tab=home&mode=novel|short_drama|image|video。首页始终读本机，不跟随设备切换。 */
function MHomeScreen({onOpenWork, onShowWorks}){
  const qs = new URLSearchParams(window.location.search);
  const [mode, setMode] = useState(()=> M_HOME_MODES.find(m=>m.key===qs.get('mode')) || M_HOME_MODES[0]);
  const [idea, setIdea] = useState('');
  const [focused, setFocused] = useState(false);
  const recent = mByRecent([...NOVELS, ...SP_MOBILE, ...M_CANVASES]).slice(0, 4);
  const iconBtn = {width:40, height:40, flex:'0 0 auto', borderRadius:'var(--r-md)', display:'flex', alignItems:'center', justifyContent:'center'};
  return (
    <div className="screen" data-screen-label="home">
      <div className="viewport" style={{padding:'74px 20px 28px'}}>
        <div className="row gap8">
          <I.spark s={22} c="var(--accent-amber)"/>
          <span className="display" style={{fontSize:22, fontWeight:700, color:'var(--text-primary)'}}>和 Reveric 一起创作</span>
        </div>

        <div className="seg" style={{marginTop:14}}>
          {M_HOME_MODES.map(m=>{
            const Icon = I[m.icon];
            return (
              <span key={m.key} className={"segopt press"+(mode.key===m.key?' active':'')} onClick={()=>setMode(m)}
                style={{display:'flex', alignItems:'center', justifyContent:'center', gap:5}}><Icon s={15}/>{m.label}</span>
            );
          })}
        </div>

        <div style={{marginTop:16, padding:12, borderRadius:'var(--r-xl)', background:'var(--surface-container)',
          border:'1px solid '+(focused?'color-mix(in srgb, var(--accent) 45%, transparent)':'var(--border-subtle)')}}>
          <span className="row gap6" style={{display:'inline-flex', height:28, padding:'0 10px', borderRadius:'var(--r-pill)', border:'1px solid var(--border-subtle)',
            background:'var(--surface)', fontSize:12, fontWeight:600, color:'var(--text-secondary)'}}>
            <I.model s={14}/>glm-5.3-flash · 高<I.caretD s={12}/>
          </span>
          <textarea value={idea} onChange={e=>setIdea(e.target.value)} onFocus={()=>setFocused(true)} onBlur={()=>setFocused(false)}
            placeholder={mode.placeholder} rows={4}
            style={{display:'block', width:'100%', boxSizing:'border-box', marginTop:10, border:'none', outline:'none', resize:'none', background:'transparent',
              fontFamily:'var(--sans)', fontSize:14.5, lineHeight:1.6, color:'var(--text-primary)'}}/>
          <div className="row" style={{justifyContent:'space-between', marginTop:8}}>
            <button className="press" aria-label={mode.upload} style={{...iconBtn, background:'var(--surface)', border:'1px solid var(--border-subtle)', color:'var(--text-secondary)'}}><I.clip s={18}/></button>
            <button className="press" aria-label="开始创作" style={{...iconBtn, border:'none', background:idea.trim()?'var(--accent)':'color-mix(in srgb, var(--accent) 45%, transparent)', color:'var(--on-accent)'}}><I.send s={18}/></button>
          </div>
        </div>

        <div className="row" style={{flexWrap:'wrap', gap:8, marginTop:14}}>
          {mode.starters.map(s=>(
            <span key={s} className="press" onClick={()=>setIdea(s)} style={{height:30, padding:'0 12px', display:'inline-flex', alignItems:'center', borderRadius:'var(--r-pill)',
              border:'1px solid var(--border-subtle)', background:'var(--surface)', fontSize:12.5, color:'var(--text-secondary)'}}>{s}</span>
          ))}
        </div>

        {recent.length > 0 && <>
          <div className="row" style={{justifyContent:'space-between', marginTop:24, marginBottom:10}}>
            <span style={{fontSize:13, fontWeight:600, color:'var(--text-secondary)'}}>最近作品</span>
            <span className="press" onClick={()=>onShowWorks(mode.kind)} style={{fontSize:12.5, fontWeight:600, color:'var(--accent-warm)', padding:'2px 6px'}}>查看全部</span>
          </div>
          <div className="col" style={{gap:10}}>
            {recent.map(w=><MHomeRecentRow key={w.id} work={w} onOpen={onOpenWork}/>)}
          </div>
        </>}
      </div>
    </div>
  );
}
/* ---------- 远程访问：书架标题处的设备切换 ---------- */
function MDevicePill({remote, onClick}){
  const Icon = remote ? I[remote.host.icon] : I.phone;
  return (
    <button className="press" onClick={onClick} aria-label="切换设备"
      style={{display:'inline-flex', alignItems:'center', gap:5, height:26, padding:'0 8px 0 9px', borderRadius:'var(--r-pill)', cursor:'pointer',
        border:'1px solid '+(remote?'color-mix(in srgb, var(--accent) 35%, transparent)':'var(--border-subtle)'),
        background: remote ? 'color-mix(in srgb, var(--accent) 10%, transparent)' : 'var(--surface)',
        color: remote ? 'var(--accent-warm)' : 'var(--text-secondary)', fontFamily:'var(--sans)', fontSize:12, fontWeight:600, maxWidth:220}}>
      <Icon s={14}/>
      <span style={{whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{remote ? remote.host.name : '本机'}</span>
      <I.caretD s={13}/>
    </button>
  );
}

/* 只读和连接路径放在设备切换面板里；书架顶部只在连接中断重连时短暂提示。 */
function MRemoteStrip(){
  return (
    <div className="row gap8" style={{margin:'0 20px 10px', padding:'7px 12px', borderRadius:'var(--r-lg)',
      background:'color-mix(in srgb, var(--warning) 10%, transparent)', fontSize:12, color:'var(--warning)'}}>
      <RemoteLinkDot link="reconnecting"/>
      <span style={{flex:1, minWidth:0, whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>连接中断，正在重连…</span>
    </div>
  );
}

/* 连不上：不显示为一直加载，说清可能原因 */
function MRemoteOffline({remote, onBackLocal}){
  const h = remote.host;
  const reasons = [
    ['wifiOff', '手机和电脑不在同一个网络'],
    ['moon', '电脑已休眠、关机，或 Reveric 没有运行'],
    ['lock', '电脑上的远程访问已关闭'],
    ['shield', '防火墙或本地网络权限拦截了连接'],
  ];
  return (
    <div className="viewport fade-in" style={{padding:'36px 24px 24px'}}>
      <div className="col" style={{alignItems:'center', gap:10, textAlign:'center'}}>
        <div style={{width:52, height:52, borderRadius:'var(--r-2xl)', background:'var(--surface-dim)', display:'flex', alignItems:'center', justifyContent:'center', color:'var(--text-subtle)'}}>
          <I.wifiOff s={24}/>
        </div>
        <span style={{fontSize:16, fontWeight:700, color:'var(--text-primary)'}}>连不上「{h.name}」</span>
        <span style={{fontSize:12.5, color:'var(--text-muted)'}}>{h.last ? '最近一次连接在 '+h.last+'。' : ''}正在每隔一段时间自动重试。</span>
      </div>
      <div className="slist" style={{marginTop:22}}>
        {reasons.map(([icon, t])=>{
          const Cmp = I[icon];
          return (
            <div key={t} className="srow" style={{cursor:'default'}}>
              <Cmp s={17} c="var(--text-muted)"/>
              <span style={{flex:1, fontSize:13.5, color:'var(--text-secondary)'}}>{t}</span>
            </div>
          );
        })}
      </div>
      <div className="row gap10" style={{marginTop:20}}>
        <button className="btn-ghost press" style={{flex:1, height:44}} onClick={onBackLocal}>切回本机</button>
        <button className="btn-accent press" style={{flex:1, height:44}}><I.refresh s={16}/>重试</button>
      </div>
    </div>
  );
}

/* 设备切换面板：本机 + 已配对的电脑 + 连接电脑 */
function MDeviceSheet({currentId, link, onClose, onPick, onPair, onManage}){
  const rows = [
    {id:'local', name:'本机', sub:REMOTE_LOCAL_NAME+' · 作品保存在这台手机上', icon:'phone'},
    ...REMOTE_HOSTS.map(h=>{
      // 当前连着的电脑显示实际路径（局域网直连 / 中转 / 正在重连），其余显示可达性。
      const cur = h.id===currentId && link ? REMOTE_LINK[link] : null;
      const dot = cur ? link : (h.online ? 'lan' : 'offline');
      const sub = cur ? cur.label+' · '+h.platform : h.online ? '局域网直连可用 · '+h.platform : '离线 · 最近连接 '+h.last;
      return {id:h.id, name:h.name, icon:h.icon, dot, sub, remote:true};
    }),
  ];
  return (
    <Sheet onClose={onClose} max="70%">
      <SheetHeader title="切换设备" sub="作品留在各自的设备上，手机只查看并指挥"
        right={<span className="press" onClick={onManage} style={{fontSize:13, fontWeight:600, color:'var(--accent-warm)'}}>管理</span>}/>
      <div style={{padding:'8px 10px 4px', overflowY:'auto'}}>
        {rows.map(r=>{
          const on = r.id===currentId;
          const Cmp = I[r.icon];
          return (
            <div key={r.id} className="press" onClick={()=>onPick(r.id)}
              style={{display:'flex', alignItems:'center', gap:12, padding:'11px 10px', borderRadius:'var(--r-lg)', background:on?'var(--selected)':'transparent'}}>
              <div style={{position:'relative', width:38, height:38, borderRadius:'var(--r-lg)', background:'var(--surface-dim)', display:'flex', alignItems:'center', justifyContent:'center', color:'var(--text-secondary)', flex:'0 0 auto'}}>
                <Cmp s={20}/>
                {r.remote && <span style={{position:'absolute', right:-2, bottom:-2, padding:2, borderRadius:'50%', background:'var(--canvas)', display:'flex'}}>
                  <RemoteLinkDot link={r.dot} size={8}/></span>}
              </div>
              <div className="col" style={{flex:1, gap:2, minWidth:0}}>
                <div className="row gap6" style={{minWidth:0}}>
                  <span style={{fontSize:14.5, fontWeight:600, color:'var(--text-primary)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{r.name}</span>
                  {r.remote && <span style={{display:'inline-flex', alignItems:'center', gap:3, flex:'0 0 auto', height:18, padding:'0 6px', borderRadius:'var(--r-pill)',
                    border:'1px solid var(--border-subtle)', fontSize:10.5, fontWeight:600, color:'var(--text-muted)'}}><I.lock s={10}/>只读</span>}
                </div>
                <span style={{fontSize:11.5, color:'var(--text-muted)', whiteSpace:'nowrap', overflow:'hidden', textOverflow:'ellipsis'}}>{r.sub}</span>
              </div>
              {on && <I.check s={18} c="var(--accent)"/>}
            </div>
          );
        })}
      </div>
      <div style={{padding:'6px 18px 24px'}}>
        <button className="btn-ghost press" onClick={onPair} style={{width:'100%', height:44}}><I.scan s={17}/>连接电脑</button>
      </div>
    </Sheet>
  );
}

Object.assign(window, { LibraryScreen, WorksScreen, MHomeScreen, mKindOf });
