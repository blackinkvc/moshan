/* 页面型入口：没有端口、没有进程，点一下就是主工作台切一页。
   挂进 builtin 里，顶栏那套顺序/收起/拖动就全都照用，不用另写一排行。 */
function pageApp(kind) {
  return {
    id: kind, name: PAGES[kind].title, kind: 'page', scope: 'page',
    glyph: kind === 'host' ? 'hostwork' : (kind === 'dev' ? 'devices' : (kind === 'ops' ? 'inspect' : 'flow')),
    note: '主工作台的一页', up: true, page: kind,
    // 弹窗里的分档：工作流水/智能设备是「打开来用」的，本机工作/巡检是运维面板。
    group: (kind === 'host' || kind === 'ops') ? 'plugin' : 'tool'
  };
}
/* 这几张卡已经归到插件页里（ledger / transfer → 工作流水），顶栏不再各占一颗药丸
   —— 页面里有它们自己的胶囊（见 buildMorePage 的 page-tabs），顶栏留给「页面」这一级。
   agenttasks 现在连卡都不是了（并进本机工作卡当第四档视图），留在这里只为把服务端
   扫出来的那颗旧药丸继续压住，否则点进去是空页。 */
const PAGE_CHILD = ['ledger', 'transfer', 'agenttasks'];
/* APPS 这一段是「全局导航」的唯一数据源：左栏、顶上药丸、我的应用卡都吃它。
   paint=false 时只灌数据不动左栏 —— renderApps 随后自己会 renderAppBar（内含 renderSide）。 */
function syncAppsNav(paint) {
  const A = (S && S.apps) || {};
  APPS.builtin = [pageApp('flow')].concat((A.builtin || []).filter(a => PAGE_CHILD.indexOf(a.id) < 0));
  // 「Agent 监控」这一页不需要另造一个页面型 app：服务端本来就下发一条 id=hostwork 的
  // builtin（名字就叫 Agent 监控），PAGE_OF[hostwork] = 'host' 会把它带到这一页、
  // 并让左栏那一行亮着。再 unshift 一条 pageApp('host') 只会让左栏多出同名第二条。
  APPS.custom = A.custom || [];
  if (paint !== false) renderSide();
}

function renderApps() {
  syncAppsNav(false);
  renderAppBar();

  const card = document.querySelector('.card[data-card="apps"]');
  if (card) {
    const show = APPS.custom.filter(x => x.card);
    card.dataset.empty = show.length ? '0' : '1';
    $('appsN').textContent = show.length ? show.length + ' 个' : '';
    setHTML($('appsList'), show.map(a => '<div class="aprow ' + (a.alive ? '' : 'down') + '">'
      + appTile(a)
      + '<span class="nm" title="' + esc(a.hint || a.target || '') + '">' + esc(a.name) + '</span>'
      + '<button type="button" class="go" data-launch="' + esc(a.id) + '">'
      + (a.alive ? '打开' : '找不到') + '</button></div>').join(''));
  }
  renderSetApps();
}

function renderSetApps() {
  const box = $('setApps');
  if (!box) return;
  if (!APPS.custom.length) {
    box.innerHTML = '<div class="set-row"><div class="sl"><b>还没有外部应用</b>'
      + '<span>顶栏最右边「＋ 插件」可以加一个进来</span></div></div>';
    return;
  }
  box.innerHTML = APPS.custom.map(a => '<div class="set-app" data-id="' + esc(a.id) + '">'
    + appTile(a)
    + '<span class="nm" title="' + esc(a.hint || a.target || '') + '">' + esc(a.name) + '</span>'
    + '<button class="sw" data-card-sw role="switch" aria-checked="' + (a.card ? 'true' : 'false')
    + '" data-on="' + (a.card ? 1 : 0) + '" aria-label="生成卡片" title="生成卡片"></button>'
    + '<button class="del" data-del>删除</button></div>').join('');
}

/* ---- 插件内嵌舞台（2026-11-27 加）----
   为什么不再 window.open：点「虫巢思维」这类插件会跳出去变成一个独立网页，
   回来就没有上下文了。改成在中台里铺一层，返回条一直在，插件页看起来就是中台的一页。
   地址走 /px/<插件>/ 同源反代（服务端 w6a::px），所以插件页里的 /api/x 自动对。 */
function embedUrl(pid, raw) {
  let path = '/', search = '';
  try {
    const u = new URL(raw || '/', location.origin);
    // 只取 path：协议、主机换成中台自己的，端口由反代那头决定。
    path = u.pathname || '/';
    search = u.search || '';
  } catch (e) { }
  const params = new URLSearchParams(search.replace(/^\?/, ''));
  params.delete('k');
  params.set('k', TOKEN);
  params.set('theme', document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light');
  return '/px/' + encodeURIComponent(pid) + path + '?' + params.toString();
}

/* 这条入口的页面其实是**另一个插件**代出的。
   被「炼化」进来的桌面应用（Hindsight / Orca / Desktop-Overlay）自己没有端口：
   port 是 null，url 指向炼化服务的 /a/<id>。拿它自己的 id 去反代是 /px/hindsight/…
   —— 那个 pid 没有端口，反代只会回 404。正确的 pid 是 url 端口对应的那个插件。
   2026-11-28：之前这里走 window.open，点开就是独立窗口，等于没炼化。 */
function hostPid(raw) {
  try {
    const u = new URL(raw || '', location.origin);
    if (!/^https?:$/.test(u.protocol)) return '';
    const port = u.port || (u.protocol === 'https:' ? '443' : '80');
    const hit = (APPS.builtin || []).find(x => x.port && String(x.port) === String(port) && x.id);
    return hit ? hit.id : '';
  } catch (e) { return ''; }
}

function embedStage() {
  let st = document.getElementById('embStage');
  if (st) return st;
  st = document.createElement('div');
  st.id = 'embStage';
  st.className = 'emb';
  st.hidden = true;
  st.innerHTML = '<div class="emb-h"><button type="button" class="bk" id="embBack">'
    + '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.2" '
    + 'stroke-linecap="round" stroke-linejoin="round"><path d="M15 18l-6-6 6-6"/></svg>回工作台</button>'
    + '<b id="embTitle"></b><span class="r"><a id="embOut" target="_blank" rel="noopener">在浏览器里打开</a></span></div>'
    + '<div class="emb-b"><iframe id="embFrame" title="插件"></iframe></div>';
  document.body.appendChild(st);
  st.querySelector('#embBack').addEventListener('click', closeEmbed);
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && !st.hidden) closeEmbed();
  });
  return st;
}

function openEmbed(pid, name, raw) {
  const st = embedStage();
  st.querySelector('#embTitle').textContent = name || pid;
  st.querySelector('#embOut').href = raw || ('/px/' + encodeURIComponent(pid) + '/');
  st.querySelector('#embFrame').src = embedUrl(pid, raw);
  st.hidden = false;
  requestAnimationFrame(() => st.classList.add('on'));
  // 打个记号，刷新还能回来（replaceState 不新增历史条目，免得返回键要按两次）
  try { history.replaceState(null, '', '#/px/' + pid); } catch (e) { }
}

function closeEmbed() {
  const st = document.getElementById('embStage');
  if (!st || st.hidden) return;
  st.classList.remove('on');
  setTimeout(() => {
    st.hidden = true;
    const f = st.querySelector('#embFrame');
    if (f) f.src = 'about:blank';           // 停掉插件页里的轮询，别在后台空转
  }, 180);
  try { history.replaceState(null, '', location.pathname + location.search); } catch (e) { }
}

