/* ---- 令牌：与口袋页面共用同一个 localStorage 键，从 ?k= 进来一次就够 ---- */
/* ---- 被原生壳包着（?embed=1）：收掉自己的左栏与顶栏 ----
   墨山 App 主窗里已经有入口列和标题，这里再长一套就是「左边两条导航」。
   必须尽早执行（这份脚本在 body 末尾），否则首帧会先闪一下双列。 */
if (new URLSearchParams(location.search).get('embed') === '1' && document.body) {
  document.body.classList.add('embed');
}

const KEY = 'pocket_token';
const $ = (id) => document.getElementById(id);
let TOKEN = new URLSearchParams(location.search).get('k') || localStorage.getItem(KEY) || '';
if (TOKEN) localStorage.setItem(KEY, TOKEN);
// 视图模式必须在抹地址栏之前读：抹 k= 的时候如果不小心连 v 一起丢，
// 内容页刷新一下就变回首页（这个坑 2026-11-19 真踩过）。
const VIEW_V = new URLSearchParams(location.search).get('v') || '';
const VIEW_MORE = VIEW_V === 'more';
/* 智能设备 2026-11-20 搬出去自己做服务了（cuntu/devices_srv.py :8778，顶栏一颗插件药丸）：
   老书签 / 老深链 ?v=dev 不再有自己的页面，直接送到它的地址。
   地址从 /api/apps 里取（plugins.json 是唯一真源），取不到就用默认端口兜底。 */
