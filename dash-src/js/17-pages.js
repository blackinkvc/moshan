/* ---- 每张卡片的「进入」（2026-11-19 加）----
   卡片只是摘要，工具在别处：
   · 背后有独立服务的（看图/阅读/影音/巡检/本机工作/Token 价格追踪）→ 进那个服务，
     没起会先拉起（复用 wlGo，跟顶栏入口条同一套逻辑，不另写一遍）；
   · 没有独立页面的内容卡（待办/行程/日记/备忘/记账/设备/任务/流水/新闻磁盘/我的应用）
     → 合到一页：?v=more#<卡片id>，进来先滚到那张卡。
   入口就是标题本身（图标 + 名字合成一个链接），由 JS 现挂，不散落在 16 处 HTML 里，
   加卡片只改下面这张表。 */
const MORE = VIEW_MORE;           // 见文件开头：v=more 在读 TOKEN 那段就先记下来了

/* ---- 主工作台内部的「页面」（2026-11-19 六改）----
   以前：本机工作 / 巡检 点标题＝跳出去开一个新标签；记账 / 设备 / 任务只能挤在
   内容页里翻。用户要的是「它们都是主工作台的一页」。
   所以这里定一组同页视图：?v=flow / host / dev / ops，页壳、数据、渲染全复用，
   不新开窗口。本机工作那页的数据（机器 / 进程 / token）现在也由口袋自己采，
   8775 那个独立服务已经不存在了。
   每个功能仍然有自己的胶囊（顶栏药丸），点进去就是这一页 + 滚到它那张卡。 */
const PAGES = {
  flow: { title: '工作流水', ids: ['flowlog', 'ledger', 'transfer'] },
  /* Agent 监控（2026-11-29 第二次拆页，用户点的名）：
     上午刚把「本机工作」那批卡并进巡检，晚上看下来还是不对 —— 那一页上半答
     「这台机器还撑得住吗」，下半答「我在拿 agent 干什么」，两套数据源
     （/api/overview 与 /api/pulse）、二十多张全宽卡，一页要滚二十屏。
     按「机器」和「agent」重新切开：
       · 这一页只记 agent 的账 —— 谁在跑 / 说了什么 / 花了多少 token / 花了多少钱 /
         什么时候在干 / 知识攒在哪个空间；
       · 巡检只答机器与服务的死活。
     进程消耗留在巡检（它说的是内存，不是 agent），中台在做的事也留在巡检。 */
  host: { title: 'Agent 监控', ids: [
        // 谁在跑 / 任务
        'hostwork', 'wbtasks', 'hwtask',
        // 钱与 token
        'hwtok', 'hwbill', 'hwptok', 'hwpsec', 'hwagent',
        // 说了什么
        'hwprm', 'hwphr', 'hwlink',
        // 什么时候在干 / 节奏
        'hwcal', 'hwhod', 'hwscreen', 'hwtime', 'hwhour',
        // 知识攒在哪
        'hwstrat', 'hwindex'] },
  // 巡检只留「这台机器 / 上面跑的东西」。机器指标（hwkpi）2026-11-21 从本机工作挪到
  // 巡检：它答的是「机器还撑得住吗」，跟服务的死活是同一个问题。机器规格（mspec）
  // 2026-11-21 新增：巡检要说得清「这是台什么机器、上面装了些什么」。
  ops:  { title: '系统巡检', ids: ['ops', 'svcgrid', 'hwkpi', 'mspec', 'diskbrowse', 'inspLog', 'sysmap', 'fdocs', 'storm',
        'hwproc', 'hwmemday', 'pocketwork', 'lifecyc'] },
  /* 虫巢思维（2026-11-29 加）：它本来就有一整套自己的页面（8782/fleet：电脑巡检 /
     软件清单 / 远程锁定重启），拆成卡片等于把它的界面重写一遍。所以这一页不搬卡，
     中间铺一块整页舞台 —— 页壳、标签、回工作台跟别的页一样，内容走 /px/nest 反代。
     ids 留空 = 这一页没有卡（buildMorePage 见到 embed 就改铺 .more-emb）。 */
  nest: { title: '虫巢思维', ids: [],
          embed: { pid: 'nest', url: 'http://127.0.0.1:8782/fleet',
                   note: '电脑巡检 / 软件清单 / 远程锁定重启' } }
};
const VIEW_PAGE = (VIEW_V && PAGES[VIEW_V]) ? VIEW_V : '';
/* 胶囊 / 卡片 → 页面。没写进来的，仍然是「外部服务」或「内容页」。 */
const PAGE_OF = {
  flowlog: 'flow', ledger: 'flow', transfer: 'flow',
  host: 'host', hostwork: 'host', wbtasks: 'host', // Agent 监控这一页（含它那张总卡）
  ops: 'ops', inspect: 'ops',                    // inspect 是顶栏那颗「巡检」的 id
  nest: 'nest'                                   // 顶栏那颗「虫巢思维」药丸 → 这一页
};