/* 散落在卡片里的 `http://127.0.0.1:<插件端口>/…` 链接（空态那句「打开媒体墙 →」之类），
   点了也默认留在中台里 —— 否则从工作台点出去就变成一个浏览器标签，回来又得重新找。
   只认「本来就开新标签」且端口对得上插件清单的；外部站点、中台自己的相对路径、
   舞台右上角那个「在浏览器里打开」都不拦。 */
document.addEventListener('click', e => {
  const el = e.target && e.target.closest ? e.target.closest('a[href]') : null;
  if (!el || el.target !== '_blank' || el.id === 'embOut') return;
  const hp = hostPid(el.getAttribute('href'));
  if (!hp) return;
  const b = (APPS.builtin || []).find(x => x.id === hp);
  e.preventDefault();
  openEmbed(hp, (b && b.name) || hp, el.getAttribute('href'));
}, true);

/* 点一个插件：有端口的没开就先拉起，外部应用直接交给系统 open */
async function launchEntry(id, isBuiltin) {
  const a = (isBuiltin ? APPS.builtin : APPS.custom).find(x => x.id === id);
  if (!a) return;
  if (a.soon) { toast('「' + a.name + '」先占个位，还没做'); return; }
  // 主工作台内部的页面：切页，不新开窗口、也不去拉服务
  if (a.kind === 'page' || PAGE_OF[id]) {
    const pg = a.kind === 'page' ? a.page : PAGE_OF[id];
    // 这一页里真有这张卡才滚过去。整页内嵌的页（虫巢思维）没有卡，
    // 不带 id 也不会去 focusCard 一张不存在的卡（那会弹「被收起来了」）。
    const has = ((PAGES[pg] && PAGES[pg].ids) || []).indexOf(id) >= 0;
    if (VIEW_PAGE === pg) { if (has) focusCard(id); return; }   // 已经在这一页：滚过去就行
    location.href = pageHref(pg, (has && a.kind !== 'page') ? id : '');
    return;
  }
  if (!isBuiltin && a.kind === 'url') { window.open(a.target, '_blank', 'noopener'); return; }
  // 第三方程序（LocalSend 这种）：点一下＝启动它。它没有我们的端口，
  // 所以不能走下面「先开空标签等端口通」那条路 —— 那是给本地 web 服务准备的。
  if (isBuiltin && a.ext) {
    if (!a.installed) { toast('「' + a.name + '」还没装：加插件 → 第三方插件'); return; }
    if (a.up) {
      if (a.url) window.open(a.url, '_blank', 'noopener');
      else toast(a.name + ' 正在运行');
      return;
    }
    toast('正在启动 ' + a.name + '…');
    try {
      const r = await api('/api/apps/launch', { method: 'POST', body: JSON.stringify({ id, builtin: true }) });
      if (!r.ok) toast(r.error || '没启动起来');
      else {
        if (r.url) window.open(r.url, '_blank', 'noopener');
        toast(a.name + ' 已启动');
      }
    } catch (e) { toast('启动失败：' + e.message); }
    loadAll();
    return;
  }
  // 有端口的插件：在中台里铺一层打开（同源反代）。
  // 跨机器（配了 host）的也走这条：反代是**服务端**去请求，host 由
  // w6a::apps::plugin_host 自己读，本机浏览器不需要能直连那台机器。
  // （原先写 `a.port && !a.host`，于是 taskboard 这种挂在别台机器上的插件
  //   一点就被甩到浏览器，回来上下文全丢 —— 用户要的是默认都在中台里开。）
  if (isBuiltin && a.up) {
    if (a.port) { openEmbed(a.id, a.name, a.url); return; }
    // 没有端口、但页面由别的插件代出（炼化进来的桌面应用）：还是在中台里开。
    const hp = hostPid(a.url);
    if (hp) { openEmbed(hp, a.name, a.url); return; }
    // 真的反代不到（既没端口也没代出的插件）：才交给浏览器。
    window.open(a.url || '/', '_blank', 'noopener'); return;
  }

  // 内置服务没在线：就地拉起，起来后直接在舞台上打开。
  // 不再「先占一个空标签」—— openEmbed 是本地 DOM 操作，不会被浏览器拦，
  // 也就不需要那个写「正在启动…」的临时标签了。
  toast('正在启动 ' + a.name + '…');
  try {
    const r = await api('/api/apps/launch', { method: 'POST', body: JSON.stringify({ id, builtin: !!isBuiltin }) });
    if (r.ok && r.pending) {
      /* 影音室这类要扫盘的：端口还没通，别把舞台上挂一个打不开的地址 */
      toast(a.name + ' 正在扫盘，稍等再点');
    } else if (r.ok) {
      if (isBuiltin && r.url) {
        // 刚拉起来的也一样留在中台里（跨机器、炼化应用都能反代）。
        const pid = (a.port ? a.id : '') || hostPid(r.url);
        if (pid) openEmbed(pid, a.name, r.url);
        else window.open(r.url, '_blank', 'noopener');
      } else if (!isBuiltin) {
        toast('已打开 ' + a.name);
      }
      toast(a.name + (r.started ? ' 已启动' : ''));
    } else {
      toast(r.error || '没打开');
    }
  } catch (e) {
    toast('打开失败：' + e.message);
  }
  loadAll();
}

/* ---- 加插件弹窗 ---- */
let appTimer = null;

/* 弹窗顶部那排「插件清单」：按「小工具 / 内置插件 / 其他插件 / 外部应用」四档铺开，
   点一下放回左栏；已经在左栏的点一下反过来跳到那一行（顺带闪一下）。

   分档只认服务端给的 a.group，前端不猜 —— 猜出来的分档，用户看一眼没法解释。
   卡片自报的 data-tool 一律是小工具（写了 data-tool-group="other" 的除外）；
   有端口/启动脚本的插件默认归内置插件。 */
const APP_GROUPS = [
  ['tool', '小工具', '打开来用的：工作流水、日程、备忘录、行程、待办、便签、看图、阅读、影音…'],
  ['plugin', '内置插件', '工作台自己的能力与运维：口袋、巡检、Agent 监控、关注…'],
  ['other', '其他插件', '自己写的、自带数据与页面的：Token 价格追踪、智能设备、界面评审、游戏记录、月相、玄枢号看板、股权投资分析'],
  ['third', '第三方插件', '从目录里装进来的开源程序：LocalSend、IINA、Syncthing…'],
  ['ext', '外部应用', '粘贴进来的 App / 网址']
];

function renderAppPick() {
  const box = $('appPickList'), tag = $('appPickN');
  if (!box || !tag) return;
  const hid = (APP_LAYOUT && APP_LAYOUT.hidden) || [];
  const rows = APPS.builtin.map(a => ({ a: a, bi: true, g: a.ext ? 'third' : (a.group === 'tool' ? 'tool' : (a.group === 'other' ? 'other' : 'plugin')) }))
    .concat(APPS.custom.map(a => ({ a: a, bi: false, g: 'ext' })));
  const offN = rows.filter(r => hid.indexOf(r.a.id) >= 0).length;
  tag.textContent = offN ? offN + ' 个收起了' : '都在左栏';
  tag.className = 'md-n' + (offN ? ' hot' : '');
  box.innerHTML = APP_GROUPS.map(([g, name, hint]) => {
    const list = rows.filter(r => r.g === g);
    if (!list.length) return '';
    return '<div class="am-sec"><div class="am-grp" title="' + esc(hint) + '">' + name
      + '<span class="n">' + list.length + ' 个</span></div><div class="am-chips">'
      + list.map(r => {
        const on = hid.indexOf(r.a.id) < 0;
        const soon = !!r.a.soon;
        const tip = soon ? '「' + r.a.name + '」先占个位，还没做'
          : (on ? '「' + r.a.name + '」在左栏，点一下跳到它' : '点一下把「' + r.a.name + '」放回左栏');
        return '<button type="button" class="am-c" data-pick="' + esc(r.a.id) + '"'
          + ' data-on="' + (on ? 1 : 0) + '"' + (soon ? ' data-soon="1"' : '')
          + ' title="' + esc(tip) + '">'
          + (on ? '' : '<i>＋</i>') + '<span class="am-n">' + esc(r.a.name) + '</span>'
          + (soon ? '<em class="am-tag">占位</em>' : '') + '</button>';
      }).join('') + '</div></div>';
  }).join('');
}