if (VIEW_V === 'dev') {
  (async () => {
    let url = 'http://127.0.0.1:8778/';
    try {
      const r = await fetch('/api/apps', { headers: { 'x-token': TOKEN }, cache: 'no-store' });
      const d = await r.json();
      const hit = (d.builtin || []).find(a => a.id === 'devices');
      if (hit && hit.url) url = hit.url;
    } catch (e) { /* 读不到就按默认端口 */ }
    location.replace(url);
  })();
}
// 抹地址栏只抹 k=，hash 要留着 —— 记账入口是 /dash#card=ledger 进来的，
// 这里把 hash 一起丢了的话，滚到卡片的动作就永远等不到锚点了。别的参数（v=more）也留着。
if (location.search.indexOf('k=') >= 0) {
  const q = new URLSearchParams(location.search);
  q.delete('k');
  const rest = q.toString();
  history.replaceState(null, '', location.pathname + (rest ? '?' + rest : '') + location.hash);
}

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, c => (
  { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/* 复用的两个小图标：告警条目左侧的符号、正常态的对勾 */
const IC = {
  alert: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M12 9v4"/><path d="M12 17h.01"/><path d="M10.3 3.9 2.6 17a2 2 0 0 0 1.7 3h15.4a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/></svg>',
  check: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6L9 17l-5-5"/></svg>'
};

function ymd(d) {
  const p = n => String(n).padStart(2, '0');
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
}
const TODAY = () => ymd(new Date());

let S = null;                                   // /api/dash 的载荷
let N = { todos: [], events: [], memo: [], diary: {} };   // 待办/行程/备忘/日记，整份存 notes.json
let notesLoaded = false, notesStamp = '', dirty = false;
let diaryDay = TODAY(), saveTimer = null, saveRetry = null, timer = null;
let showAllEv = false;                        // 行程默认只看今天起，点「历史」才露出过去的

/* ---- 请求 ---- */
async function api(path, opt) {
  opt = opt || {};
  const h = Object.assign({ 'x-token': TOKEN }, opt.headers || {});
  if (opt.body) h['Content-Type'] = 'application/json';
  // 每个请求都带超时：服务端偶尔会在扫那份 155MB 的会话流水时卡住一两个请求，
  // 没有超时的话调用方会被永远吊着 —— 任务清单的 ATK.loading 一旦卡住就再也不拉新数据，
  // 页面上表现为「只有这张卡滞后，别的都好好的」，而且怎么等都不会自己好。
  const ms = opt.timeout === 0 ? 0 : (opt.timeout || 25000);
  const fopt = Object.assign({}, opt, { headers: h, cache: 'no-store' });
  delete fopt.timeout;
  let ctl = null, to = 0;
  if (ms && typeof AbortController === 'function') {
    ctl = new AbortController();
    fopt.signal = ctl.signal;
    to = setTimeout(() => ctl.abort(), ms);
    // 调用方自己传了 signal 的话，接到我们这个控制器上，别把它的取消能力吞掉。
    // （2026-11-26：loadHostRes/loadHS 原来各起一个 8/9 秒的 AbortController 传 signal，
    //  就是在这里被覆盖掉的 —— 那两处“超时”从来没生效过，白白查了很久。）
    if (opt.signal && typeof opt.signal.addEventListener === 'function'
      && !opt.signal.aborted) {
      opt.signal.addEventListener('abort', () => ctl.abort(), { once: true });
    }
  }
  try {
    const r = await fetch(path, fopt);
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return await r.json();
  } catch (e) {
    if (e && e.name === 'AbortError') throw new Error('超时（' + Math.round(ms / 1000) + ' 秒没回应）');
    throw e;
  } finally {
    if (to) clearTimeout(to);
  }
}
function setSync(state, txt) {
  const dot = $('syncDot');
  dot.className = 'dot ' + (state === 'loading' ? 'live' : state);
  $('syncTxt').textContent = txt || ({ ok: '已同步', bad: '读取失败', loading: '读取中' }[state] || '');
}
let toastTimer = null;
function toast(msg) {
  const t = $('toast');
  t.textContent = msg;
  t.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('on'), 2200);
}

/* ---- 资料库不可用横幅（2026-11-30）----
   服务端读不到 library_dir（外挂卷没挂 / 隐私授权被拒）时，存图、阅读、收件箱
   会**静默**返回 0 —— 看着像数据被删了。以前这种情况页面一个字都不说，
   2026-11-30 就是这么误判成「存图挂了」的。这里把「按 0 显示」和「没了」分开说。
   收起只记在 body 属性上（本轮生效），库恢复后自动清掉。 */
function libWarn(d) {
  const lib = (d && d.library) || {};
  const el = $('libWarn');
  if (!lib.blocked) {
    if (el) el.remove();
    document.body.removeAttribute('data-libhidden');
    return;
  }
  let box = el;
  if (!box) {
    box = document.createElement('div');
    box.id = 'libWarn';
    box.className = 'libwarn';
    box.setAttribute('role', 'status');
    document.body.insertBefore(box, document.querySelector('main'));
    box.addEventListener('click', (e) => {
      if (e.target && e.target.classList && e.target.classList.contains('x')) {
        document.body.setAttribute('data-libhidden', '1');
      }
    });
  }
  box.innerHTML =
    '<span class="ic">⚠</span><div class="bd"><b>资料库读不到</b>'
    + '<span class="sub"> · ' + (lib.hint || '存图 / 阅读 / 收件箱这一轮都按 0 显示') + '</span>'
    + '<div class="p">' + (lib.dir || '') + ' —— 先看外挂卷挂没挂上；挂上了还这样，'
    + '去「系统设置 → 隐私与安全性 → 完全磁盘访问权限」勾上墨山，然后重开墨山。</div></div>'
    + '<button type="button" class="x" title="这轮先收起">×</button>';
}

/* ---- 数据加载：只覆盖监控数据，不打断正在编辑的备忘/日记 ---- */
async function loadAll(manual) {
  if (manual) $('btnRefresh').classList.add('spin');
  setSync('loading');
  try {
    const d = await api('/api/dash');
    S = d;
    libWarn(d);
    // 左栏是「全局导航」，跟这一页有没有「我的应用」那张卡无关。
    // 以前只靠 on('apps') 触发的 renderApps() 来灌 APPS，于是进了页面视图
    // （巡检 / 流水 / 虫巢 / 内容页）左栏和药丸全空 —— 用户说的正是「功能入口消失了」。
    syncAppsNav();
    const remote = d.notes || { todos: [], events: [], memo: [], diary: {} };
    // 服务端是老版本时不认识 events，缺字段别让整页崩掉
    if (!Array.isArray(remote.events)) remote.events = [];
    if (!Array.isArray(remote.todos)) remote.todos = [];
    if (!Array.isArray(remote.memo)) remote.memo = [];
    if (!remote.diary || typeof remote.diary !== 'object') remote.diary = {};
    if (!notesLoaded) {
      N = remote; notesLoaded = true; notesStamp = remote.updated_at || '';
      seedIfEmpty();
      renderDiaryBody();
    } else if (!dirty && remote.updated_at && remote.updated_at !== notesStamp) {
      N = remote; notesStamp = remote.updated_at;
      renderDiaryBody();
    }
    setSync('ok', '已同步 ' + (d.now || '').slice(11, 16));
    refresh();
    // 节奏五张卡（月相 / 时间投入 / 活跃时段 / 知识地层 / 知识指数）吃的另一份账：
    // 自己带 3 分钟节流，1 分钟轮询进来基本不会重复算。
    loadPulse();
    // 中台使用（分设备首末时刻 / 在线 / 断开）：前端 2 分钟节流，服务端缓存 5 分钟
    loadUptime();
    // 首屏占位退场：拿到第一份数据就不再闪流光条（失败时也退，别让整页一直灰着）
    document.body.classList.remove('booting');
  } catch (e) {
    setSync('bad', '读取失败');
    document.body.classList.remove('booting');
    const noToken = /401/.test(e.message);
    if (manual || noToken) {
      toast(noToken
        ? '没有令牌：从口袋首页点「工作台」，或双击 工作台.command'
        : '读取失败：' + e.message);
    }
  } finally {
    $('btnRefresh').classList.remove('spin');
  }
}

/* ---- 绘制闸（2026-11-29）----
   refresh() 每 60 秒把整块看板重画一遍，一张卡就是一次 innerHTML 全量重建 ——
   几百个节点分配出去、旧的变成垃圾，而 WebKit 的堆（bmalloc）**只增不还**：
   跑一天能顶到几百 MB，内存一告警才被系统压缩回去。所以这里加两道闸。

   闸一：这张卡现在到底看不看得见。不在当前页、被 display:none 收起、父级隐藏的，
         直接不画 —— 翻回去的那一轮自然会补上（每 60 秒一轮，最多迟一分钟）。
   闸二：画出来的内容跟上一次一模一样，就不碰 DOM。比的是整串 HTML 的哈希，
         存成 JS 属性（不是 dataset —— 那是 DOM 属性，等于把整份 HTML 再存一遍）。

   参考的是 Grafana 的 panel 生命周期与 Home Assistant Lovelace 的做法：
   面板自己判断要不要重画，而不是外层无脑全量刷。 */
function hash53(s) {
  // 两个独立的 32 位滚动哈希拼一起：24 个字符，碰撞概率对「一天几千次重绘」可忽略
  let a = 0x811c9dc5, b = 0x01000193;
  for (let i = 0, n = s.length; i < n; i++) {
    const c = s.charCodeAt(i);
    a = ((a ^ c) * 16777619) >>> 0;
    b = ((b + c) * 2654435761) >>> 0;
  }
  return a.toString(36) + '.' + b.toString(36) + '.' + s.length.toString(36);
}
/* shape：只用来算哈希的「形状」。默认就是 html 本身；但对那些
   「结构不变、只有一个数字在涨」的块（计划树的 token 徽标），
   传进来的 shape 会把那个数字抹掉 —— 于是数字涨不触发重画，
   数字本身由调用方就地改 textContent。别把 shape 写进 DOM。 */
function setHTML(box, html, shape) {
  if (!box) return false;
  if (!paintable(box)) return false;      // 这张卡这一轮不在屏幕上：连字符串都不必塞进 DOM
  const k = hash53(shape === undefined ? html : shape);
  if (box.__sig === k) return false;      // 形状没变：连 DOM 都不碰（数字另有人管）
  box.__sig = k;
  box.innerHTML = html;
  return true;
}
/* 这一轮「哪些卡看得见」的快照。setHTML 靠它挡住藏起来的卡 ——
   有些渲染是异步回来的（fetch 回调），拿不到 refresh() 的局部变量，所以放全局。
   null 表示还没算过（首屏那一批）：那就一路放行，别把初始化画布也挡住。 */
let VIS_NOW = null;
function paintable(el) {
  if (!VIS_NOW || !el.closest) return true;
  const c = el.closest('[data-card]');
  return !c || VIS_NOW.get(c.dataset.card) !== false;
}
/* 这一轮里哪些卡是看得见的。整页只量一次：getClientRects() 会强制一次排版，
   分散到 20 张卡上就是 20 次强制排版 —— 那样省下的内存还不够赔 CPU。 */
function visibleSet() {
  const m = new Map();
  const list = document.querySelectorAll('[data-card]');
  for (let i = 0; i < list.length; i++) {
    const c = list[i];
    m.set(c.dataset.card, c.style.display !== 'none' && !c.hidden
      && c.getClientRects().length > 0);
  }
  return m;
}

/* ---- 唯一刷新入口：各渲染函数互不调用（避免环） ---- */
/* 首页要不要拉 /api/overview？只要用户把「这台机器」或任何一张本机工作卡
   摆到首页了就得拉，否则那几张永远是空白。没摆就一分钱不花。 */
function needHostRes() {
  // 巡检与 Agent 监控两页都吃 /api/overview（机器指标那几张在巡检，agent 那几张在监控页）
  if (VIEW_PAGE === 'ops' || VIEW_PAGE === 'host') return true;
  if (VIEW_PAGE || MORE) return false;
  return [].some.call(document.querySelectorAll('.grid [data-card], .topzone [data-card]'), c => {
    const id = c.dataset.card;
    // 本机工作卡自己也要（卡头那两枚磁盘/内存胶囊），别的卡是「被挑上来」才要
    return c.style.display !== 'none'
      && (id === 'hwkpi' || id === 'hostwork' || id === 'pocketwork'
          || c.hasAttribute('data-hostonly'));
  });
}
function refresh() {
  /* on() 是「这张卡这一轮要不要画」：没登记过的（不在 DOM 里）一律放行 ——
     那些渲染函数自己有 null 保护，放行才不会漏掉它们顺手更新的页脚/胶囊。 */
  const vis = visibleSet();
  VIS_NOW = vis;
  const on = id => vis.get(id) !== false;
  renderClock();
  renderUrgent();
  if (on('pocketwork')) renderWorklog();
  if (on('hostwork')) renderHost();
  loadTasks();       // 任务清单：本机工作采集层，同源 /api/tasks，10 秒内复用缓存
  // 本机工作页的五张卡吃 /api/overview：进了这一页才拉，首页不用付这份开销
  // renderHW 画的是「本机工作 / 巡检」那两页的二十张卡。首页上它们压根不在屏幕上
  // （data-hostonly 把它们搬走了），以前也照画不误 —— 每轮白白重建几十 KB 的 DOM。
  if (needHostRes()) { loadHostRes(); if (VIEW_PAGE) renderHW(); }
  loadTransfer();    // 文件传输助手：进来就拉最新 60 条
  if (on('flowlog')) renderFlow();
  if (on('todo')) renderTodo();
  loadPlan();        // AI 工作计划：服务端权威，一次拉整份视图
  if (on('event')) renderEvents();
  if (on('memo')) renderMemo();
  if (on('diary')) renderDiaryMeta();
  if (on('ledger')) renderLedger();
  if (on('collect')) renderCollect();
  loadBrief();       // 每日简报：一分钟内重复刷新不再拉（读的是当天落盘那一份）
  if (on('read')) renderRead();
  if (on('media')) renderMedia();
  if (on('llmcost')) renderLlmcost();
  if (on('ops')) renderOps();
  if (on('svcgrid')) renderSvcGrid();
  if (on('sysmap')) renderSysMap();   // 系统地图：按签名跳过，服务没变就不重画（别把光带每轮重放一遍）
  if (on('inspLog')) renderInspLog(); // 巡检日志：8774 收敛进工作台后的第四张卡
  if (on('storm')) renderStorm();     // 风暴看门狗：终端有没有在疯长，只看这一个数
  if (on('trends')) renderTrends();
  if (on('apps')) renderApps();
  renderFoot();
  paintFoldSums();    // 折叠条上那条数跟着数据变
  const hashCard = takeHashCard();   // 从 #card=xxx 进来的（记账入口）滚过去
  if (hashCard) focusCard(hashCard);
}

/* ---- 每日简报：五段账，一张卡装下（2026-11-21）----
   数据源是「当天算一次、落在 10-系统记录/简报/<日期>.json」的那份 —— 页面读的
   和早上 8 点推给微信的是同一份，不会出现「手机上五条、页面上另一套」。
   refresh() 每 25 秒一轮，所以这里自己压一分钟：一分钟内重复刷新只重绘不重拉。 */
const BF = { data: null, at: 0, busy: false, day: '' };

async function loadBrief(force, day) {
  if (BF.busy) return;
  if (!force && BF.data && Date.now() - BF.at < 60000) { renderBrief(); return; }
  BF.busy = true;
  try {
    const qs = [];
    const d0 = day || BF.day || '';
    if (d0) qs.push('day=' + encodeURIComponent(d0));
    if (force) qs.push('force=1');
    // 现算一次要探活十几个端口 + 扫会话流水，超时给足；日常读的是落盘那份，很快
    const d = await api('/api/brief' + (qs.length ? '?' + qs.join('&') : ''), { timeout: 120000 });
    BF.data = d; BF.at = Date.now(); BF.day = d.day || '';
    renderBrief();
  } catch (e) {
    const box = $('bfBody');
    if (box) setHTML(box, '<div class="bf-empty">读取失败：' + esc(e.message) + '</div>');
  } finally {
    BF.busy = false;
  }
}

/* 简报编辑模式：把分段渲染成 span —— c=文案（带框可改）、d=数据（灰底锁定）、s=分隔符 */
function segsHtml(segs) {
  return (segs || []).map(function (sg) {
    const k = (sg && sg.k) ? sg.k : 'c';
    const v = (sg && sg.v != null) ? String(sg.v) : '';
    if (k === 'c') {
      return '<span class="bfc" contenteditable="true" spellcheck="false" data-k="c">' + esc(v) + '</span>';
    }
    if (k === 'd') {
      return '<span class="bfd" title="数据：自动生成，不可改" data-k="d">' + esc(v) + '</span>';
    }
    return '<span class="bfs" data-k="s">' + esc(v) + '</span>';
  }).join('');
}

function renderBrief() {
  const box = $('bfBody');
  if (!box) return;
  const d = BF.data;
  if (!d || !Array.isArray(d.sections) || !d.sections.length) {
    setHTML(box, '<div class="bf-empty">还没有简报。点「重建」算一份。</div>');
    return;
  }
  const at = $('bfAt');
  if (at) at.textContent = (d.yest || '').slice(5) + ' 的账';

  // 日期下拉：只列已经有落盘的日子，新的在前
  const sel = $('bfDay');
  if (sel) {
    const days = (d.days && d.days.length) ? d.days : [d.day];
    const sig = days.join(',');
    if (sel.dataset.sig !== sig) {
      sel.innerHTML = days.map(x => '<option value="' + esc(x) + '">' + esc(x.slice(5)) + '</option>').join('');
      sel.dataset.sig = sig;
    }
    if (sel.value !== d.day) sel.value = d.day;
  }

  // 展开状态跟着卡片的 id 走：重建一次不要把用户刚展开的那段收回去。
  // 编辑模式：所有段落全展开，文案片段可改，数据片段锁定。
  const editing = BFE.open;
  const open = new Set((window.__bfOpen || []).concat(['middle']));
  if (editing) d.sections.forEach(s => open.add(s.id));
  // 播报选卡（2026-12-02）：每段头右侧一只小喇叭。关掉的那段**不发微信**，
  // 但页面上照样留着 —— 看见「今天不播这条」比看不见更好判断要不要开回来。
  // 序号跟着「实际会发第几条」走，不然关掉中间一段后页面编号和手机上的对不上。
  let pn = 0;
  setHTML(box, d.sections.map(s => {
    const cls = open.has(s.id) ? ' on' : '';
    const on = s.push !== false;
    if (on) pn++;
    const pt = s.parts || null;
    const canEdit = editing && pt && Array.isArray(pt.lines);
    // 虫巢思维：一台设备一张小卡（微信那边是一整条播报，页面上分开更好扫）。
    // 其余段落还是一段一段的文本。手改过（edited）的段一律按改后的文字显示 ——
    // 虫巢那段改完正文也走文字，不再拿自动拼的小卡盖掉用户手改的字。
    const body = canEdit
      ? '<div class="bf-l bf-le">' + pt.lines.map(segs => {
          const inner = (Array.isArray(segs) && segs.length) ? segsHtml(segs) : '';
          return '<div class="bfln">' + inner + '</div>';
        }).join('') + '</div>'
      : (!s.edited && Array.isArray(s.items) && s.items.length)
        ? '<div class="bf-nest">' + s.items.map(it =>
            '<div class="bf-nc">'
            + '<div class="bf-nc-top">'
            + '<span class="bf-nc-dot' + (it.online ? ' on' : '') + '"></span>'
            + '<span class="bf-nc-name">' + esc(it.name || '') + '</span>'
            + '</div>'
            + '<div class="bf-nc-run">' + esc(it.run || '') + '</div>'
            + (it.cost ? '<div class="bf-nc-cost">昨日 <b>' + esc(it.cost) + '</b></div>' : '')
            + '</div>').join('') + '</div>'
        : '<div class="bf-l">' + esc((s.lines || []).join('\n')) + '</div>';
    return '<div class="bf-sec' + cls + (on ? '' : ' mute') + '" data-sid="' + esc(s.id) + '">'
      + '<div class="bf-h">'
      + '<span class="bf-n">' + (on ? pn : '·') + '</span>'
      + '<span class="bf-t">' + (canEdit ? segsHtml(pt.title) : esc(s.title)) + '</span>'
      + (s.edited ? '<i class="bf-ed" title="这段是手改过的（点右上角铅笔可查看或恢复自动）">已改</i>' : '')
      + (editing && s.edited
          ? '<button type="button" class="bf-rst" data-bf-rst="' + esc(s.id) + '"'
            + ' title="丢掉这段手改，恢复自动文字">恢复自动</button>'
          : '')
      + '<span class="bf-s">' + (canEdit ? segsHtml(pt.head) : esc(s.head || '')) + '</span>'
      + (editing ? '' : '<button type="button" class="bf-push' + (on ? '' : ' off') + '"'
          + ' data-push="' + esc(s.id) + '" aria-pressed="' + on + '"'
          + ' title="' + (on ? '这条会发到微信，点一下不播' : '这条不发微信，点一下播') + '">'
          + '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"'
          + ' stroke-linecap="round" stroke-linejoin="round">'
          + '<path d="M4 9.5h3l5-4v13l-5-4H4z"/><path d="M16 8.5a5 5 0 0 1 0 7"/></svg>'
          + '</button>')
      + '<span class="bf-dot' + (s.badge === 'warn' ? ' warn' : '') + '"></span>'
      + '</div>'
      + body
      + '</div>';
  }).join(''));

  // 按钮上把条数带上：勾掉两段之后还写「发微信」会让人以为五条都会过去
  const pb = $('bfPush');
  if (pb) {
    const n = pn;
    pb.textContent = n === d.sections.length ? '发微信' : ('发微信 ' + n);
    pb.title = n === d.sections.length
      ? '一段一条发到微信'
      : ('只发勾上的 ' + n + ' 段（点段落右侧的小喇叭改）');
  }

  bindBrief();
}

/* 播报选卡：只改「发不发」，不重建简报 —— 关掉一段不需要重扫一遍会话流水。
   存档在服务端（_工作台/brief-push.json），网页、原生、定时推送读的是同一份；
   没有这份文件时等于全播，所以老用户不点也不会少收。 */
async function togglePushSel(sid) {
  const d = BF.data;
  if (!d || !Array.isArray(d.sections) || !sid) return;
  const on = new Set(d.sections.filter(s => s.push !== false).map(s => s.id));
  if (on.has(sid)) on.delete(sid); else on.add(sid);
  const ids = d.sections.map(s => s.id).filter(x => on.has(x));
  if (!ids.length) { toast('至少留一段播报'); return; }
  try {
    const r = await api('/api/brief/pushsel', {
      method: 'POST', body: JSON.stringify({ ids }), timeout: 60000
    });
    if (!r || r.ok === false) { toast((r && r.error) || '保存失败'); return; }
    BF.data = r; BF.at = Date.now();
    renderBrief();
  } catch (e) {
    toast('保存失败：' + e.message);
  }
}

function bindBrief() {
  const box = $('bfBody');
  if (!box || box.dataset.bound) return;
  box.dataset.bound = '1';
  // 事件委托：段落是每次重绘出来的，绑在容器上才不会绑丢
  box.addEventListener('click', ev => {
    // 编辑模式：点段头/文案不折叠（文案片段要先 focus 进去改字）
    if (BFE.open) return;
    // 小喇叭在段头里面，先拦它 —— 否则点播报会顺带把这段折叠/展开
    const p = ev.target.closest('.bf-push');
    if (p) { ev.stopPropagation(); togglePushSel(p.dataset.push); return; }
    const h = ev.target.closest('.bf-h');
    if (!h) return;
    const sec = h.parentElement;
    sec.classList.toggle('on');
    window.__bfOpen = [].map.call(box.querySelectorAll('.bf-sec.on'), x => x.dataset.sid);
  });
  const sel = $('bfDay');
  if (sel) sel.addEventListener('change', () => { BF.day = sel.value; loadBrief(false, sel.value); });

  const rb = $('bfRebuild');
  if (rb) rb.addEventListener('click', async () => {
    rb.disabled = true;
    const old = rb.textContent;
    rb.textContent = '重算中…';
    try {
      const d = await api('/api/brief/run', {
        method: 'POST', body: JSON.stringify({ day: BF.day }), timeout: 180000
      });
      BF.data = d; BF.at = Date.now(); BF.day = d.day || BF.day;
      renderBrief();
      toast('已重建：' + (d.sections || []).length + ' 段');
    } catch (e) {
      toast('重建失败：' + e.message);
    } finally {
      rb.disabled = false; rb.textContent = old;
    }
  });

  const pb = $('bfPush');
  if (pb) pb.addEventListener('click', async () => {
    pb.disabled = true;
    const old = pb.textContent;
    pb.textContent = '发送中…';
    try {
      const r = await api('/api/brief/push', {
        method: 'POST', body: JSON.stringify({ day: BF.day }), timeout: 120000
      });
      const n = (r.sent || []).length;
      const f = (r.fail || []).length;
      toast(f ? ('发出 ' + n + ' 条，' + f + ' 条失败') : ('已分 ' + n + ' 条发出'));
    } catch (e) {
      toast('推送失败：' + e.message);
    } finally {
      pb.disabled = false; pb.textContent = old;
    }
  });
}

/* ---- 编辑每日简报（2026-12-16 二改）：卡片内联编辑模式 ----
   卡片右上角铅笔进编辑模式：只放开「文案」片段（.bfc 带框可改）；数字/金额/名单/状态
   等数据片段（.bfd 灰底）和分隔符锁定不可改。保存走 POST /api/brief/edit：
   {day, sections:[{id, parts:{title,head,lines}}], reset_ids}，只交真正动过的段；
   存 <日期>.edit.json 覆盖层，工作台 / 虫巢播报卡 / 微信播报读同一份。 */
const BFE = { open: false, day: '' };

function bfeCard() { return document.querySelector('[data-card="brief"]'); }

function bfePaintBar() {
  const c = bfeCard();
  if (c) c.classList.toggle('bf-editing', BFE.open);
  ['bfRebuild', 'bfPush'].forEach(function (id) {
    const b = $(id); if (b) b.hidden = BFE.open;
  });
  ['bfeCancel', 'bfeSave'].forEach(function (id) {
    const b = $(id); if (b) b.hidden = !BFE.open;
  });
  const tip = $('bfTip'); if (tip) tip.hidden = !BFE.open;
  const day = $('bfDay'); if (day) day.disabled = BFE.open;
  const eb = $('bfEdit'); if (eb) eb.classList.toggle('on', BFE.open);
}

function bfeEnter() {
  if (!BF.data || !Array.isArray(BF.data.sections) || !BF.data.sections.length) {
    toast('还没有简报，先点「重建」');
    return;
  }
  BFE.open = true;
  BFE.day = BF.data.day || '';
  bfePaintBar();
  renderBrief();
  const box = $('bfBody'); if (box) box.scrollTop = 0;
}

function bfeExit() {
  BFE.open = false;
  bfePaintBar();
  renderBrief();   // 丢掉没保存的改动，按 BF.data 重画
}

function bfeSegText(el) {
  return (el.textContent || '').replace(/\u00a0/g, ' ');
}

/* 从卡片的编辑 DOM 里按段还原片段表：title / head / lines 各是一组 {k,v} */
function bfeReadParts(sid) {
  const card = bfeCard();
  if (!card) return null;
  const root = card.querySelector('.bf-sec[data-sid="' + sid + '"]');
  if (!root) return null;
  const field = function (sel) {
    const nodes = root.querySelectorAll(sel + ' [data-k]');
    if (!nodes.length) return null;
    const out = [];
    nodes.forEach(function (n) { out.push({ k: n.dataset.k, v: bfeSegText(n) }); });
    return out;
  };
  const lines = [];
  root.querySelectorAll('.bf-le .bfln').forEach(function (ln) {
    const segs = [];
    ln.querySelectorAll('[data-k]').forEach(function (n) {
      segs.push({ k: n.dataset.k, v: bfeSegText(n) });
    });
    lines.push(segs);
  });
  return {
    title: field('.bf-t'),
    head: field('.bf-s'),
    lines: lines.length ? lines : null
  };
}

function bfeSameParts(a, b) {
  const norm = function (p) {
    return JSON.stringify({
      title: (p && p.title) || null,
      head: (p && p.head) || null,
      lines: (p && p.lines) || null
    });
  };
  return norm(a) === norm(b);
}

async function bfeSave() {
  if (!BFE.open || !BF.data) return;
  const d = BF.data;
  const changed = [];
  (d.sections || []).forEach(function (s) {
    const now = bfeReadParts(s.id);
    if (!now) return;
    if (!s.parts || !bfeSameParts(now, s.parts)) {
      changed.push({ id: s.id, parts: now });
    }
  });
  if (!changed.length) { toast('没有改动'); return; }
  const btn = $('bfeSave');
  const old = btn ? btn.textContent : '';
  if (btn) { btn.disabled = true; btn.textContent = '保存中…'; }
  try {
    const r = await api('/api/brief/edit', {
      method: 'POST',
      body: JSON.stringify({ day: BFE.day, sections: changed }),
      timeout: 60000
    });
    if (!r || r.ok === false) {
      toast('保存失败：' + ((r && r.error) || '未知错误'));
      return;
    }
    BFE.open = false;
    bfePaintBar();
    BF.at = 0;
    await loadBrief(false, BFE.day);
    toast('已保存，共改 ' + changed.length + ' 段');
  } catch (e) {
    toast('保存失败：' + e.message);
  } finally {
    if (btn) { btn.disabled = false; btn.textContent = old; }
  }
}

async function bfeReset(sid) {
  if (!sid) return;
  try {
    const r = await api('/api/brief/edit', {
      method: 'POST',
      body: JSON.stringify({ day: BFE.day, reset_ids: [sid] }),
      timeout: 60000
    });
    if (!r || r.ok === false) {
      toast('恢复失败：' + ((r && r.error) || '未知错误'));
      return;
    }
    BF.at = 0;
    await loadBrief(false, BFE.day);
    renderBrief();   // 还留在编辑模式里
    toast('已恢复自动文字');
  } catch (e) {
    toast('恢复失败：' + e.message);
  }
}

(function bindBriefEdit() {
  const eb = $('bfEdit');
  if (eb) eb.addEventListener('click', function () {
    if (BFE.open) bfeExit(); else bfeEnter();
  });
  const x = $('bfeCancel');
  if (x) x.addEventListener('click', bfeExit);
  const s = $('bfeSave');
  if (s) s.addEventListener('click', bfeSave);
  const box = $('bfBody');
  if (box) box.addEventListener('click', function (ev) {
    if (!BFE.open) return;
    const rb = ev.target.closest('[data-bf-rst]');
    if (rb) { ev.preventDefault(); bfeReset(rb.dataset.bfRst); }
  });
  if (box) box.addEventListener('keydown', function (ev) {
    // 文案片段都是单行的小段，回车不要往 span 里塞换行（会把片段结构撑乱）
    if (!BFE.open || ev.key !== 'Enter') return;
    if (ev.target.closest && ev.target.closest('.bfc')) {
      ev.preventDefault();
      if (ev.target.blur) ev.target.blur();
    }
  });
})();

/* 右边那颗日期胶囊：只报「11-19 周四」，**不带时分** ——
   时刻归旁边「已同步 15:44」，两处都写时间就又变成一天说两遍。
   （2026-11-19 五改删过一次，用户说「日期要用原来右边的，不是现在这个」，
   所以日期回到右边，左边信息带里那串「今日 · 11 月 19 日 周四」撤掉。） */
function renderClock() {
  if (!S) return;
  const d = (S.now || '').slice(5, 10);
  const wk = S.weekday || '';
  $('clock').textContent = d ? (d + ' ' + wk).trim() : '—';
}

/* ---- 今天要处理：系统告警 + 逾期/今日待办 ---- */
function alerts() {
  const out = [];
  if (!S) return out;
  // 按需服务（看图/阅读/媒体墙/巡检/价格页）没开是常态，别报到「今天要处理」里；
  // 本机没装的（installed=false）更不该报 —— 顶栏因此常年挂着「5 个服务没在线」，
  // 点进去才发现那 5 个压根没装（2026-11-25）。
  // 这里**不看** SVC_ALL：那张是「我要不要看没装的」，跟「算不算故障」无关。
  const down = ((S.services) || []).filter(s => s.installed !== false && !s.up && !s.lazy);
  if (down.length) out.push({
    lvl: 'bad', t: down.length + ' 个服务没在线',
    s: down.map(s => s.name + ' :' + s.port).join('、'), href: '#svcBox', a: '看巡检'
  });
  const hb = S.heartbeat || {};
  if (hb.bad && hb.bad.length) out.push({
    lvl: 'bad', t: '心跳自检 ' + hb.bad.length + ' 项异常',
    s: hb.bad.map(c => c.name).join('、'), href: '#opsList', a: '看详情'
  });
  const hl = S.health || {};
  if (hl.anomaly_count > 0) out.push({
    lvl: 'warn', t: '采集巡检 ' + hl.anomaly_count + ' 条异常',
    s: ((hl.anomalies || [])[0] || {}).summary || '', href: '#opsList', a: '看详情'
  });
  if (hl.overdue) out.push({ lvl: 'bad', t: '采集已超时未跑', s: '上次 ' + (hl.last_run_at || ''), href: '#opsList', a: '看详情' });
  const tr = S.trends || {};
  if (tr.failed_sources && tr.failed_sources.length) out.push({
    lvl: 'warn', t: '新闻源 ' + tr.failed_sources.length + ' 个失败',
    s: tr.failed_sources.join('、'), href: '#trendsBox', a: '看来源'
  });
  if (S.disk && S.disk.used_pct >= 85) out.push({
    lvl: 'warn', t: '磁盘已用 ' + S.disk.used_pct + '%', s: '剩 ' + S.disk.free_h, href: '#trendsBox', a: '看磁盘'
  });
  if (S.ocr && S.ocr.failed) out.push({ lvl: 'warn', t: 'OCR 失败 ' + S.ocr.failed + ' 篇', s: '长图转文字没跑通' });
  if (S.reader && S.reader.need_ocr) out.push({ lvl: 'warn', t: S.reader.need_ocr + ' 篇在等 OCR', s: '正文是长图，识别完才有文字' });
  if (S.files && S.files.inbox > 30) out.push({ lvl: 'warn', t: '收件箱积了 ' + S.files.inbox + ' 个文件', s: '今日新增 ' + S.files.today });
  return out;
}

/* ---- 首屏「今日」（2026-11-18 重做） ----
   函数名还是 renderUrgent：待办/行程一改就有七八处在调它，改名只会到处漏一个。
   现在它只负责三块：问候+时间条、四个数字、速记框。 */
function tdGreeting(h) {
  if (h < 5) return '还没睡';
  if (h < 9) return '早上好';
  if (h < 12) return '上午好';
  if (h < 14) return '中午好';
  if (h < 18) return '下午好';
  if (h < 23) return '晚上好';
  return '夜深了';
}
function tdLeftTxt(min) {                       // 今天还剩多少，半小时以内只报分钟
  const left = 1440 - min;
  if (left <= 0) return '今天过完了';
  const h = Math.floor(left / 60), m = left % 60;
  return h ? `${h} 小时${m ? ' ' + m + ' 分' : ''}` : `${m} 分钟`;
}
const p2 = (n) => String(n).padStart(2, '0');

function renderUrgent() {
  if (!S) return;
  const now = new Date();
  const min = now.getHours() * 60 + now.getMinutes();
  const pct = Math.min(100, Math.max(0, (min / 1440) * 100));

  // —— 问候 + 今天还剩多久 ——（日期在右上角那颗胶囊里，这里不再重复写一遍）
  $('tdHi').textContent = tdGreeting(now.getHours());
  $('tdLeft').textContent = tdLeftTxt(min);
  $('tdPct').textContent = `已过 ${Math.round(pct)}%`;

  // —— 系统胶囊：只报数，点一下跳到巡检卡 ——
  // 分母只算常驻服务（2026-11-21 用户：按需的没开是常态，别算成掉线）。
  // 以前是 8/13 服务在线 + 红点，读起来像「五个挂了」，其实那五个本来就该关着。
  const al = alerts();
  const svc = S.services || [];
  const res = svc.filter(x => !x.lazy);            // 常驻：默认该一直开着
  const down = res.filter(x => !x.up).length;
  const lvl = al.some(a => a.lvl === 'bad') || down ? 'bad' : al.length ? 'warn' : 'ok';
  $('tdSysDot').className = 'td-dot' + (lvl === 'ok' ? '' : ' ' + lvl);
  $('tdSysTx').textContent = down
    ? `${res.length - down}/${res.length} 服务在线`
    : (al.length ? `${al.length} 项待看` : `系统正常`);

  // —— 时间条：走过的一段 + 现在的刻度 + 今天行程钉的格 ——
  $('tdFill').style.width = pct + '%';
  $('tdNow').style.left = pct + '%';
  $('tdNowLab').textContent = `现在 ${p2(now.getHours())}:${p2(now.getMinutes())}`;
  $('tdNow').closest('.td-day').style.setProperty('--p', pct + '%');
  const ev = todayEvents();
  const ticks = ev.filter(e => /^\d{1,2}:\d{2}$/.test(e.time || '')).map(e => {
    const [hh, mm] = e.time.split(':').map(Number);
    const x = Math.min(100, Math.max(0, ((hh * 60 + mm) / 1440) * 100));
    const past = hh * 60 + mm < min;
    return `<i class="td-tick${past ? ' past' : ''}" style="left:${x}%" title="${esc(e.time + ' ' + e.title)}"></i>`;
  }).join('');
  [].forEach.call(document.querySelectorAll('#tdTrack .td-tick'), n => n.remove());
  $('tdTrack').insertAdjacentHTML('beforeend', ticks);

  // —— 四个数字 ——
  const today = TODAY();
  const open = N.todos.filter(t => !t.done);
  const late = open.filter(t => t.due && t.due < today);
  const dueTd = open.filter(t => t.due === today);
  const fl = (S.flow || {});
  const flowToday = (fl.today && fl.today.count) || 0;
  const week = Array.isArray(fl.week) ? fl.week : [];
  const weekSum = week.reduce((a, w) => a + (w.count || 0), 0);
  const gal = S.gallery || {}, rd = S.reader || {};
  const inN = (gal.today_new || 0) + (rd.today_new || 0);
  const nextEv = ev.slice().sort((a, b) => String(a.time || '99').localeCompare(String(b.time || '99')))[0];

  // 顶栏里放不下「标题 / 数字 / 说明」三行，压成一粒：数字 + 小标签，
  // 说明和跳转目标一起塞进 title —— 悬停能看到，不占宽度。
  const tile = (go, lab, num, sub) => `
    <button type="button" class="tdb-k" data-go="${go}" data-zero="${num ? '0' : '1'}"
            title="${esc(`${lab} ${num}${sub ? ' · ' + sub : ''}`)}（点一下滚到「${lab}」卡）">
      <b>${num}</b><span>${lab}</span>
    </button>`;

  $('tdKpis').innerHTML = [
    tile('todo', '待办', open.length,
      open.length ? [late.length ? late.length + ' 项逾期' : '', dueTd.length ? late.length ? dueTd.length + ' 项今天' : '今天到期' : '']
        .filter(Boolean).join(' · ') || '没设日期' : '全部清空了'),
    tile('event', '行程', ev.length,
      nextEv ? `${nextEv.time || '全天'} · ${nextEv.title}` : (N.events.some(e => e.date === today) ? '今天的都完成了' : '今天没有安排')),
    tile('flow', '流水', flowToday, `近 7 天 ${weekSum} 条`),
    tile('collect', '入库', inN,
      `存图 ${gal.today_new || 0} · 阅读 ${rd.today_new || 0}`)
  ].join('');
}

function daysBetween(due) {
  const a = new Date(due + 'T00:00:00'), b = new Date(TODAY() + 'T00:00:00');
  return Math.max(1, Math.round((b - a) / 86400000));
}

/* ---- 待办 ---- */
function renderTodo() {
  const open = N.todos.filter(t => !t.done).length;
  $('todoStat').textContent = N.todos.length ? open + ' 项未完成 / 共 ' + N.todos.length : '';
  $('todoDemoClear').style.display = (N.todos.some(t => t.demo) || N.events.some(e => e.demo)
    || N.memo.some(m => m.demo)) ? '' : 'none';
  if (!N.todos.length) {
    setHTML($('todoList'), `<div class="empty">还没有待办。加一条试试，比如「把上周的截图归档」</div>`);
    return;
  }
  const sorted = N.todos.slice().sort((a, b) => {
    if (a.done !== b.done) return a.done ? 1 : -1;
    const ad = a.due || '9999', bd = b.due || '9999';
    return ad < bd ? -1 : ad > bd ? 1 : 0;
  });
  setHTML($('todoList'), sorted.map(t => {
    const late = !t.done && t.due && t.due < TODAY();
    const isToday = t.due === TODAY();
    const label = t.done ? '' : (late ? '逾期 ' + daysBetween(t.due) + ' 天' : isToday ? '今天' : (t.due || ''));
    return `<div class="todo ${t.done ? 'done' : ''}" data-id="${t.id}">
      <button class="box" data-act="toggle" aria-label="完成/取消">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6L9 17l-5-5"/></svg>
      </button>
      <div class="body"><div class="tx">${esc(t.text)}</div>
        ${label ? `<div class="sub"><span class="due ${late ? 'late' : isToday ? 'today' : ''}">${esc(label)}</span></div>` : ''}
      </div>
      <button class="del" data-act="del" aria-label="删除">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16"/><path d="M9 7V5h6v2"/><path d="M6 7l1 13h10l1-13"/></svg>
      </button>
    </div>`;
  }).join(''));
}

/* ---- 行程：日期 + 可选时间 + 标题（+ 可选地点） ----
   和待办的区别：待办是「要做的事」，行程是「有日期的安排」，所以这里日期必填、
   时间可空（空＝全天），并且默认只看今天起，过去的要靠「历史」开关才翻出来。 */
const WD = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

function dayDiff(date) {                       // 目标日 - 今天，按自然日算，不受时分秒影响
  if (!date) return 0;
  const a = new Date(date + 'T00:00:00');
  const b = new Date(TODAY() + 'T00:00:00');
  return Math.round((a - b) / 86400000);
}

function evDay(date) {                         // 左列第一行：能说人话就说人话
  const d = dayDiff(date);
  if (d === 0) return '今天';
  if (d === 1) return '明天';
  if (d === 2) return '后天';
  if (d === -1) return '昨天';
  return String(date || '').slice(5).replace('-', '/');
}

function evRel(e) {                            // 倒计时：当天的带小时，其余按天
  if (e.done) return '已完成';
  const d = dayDiff(e.date);
  if (d < 0) return '已过 ' + (-d) + ' 天';
  if (d === 0) {
    if (!e.time) return '今天';
    const [h, m] = e.time.split(':').map(Number);
    const now = new Date();
    const left = h * 60 + m - (now.getHours() * 60 + now.getMinutes());
    if (left === 0) return '就是现在';
    if (left < 0) return (-left) < 60 ? (-left) + ' 分钟前' : Math.round(-left / 60) + ' 小时前';
    return left < 60 ? left + ' 分钟后' : Math.round(left / 60) + ' 小时后';
  }
  return d + ' 天后';
}

function evSorted() {
  /* 三档：0 今天及未来（升序）→ 1 已过期未完成（沉底、最近的在上）→ 2 已完成。
     过去的事顶在最上面会让人误以为是待办的安排，所以一律往下压。 */
  const td = TODAY();
  const bucket = (e) => (e.done ? 2 : ((e.date || '') < td ? 1 : 0));
  const key = (e) => (e.date || '') + ' ' + (e.time || '99:99');
  return N.events.slice().sort((x, y) => {
    const bx = bucket(x), by = bucket(y);
    if (bx !== by) return bx - by;
    const kx = key(x), ky = key(y);
    if (bx === 0) return kx < ky ? -1 : kx > ky ? 1 : 0;
    return kx > ky ? -1 : kx < ky ? 1 : 0;
  });
}

function todayEvents() {                       // 今天还没完成的，给首屏「今天要处理」用
  const td = TODAY();
  return evSorted().filter(e => !e.done && e.date === td);
}

/* 路线一串：出发 →（途经…）→ 到达，航班号挂在末尾。
   只填了航班号、没填地点的，也要把航班露出来 —— 那是最容易被忽略的一格。 */
function evRouteHTML(e) {
  const pts = [e.from].concat(Array.isArray(e.stops) ? e.stops : [], [e.to]).filter(Boolean);
  const fl = e.flight ? `<span class="fl">${esc(e.flight)}</span>` : '';
  if (!pts.length) return fl ? `<div class="route">${fl}</div>` : '';
  const out = pts.map((p, i) => i === 0
    ? esc(p)
    : `<span class="arw">→</span><span class="${i < pts.length - 1 ? 'mid' : ''}">${esc(p)}</span>`);
  return `<div class="route">${out.join('')}${fl}</div>`;
}
function evArriveTxt(e) {
  if (!e.endTime) return '';
  const same = !e.endDate || e.endDate === e.date;
  return same ? `→ ${e.endTime} 到` : `→ ${String(e.endDate).slice(5).replace('-', '/')} ${e.endTime} 到`;
}

function renderEvents() {
  const all = evSorted(), td = TODAY();
  const todayN = all.filter(e => !e.done && e.date === td).length;
  $('evStat').textContent = all.length ? (todayN ? '今日 ' + todayN + ' · ' : '') + '共 ' + all.length + ' 条' : '';
  $('evAll').classList.toggle('on', showAllEv);
  $('evAll').style.display = all.length ? '' : 'none';   // 一条都没有时，开关是废物

  const list = showAllEv ? all : all.filter(e => (e.date || '') >= td);
  if (!list.length) {
    $('evList').innerHTML = `<div class="empty">${all.length
      ? '今天起没有安排。点「历史」翻过去的'
      : '还没有行程。一句话就够，点「详细」能填出发/到达/航班/路费/延误'}</div>`;
    return;
  }

  $('evList').innerHTML = list.map(e => {
    const d = dayDiff(e.date);
    const late = !e.done && d < 0;
    const chip = e.done ? 'ok' : late ? 'bad' : d === 0 ? 'pri' : '';
    // 今天就说明天/后天，多此一举；再往后的才补星期几
    const wd = (d >= 0 && d <= 2) ? '' : (WD[new Date(e.date + 'T00:00:00').getDay()] || '');
    const delay = Number(e.delay) > 0;
    const arr = evArriveTxt(e);
    // 老数据只有 place，没有 from/to；这时 place 还要露出来，否则地点就丢了
    const plain = (!e.from && !e.to && e.place) ? esc(e.place) : '';
    const bits = [wd, plain].filter(Boolean).map(x => `<span class="wd">${x}</span>`).join('');
    return `<div class="ev${d === 0 && !e.done ? ' today' : ''}${e.done ? ' done' : ''}${late ? ' past' : ''}" data-id="${e.id}">
      <div class="ev-d"><b>${esc(evDay(e.date))}</b><i>${e.time ? esc(e.time) : '全天'}</i></div>
      <div class="ev-b" data-act="edit">
        <div class="tx">${esc(e.title)}</div>
        ${evRouteHTML(e)}
        <div class="sub">
          <span class="chip ${delay ? 'bad' : chip}">${esc(delay ? '延误 ' + Number(e.delay) + ' 分' : evRel(e))}</span>
          ${delay && e.delayNote ? `<span class="wd">${esc(e.delayNote)}</span>` : ''}
          ${arr ? `<span class="arr">${esc(arr)}</span>` : ''}
          ${e.fee ? `<span class="fee">¥${Number(e.fee)}</span>` : ''}
          ${bits}
        </div>
      </div>
      <button class="box" data-act="toggle" aria-label="完成/取消">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6L9 17l-5-5"/></svg>
      </button>
      <button class="del" data-act="del" aria-label="删除">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16"/><path d="M9 7V5h6v2"/><path d="M6 7l1 13h10l1-13"/></svg>
      </button>
    </div>`;
  }).join('');
}

/* ---- 备忘 ---- */
function renderMemo() {
  $('memoStat').textContent = N.memo.length ? N.memo.length + ' 条' : '';
  if (!N.memo.length) {
    $('memoList').innerHTML = `<div class="empty">空的。想到什么随手记一句，回车就存</div>`;
    return;
  }
  $('memoList').innerHTML = N.memo.slice().reverse().map(m => `<div class="memo" data-id="${m.id}">
    <span class="tx">${esc(m.text)}</span>
    <span class="at">${esc((m.at || '').slice(5, 10).replace('-', '/'))}</span>
    <button class="del" data-act="del" aria-label="删除">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg>
    </button>
  </div>`).join('');
}

/* ---- 日记 ---- */
function renderDiaryMeta() {
  const v = N.diary[diaryDay] || '';
  $('diaryWords').textContent = v.length + ' 字';
  $('diaryDay').textContent = diaryDay === TODAY() ? '今天' : diaryDay.slice(5).replace('-', '/');
}
function renderDiaryBody() {
  const ta = $('diary');
  if (ta.dataset.day === diaryDay) { renderDiaryMeta(); return; }
  ta.dataset.day = diaryDay;
  ta.value = N.diary[diaryDay] || '';
  renderDiaryMeta();
}

/* ---- 采集监控 ---- */
function renderCollect() {
  const g = S.gallery || {}, f = S.files || {}, r = S.reader || {}, t = S.trends || {};
  const st = t.stats || {};
  $('collectAt').textContent = g.index_at ? '索引 ' + g.index_at.slice(5, 16) : '';
  setHTML($('collectStats'), [
    `<div class="stat"><div class="k">存图 · 文章组</div><div class="v">${g.articles || 0}<small>组</small></div>
      <div class="sub">${g.images || 0} 张 · ${g.bytes_h || '0'} · 今日 +${g.today_new || 0}</div></div>`,
    `<div class="stat"><div class="k">存文件 · 收件箱</div><div class="v">${f.inbox || 0}<small>个</small></div>
      <div class="sub">今日 +${f.today || 0} · ${f.today_h || '0'}</div></div>`,
    `<div class="stat"><div class="k">存文章 · 阅读库</div><div class="v">${r.total || 0}<small>篇</small></div>
      <div class="sub">今日 +${r.today_new || 0} · 本周 +${r.week_new || 0}</div></div>`,
    `<div class="stat"><div class="k">新闻 · 今日简报</div><div class="v">${st.new || 0}<small>条</small></div>
      <div class="sub">${esc(t.status || '未跑')} · 新闻源 ${(t.sources || []).filter(s => s.ok).length}/${(t.sources || []).length}</div></div>`
  ].join(''));

  const tags = [];
  if (g.live) tags.push(`<span class="tag solid">实况 ${g.live}</span>`);
  if (g.gif) tags.push(`<span class="tag">动图 ${g.gif}</span>`);
  if (g.video) tags.push(`<span class="tag">视频 ${g.video}</span>`);
  if (g.favs) tags.push(`<span class="tag">收藏 ${g.favs}</span>`);
  if (g.authors) tags.push(`<span class="tag">喜欢作者 ${g.authors}</span>`);
  if (r.ocr_done) tags.push(`<span class="tag ok">已 OCR ${r.ocr_done}</span>`);

  const rec = (g.recent || []).slice(0, 4).map(a => `<div class="li">
      <span class="t">${esc(a.title)}</span>
      <span class="s">${esc(a.platform)} · ${a.count} 项</span>
    </div>`).join('');

  const frec = (f.recent || []).map(x => `<div class="li">
      <span class="t">${esc(x.name)}</span><span class="s">${esc(x.size)}</span>
    </div>`).join('');

  setHTML($('collectList'), `
    ${tags.length ? `<div class="card-b" style="padding:0 15px 12px"><div class="tags">${tags.join('')}</div></div>` : ''}
    <details ${tags.length ? '' : 'open'}>
      <summary><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>最近存进来的图（${(g.recent || []).length}）</summary>
      ${rec || '<div class="empty">暂无</div>'}
    </details>
    <details>
      <summary><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>最近进收件箱的文件（${(f.recent || []).length}）</summary>
      ${frec || '<div class="empty">暂无</div>'}
    </details>`);
}

/* ---- 阅读进度 ---- */
function ring(pct) {
  const R = 32, C = 2 * Math.PI * R, off = C * (1 - Math.min(100, pct) / 100);
  return `<svg class="ring" viewBox="0 0 80 80" aria-hidden="true">
    <defs><linearGradient id="ringG" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="var(--pri-hi)"/><stop offset="1" stop-color="var(--pri)"/>
    </linearGradient></defs>
    <circle cx="40" cy="40" r="${R}" fill="none" stroke="var(--ring)" stroke-width="8"/>
    <circle cx="40" cy="40" r="${R}" fill="none" stroke="url(#ringG)" stroke-width="8" stroke-linecap="round"
      stroke-dasharray="${C.toFixed(1)}" stroke-dashoffset="${off.toFixed(1)}" transform="rotate(-90 40 40)"/>
    <text x="40" y="39" text-anchor="middle">${pct}%</text>
    <text class="lbl" x="40" y="53" text-anchor="middle">已读</text>
  </svg>`;
}

function renderRead() {
  const r = S.reader || {};
  $('readAt').textContent = r.total ? r.read + '/' + r.total + ' 已读' : '';
  setHTML($('readHead'), `<div class="ringwrap">
      ${ring(r.pct || 0)}
      <div class="kv" style="flex:1">
        <div class="row"><span class="k">未读</span><span class="v">${r.unread || 0} 篇${r.unread ? '，挑一篇读' : '，都读完了'}</span></div>
        <div class="row"><span class="k">总字数</span><span class="v">${esc(r.chars_h || '0 字')}</span></div>
        <div class="row"><span class="k">收藏</span><span class="v">${r.favs || 0} 篇</span></div>
      </div>
    </div>`);

  const list = (r.unread_list && r.unread_list.length ? r.unread_list : (r.recent || [])).slice(0, 5);
  const isUnread = !!(r.unread_list && r.unread_list.length);
  setHTML($('readList'), list.length ? list.map(a => `<div class="li">
      <span class="t">${esc(a.title)}</span>
      <span class="s">${isUnread ? '未读' : '已读'} · ${a.chars} 字 · ${esc(a.topic || '')}</span>
    </div>`).join('') : '<div class="empty">阅读库还是空的，往口袋丢个链接就会入库</div>');
}

/* ---- 系统巡检 ---- */
/* ---- 媒体库 ---- */
function renderMedia() {
  const m = (S && S.media) || {};
  $('mediaAt').textContent = m.titles ? (m.up ? '服务在跑' : '服务未启动') : '';
  if (!m.titles) {
    setHTML($('mediaBox'), '<div class="empty">还没有片子。把视频放进 02-媒体/动漫 · 电影 · 剧集，再双击 _媒体墙.command</div>');
    setHTML($('mediaList'), '');
    return;
  }
  setHTML($('mediaBox'), `
    <div class="mstat"><span class="k">片库</span><span class="v">${m.titles} 部 · ${m.episodes} 集 · ${esc(m.bytes_h || '')}</span></div>
    <div class="mstat"><span class="k">刮削</span><span class="v">${m.pending ? m.pending + ' 部待刮削' : (m.library_at ? '已齐 · ' + String(m.library_at).slice(5, 16) : '—')}</span></div>`);

  const cont = m.continue || [];
  const rows = cont.map(c => `<div class="li" style="flex-wrap:wrap">
      <span class="t">${esc(c.title)}</span>
      <span class="s">第 ${c.ep} 集${c.pct ? ' · ' + c.pct + '%' : ''}</span>
      <div style="flex-basis:100%"><div class="mbar"><i style="width:${Math.max(2, Math.min(100, c.pct || 0))}%"></i></div></div>
    </div>`).join('');
  setHTML($('mediaList'), (rows || '<div class="empty" style="padding:12px 15px;text-align:left">还没有在看的，开一集就会出现在这里</div>')
    + `<div class="media-go">${m.up
        ? '<a href="http://127.0.0.1:8773/" target="_blank" rel="noopener">打开媒体墙 →</a>'
        : '<span class="off">双击 02-媒体/_媒体墙.command 起服务 →</span>'}</div>`);
}

/* ---- Token 价格追踪 ---- */
/* 三条线各取一个最能说明问题的数字：最便宜的 API 单价、最快回本的套餐、核验质量。
   数据来自 13-算价/out/accuracy.json（价格页写下的快照），没有就老实说没跑过。 */
function renderLlmcost() {
  const c = (S && S.llmcost) || {};
  $('lcAt').textContent = c.ready ? ('数据 ' + String(c.at || '').slice(5)
    + (c.age > 1 ? '（' + c.age + ' 天前）' : '')) : '';
  if (!c.ready) {
    $('lcBox').innerHTML = '<div class="empty">还没跑过。双击 13-算价/_算价.command，'
      + '或从上面「Token 价格追踪」入口进去看一眼，数据就会落下来。</div>';
    $('lcList').innerHTML = '';
    return;
  }
  const ch = c.cheapest || {};
  const bp = c.best_plan || {};
  const ct = c.counts || {};
  const bad = (ct.conflict || 0);
  const hist = c.history || {};
  const topTxt = (hist.top || []).map(m => `${esc(m.name)} ${m.pct > 0 ? '↑' : '↓'} ${Math.abs(m.pct)}%`).join('、');
  $('lcBox').innerHTML = `
    <div class="mstat"><span class="k">最低价</span><span class="v">${esc(ch.name || '—')} · ${ch.cny != null ? ch.cny.toFixed(2) : '—'} 元/百万</span></div>
    <div class="mstat"><span class="k">回本点</span><span class="v">${esc(bp.name || '—')}${bp.cny != null ? ' · ' + bp.cny.toFixed(3) + ' 元/百万' : ''}</span></div>
    <div class="mstat"><span class="k">核验</span><span class="v">${ct.confirmed || 0}/${c.n_api || 0} 多源一致${bad ? ' · ' + bad + ' 条冲突' : ''} · ${c.obs || 0} 条观测</span></div>
    ${hist ? `<div class="mstat"><span class="k">价格史</span><span class="v">${esc(String(hist.from).slice(5))} → ${esc(String(hist.to).slice(5))} · ${hist.n_dates} 期 ${hist.n_models} 模型 · ${hist.n_changed ? '<b>' + hist.n_changed + ' 次调价</b>' : '一个都没动'}${topTxt ? '<br>' + topTxt : ''}</span></div>` : ''}
    ${hist.n_platforms ? `<div class="mstat"><span class="k">平台</span><span class="v">${hist.n_platforms} 个平台${hist.spread_max ? ' · 同模型最大差 ' + hist.spread_max + '×' : ''}</span></div>` : ''}`;

  const conf = (c.conflicts || []).map(x => `<div class="li">
      <span class="t">${esc(x.name)}</span>
      <span class="s">${esc(x.provider)} · ${esc(x.metric)} 与上游差 ${x.rel}%</span>
    </div>`).join('');
  $('lcList').innerHTML = (conf || '<div class="empty" style="padding:10px 15px;text-align:left">本轮没有数值冲突</div>')
    + `<div class="media-go">${c.up
        ? '<a href="http://127.0.0.1:8776/" target="_blank" rel="noopener">打开 Token 价格追踪 →</a>'
        : '<span class="off">入口条点「Token 价格追踪」即可起服务 →</span>'}</div>`;
}

/* 服务方阵的显示名：格子只有 ~99px 宽，服务端 svc_name 有几个偏长
   （口袋（传输/抓取）、微信助手 gateway、Token 价格追踪…），塞进去只会被省略号切掉。
   名字的真相仍在服务端，这里只是给方格用的短别名；没登记的照旧用 s.name。 */
const SVC_ALIAS = {
  pocket: '口袋', gallery: '看图', reader: '阅读', media: '媒体墙', inspect: '巡检',
  llmcost: '价格', follow: '关注', ghrepos: 'GitHub',
  gateway: '微信', ollama: 'Ollama', qdrant: 'Qdrant'
};
const svcName = (s) => SVC_ALIAS[s.id] || s.name;
const svcShort = (s) => SVC_ALIAS[s.id] || String(s.name || '').slice(0, 6);

/* 这台机器上装了的那几个（2026-11-25）。
   服务端多给一个 installed：没装的别画成红点 —— 那是「压根没有」，不是「掉线」。
   老服务端不带这个字段，`!== false` 让行为跟以前一模一样（全画）。
   展开过「显示全部」之后记在 localStorage：刷页面、换回来都还摊着，不用每次重点。 */
let SVC_ALL = (() => { try { return localStorage.getItem('moshan.svcAll') === '1'; } catch (e) { return false; } })();
function svcShown() {
  const all = (S && S.services) || [];
  return SVC_ALL ? all : all.filter(s => s.up || s.installed !== false);
}
const svcHidden = () => (((S && S.services) || []).filter(s => !s.up && s.installed === false).length);

/* 点格子：在线的开页面；按需/掉线的拉起来（跟入口条同一个 /api/apps/launch，
   免得两处各写一套启动逻辑）。不自动开新标签 —— await 之后再 window.open 多半被拦。 */
async function onSvcClick(e) {
  const el = e.target.closest('.svc-t');
  if (!el || el.classList.contains('booting')) return;
  const id = el.dataset.svc;
  const s = (S.services || []).find(x => x.id === id);
  if (!s) return;
  const nm = svcShort(s);
  // 没装的格子（摊开「还有 N 项没装」才看得到）：说清楚为什么点不动，
  // 别去走启动流程 —— 结果只会是「启动脚本不在」。
  if (s.installed === false && !s.up) {
    toast(s.name + '：' + (s.why || '这台机器上没装它'));
    return;
  }

  if (s.up) {
    // 点服务格子也默认留在中台里 —— 跟点插件胶囊落到同一个内嵌舞台，
    // 只有反代不认的（网关、ollama、qdrant 这些没有网页界面 / 不在清单里的）才交给浏览器。
    // href 是「/dash?v=ops」这种中台自己的页：直接切页，连反代都不用走。
    if (s.href && s.href.charAt(0) === '/' && s.href.charAt(1) !== '/') { location.href = s.href; return; }
    const b = (APPS.builtin || []).find(x => x.id === s.id && x.port);
    if (b) { openEmbed(b.id, b.name || nm, s.href || b.url); return; }
    const url = s.href || (s.port ? 'http://127.0.0.1:' + s.port + '/' : '');
    if (url) window.open(url, '_blank', 'noopener');
    return;
  }
  if (!s.lazy) {
    toast('「' + nm + '」不归页面管：等心跳自动拉起，或看 ~/Library/Logs');
    return;
  }

  el.classList.add('booting');
  toast('正在启动 ' + nm + '…');
  try {
    const r = await api('/api/apps/launch', { method: 'POST', body: JSON.stringify({ id, builtin: true }) });
    if (r && r.ok) toast(nm + (r.pending ? ' 正在扫盘，稍等再点' : (r.started ? ' 已启动' : ' 本来就在跑')));
    else toast((r && r.error) || '没起来');
  } catch (err) {
    toast('启动失败：' + err.message);
  } finally {
    el.classList.remove('booting');
    loadAll();          // 重新探活，格子自己变色，不用手动刷
  }
}

/* 服务方阵的渲染：跟 renderOps 吃同一份 S.services，各画各的 ——
   胶囊在巡检卡里（清单口径），方阵在自己那张卡里（仪表口径）。 */
function renderSvcGrid() {
  const box = $('svcGridBox');
  if (!box) return;
  // 跟巡检卡那排胶囊吃同一份口径：本机没装的（installed=false）不占格子，
  // 否则方阵里永远有几格灰着，读起来像「一直有服务没起来」。
  const svcs = svcShown();
  const nUp = svcs.filter(s => s.up).length;
  const nLazy = svcs.filter(s => !s.up && s.lazy).length;
  // 「掉线」只数装了的：没装的摊开后也在 svcs 里，但它不是掉线（2026-11-25）
  const nDown = svcs.filter(s => !s.up && !s.lazy && s.installed !== false).length;
  // 卡头那个「x/y 在线」只算常驻服务（2026-11-21）：按需的关着是常态，
  // 拿 13 当分母会读成「七个没了」，其实只有一个真掉线。
  const res = svcs.filter(s => !s.lazy && s.installed !== false);
  const nResUp = res.filter(s => s.up).length;

  // 卡头右侧：在线数 + （有掉线才出现）掉线数。红点只跟着「真掉线」亮，
  // 不能因为「有几个在线」就变红 —— 那读起来像「在线的东西出问题了」。
  $('svcgAt').innerHTML = `<i class="dot ${nDown ? 'bad' : (nUp ? 'ok' : 'idle')} live"></i>`
    + `<span data-sum>${nResUp}/${res.length} 常驻在线</span>`
    + (nDown ? `<span style="color:var(--bad)">· ${nDown} 掉线</span>` : '');

  setHTML(box, `<div class="svcgrid" id="svcGrid">${svcs.map(s => {
    // 没装的格子（只有摊开「还有 N 项没装」时才在这里）不能画成掉线
    const st = s.up ? 'up' : (s.installed === false ? 'gone' : (s.lazy ? 'lazy' : 'down'));
    const tip = s.name + ' · 端口 ' + s.port + ' · ' + (s.up ? '在跑，点开页面'
      : s.installed === false ? ('这台机器上没装' + (s.why ? '：' + s.why : ''))
      : s.lazy ? '没开（正常）：点一下启动，页面关掉自己退' : '端口不通，点一下重试');
    const aria = s.name + '：' + (s.up ? '运行中'
      : (s.installed === false ? '没装' : (s.lazy ? '未启动' : '掉线')));
    return `<button class="svc-t ${st}" data-svc="${esc(s.id || '')}"
      title="${esc(tip)}" aria-label="${esc(aria)}">
      <span class="n">${esc(svcName(s))}</span><span class="p">:${s.port}</span>
      <span class="d"></span><span class="t"></span></button>`;
  }).join('')}<div class="svc-tail"><span>未开 <b>${nLazy}</b> 个</span><span>点格子启动</span></div></div>
  <div class="svc-ft">
    <span class="k up"><i></i><b>${nUp}</b> 运行</span>
    <span class="k lazy"><i></i><b>${nLazy}</b> 未开</span>
    ${nDown ? `<span class="k down"><i></i><b>${nDown}</b> 掉线</span>` : ''}
    <span class="r">PROBE 15S</span>
  </div>`);

  if (!box.dataset.wired) {                  // 每次重绘都换 DOM，监听只挂一次
    box.dataset.wired = '1';
    box.addEventListener('click', onSvcClick);
  }

  /* delay 按**实量**列数错开：卡片拖窄会掉到 4/3 列，写死 6 的话波会歪。 */
  requestAnimationFrame(() => {
    const g = $('svcGrid');
    if (!g) return;
    const cols = getComputedStyle(g).gridTemplateColumns.split(' ').length || 6;
    [].forEach.call(g.querySelectorAll('.svc-t'), (el, i) => {
      el.style.setProperty('--d', ((i % cols) * .18 + Math.floor(i / cols) * .24).toFixed(2) + 's');
    });
  });
}

/* 探活涟漪：每 1.3s 挑一个在线格放一圈。一次只一个 —— 全铺开就成屏保了。
   全局 prefers-reduced-motion 那条已经会关掉动画，这里再挡一下省掉无用的 DOM。 */
setInterval(() => {
  if (matchMedia('(prefers-reduced-motion:reduce)').matches) return;
  const ups = document.querySelectorAll('#svcGrid .svc-t.up');
  if (!ups.length) return;
  const el = ups[Math.floor(Math.random() * ups.length)];
  const ring = document.createElement('span');
  ring.className = 'png';
  el.appendChild(ring);
  setTimeout(() => ring.remove(), 1000);
}, 1300);