const CARD_GO = {
  pocketwork: 'pocket', hostwork: 'page:host', collect: 'gallery', read: 'reader',
  ops: 'page:ops', media: 'media', llmcost: 'llmcost',
  todo: null, event: null, diary: null, memo: null, ledger: 'page:flow',
  transfer: 'page:flow',
  flowlog: 'page:flow', trends: null, apps: null, mspec: 'page:ops',
  // 月相是「天天扫一眼」的卡，没有单独的页面：显式 false = 标题不做成入口。
  // 顶栏那颗「月相」药丸照样有（服务端扫 data-tool 生成），点它滚到这张卡。
  moon: false,
};
/* 内容页里的顺序：今天的事 → 钱 → 任务 → 流水 → 杂项（设备/记账/传输已经各自成页） */
/* 内容页的默认顺序。简报排第一：它是「早上进来先看这一页」的东西，
   排在待办前面 —— 待办天天都在，简报一天只有一份。用户在这一页拖过的话
   （dash_pgorder）就按他拖的来。 */
const MORE_IDS = ['brief', 'todo', 'event', 'diary', 'memo', 'trends', 'apps'];

/* 内容页到底搬哪些卡 = 上面这张固定表 + 任何写了 data-tool 的卡片。
   这样「以后加一个纯卡片插件」只要在 section 上写三个 data-tool-* 属性：
   顶栏药丸（服务端扫）、进入按钮（下面 paintCardGo）、内容页（这里）全自动。
   少补一处就是「顶栏有药丸、点进去空页」，最难查的那种。 */
function moreIds() {
  const out = MORE_IDS.slice();
  [].forEach.call(document.querySelectorAll('main .card[data-card][data-tool]'), c => {
    const id = c.dataset.card;
    if (id && !PAGE_OF[id] && out.indexOf(id) < 0) out.push(id);
  });
  return out.filter(id => !PAGE_OF[id]);
}
const GO_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M7.5 16.5 16.5 7.5"/><path d="M9.5 7.5h7v7"/></svg>';

function pageHref(kind, card) {
  const u = new URL(location.href);
  u.searchParams.set('v', kind);
  u.hash = card ? '#card=' + card : '';
  return u.pathname + u.search + u.hash;
}

function moreHref(id) {
  const u = new URL(location.href);
  u.searchParams.set('v', 'more');
  // 用 #card= 而不是裸 #id：首页那套 takeHashCard → focusCard 的滚动/闪烁直接复用
  u.hash = id ? '#card=' + id : '';
  return u.pathname + u.search + u.hash;
}
function dashHref() {
  const u = new URL(location.href);
  u.searchParams.delete('v');
  u.hash = '';
  return u.pathname + u.search;
}