/* 从「＋插件」里点一个已在左栏的入口：滚到它、闪一下。
   顶栏那排胶囊 2026-11-29 撤了（日常和编辑态都不铺），所以闪的是左栏那一行；
   左栏收起成 64px 图标条时也能闪（行还在，只是没名字）。 */
function flashEntry(id) {
  if (document.body.classList.contains('side-off')) sideToggle(true);   // 收着就先展开，否则用户看不见
  const w = document.querySelector('.side-row[data-side="' + id + '"]');
  if (!w) return;
  try { w.scrollIntoView({ block: 'nearest' }); } catch (e) { }
  w.classList.remove('flash'); void w.offsetWidth; w.classList.add('flash');
  setTimeout(() => w.classList.remove('flash'), 1300);
}

/* ---- 深链：#card=<id> 打开后直接滚到那张卡 ----
   记账这类「不是独立服务、只是工作台里一张卡」的工具靠它当入口：
   BUILTIN_APPS 里写 url=/dash#card=ledger，点一下就落到卡片上。
   取到就抹掉 hash，否则刷新会一直往回跳；单独监听 hashchange，
   这样「工作台已经开着、又从顶栏点记账」也能滚过去（同页只改 hash 不会重载）。 */
function takeHashCard() {
  const m = /^#card=([A-Za-z0-9_-]+)$/.exec(location.hash || '');
  if (!m) return '';
  try { history.replaceState(null, '', location.pathname + location.search); } catch (e) { /* 忽略 */ }
  return m[1];
}
function focusCard(id) {
  const el = document.querySelector('[data-card="' + id + '"]');
  const ent = APPS.builtin.find(x => x.id === id);
  if (!el) { toast('「' + ((ent && ent.name) || id) + '」这张卡被收起来了，去布局里打开'); return; }
  const go = (smooth) => {
    try { el.scrollIntoView({ block: 'center', behavior: smooth ? 'smooth' : 'auto' }); } catch (e) { }
  };
  go(true);
  // 首帧里卡片内容还在填（列表/图片回流，页面高度会再长），滚一次可能被
  // 当时的 maxScroll 卡住 —— 落定后再补一次，够位置就正好居中。
  setTimeout(() => go(false), 420);
  el.classList.remove('flash'); void el.offsetWidth; el.classList.add('flash');
  setTimeout(() => el.classList.remove('flash'), 1400);
}
window.addEventListener('hashchange', () => {
  const id = takeHashCard();
  if (id) focusCard(id);
});

if ($('appPickList')) {
  $('appPickList').addEventListener('click', e => {
    const b = e.target.closest('[data-pick]');
    if (!b) return;
    const id = b.dataset.pick;
    const ent = appEntry(id);
    if (!ent) { toast('这个插件已经不在了'); renderAppPick(); return; }
    if (ent.a.soon) { toast('「' + ent.a.name + '」先占个位，还没做'); return; }
    if (b.dataset.on === '0') {          // 收起的：放回左栏，弹窗留着方便连着加几颗
      appShow(id);                        // appShow → renderAppBar → 顺手重排左栏
      toast('已放回左栏：' + ent.a.name);
    } else {                             // 已经在左栏的：关窗跳过去
      closeAppModal();
      setTimeout(() => flashEntry(id), 220);
    }
  });
}

/* ---- 弹窗里两页：本机插件 / 外部应用 ----
   默认落在「本机插件」——用户说「我做了个新插件」时想加的多半是有端口的那个；
   外部应用那张表已经能装，切过去一眼就能找到。 */
let appTab = 'plugin';
function setAppTab(t) {
  appTab = ['plugin', 'repo', 'third', 'ext'].indexOf(t) >= 0 ? t : 'plugin';
  [].forEach.call(document.querySelectorAll('#appTabs .md-tab'), b => {
    b.classList.toggle('on', b.dataset.ptab === appTab);
  });
  $('ptabPlugin').hidden = appTab !== 'plugin';
  $('ptabRepo').hidden = appTab !== 'repo';
  $('ptabThird').hidden = appTab !== 'third';
  $('ptabExt').hidden = appTab !== 'ext';
  $('plSave').hidden = appTab !== 'plugin';
  $('appSave').hidden = appTab !== 'ext';
  $('appCancel').textContent = (appTab === 'third' || appTab === 'repo') ? '关闭' : '取消';
  if (appTab === 'third') extLoad(); else clearTimeout(extTimer);
  if (appTab === 'repo') repoLoad();
}
if ($('appTabs')) {
  $('appTabs').addEventListener('click', e => {
    const b = e.target.closest('[data-ptab]');
    if (b) setAppTab(b.dataset.ptab);
  });
}

/* ---- 第三方插件：目录 / 状态 / 装-开-退（2026-11-22 加）----
   这一页的动作全在行内，底下不放「添加」按钮 —— 每一行想要的动作不一样（没装→装，
   装了没加→加，加在跑→退），一个总按钮反而要用户自己挑。
   状态由服务端探（进程优先、端口兜底），前端只负责每 1.8 秒问一次。 */
let EXT = [];
let EXT_FIND = '';
let extTimer = null;
let EXT_DRAFT = null;

function extEntry(id) { return EXT.find(x => x.id === id); }
function extAdded(id) { return (APPS.builtin || []).some(a => a.ext === id); }

/* ---- 插件仓库（装配台的 GitHub 仓库，2026-11-29）----
   `store.json` 是 `tools/pluginctl.py index` 落在 `_工作台/store.json` 的索引：
   `repo` = 仓库在本机的克隆目录，`repo_url` = GitHub 地址，`plugins[].path` = 插件在仓库里的相对路径。
   装 = `POST /api/pack/install-path {path: repo + '/' + path}`：后端把仓库目录算作允许来处，
   所以和装配台那条 `pluginctl install <id> --lane live` 等价，且**断网也能装**（不依赖 GitHub 可达）。
   同一份再装一次就是更新 —— 已装的插件目录会被覆盖，清单跟着重写。 */
let REPO = null;

function vnum(v) {
  return String(v || '').replace(/^v/i, '').split(/[.\-+]/).map(x => parseInt(x, 10) || 0);
}
function vgt(a, b) {                     // a 比 b 新？
  const x = vnum(a), y = vnum(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const d = (x[i] || 0) - (y[i] || 0);
    if (d) return d > 0;
  }
  return false;
}

async function repoLoad(force) {
  const box = $('repoList');
  if (!box) return;
  if (!REPO || force) box.innerHTML = '<div class="ext-empty">读仓库索引…</div>';
  try {
    const r = await api('/api/pack/list');
    REPO = { store: (r && r.store) || null, have: (r && r.plugins) || [] };
    renderRepoList();
  } catch (e) {
    box.innerHTML = '<div class="ext-empty">读不到仓库索引：' + esc(e.message) + '</div>';
  }
}

