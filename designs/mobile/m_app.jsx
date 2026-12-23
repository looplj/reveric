/* ============================================================
   App shell — 底部 4 tab + 全屏导航栈（push/pop overlay）
   tabs: 首页 / 作品 / AI / 设置（对应 lib/mobile/widgets/tab_bar.dart，默认落在首页）。
   首页是一句话开始创作（home_page.dart）；作品按 小说 / 剧本 / 画布 分子 tab（works_page.dart）。
   作品工作区、章节编辑器、聊天、管理与编辑等以全屏 overlay 推入。
   ============================================================ */

function TabBar({tab, setTab}){
  const tabs = [
    {k:'home', label:'首页', icon:I.home},
    {k:'works', label:'作品', icon:I.books},
    {k:'ai', label:'AI', icon:I.spark},
    {k:'settings', label:'设置', icon:I.gear},
  ];
  return (
    <div className="tabbar">
      {tabs.map(t=>{
        const Icon = t.icon;
        return (
          <div key={t.k} className={"tab press"+(tab===t.k?' active':'')} onClick={()=>setTab(t.k)}>
            <Icon s={24} sw={tab===t.k?2:1.6}/>
            <span>{t.label}</span>
          </div>
        );
      })}
    </div>
  );
}

// ?screen=usage 直接落到该页，方便单独看这一屏；?screen=locationDetail&id=lo2 落到地点详情。
const DEEP_SCREEN = new URLSearchParams(window.location.search).get('screen');