function paintCardGo() {
  [].forEach.call(document.querySelectorAll('.card[data-card]'), c => {
    const id = c.dataset.card;
    // 显式表优先（pocketwork 进的是 pocket，名字对不上）；没写进表的卡片，
    // 只要自己声明了 data-tool 就当插件卡，落内容页。
    const known = id in CARD_GO;
    if (known && CARD_GO[id] === false) return;      // 显式关闭入口（月相这种只摆着的卡）
    if (!known && !(c.dataset.tool || '').trim()) return;
    const h = c.querySelector('.card-h');
    if (!h || h.querySelector('.cto')) return;
    const app = known ? CARD_GO[id] : null;
    const name = (c.dataset.title || '').trim() || id;
    let b;
    if (app && app.indexOf('page:') === 0) {
      // 内部页面：不新开窗口、不拉服务，就是主工作台切一页
      b = document.createElement('a');
      b.href = pageHref(app.slice(5), id);
      b.title = '进入「' + name + '」页面';
    } else if (app) {                // 服务型：点了才解析地址，APPS 回来之前不绑死
      b = document.createElement('button');
      b.type = 'button';
      b.dataset.app = app;
      b.title = '进入「' + name + '」（没开会先拉起）';
    } else {                         // 内容型：直接是链接，能中键/新标签打开
      b = document.createElement('a');
      b.href = moreHref(id);
      b.title = '打开「' + name + '」的内容页';
    }
    b.className = 'cto';
    // 名字搬进链接里：点名字就是进这个工具。
    // 只吃 .ci 后面连续的文本节点，遇到别的元素（状态数字 .r、按钮）就停，
    // 不然会把标题栏右半边也变成可点区。
    // 图标**不搬**（2026-11-20 十二改）：形态开关要夹在「图标 → 名字」中间，
    // 而链接里塞 button 不合法（点一下还会连带触发导航），所以图标留在卡头上，
    // 链接从名字开始。代价只是图标本身不再可点 —— 名字和箭头还在。
    const ci = h.querySelector('.ci');
    const take = [];
    if (ci) {
      let n = ci.nextSibling;
      while (n && n.nodeType === 3) { take.push(n); n = n.nextSibling; }
    }
    take.forEach(x => b.appendChild(x));
    const ar = document.createElement('i');
    ar.innerHTML = GO_ICON;
    ar.setAttribute('aria-hidden', 'true');
    b.appendChild(ar);
    // 插在图标之后（没有图标就插最前），别抢到 logo 左边去
    h.insertBefore(b, ci ? ci.nextSibling : h.firstChild);
  });
}

/* 跨页深链：这类「去对面那页看细节」的入口，href 得带上令牌，不能在 HTML 里写死 */
function paintCrossLinks() {
  const a = $('hmachGo');                       // 这台机器 → 进程榜（巡检页）
  if (a) a.href = pageHref('ops', 'hwproc');
}

/* 服务型卡片的标题：地址与启动都交给 wlGo，跟入口条点一下的行为完全一致 */
document.addEventListener('click', e => {
  const b = e.target.closest('.cto[data-app]');
  if (!b) return;
  e.preventDefault();
  const id = b.dataset.app;
  const a = (APPS.builtin || []).find(x => x.id === id);
  if (!a) { toast('入口还在加载，稍等一下再点'); return; }
  wlGo(a.url, id, false);
});

/* 整页内嵌的舞台（虫巢思维）：只建一次 DOM，切页重建也无所谓 —— 主要是 iframe 重载一次。
   地址走 /px/<pid>/ 同源反代，插件页里的 /api/x 自动打给反代那头。
   没在线就把「启动它」摆出来：跟点卡片一个后果（起服务、起来后重载 iframe）。 */