function renderRepoList() {
  const box = $('repoList');
  if (!box) return;
  const st = REPO && REPO.store;
  const nm = $('repoName'), meta = $('repoMeta'), a = $('repoUrl');
  const have = {};
  ((REPO && REPO.have) || []).forEach(p => { have[p.id] = p; });

  if (!st || !Array.isArray(st.plugins) || !st.plugins.length) {
    if (nm) nm.textContent = '插件仓库';
    if (meta) meta.textContent = '';
    if (a) a.hidden = true;
    box.innerHTML = '<div class="ext-empty">本机还没有仓库索引。<br>'
      + '在装配台那边跑一次「重生成索引」（<code>tools/pluginctl.py index</code>），'
      + '它会把仓库目录抄进 <code>_工作台/store.json</code>，这里就能看到全部插件了。</div>';
    return;
  }
  if (nm) nm.textContent = st.name || '插件仓库';
  if (meta) {
    const t = st.updated_at ? String(st.updated_at).slice(5, 16).replace('T', ' ') : '';
    meta.textContent = st.plugins.length + ' 个' + (t ? ' · ' + t : '');
  }
  if (a) {
    if (st.repo_url) { a.hidden = false; a.href = st.repo_url; }
    else a.hidden = true;
  }

  const cats = {};
  (st.categories || []).forEach(c => { cats[c.id] = c.name; });

  box.innerHTML = st.plugins.map(p => {
    const mine = have[p.id];
    const cur = mine ? (mine.version || '') : '';
    const newer = !!mine && !!cur && vgt(p.version, cur);
    let badge, act;
    if (!mine) {
      badge = '<span class="ext-badge"><i></i>未装</span>';
      act = '<button type="button" class="ext-btn pri" data-repo="' + esc(p.id) + '">安装</button>';
    } else if (newer) {
      badge = '<span class="ext-badge run"><i></i>可更新</span>';
      act = '<button type="button" class="ext-btn pri" data-repo="' + esc(p.id) + '" title="'
        + esc('已装 ' + cur + ' → 仓库 ' + p.version) + '">更新</button>';
    } else {
      badge = '<span class="ext-badge run"><i></i>已装 ' + esc(cur || '?') + '</span>';
      act = '<button type="button" class="ext-btn" data-repo="' + esc(p.id) + '">重装</button>';
    }
    const cat = cats[p.category] || p.category || '';
    return '<div class="ext-card' + (mine ? ' on' : '') + '">'
      + '<span class="ai">' + (GLYPH[p.glyph] || GLYPH.plugin) + '</span>'
      + '<div class="ext-main"><div class="ext-t"><span class="nm">' + esc(p.name || p.id) + '</span>'
      + (cat ? '<i class="ext-cat">' + esc(cat) + '</i>' : '')
      + '<i class="ext-cat">v' + esc(p.version || '?') + '</i></div>'
      + '<div class="ext-n" title="' + esc(p.summary || '') + '">' + esc(p.summary || '') + '</div></div>'
      + '<div class="ext-act">' + badge + act + '</div></div>';
  }).join('');
}

if ($('repoList')) {
  $('repoList').addEventListener('click', async e => {
    const b = e.target.closest('[data-repo]');
    if (!b || b.disabled) return;
    const id = b.dataset.repo;
    const st = REPO && REPO.store;
    const it = st && (st.plugins || []).find(x => x.id === id);
    if (!it) return;
    const dir = [st.repo, it.path].filter(Boolean).join('/');
    const res = $('repoRes');
    if (!dir) {
      res.className = 'md-res bad';
      res.textContent = '仓库目录不明：store.json 里没有 repo 或这个插件的 path';
      return;
    }
    const old = b.textContent;
    b.disabled = true; b.textContent = '装中…';
    res.className = 'md-res';
    res.textContent = '正在从本机仓库目录装 ' + (it.name || id) + '…（大插件可能要一会儿）';
    try {
      const r = await api('/api/pack/install-path', {
        method: 'POST',
        body: JSON.stringify({ path: dir }),
        timeout: 180000,
      });
      if (!r || !r.ok) throw new Error((r && r.error) || '装失败');
      loadAll();                 // 左栏入口跟着刷新
      await repoLoad(true);      // 先重画列表（会把「装好了」冲掉），下面再写一次
      res.className = 'md-res ok';
      res.textContent = '装好了：' + (it.name || id) + ' 已写进插件清单，左栏点一下就能开。';
    } catch (err) {
      res.className = 'md-res bad';
      res.textContent = '装不上：' + ((err && err.message) || '没回应');
      b.disabled = false; b.textContent = old;
    }
  });
}

function extLoad() {
  clearTimeout(extTimer);
  api('/api/ext/list').then(r => {
    EXT = (r && r.catalog) || [];
    renderExtList();
    // 装是后台跑的（brew 可能几十秒）：只要还有在装的，就继续问
    if (EXT.some(x => x.task && x.task.state === 'running')) extTimer = setTimeout(extLoad, 1800);
  }).catch(e => {
    const box = $('extList');
    if (box) box.innerHTML = '<div class="ext-empty">读不到目录：' + esc(e.message) + '</div>';
  });
}

function renderExtList() {
  const box = $('extList');
  if (!box) return;
  const tag = $('extPickN');
  const kw = (EXT_FIND || '').trim().toLowerCase();
  const rows = kw ? EXT.filter(x => [x.name, x.note, x.desc, x.cat, x.id]
    .join(' ').toLowerCase().indexOf(kw) >= 0) : EXT;
  if (tag) tag.textContent = EXT.length ? (kw ? rows.length + ' / ' + EXT.length : EXT.length + ' 个') : '';
  if (!EXT.length) { box.innerHTML = '<div class="ext-empty">目录是空的</div>'; return; }
  if (!rows.length) {
    box.innerHTML = '<div class="ext-empty">没找到「' + esc(EXT_FIND) + '」—— 粘 .app 路径，或让下面的 AI 写一条</div>';
    return;
  }
  // 按用途分堆（服务端已经排好序，这里只在分类变化时插一条小标题）
  const catOf = x => x.custom ? '自加' : (x.cat || '其他');
  const counts = {};
  rows.forEach(x => { const k = catOf(x); counts[k] = (counts[k] || 0) + 1; });
  let prevCat = '';
  box.innerHTML = rows.map(it => {
    const added = extAdded(it.id);
    const s = it.state || {}, t = it.task || {};
    let txt = '未安装', cls = '';
    if (t.state === 'running') {
      // brew 在非 tty 下不吐进度条，只会在下载完才继续 —— 给个秒表，至少看得出没卡死
      const sec = t.started ? Math.max(0, Math.round((Date.now() - new Date(t.started).getTime()) / 1000)) : 0;
      txt = sec ? '装中 ' + sec + 's' : '装中…';
    }
    else if (s.installed) { txt = s.running ? '运行中' : '已装'; cls = s.running ? 'run' : ''; }
    else if (t.state === 'failed') { txt = '装失败'; cls = 'bad'; }
    let act;
    if (t.state === 'running') {
      act = '<button class="ext-btn" disabled>安装中</button>';
    } else if (!s.installed) {
      act = it.brew
        ? '<button class="ext-btn pri" data-extdo="install" data-extid="' + esc(it.id) + '">安装</button>'
        : '<button class="ext-btn" disabled title="没有 brew 配方，得手动装">手动装</button>';
    } else if (!added) {
      act = '<button class="ext-btn pri" data-extdo="add" data-extid="' + esc(it.id) + '">加进中台</button>';
    } else if (s.running) {
      act = '<button class="ext-btn" data-extdo="stop" data-extid="' + esc(it.id) + '">退出</button>';
    } else {
      act = '<button class="ext-btn pri" data-extdo="start" data-extid="' + esc(it.id) + '">启动</button>';
    }
    const log = (t.state === 'running' && t.lines && t.lines.length)
      ? '<div class="ext-log">' + esc(t.lines.slice(-3).join('\n')) + '</div>'
      : (t.state === 'failed' && t.lines && t.lines.length)
        ? '<div class="ext-log">' + esc(t.lines.slice(-2).join('\n')) + '</div>' : '';
    const c = catOf(it);
    const head = c === prevCat ? ''
      : '<div class="ext-cat-h">' + esc(c) + '<em>' + (counts[c] || 0) + '</em></div>';
    prevCat = c;
    return head + '<div class="ext-item">'
      + '<div class="ext-card' + (added ? ' on' : '') + '">'
      + '<span class="ai">' + (GLYPH[it.glyph] || GLYPH.ext) + '</span>'
      + '<div class="ext-main"><div class="ext-t"><span class="nm">' + esc(it.name) + '</span>'
      + '</div>'
      + '<div class="ext-n" title="' + esc(it.desc || it.note || '') + '">'
      + esc(it.note || it.desc || '') + '</div></div>'
      + '<div class="ext-act"><span class="ext-badge ' + cls + '"><i></i>' + esc(txt) + '</span>'
      + act + '</div></div>' + log + '</div>';
  }).join('');
}