function App(){
  // ?tab=ai|settings|works 直接落到对应 tab（旧深链 ?tab=library 也认）；?screen=collection&id=<集合 id> 落到作品 tab 并选中该集合。
  // 连着电脑（?device=）也落到作品 tab：首页只读本机，作品 tab 才是设备切换的落点。
  const DEEP_QS = new URLSearchParams(window.location.search);
  const DEEP_COLLECTION = DEEP_SCREEN==='collection' ? DEEP_QS.get('id') : null;
  const deepTab = DEEP_QS.get('tab');
  const initialTab = DEEP_COLLECTION || DEEP_QS.get('device') ? 'works'
    : (deepTab==='library' ? 'works' : deepTab) || (DEEP_SCREEN ? 'settings' : 'home');
  const [tab, setTab] = useState(initialTab);
  // 作品 tab 的子 tab：?kind=novel|screenplay|canvas（旧深链 ?type=screenplay 也认）。
  const [worksKind, setWorksKind] = useState(()=>{
    const k = DEEP_QS.get('kind') || DEEP_QS.get('type');
    return M_KINDS.some(x=>x.k===k) ? k : 'novel';
  });
  const [stack, setStack] = useState(DEEP_SCREEN && !DEEP_COLLECTION ? [{t: DEEP_SCREEN, id: DEEP_QS.get('id'), novel: DEEP_SCREEN==='workspace' ? NOVELS[0] : undefined,
    section: DEEP_QS.get('section'), state: DEEP_QS.get('state'), sheet: DEEP_QS.get('sheet')}] : []); // array of route objects

  // 远程访问：?device=mbp|win 落到对应电脑的书架，&link=lan|relay|reconnecting|offline 指定连接态。
  const [deviceId, setDeviceId] = useState(()=> remoteHostOf(DEEP_QS.get('device')) ? DEEP_QS.get('device') : 'local');
  const [link, setLink] = useState(()=> DEEP_QS.get('link') || (remoteHostOf(DEEP_QS.get('device'))?.online === false ? 'offline' : 'lan'));
  const host = remoteHostOf(deviceId);
  const remote = host ? {host, link, setLink} : null;
  const switchDevice = (id)=>{
    const h = remoteHostOf(id);
    setDeviceId(h ? id : 'local');
    setLink(h && !h.online ? 'offline' : 'lan');
    setTab('works'); setStack([]);
  };

  const push = (route)=> setStack(s=>[...s, route]);
  const pop = ()=> setStack(s=>s.slice(0,-1));

  const openNovel = (novel)=> push({t:'workspace', novel});

  const openWork = (w)=> mIsCanvas(w) ? push({t:'chat', modeKey:'chat', novel:w})
    : w.proj ? push({t:'screenplay', proj:w.proj}) : openNovel(w);
  const continueWork = (w)=> mIsCanvas(w) ? push({t:'chat', modeKey:'chat', novel:w})
    : w.proj ? push({t:'screenplay', proj:w.proj}) : openChapter(w, {id:'c3', n:'03'});

  // 打开章节编辑器（c3 用 ACTIVE_CHAPTER，其余给占位正文）。
  const openChapter = (novel, ch)=> push({
    t:'editor', novel,
    chapter: ch.id==='c3' ? ACTIVE_CHAPTER : {...ch, summary:'（本章大纲待补充）', body:['（开始写作本章…）']},
  });

  // current novel for chat context (best-effort from stack)
  const currentNovel = [...stack].reverse().find(r=>r.novel)?.novel || NOVELS[0];

  // 打开某类内容实体的详情页（图鉴四类/设定/伏笔/大纲/地图/素材）
  const openEntity = (kind, entity, novel)=>{
    switch(kind){
      case 'world':                       return push({t:'worldDetail', entity});
      case 'item': case 'faction': case 'creature': case 'skill':
                                          return push({t:'entityDetail', kind, entity});
      case 'foreshadow':                  return push({t:'foreshadowDetail', entity});
      case 'outline':                     return push({t:'outlineDetail', entity, novel:novel||currentNovel});
      case 'location':                    return push({t:'locationDetail', entity});
      case 'material':                    return push({t:'materialDetail', entity});
      case 'character':                   return push({t:'charDetail', entity, novel:novel||currentNovel});
      default: return null;
    }
  };

  // 交叉引用跳转：{kind,id} → 解析为实体后打开对应详情（chapter → 章节编辑器）
  const openRef = (ref)=>{
    if(ref.kind==='chapter'){
      for(const v of VOLUMES){ const ch = v.items.find(c=>c.id===ref.id); if(ch){ openChapter(currentNovel, ch); return; } }
      return;
    }
    const lookup = {world:WORLD, item:ITEMS, faction:FACTIONS, creature:CREATURES,
      foreshadow:FORESHADOW, location:LOCATIONS, character:CHARACTERS}[ref.kind];
    const entity = lookup && lookup.find(x=>x.id===ref.id);
    if(entity) openEntity(ref.kind, entity);
  };

  // root content per tab
  let root;
  // 未知 tab（含旧深链 ?tab=home / ?tab=library）都落到作品 tab。
  if(tab==='ai'){
    root = <AIHub
      onOpenChat={(mk)=>push({t:'chat', modeKey:mk, novel:NOVELS[0]})}
      onOpenMode={(mk)=>push({t:'chat', modeKey:mk, novel:NOVELS[0]})}
      onOpenManage={(kind)=> kind==='skills' ? push({t:'agentSkills', home:true}) : push({t:'manage', kind})}/>;
  } else if(tab==='settings'){
    root = <SettingsScreen onOpen={(kind)=>push({t:kind})}/>;
  } else if(tab==='home'){
    // 首页始终读本机（home_page.dart 用 localSource），不跟随设备切换。
    root = <MHomeScreen onOpenWork={openWork} onShowWorks={(kind)=>{ setWorksKind(kind); setTab('works'); }}/>;
  } else {
    // 打开：小说进工作区，剧本进剧本工作台，画布进画布对话。
    // 继续写：小说直接进上次写到的章节，剧本进剧本工作台（工作台自己恢复到当前季 / 场），画布进对话。
    root = <WorksScreen kind={worksKind} onKind={setWorksKind}
      onOpen={openWork} onContinue={continueWork}
      initialCollection={DEEP_COLLECTION}
      remote={remote} onSwitchDevice={switchDevice}
      onOpenDevices={()=>push({t:'remoteDevices'})} onPair={()=>push({t:'remotePair'})}/>;
  }

  // top overlay route
  const renderRoute = (r)=>{
    switch(r.t){
      case 'workspace':
        return <WorkspaceScreen novel={r.novel} onExit={pop}
          onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:r.novel})}
          onOpenChapter={(ch)=>openChapter(r.novel, ch)}
          onOpenCharDetail={(e)=>push({t:'charDetail', entity:e, novel:r.novel})}
          onOpenEntity={(kind, e)=>openEntity(kind, e, r.novel)}
          onEditNovel={()=>{}}
          onOpenAgentRules={()=>push({t:'novelRules'})}
          onOpenAgentSkills={()=>push({t:'agentSkills', novel:r.novel})}
          onOpenMapStudio={(w)=>push({t:'mapStudio', world:w})}
          initialSection={r.section} remote={remote}/>;
      // 地图工作台：?screen=mapStudio&state=selected|generating|empty|review&sheet=designer|history|places
      case 'mapStudio':
        return <MapStudioScreen world={r.world} initialState={r.state} initialSheet={r.sheet} onBack={pop}
          onEditLocation={(p)=>{ const lo = LOCATIONS.find(x=>x.name===p.name); if(lo) push({t:'locationDetail', entity:lo}); }}/>;
      case 'editor':
        return <EditorScreen novel={r.novel} chapter={r.chapter} onBack={pop} remote={remote}
          onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:r.novel})}/>;
      case 'charDetail':  return <CharacterDetail entity={r.entity} onBack={pop} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:r.novel})}/>;
      case 'worldDetail': return <WorldDetail entity={r.entity} onBack={pop} onOpenRef={openRef} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:currentNovel})}/>;
      case 'entityDetail':return <EntityDetail kind={r.kind} entity={r.entity} onBack={pop} onOpenRef={openRef} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:currentNovel})}/>;
      case 'foreshadowDetail': return <ForeshadowDetail entity={r.entity} onBack={pop} onOpenRef={openRef} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:currentNovel})}/>;
      case 'outlineDetail':return <OutlineDetail entity={r.entity} onBack={pop} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:r.novel||currentNovel})}/>;
      case 'locationDetail': return <LocationDetail entity={r.entity || LOCATIONS.find(x=>x.id===r.id) || LOCATIONS[0]} onBack={pop} onOpenRef={openRef} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:currentNovel})}/>;
      case 'materialDetail': return <MaterialDetail entity={r.entity} onBack={pop} onOpenRef={openRef} onOpenChat={()=>push({t:'chat', modeKey:'chat', novel:currentNovel})}/>;
      case 'chat':        return <ChatScreen modeKey={r.modeKey} novelTitle={(r.novel||currentNovel).title} onBack={pop}
        remote={remote} initialReceipt={r.state}/>;
      // 剧本工作台（作品库里的剧本卡片进入），外壳与分区见 m_screenplay.jsx
      case 'screenplay':  return <SpWorkspaceScreen proj={r.proj} onBack={pop}/>;
      case 'manage':      return <ManageScreen kind={r.kind} onBack={pop} onOpenEdit={(kind,e)=>push({t:'edit', kind, entity:e})}/>;
      case 'edit':        return <EditPanel kind={r.kind} entity={r.entity} onBack={pop}/>;
      case 'providers':   return <ProvidersScreen onBack={pop}/>;
      case 'usage':       return <UsageScreen onBack={pop}/>;
      case 'language':    return <LanguageDetail onBack={pop}/>;
      case 'appearance':  return <AppearanceDetail onBack={pop}/>;
      case 'editorSettings': return <EditorDetail onBack={pop}/>;
      case 'novelRules':  return <NovelAgentRulesScreen onBack={pop} onOpenEdit={(e)=>push({t:'novelRuleEdit', entity:e})}/>;
      case 'novelRuleEdit': return <NovelAgentRuleEditScreen entity={r.entity} onBack={pop}/>;
      case 'novelSkills': return <NovelAgentSkillsScreen onBack={pop} onOpenEdit={(e)=>push({t:'novelSkillEdit', entity:e})}/>;
      case 'novelSkillEdit': return <NovelAgentSkillEditScreen entity={r.entity} onBack={pop}/>;
      case 'agentSkills': return <SkillSetupScreen novel={r.novel} home={r.home} onBack={pop}/>;
      // 远程访问：?screen=remoteDevices[&sheet=host]；?screen=remotePair&state=scan|waiting|done|unreachable|expired
      case 'remoteDevices': return <RemoteDevicesScreen currentId={deviceId} onBack={pop}
        onPair={()=>push({t:'remotePair'})} onSwitch={switchDevice}/>;
      case 'remotePair':  return <RemotePairScreen initialState={r.state} onBack={pop} onDone={()=>switchDevice('mbp')}/>;
      default:            return null;
    }
  };

  const top = stack[stack.length-1];

  return (
    <div className="stage">
      <div className="device">
        <div className="notch"></div>
        <StatusBar/>
        {top ? (
          <div className="slide-in" style={{position:'absolute', inset:0, zIndex:10}}>{renderRoute(top)}</div>
        ) : (
          <div style={{position:'absolute', inset:0, display:'flex', flexDirection:'column'}}>
            <div style={{flex:1, position:'relative', minHeight:0}}>{root}</div>
            <TabBar tab={tab} setTab={setTab}/>
          </div>
        )}
      </div>
    </div>
  );
}

ReactDOM.createRoot(document.getElementById('root')).render(<App/>);