function embedPageBlock(pg) {
  const cfg = PAGES[pg].embed;
  const a = (APPS.builtin || []).find(x => x.id === cfg.pid) || {};
  const raw = cfg.url || a.url || ('/px/' + encodeURIComponent(cfg.pid) + '/');
  const box = document.createElement('div');
  box.className = 'more-emb';
  box.innerHTML = '<div class="me-h"><b>' + esc(PAGES[pg].title) + '</b>'
    + '<span class="me-s">' + esc(a.note || cfg.note || '') + '</span>'
    + '<span class="me-st" id="meSt"></span>'
    + '<button type="button" class="me-b" id="meStart" hidden>启动它</button>'
    + '<button type="button" class="me-b" id="meReload">刷新</button>'
    + '<a class="me-b" href="' + esc(raw) + '" target="_blank" rel="noopener">新窗口打开</a></div>'
    + '<div class="me-f"><iframe title="' + esc(PAGES[pg].title) + '" '
    + 'referrerpolicy="no-referrer"></iframe></div>';
  const fr = box.querySelector('iframe');
  const st = box.querySelector('#meSt');
  const btnStart = box.querySelector('#meStart');
  const load = () => { fr.src = embedUrl(cfg.pid, raw); };
  load();
  box.querySelector('#meReload').addEventListener('click', () => {
    const u = embedUrl(cfg.pid, raw);
    fr.src = 'about:blank';
    setTimeout(() => { fr.src = u; }, 60);
  });
  if (a.up === false) { st.textContent = '没在线'; btnStart.hidden = false; }
  btnStart.addEventListener('click', async () => {
    btnStart.hidden = true;
    st.textContent = '正在启动…';
    try {
      const r = await api('/api/apps/launch', { method: 'POST', body: JSON.stringify({ id: cfg.pid, builtin: true }) });
      if (!r.ok) { st.textContent = r.error || '没启动起来'; btnStart.hidden = false; return; }
      st.textContent = '起来了';
      setTimeout(load, 1200);
      loadAll();
    } catch (e) { st.textContent = '启动失败：' + e.message; btnStart.hidden = false; }
  });
  return box;
}