if ($('extFind')) {
  let extFindT = null;
  $('extFind').addEventListener('input', () => {
    clearTimeout(extFindT);
    extFindT = setTimeout(() => { EXT_FIND = $('extFind').value || ''; renderExtList(); }, 110);
  });
}

if ($('extList')) {
  $('extList').addEventListener('click', async e => {
    const b = e.target.closest('[data-extdo]');
    if (!b || b.disabled) return;
    const id = b.dataset.extid, act = b.dataset.extdo;
    const it = extEntry(id) || {};
    b.disabled = true;
    try {
      if (act === 'install') {
        const r = await api('/api/ext/install', { method: 'POST', body: JSON.stringify({ id: id }) });
        if (!r.ok) toast(r.error || '装不上');
        else if (r.already) toast('已经装好了');
        else toast('开始装 ' + (it.name || id) + '…');
      } else if (act === 'add') {
        const r = await api('/api/ext/add', { method: 'POST', body: JSON.stringify({ id: id }) });
        if (!r.ok) toast(r.error || '加不进来');
        else {
          toast((r.already ? '本来就在中台里：' : '已加进中台：') + (r.plugin && r.plugin.name || it.name || id));
          await loadAll(); renderPluginList(); renderAppPick();
        }
      } else if (act === 'start' || act === 'stop') {
        toast(act === 'start' ? '正在启动…' : '正在退出…');
        const r = await api('/api/ext/' + act, { method: 'POST', body: JSON.stringify({ id: id }) });
        toast(r.ok ? (act === 'start' ? '已启动' : '已退出') : (r.error || '没成功'));
        loadAll();
      }
    } catch (err) { toast('操作失败：' + err.message); }
    finally { extLoad(); }
  });
}

/* ---- 用自己的 AI 写配方（2026-11-22）----
   中台不碰用户的 token：默认只给提示词 —— 用户拿去喂自己的模型，答案贴回来，
   这里负责抠 JSON、查 brew 包名、让用户确认，再落配方进中台。
   只有 _工作台/第三方插件-模型.json 里填了 key，才显示「让中台生成」那个按钮。 */
let EXT_AI_SPEC = null;
let EXT_AI_DRAFT = null;

function extAiSay(msg, cls) {
  const el = $('extAiRes');
  if (!el) return;
  el.className = 'ext-ai-hint' + (cls ? ' ' + cls : '');
  el.textContent = msg;
}

async function extAiLoadSpec(goal) {
  EXT_AI_SPEC = await api('/api/ext/spec?goal=' + encodeURIComponent(goal || ''));
  const g = $('extGenBtn');
  if (g) g.hidden = !EXT_AI_SPEC.model_configured;
  return EXT_AI_SPEC;
}

function extAiReset() {
  EXT_AI_DRAFT = null;
  const t = $('extAiText');
  if (t) t.value = '';
  const b = $('extParseBtn');
  if (b) b.textContent = '识别并加入';
  extAiSay('提示词存在 _工作台/第三方插件-Prompt.md，可自己改。');
}

if ($('extAi')) {
  $('extAi').addEventListener('toggle', () => {
    if ($('extAi').open && !EXT_AI_SPEC) extAiLoadSpec('').catch(() => {});
  });
}
if ($('extCopyPrompt')) {
  $('extCopyPrompt').addEventListener('click', async () => {
    const goal = ($('extGoal') && $('extGoal').value || '').trim();
    try {
      const s = await extAiLoadSpec(goal);
      const txt = s.prompt || '';
      let ok = false;
      try { await navigator.clipboard.writeText(txt); ok = true; } catch (e) { ok = false; }
      if (!ok) {
        // 剪贴板被拒（没 https / 没焦点）时兜底：塞进框里让用户自己 ⌘A ⌘C
        $('extAiText').value = txt;
        $('extAiText').focus(); $('extAiText').select();
        extAiSay('已经放进下面的框，按 ⌘A 全选再 ⌘C 复制。');
        return;
      }
      extAiSay('提示词已复制（' + txt.length + ' 字）。喂给任意模型，把回答粘下面。', 'ok');
      toast('提示词已复制');
    } catch (e) { extAiSay('拿不到提示词：' + e.message, 'bad'); }
  });
}
if ($('extGenBtn')) {
  $('extGenBtn').addEventListener('click', async () => {
    const goal = ($('extGoal') && $('extGoal').value || '').trim();
    if (!goal) { extAiSay('先写要加什么，模型才知道生成哪条配方', 'bad'); return; }
    extAiSay('模型在写…');
    $('extGenBtn').disabled = true;
    try {
      const r = await api('/api/ext/compose', { method: 'POST', body: JSON.stringify({ goal: goal }), timeout: 120000 });
      if (!r.ok) { extAiSay(r.error || r.hint || '没生成出来', 'bad'); return; }
      $('extAiText').value = r.raw || JSON.stringify(r.recipe, null, 1);
      EXT_AI_DRAFT = r.recipe;
      $('extParseBtn').textContent = '确认加入 ' + r.recipe.name;
      extAiSay('模型给了：' + r.recipe.name + (r.recipe.brew ? '（brew ' + r.recipe.brew + '）' : '')
        + '，再点一次确认加入。', 'ok');
    } catch (e) { extAiSay('生成失败：' + e.message, 'bad'); }
    finally { $('extGenBtn').disabled = false; }
  });
}
if ($('extAiText')) {
  // 改了粘贴内容就把上一次的草稿作废，免得确认时加进去的是旧的
  $('extAiText').addEventListener('input', () => {
    if (!EXT_AI_DRAFT) return;
    EXT_AI_DRAFT = null;
    $('extParseBtn').textContent = '识别并加入';
  });
}
async function extAiParse() {
  const v = ($('extAiText') && $('extAiText').value || '').trim();
  if (!v) { extAiSay('先把模型回答粘进来', 'bad'); return; }
  try {
    const r = await api('/api/ext/parse', { method: 'POST', body: JSON.stringify({ text: v }), timeout: 60000 });
    if (!r.ok) { EXT_AI_DRAFT = null; $('extParseBtn').textContent = '识别并加入'; extAiSay(r.error || '认不出来', 'bad'); return; }
    EXT_AI_DRAFT = r.recipe;
    $('extParseBtn').textContent = '确认加入 ' + r.recipe.name;
    const bits = [r.recipe.name + ' → ' + (r.recipe.app || r.recipe.cli || r.recipe.brew || '')];
    if (r.recipe.brew) bits.push('brew ' + (r.recipe.brew_kind === 'cask' ? '--cask ' : '') + r.recipe.brew);
    const w = (r.warnings || []).join('；');
    extAiSay(bits.join(' · ') + (w ? '　⚠ ' + w : '') + '　—— 再点一次确认。', 'ok');
  } catch (e) { extAiSay('识别失败：' + e.message, 'bad'); }
}
async function extAiAdd() {
  try {
    const r = await api('/api/ext/add', { method: 'POST', body: JSON.stringify({ recipe: EXT_AI_DRAFT }) });
    if (!r.ok) { extAiSay(r.error || '加不进来', 'bad'); return; }
    extAiSay('已加进中台：' + (r.plugin && r.plugin.name || EXT_AI_DRAFT.name) + '，顶栏能看到它了。', 'ok');
    EXT_AI_DRAFT = null;
    $('extAiText').value = '';
    $('extParseBtn').textContent = '识别并加入';
    await loadAll(); renderPluginList(); renderAppPick(); extLoad();
  } catch (e) { extAiSay('加不进来：' + e.message, 'bad'); }
}
if ($('extParseBtn')) {
  $('extParseBtn').addEventListener('click', () => { EXT_AI_DRAFT ? extAiAdd() : extAiParse(); });
}

/* 目录里没有的程序：粘 .app 路径就能加。识别出来先给用户看一眼再落盘，
   免得把「微信」这种跟中台没关系的东西一键塞进顶栏。 */
async function extPreview(txt) {
  const res = $('extRes'), v = (txt || '').trim();
  EXT_DRAFT = null;
  if (v.length < 2) {
    res.className = 'md-res';
    res.textContent = '认得出就能加：装法按 .app 本身，不依赖 brew。';
    return;
  }
  try {
    const r = await api('/api/ext/preview', { method: 'POST', body: JSON.stringify({ text: v }) });
    if (r.ok) {
      EXT_DRAFT = r.recipe;
      res.className = 'md-res ok';
      res.innerHTML = '认出来了：<b>' + esc(r.recipe.name) + '</b><br>'
        + '<span style="color:var(--tx3)">' + esc(r.app) + '</span><br>按回车加进中台。';
    } else {
      res.className = 'md-res bad';
      res.textContent = r.error || '认不出这个';
    }
  } catch (err) {
    res.className = 'md-res bad';
    res.textContent = '识别失败：' + err.message;
  }
}
let extTyping = null;
if ($('extText')) {
  $('extText').addEventListener('input', () => {
    clearTimeout(extTyping);
    const v = $('extText').value;
    extTyping = setTimeout(() => extPreview(v), 400);
  });
  $('extText').addEventListener('keydown', async e => {
    if (e.key !== 'Enter') return;
    e.preventDefault();
    if (!EXT_DRAFT) { await extPreview($('extText').value); if (!EXT_DRAFT) return; }
    try {
      const r = await api('/api/ext/add', { method: 'POST', body: JSON.stringify({ recipe: EXT_DRAFT }) });
      if (!r.ok) { $('extRes').className = 'md-res bad'; $('extRes').textContent = r.error || '加不进来'; return; }
      $('extRes').className = 'md-res ok';
      $('extRes').textContent = '已加进中台：' + (r.plugin && r.plugin.name || EXT_DRAFT.name);
      $('extText').value = ''; EXT_DRAFT = null;
      await loadAll(); renderPluginList(); renderAppPick(); extLoad();
    } catch (err) {
      $('extRes').className = 'md-res bad';
      $('extRes').textContent = '加不进来：' + err.message;
    }
  });
}

/* 已经加过的第三方插件（source=plugin）：列在表单下面，能就地删。
   内置的不在这里 —— 删了页面上还是会出现（BUILTIN_APPS 里写死的），
   只给「从顶栏收起来」（×）那条路，免得删完又冒出来像见了鬼。 */
let plArmed = '';
/* 新加的插件归哪一档。默认「内置插件」—— 会跑服务的多；纯卡片的自己点「小工具」，
   自己写的独立应用（自带数据 + 一套页面）点「其他插件」。 */