function buildMorePage() {
  const main = document.querySelector('main');
  if (!main) return;
  document.body.classList.add('v-more');   // 顶区 / 三列 / 入口条全交给 CSS 收掉
  if (VIEW_PAGE) document.body.dataset.page = VIEW_PAGE;
  const wrap = document.createElement('div');
  wrap.className = 'more-wrap';
  // 页面视图只搬这一页的卡；内容页还是老样子，把所有内容卡合到一起
  // 顺序：用户在这页拖过的优先（dash_pgorder），没拖过就是 PAGES 里的默认序
  const ids = orderIds(VIEW_PAGE ? PAGES[VIEW_PAGE].ids.slice() : moreIds(), pageKey());
  // 本页被 × 拿掉的卡（dash_pghide）：还留在 main 里，但不摆；不藏起来它们会冒在 wrap 后面。
  // 右栏「本页卡片」会把它们列成「点一下加回」，所以这里只负责别让它们露脸。
  const hid = pageHide(pageKey());
  const showIds = ids.filter(id => hid.indexOf(id) < 0);
  ids.forEach(id => {
    if (hid.indexOf(id) < 0) return;
    const c = document.querySelector('[data-card="' + id + '"]');
    if (c) c.style.display = 'none';
  });

  // 页面视图（含内容页）：卡片大小都能调，所以尺寸不能一把抹掉 ——
  // 先按「这一页自己那份尺寸」落档（没存过就用本页默认），
  // 拖完仍然只写回这一页，不动首页那份布局。
  const pgSize = true;
  // 进程消耗 2026-11-21 多了一张时间轴折线，6 格高已经装不下（存档里还是 6 的话
  // 会变成卡内滚动）。只替它长这一次：打过标记就再也不动，之后你自己拖成多高都算数。
  try {
    if (!localStorage.getItem('dash_hwp_grow')) {
      const all = readJSON(LS_PGSZ, null) || {};
      const box = all[pageKey()];
      if (box && box.hwproc && box.hwproc[1] < 8) {
        box.hwproc = [box.hwproc[0], 8];
        writeJSON(LS_PGSZ, all);
      }
      localStorage.setItem('dash_hwp_grow', '1');
    }
  } catch (e) { /* 存档读不出来就按默认尺寸 */ }
  // 本体启停 2026-12-04 补了事件列表（9 行），7 格高装不下——card 是 overflow:hidden，
  // 最后一行会被裁掉半截。跟上面同一个手法：只替它长这一次。
  // 不按 pageKey 找：这张卡只在巡检页，但用户当时可能在首页，标记一样要打上。
  try {
    if (!localStorage.getItem('dash_life_grow')) {
      const all = readJSON(LS_PGSZ, null) || {};
      let dirty = false;
      Object.keys(all).forEach(k => {
        const b = all[k] && all[k].lifecyc;
        if (b && b[1] < 8) { all[k].lifecyc = [b[0], 8]; dirty = true; }
      });
      if (dirty) writeJSON(LS_PGSZ, all);
      localStorage.setItem('dash_life_grow', '1');
    }
  } catch (e) { /* 存档读不出来就按默认尺寸 */ }
  // 2026-11-29 并页迁移：本机工作那一页存过的「每卡尺寸」跟着搬到巡检页。
  // 不做这一步，用户这一年里拖出来的高度会在升级那一刻全部退回默认值。
  try {
    if (!localStorage.getItem('dash_pgsz_host_moved')) {
      const all = readJSON(LS_PGSZ, null) || {};
      if (all.host) {
        all.ops = Object.assign({}, all.host, all.ops || {});   // 两页都有的，巡检那份优先
        delete all.host;
        writeJSON(LS_PGSZ, all);
      }
      localStorage.setItem('dash_pgsz_host_moved', '1');
    }
  } catch (e) { /* 存档坏了就按默认尺寸 */ }
  // 2026-11-29 晚上又拆回两页了：并页那会儿把 host 的尺寸整段合进了 ops，
  // 现在按卡 id 搬回 host 那一份 —— 用户拖出来的高度不能因为一次拆页退回默认。
  try {
    if (!localStorage.getItem('dash_pgsz_host_split')) {
      const all = readJSON(LS_PGSZ, null) || {};
      const op = all.ops || {};
      const hs = all.host || (all.host = {});
      PAGES.host.ids.forEach(id => {
        if (op[id]) { if (!hs[id]) hs[id] = op[id]; delete op[id]; }
      });
      writeJSON(LS_PGSZ, all);
      localStorage.setItem('dash_pgsz_host_split', '1');
    }
  } catch (e) { /* 存档坏了就按默认尺寸 */ }
  const savedSz = pageSizes(pageKey()) || {};
  showIds.forEach(id => {
    const c = document.querySelector('[data-card="' + id + '"]');
    if (!c) return;
    c.style.display = '';            // 首页收起的卡片，这一页照样完整
    if (pgSize) {
      const d = savedSz[id] || pageDefSize(pageKey(), id);
      c.dataset.w = String(d[0]);
      c.dataset.h = String(d[1]);
      c.style.setProperty('--hcell', c.dataset.h);
    } else {
      delete c.dataset.w; delete c.dataset.h;
    }
    wrap.appendChild(c);
  });
  // 智能设备页：台账下面再铺一块「接入」——三条连接方式直接摆在页面上，
  // 不像首页那样只能从卡片角上的小按钮进浮层。只在页面视图里建，首页不长这块。
  const hero = document.createElement('div');
  hero.className = 'more-hero';
  // 名字从卡片自己身上取。注意这里 wrap 还没插进 main，document.querySelector
  // 是找不到已经搬进 wrap 的卡片的（会退成 id），必须查 wrap。
  const names = showIds.map(id => {
    const c = wrap.querySelector('[data-card="' + id + '"]');
    if (!c) return id;
    const raw = c.dataset.title || (c.querySelector('.card-h') || c).textContent || '';
    return raw.trim().replace(/\s*进入\s*$/, '') || id;
  });
  const title = VIEW_PAGE ? PAGES[VIEW_PAGE].title : '内容';
  let sub = names.filter(Boolean).filter(n => n !== title).join(' · ');
  if (!sub && VIEW_PAGE && PAGES[VIEW_PAGE].embed) sub = PAGES[VIEW_PAGE].embed.note || '';
  // 「回工作台」从页头搬进状态栏（2026-11-29，用户指的位置）：摆在「x/y 在线」
  // 那颗系统胶囊左边。它是导航不是页信息 —— 页头那行只留标题和右侧说明，
  // 返回跟「在线 / 记一句」同一行，视线不用在两条横条之间来回找。
  if (VIEW_PAGE) {
    const sysPill = $('tdSys');
    if (sysPill && !$('stbarBack')) {
      const back = document.createElement('a');
      back.id = 'stbarBack';
      back.className = 'stbar-back';
      back.href = dashHref();
      back.title = '回到工作台首页';
      back.innerHTML = '<svg viewBox="0 0 24 24" width="13" height="13" fill="none" '
        + 'stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">'
        + '<path d="M15 18l-6-6 6-6"/></svg><span>回工作台</span>';
      sysPill.parentNode.insertBefore(back, sysPill);
    }
  }
  // 右侧这份名单现在长到会被省略号截断，所以整份挂到 title 上，鼠标停一下能看全。
  hero.innerHTML = '<span class="mt">' + esc(title) + '</span>'
    + '<span class="mn" title="' + esc(sub) + '">' + esc(sub) + '</span>';
  main.insertBefore(hero, main.firstChild);
  // 页头下面那排胶囊（页面 + 本页卡片）2026-11-29 拆了：用户原话「所有页面
  // 这里面的胶囊入口都不要了」。理由也站得住 —— 换页在左栏「功能」里有、在顶上
  // 那排也有，本页的卡片在右栏「本页卡片」里有，这排是三份里最挤的一份。
  // 深链 #card=xxx 仍然照旧（下面那个 hashchange 监听没动）。
  // 整页内嵌的页（虫巢思维）：没有卡可搬，铺一块占满画面的舞台
  const emb = (VIEW_PAGE && PAGES[VIEW_PAGE].embed) ? embedPageBlock(VIEW_PAGE) : null;
  // 页脚（数据根 / 导出备份）要留在最下面：插在它前面，不然会跑到十张卡上头
  const foot = main.querySelector(':scope > .foot');
  const add = (n) => { if (foot) main.insertBefore(n, foot); else main.appendChild(n); };
  if (ids.length || !emb) add(wrap);
  if (emb) add(emb);
}