let plGroup = 'plugin';
function setPlGroup(g) {
  plGroup = (g === 'tool' || g === 'other') ? g : 'plugin';
  [].forEach.call(document.querySelectorAll('#plGroup .am-c'), b => {
    const on = b.dataset.grp === plGroup;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}
if ($('plGroup')) {
  $('plGroup').addEventListener('click', e => {
    const b = e.target.closest('[data-grp]');
    if (b) setPlGroup(b.dataset.grp);
  });
}

function renderPluginList() {
  const box = $('plList');
  if (!box) return;
  const mine = (APPS.builtin || []).filter(a => a.source === 'plugin');
  if (!mine.length) { box.innerHTML = ''; return; }
  box.innerHTML = '<div class="md-l" style="margin-top:2px">我加的插件 <span class="md-n">'
    + mine.length + ' 个</span></div>'
    + mine.map(a => '<div class="pl-row" data-pl="' + esc(a.id) + '">'
      + appTile(a) + '<span class="nm">' + esc(a.name) + '</span>'
      + '<span class="pt">' + (a.soon ? '占位' : (a.ext ? '程序' : (a.port ? a.port : '卡片'))) + '</span>'
      + '<button type="button" class="del" data-pldel' + (plArmed === a.id ? ' data-armed="1"' : '')
      + '>' + (plArmed === a.id ? '真的删' : '删除') + '</button></div>').join('');
}

if ($('plList')) {
  $('plList').addEventListener('click', async e => {
    const b = e.target.closest('[data-pldel]');
    if (!b) return;
    const row = b.closest('.pl-row');
    const id = row && row.dataset.pl;
    if (!id) return;
    if (plArmed !== id) { plArmed = id; renderPluginList(); return; }
    plArmed = '';
    try {
      const r = await api('/api/plugins/remove', { method: 'POST', body: JSON.stringify({ id: id }) });
      if (!r.ok) { toast(r.error || '删不掉'); return; }
      toast('已删除插件');
      await loadAll();
      renderPluginList();
    } catch (err) { toast('删不掉：' + err.message); }
  });
}

/* 图标下拉：写死这几颗比让用户猜名字强，认不出的名字服务端会退到通用图标 */
function fillGlyphOptions(sel) {
  if (!sel || sel.options.length) return;
  sel.innerHTML = Object.keys(GLYPH_LABEL).map(k =>
    '<option value="' + k + '">' + esc(GLYPH_LABEL[k]) + '</option>').join('');
}

function openAppModal(tab) {
  if (drawerOpen) closeDrawer();
  // 外部应用那页
  $('appText').value = ''; $('appName').value = ''; $('appCardChk').checked = true;
  $('appName').placeholder = '留空就用应用自己的名字';
  $('appRes').className = 'md-res';
  $('appRes').textContent = '应用名、.app 全路径、bundle id、网址都认；也认 open -a "xxx" 这种写法';
  // 本机插件那页
  $('plName').value = ''; $('plPort').value = ''; $('plUrl').value = '';
  $('plCmd').value = '';
  $('plRes').className = 'md-res';
  $('plRes').textContent = '加完立刻进左栏，不用重启口袋。清单存在 _工作台/plugins.json，也能手改。';
  // 第三方插件那页
  $('extText').value = ''; EXT_DRAFT = null;
  $('extRes').className = 'md-res';
  $('extRes').textContent = '认得出就能加：装法按 .app 本身，不依赖 brew。';
  // 插件仓库那页
  $('repoRes').className = 'md-res';
  $('repoRes').textContent = '装好的插件立刻进左栏；已装的再点一次就是更新。';
  fillGlyphOptions($('plGlyph'));
  $('plGlyph').value = 'plugin';
  plArmed = '';
  setPlGroup('plugin');
  renderAppPick();
  renderPluginList();
  extAiReset();
  if ($('extFind')) $('extFind').value = '';
  EXT_FIND = '';
  setAppTab(tab || 'plugin');
  $('appScrim').hidden = false;
  const m = $('appModal');
  m.hidden = false;
  requestAnimationFrame(() => { $('appScrim').classList.add('on'); m.classList.add('on'); });
  setTimeout(() => {
    if (appTab === 'repo') return;          // 仓库那页没有输入框，别去 focus 隐藏元素
    const f = appTab === 'plugin' ? $('plName') : (appTab === 'third' ? $('extText') : $('appText'));
    f.focus();
  }, 70);
}
function closeAppModal() {
  const m = $('appModal'), s = $('appScrim');
  if (m.hidden) return;
  m.classList.remove('on'); s.classList.remove('on');
  setTimeout(() => { m.hidden = true; s.hidden = true; }, 200);
  clearTimeout(appTimer);
  clearTimeout(extTimer);
}

$('appText').addEventListener('input', () => {
  clearTimeout(appTimer);
  const v = $('appText').value.trim();
  if (v.length < 2) {
    $('appRes').className = 'md-res';
    $('appRes').textContent = '应用名、.app 全路径、bundle id、网址都认';
    return;
  }
  $('appRes').className = 'md-res';
  $('appRes').textContent = '识别中…';
  appTimer = setTimeout(async () => {
    try {
      const r = await api('/api/apps/preview', { method: 'POST', body: JSON.stringify({ text: v }) });
      if (r.ok) {
        const kind = { app: '应用', appname: '应用', bundle: '应用（bundle）', url: '网址', path: '文件/文件夹' }[r.kind] || r.kind;
        $('appRes').className = 'md-res ok';
        $('appRes').innerHTML = '识别为 <b>' + esc(kind) + '</b> · ' + esc(r.name)
          + (r.target && r.target !== r.name ? '<br><span style="color:var(--tx3)">' + esc(r.target) + '</span>' : '');
        if (!$('appName').value) $('appName').placeholder = r.name;
      } else {
        $('appRes').className = 'md-res bad';
        $('appRes').textContent = r.error || '看不懂这个';
      }
    } catch (e) {
      $('appRes').className = 'md-res bad';
      $('appRes').textContent = '识别失败：' + e.message;
    }
  }, 400);
});

/* 加一个本机插件：只写 plugins.json，服务端不用重启，刷新数据就出现在左栏。
   校验放在服务端（_norm_plugin），前端只挡「啥都没填」这一种。 */
$('plSave').addEventListener('click', async () => {
  const body = {
    name: $('plName').value.trim(),
    port: $('plPort').value.trim(),
    url: $('plUrl').value.trim(),
    cmd: $('plCmd').value.trim(),
    glyph: $('plGlyph').value,
  };
  if (!body.name) { $('plRes').className = 'md-res bad'; $('plRes').textContent = '先给它起个名字'; $('plName').focus(); return; }
  if (!body.port && !body.url) {
    $('plRes').className = 'md-res bad';
    $('plRes').textContent = '端口和地址至少填一个（只做卡片的话在卡片上写 data-tool）';
    $('plPort').focus(); return;
  }
  const b = $('plSave');
  b.disabled = true;
  try {
    const r = await api('/api/plugins/add', { method: 'POST', body: JSON.stringify(body) });
    if (!r.ok) { $('plRes').className = 'md-res bad'; $('plRes').textContent = r.error || '加不上'; return; }
    closeAppModal();
    toast('已加插件：' + r.plugin.name
      + (r.plugin.overrode ? '（覆盖了内置那一行）' : '（排在最后，≡ 布局里能拖到前面）'));
    await loadAll();
  } catch (e) {
    $('plRes').className = 'md-res bad';
    $('plRes').textContent = '加不上：' + e.message;
  } finally {
    b.disabled = false;
  }
});

$('appSave').addEventListener('click', async () => {
  const text = $('appText').value.trim();
  if (!text) { toast('先粘贴点东西进来'); return; }
  const b = $('appSave');
  b.disabled = true;
  try {
    const r = await api('/api/apps/add', {
      method: 'POST',
      body: JSON.stringify({ text: text, name: $('appName').value.trim(), card: $('appCardChk').checked })
    });
    if (!r.ok) { toast(r.error || '添加失败'); return; }
    closeAppModal();
    toast('已添加：' + r.item.name);
    await loadAll();
  } catch (e) {
    toast('添加失败：' + e.message);
  } finally {
    b.disabled = false;
  }
});
$('appClose').addEventListener('click', closeAppModal);
$('appCancel').addEventListener('click', closeAppModal);
$('appScrim').addEventListener('click', closeAppModal);
$('appsAddMore').addEventListener('click', () => openAppModal('ext'));   // 那张卡就是外部应用
$('setAddApp').addEventListener('click', () => openAppModal('ext'));

$('appBar').addEventListener('click', e => {
  const am = e.target.closest && e.target.closest('.app-tools [data-amv]');
  if (am) {
    const w = am.closest('.app-wrap');
    if (w) { e.preventDefault(); appMove(w.dataset.id, am.dataset.amv); }
    return;
  }
  if (e.target.closest('#btnAddApp')) { openAppModal(); return; }
  const b = e.target.closest('.app-b[data-app]');
  if (b && !editing) launchEntry(b.dataset.app, b.dataset.bi === '1');
});

$('appsList').addEventListener('click', e => {
  const b = e.target.closest('[data-launch]');
  if (b) launchEntry(b.dataset.launch, false);
});

/* 设置里的外部应用管理：卡片开关 + 两段式删除 */
$('setApps').addEventListener('click', async e => {
  const row = e.target.closest('.set-app');
  if (!row) return;
  const a = APPS.custom.find(x => x.id === row.dataset.id);
  if (!a) return;

  const sw = e.target.closest('[data-card-sw]');
  if (sw) {
    sw.dataset.on = sw.dataset.on === '1' ? '0' : '1';
    sw.setAttribute('aria-checked', sw.dataset.on === '1' ? 'true' : 'false');
    try {
      await api('/api/apps/update', { method: 'POST', body: JSON.stringify({ id: a.id, card: sw.dataset.on === '1' }) });
      await loadAll();
    } catch (err) { toast('改不了：' + err.message); }
    return;
  }

  const del = e.target.closest('[data-del]');
  if (del) {
    if (del.dataset.armed !== '1') {
      del.dataset.armed = '1';
      del.textContent = '确认删除';
      setTimeout(() => { if (del.isConnected) { del.dataset.armed = '0'; del.textContent = '删除'; } }, 4000);
      return;
    }
    try {
      const r = await api('/api/apps/remove', { method: 'POST', body: JSON.stringify({ id: a.id }) });
      if (!r.ok) { toast(r.error || '删不掉'); return; }
      toast('已删除 ' + a.name);
      await loadAll();
    } catch (err) { toast('删不掉：' + err.message); }
  }
});

/* ---- 绑定 ---- */
/* 工作记录：切筛选 / 展开某条 ×N / 收起-展开全部 / 补记 */
$('wlTabs').addEventListener('click', e => {
  const b = e.target.closest('[data-wl]');
  if (!b) return;
  wlFilter = b.dataset.wl;
  wlOpen = false;
  renderWorklog();
});
$('wlSearch').addEventListener('input', e => {
  wlQuery = e.target.value || '';
  wlOpen = false;                 // 搜出新结果时先按 6 条露，别让上一屏的展开态带过来
  renderWorklog();
});
$('wlView').addEventListener('click', e => {
  const b = e.target.closest('[data-wlv]');
  if (b) setWlView(b.dataset.wlv);
});
/* 一条记录上有三个靶子，优先级从「最具体」往「最笼统」判：
   ① 行尾 ↗ 按钮 → 打开成果（图集 / 文章 / 失败那条的原链接）
   ② 子任务的链接行 → 打开那一次的结果
   ③ ×N / ▾ 小三角 → 展开这一条的明细
   ④ 点整行 → 有明细就展开；没明细的纯记录才当跳转（老行为，别丢） */
function wlToggle(id, render) {
  wlExpanded.has(id) ? wlExpanded.delete(id) : wlExpanded.add(id);
  render();
}
function wlRowClick(e, render) {
  const go = e.target.closest('[data-wlgo]');
  if (go) { wlGo(go.dataset.go, go.dataset.goapp || '', go.dataset.gosame === '1'); return true; }
  const kid = e.target.closest('.wl-kid[data-go]');
  if (kid) { wlGo(kid.dataset.go, kid.dataset.goapp || '', kid.dataset.gosame === '1'); return true; }
  const cnt = e.target.closest('[data-wlkid]');
  if (cnt) { wlToggle(cnt.dataset.wlkid, render); return true; }
  const xp = e.target.closest('[data-wlx]');
  if (xp) { wlToggle(xp.dataset.wlx, render); return true; }
  const row = e.target.closest('[data-go]');
  if (row) { wlGo(row.dataset.go, row.dataset.goapp || '', row.dataset.gosame === '1'); return true; }
  return false;
}
$('wlList').addEventListener('click', e => wlRowClick(e, renderWorklog));

/* 点一条记录：同页锚点就地滚过去；别的一律开新标签。
   目标服务没起时先占一个空标签再拉起 —— 异步回来再 window.open 会被浏览器拦。 */
async function wlGo(url, app, same) {
  if (!url) return;
  if (same) {
    const m = /^#card=([A-Za-z0-9_-]+)$/.exec(url);
    if (m) { try { history.replaceState(null, '', location.pathname + location.search + url); } catch (e) { } focusCard(m[1]); }
    return;
  }
  const a = app ? (APPS.builtin || []).find(x => x.id === app) : null;
  if (!a || a.up) { window.open(url, '_blank', 'noopener'); return; }
  let w = window.open('', '_blank');
  if (w) {
    try {
      w.document.write('<title>正在启动…</title><body style="font:15px -apple-system,sans-serif;padding:40px;color:#555">正在启动 '
        + esc(a.name) + '…</body>');
    } catch (e) { /* 忽略 */ }
  }
  toast('正在启动 ' + a.name + '…');
  try {
    const r = await api('/api/apps/launch', { method: 'POST', body: JSON.stringify({ id: app, builtin: true }) });
    if (r.ok && r.pending) {
      if (w) w.close();
      toast(a.name + ' 正在扫盘，稍等再点');
    } else if (r.ok) {
      if (w) w.location.href = url; else window.open(url, '_blank', 'noopener');
      toast(a.name + (r.started ? ' 已启动' : ''));
    } else {
      if (w) w.close();
      toast(r.error || '打不开');
    }
  } catch (err) {
    if (w) w.close();
    toast('打开失败：' + err.message);
  }
  loadAll();
}
$('wlMore').addEventListener('click', () => { wlOpen = !wlOpen; renderWorklog(); });
/* 中台卡：切插件（全部 / 口袋 / 虫巢 / 设备 / 游戏 …）。跟「全部/进行中/失败/AI」
   叠加，不互相清除 —— 用户想看的就是「虫巢里失败的」。 */
$('pkPlug').addEventListener('click', e => {
  const b = e.target.closest('[data-pkpg]');
  if (!b) return;
  wlPlugin = b.dataset.pkpg;
  wlOpen = false;
  try { localStorage.setItem('dash_plplug', wlPlugin); } catch (e2) { /* 忽略 */ }
  renderWorklog();
});
/* 工作流水：切月 / 切板块 / 搜索 / 勾一条 / 展开整月。
   切月要重新拉，切板块和搜索只在前端过滤（整月已经在手上了）。 */
$('fwMonths').addEventListener('click', e => {
  const b = e.target.closest('[data-fwm]');
  if (!b || b.dataset.fwm === FW.month) return;
  FW.month = b.dataset.fwm;
  FW.loaded = '';
  FW.open = false;
  fwRenderMonths();
  loadFlow(FW.month);
});
$('fwCats').addEventListener('click', e => {
  const b = e.target.closest('[data-fwc]');
  if (!b) return;
  FW.cat = b.dataset.fwc;
  FW.open = false;
  fwRenderCats();
  fwRenderBody();
});
$('fwSearch').addEventListener('input', e => {
  FW.q = e.target.value || '';
  FW.open = false;
  fwRenderBody();
});
$('fwBody').addEventListener('click', e => {
  const b = e.target.closest('[data-fwid]');
  if (b) fwToggle(b);
});
$('fwMore').addEventListener('click', () => { FW.open = !FW.open; fwRenderBody(); });
/* 右卡：筛选 / 切换视图 / 展开某条 ×N / 收起-展开全部。展开态跟左卡共用
   wlExpanded，两边的条 id 不会撞（口袋 "a/l/u/t…" 前缀，本机 "h/c…"）。 */
$('whTabs').addEventListener('click', e => {
  const b = e.target.closest('[data-wh]');
  if (!b) return;
  whFilter = b.dataset.wh;
  whOpen = false;
  renderHost();
});
$('whView').addEventListener('click', e => {
  const b = e.target.closest('[data-whv]');
  if (b) setWhView(b.dataset.whv);
});
$('whList').addEventListener('click', e => {
  // 资源视图里的按钮先拦下来，剩下的再交给「点行展开」
  // 「详情」= 同一份数据的完整页（/hostwork）。以前是另开 8775 的标签页，
  // 现在是口袋自己的一页，手机上也能直接开。
  if (e.target.closest('[data-hwopen]')) {
    window.open('hostwork?k=' + encodeURIComponent(TOKEN), '_blank', 'noopener');
    return;
  }
  if (e.target.closest('[data-hwrefresh]')) { loadHostRes(true, true); return; }
  // 右卡的点法跟左卡一致：↗ 跳、×N/▾ 展开、点行展开（本机记录没有成果链接）
  wlRowClick(e, renderHost);
});
$('whMore').addEventListener('click', () => { whOpen = !whOpen; renderHost(); });
$('wlAddOpen').addEventListener('click', () => {
  const f = $('wlForm');
  f.hidden = !f.hidden;
  // 不藏按钮、只换字：底栏左侧一空，右边孤零零一个「展开全部」很怪
  $('wlAddOpen').textContent = f.hidden ? '＋ 记一笔' : '收起';
  if (!f.hidden) setTimeout(() => $('wlTask').focus(), 30);
});
$('wlCancel').addEventListener('click', () => {
  $('wlForm').hidden = true;
  $('wlAddOpen').textContent = '＋ 记一笔';
});
$('wlForm').addEventListener('submit', async e => {
  e.preventDefault();
  const task = $('wlTask').value.trim();
  if (!task) { $('wlTask').focus(); return; }
  const body = {
    task, status: $('wlStatus').value, kind: $('wlKind').value,
    who: $('wlWho').value.trim(), client: $('wlClient').value,
  };
  try {
    const r = await api('/api/worklog', { method: 'POST', body: JSON.stringify(body) });
    if (!r.ok) { toast(r.error || '没记上'); return; }
    $('wlTask').value = ''; $('wlWho').value = '';
    $('wlForm').hidden = true; $('wlAddOpen').textContent = '＋ 记一笔';
    toast('已记一笔');
    await loadAll();
  } catch (err) { toast('没记上：' + err.message); }
});

$('btnTheme').addEventListener('click', () => setTheme(isDark() ? 'light' : 'dark'));
$('btnSettings').addEventListener('click', openDrawer);
$('btnSetClose').addEventListener('click', closeDrawer);
$('scrim').addEventListener('click', closeDrawer);
$('btnLayout').addEventListener('click', () => { editing ? exitEdit() : enterEdit(); });
$('btnLayoutFromSet').addEventListener('click', () => { closeDrawer(); setTimeout(enterEdit, 300); });
$('btnResetLayout').addEventListener('click', resetLayout);