/* 页内胶囊点的是 #card=xxx：同文档只改 hash 不会重载，得自己滚过去 */
window.addEventListener('hashchange', () => {
  const m = /^#card=([A-Za-z0-9_-]+)$/.exec(location.hash);
  if (m) focusCard(m[1]);
});

/* 首次加载 + 60 秒轮询；窗口回到前台时立刻补一次 */
/* 首屏顺序：先把主题/布局定下来，再拉数据，避免卡片闪一下再跳位置 */
applyPrefs();
sideBoot();                       // 左侧列表收没收起，第一帧就要定下来，别闪一下再收起
paintCardGo();                    // 每张卡的标题先变成入口，别等数据
paintCrossLinks();                // 跨页深链（这台机器 → 进程榜）
applyHWTab();                     // 花费 / 用量 的选中态与显隐（本地记着上次那一档）
applyPKTab();                     // 口袋卡 任务 / 脚本 同上
if (MORE || VIEW_PAGE) { buildMorePage(); }
else { applyLayout(); homeGate(); settlePos(); initCardSw(); }
boardPaintBrand();            // 顶栏左上角显示当前这块板的名字（2026-11-29 多工作台）
if (!MORE && !VIEW_PAGE) boardPaintEmpty();
/* 顶栏那颗「工作台」＝回首页（在任何一页上都管用）。首页上点它只滚回顶上。 */
(function bindBrand() {
  const br = document.querySelector('.brand');
  if (!br) return;
  br.style.cursor = 'pointer';
  br.title = '回这块工作台的首页';
  br.addEventListener('click', () => {
    if (VIEW_PAGE || MORE) { location.href = boardHref(BOARDS.active); return; }
    window.scrollTo({ top: 0, behavior: 'smooth' });
  });
})();
railBoot();         // 卡片搬完 / 摆好之后再扫右边那列（页面视图的卡是 buildMorePage 搬的）
applyWlView();      // 视图按钮的选中态先定下来，别等数据回来才跳
applyWhView();
loadAll();
startTimer();
document.addEventListener('visibilitychange', () => {
  if (document.hidden) return;
  loadAll();                 // 切回来就重拉一次（不管有没有在编辑）
  startTimer();
});
window.addEventListener('beforeunload', e => {
  if (dirty) { e.preventDefault(); e.returnValue = ''; }
});
