/* ============================================================
   外观偏好 + 设置 + 布局（2026-11-18）
   偏好全存 localStorage，不进 notes.json —— 换浏览器就该各是各的
   ============================================================ */
const LS_THEME = 'dash_theme', LS_PREFS = 'dash_prefs', LS_LAYOUT = 'dash_layout';
const ICON = {
  sun: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="4.2"/><path d="M12 2.6v2.4M12 19v2.4M4.2 4.2l1.7 1.7M18.1 18.1l1.7 1.7M2.6 12h2.4M19 12h2.4M4.2 19.8l1.7-1.7M18.1 5.9l1.7-1.7"/></svg>',
  moon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20.5 14.6A8.6 8.6 0 0 1 9.4 3.5a8.6 8.6 0 1 0 11.1 11.1z"/></svg>'
};
function readJSON(k, d) { try { const v = JSON.parse(localStorage.getItem(k)); return v == null ? d : v; } catch (e) { return d; } }
function writeJSON(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { } }

/* ============================================================
   多块工作台（2026-11-29）
   用户原话：「主页面可以设置好几个，由用户自己设置，工作台1、工作台2等等，
   也可以随便命名，放在左边的功能栏目第一部分，专门一个栏目；里面的卡片由
   用户从各个插件里面的卡片里选择，有一个默认的，默认的参考之前的」。

   怎么实现：一块板 = 一份独立的布局存档（localStorage 的 dash_layout@<id>）。
   这样切板就是换一个键，整套「拖 / 缩 / 收起 / 从隐藏池加回来」原样复用 ——
   不为多板另写一套排版，两套排版一定会走偏（上一轮的教训）。
   卡片归属不另存清单：存档的 cols 里有它 = 这块板摆了它，不在 = 收在「＋ 加卡片」里。
   默认那块沿用老键 dash_layout 里那份旧存档（首次运行时整份搬过来），
   所以升级上来版面一个像素都不动。
   ============================================================ */
const LS_BOARDS = 'dash_boards';
const LS_LAYOUT_OLD = 'dash_layout';       // 老版本唯一的那份首页布局
const BOARD_SEED = 'b1';                   // 默认那块，id 固定
const BOARD_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="7.6" height="7.6" rx="1.7"/><rect x="13.4" y="3" width="7.6" height="7.6" rx="1.7"/><rect x="3" y="13.4" width="7.6" height="7.6" rx="1.7"/><rect x="13.4" y="13.4" width="7.6" height="7.6" rx="1.7"/></svg>';

function boardsRead() {
  let d = null;
  try { d = JSON.parse(localStorage.getItem(LS_BOARDS) || 'null'); } catch (e) { d = null; }
  const fresh = !d || !Array.isArray(d.list) || !d.list.length;
  if (fresh) d = { v: 1, active: BOARD_SEED, list: [{ id: BOARD_SEED, name: '工作台' }] };
  d.list = d.list.filter(b => b && b.id).map((b, i) => ({
    id: String(b.id),
    name: String(b.name || ('工作台' + (i + 1))).slice(0, 24)
  }));
  if (!d.list.some(b => b.id === BOARD_SEED)) d.list.unshift({ id: BOARD_SEED, name: '工作台' });
  // 第一次跑多板版：把老那份布局整份搬成默认板的第一份存档，原样保留用户的版面
  if (fresh) {
    try {
      const old = localStorage.getItem(LS_LAYOUT_OLD);
      if (old && !localStorage.getItem('dash_layout@' + BOARD_SEED)) {
        localStorage.setItem('dash_layout@' + BOARD_SEED, old);
      }
    } catch (e) { }
  }
  return d;
}
let BOARDS = boardsRead();
const VIEW_BOARD = new URLSearchParams(location.search).get('b') || '';
(function boardPick() {
  const want = VIEW_BOARD || BOARDS.active;
  BOARDS.active = BOARDS.list.some(b => b.id === want) ? want : BOARDS.list[0].id;
  boardsSave();
})();
function boardsSave() { try { localStorage.setItem(LS_BOARDS, JSON.stringify(BOARDS)); } catch (e) { } }
function boardById(id) { return BOARDS.list.filter(b => b.id === id)[0] || null; }
function activeBoard() { return boardById(BOARDS.active) || BOARDS.list[0]; }
/* 布局存档的键：一块板一个。全站只有这一个函数知道键长什么样 */
function layoutKey() { return 'dash_layout@' + activeBoard().id; }
function boardHref(id) {
  const u = new URL(location.href);
  u.searchParams.delete('v');
  u.hash = '';
  if (!id || id === BOARD_SEED) u.searchParams.delete('b'); else u.searchParams.set('b', id);
  return u.pathname + u.search;
}
function boardNewId() {
  return 'b' + Date.now().toString(36).slice(-5) + String(10 + Math.floor(Math.random() * 89));
}
/* 这块板上摆了几张卡（左栏那个数字）。没存过存档的一律不给数字 ——
   默认板的真实张数得等布局落盘后才知道（HTML 里后加的卡不在 DEFAULT_COLS 里）。 */
function boardCardN(id) {
  let L = null;
  try { L = JSON.parse(localStorage.getItem('dash_layout@' + id) || 'null'); } catch (e) { L = null; }
  if (!L) return 0;
  return (L.cols || []).reduce((n, c) => n + (c || []).length, 0);
}
/* 新板的初始存档：四列全空、所有卡都收起来 —— 让用户自己从「＋ 加卡片」里挑。
   empty:1 是给 applyLayout 的暗号：允许「key 一个都没有」，否则它会判存档无效整份放弃。 */
function boardSeed() {
  if (activeBoard().id === BOARD_SEED) return null;   // 默认板：HTML 里的初始版面就是默认
  const ids = [].map.call(document.querySelectorAll('[data-card]'), c => c.dataset.card);
  return { v: 7, empty: 1, cols: [[], [], [], []], hidden: ids,
           size: {}, fold: {}, pos: {}, pinmeta: {} };
}
function boardSwitch(id) {
  if (!boardById(id)) return;
  // 已经站在它的首页了（也不是在别的页上）：不用白刷一遍
  if (id === BOARDS.active && !document.body.dataset.page
      && !document.body.classList.contains('v-more')) return;
  BOARDS.active = id;
  boardsSave();
  location.href = boardHref(id);
}
function boardCreate() {
  if (BOARDS.list.length >= 12) { toast('最多 12 块，够用了'); return null; }
  let n = BOARDS.list.length + 1;
  const used = BOARDS.list.map(b => b.name);
  while (used.indexOf('工作台' + n) >= 0) n++;
  const b = { id: boardNewId(), name: '工作台' + n };
  BOARDS.list.push(b);
  boardsSave();
  return b;
}
function boardDelete(id) {
  const b = boardById(id);
  if (!b) return;
  if (BOARDS.list.length <= 1) { toast('至少留一块'); return; }
  BOARDS.list = BOARDS.list.filter(x => x.id !== id);
  try { localStorage.removeItem('dash_layout@' + id); } catch (e) { }
  if (BOARDS.active === id) {
    BOARDS.active = BOARDS.list[0].id;
    boardsSave();
    location.href = boardHref(BOARDS.active);
    return;
  }
  boardsSave();
  renderSide();
  toast('删掉了「' + b.name + '」');
}
function boardDuplicate(id) {
  const src = boardById(id);
  if (!src) return;
  if (BOARDS.list.length >= 12) { toast('最多 12 块，够用了'); return; }
  const b = { id: boardNewId(), name: (src.name + ' 副本').slice(0, 24) };
  BOARDS.list.push(b);
  try {
    const L = localStorage.getItem('dash_layout@' + id);
    if (L) localStorage.setItem('dash_layout@' + b.id, L);
  } catch (e) { }
  boardsSave();
  renderSide();
  toast('复制好了：' + b.name);
}
/* 行内改名：就地长一个输入框。不用 prompt()/confirm() —— WKWebView 没挂 UI 委托，
   那三个原生弹窗调用后直接返回 null，用户会以为「点了没反应」。 */
function boardRename(id) {
  const row = document.querySelector('.side-row[data-board="' + id + '"]');
  const b = boardById(id);
  if (!row || !b) return;
  row.classList.add('renaming');
  row.innerHTML = '';
  const inp = document.createElement('input');
  inp.className = 'sb-name';
  inp.value = b.name;
  inp.maxLength = 24;
  inp.setAttribute('aria-label', '工作台名字');
  row.appendChild(inp);
  inp.focus(); inp.select();
  let done = false;
  const commit = (save) => {
    if (done) return;
    done = true;
    const v = (inp.value || '').trim().slice(0, 24);
    if (save && v && v !== b.name) { b.name = v; boardsSave(); toast('改好了：' + v); }
    renderSide();
    boardPaintBrand();
  };
  inp.addEventListener('keydown', e => {
    e.stopPropagation();              // 别让全局 Esc 顺手把编辑态 / 抽屉也关掉
    if (e.key === 'Enter') { e.preventDefault(); commit(true); }
    else if (e.key === 'Escape') { e.preventDefault(); commit(false); }
  });
  inp.addEventListener('blur', () => commit(true));
  inp.addEventListener('click', e => e.stopPropagation());
}
/* 顶栏左上那颗「工作台」：名字跟着当前这块板走，点一下回它的首页。
   在多块板之间切来切去，得让人一眼看出「我现在站在哪块板上」。 */
function boardPaintBrand() {
  const tx = document.querySelector('.brand-tx b');
  if (tx) tx.textContent = activeBoard().name;
  try { document.title = activeBoard().name + ' · AI 项目工作台'; } catch (e) { }
}
/* 空板子上给一句人话：不然进来看见一整片空白，会以为页面又坏了。
   （只用 body 上的标记判断是不是首页 —— 那几个 const 还没定义时会被 TDZ 咬。） */
function boardPaintEmpty() {
  if (document.body.dataset.page || document.body.classList.contains('v-more')) return;
  const old = $('boardEmpty');
  if (old) old.remove();
  const vis = [].filter.call(document.querySelectorAll('main [data-card]'),
    c => c.offsetParent !== null);
  if (vis.length) return;
  const m = document.querySelector('main');
  if (!m) return;
  const d = document.createElement('div');
  d.id = 'boardEmpty';
  d.className = 'board-empty';
  d.innerHTML = '<b>' + esc(activeBoard().name) + ' 还是空的</b>'
    + '点右上角那颗 <kbd>卡片大小 / 布局</kbd>，再点 <kbd>＋ 加卡片</kbd>，'
    + '从全部插件卡片里挑要摆的。<br>怎么摆、多大，都只记在这一块板上，别的板不受影响。';
  m.insertBefore(d, m.firstChild);
}

const THEMES = ['auto', 'light', 'dark'];
const INTERVALS = [0, 15, 30, 60];
let THEME = (function () {
  var v = 'auto';
  try {
    /* cookie 优先：它跨端口，五个插件页在工作台切了深色能一起变。
       localStorage 留作老数据的兜底。 */
    var m = document.cookie.match(/(?:^|; )cuntu_theme=([^;]*)/);
    v = m ? decodeURIComponent(m[1]) : (localStorage.getItem(LS_THEME) || 'auto');
  } catch (e) { }
  return THEMES.indexOf(v) >= 0 ? v : 'auto';   // 存坏了就回落到跟随系统
})();
let PREFS = Object.assign({ interval: 60, past: false, motion: true }, readJSON(LS_PREFS, {}));
if (INTERVALS.indexOf(Number(PREFS.interval)) < 0) PREFS.interval = 60;

const sysDark = () => window.matchMedia('(prefers-color-scheme:dark)').matches;
const isDark = () => THEME === 'dark' || (THEME !== 'light' && sysDark());

function paintSeg(id, v) {
  const w = $(id); if (!w) return;
  [].forEach.call(w.children, b => {
    const on = String(b.dataset.v) === String(v);
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}
function paintSw(id, on) {
  const b = $(id); if (!b) return;
  b.dataset.on = on ? '1' : '0';
  b.setAttribute('aria-checked', on ? 'true' : 'false');
}

function applyTheme() {
  const dark = isDark();
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  const b = $('btnTheme');
  b.innerHTML = dark ? ICON.sun : ICON.moon;
  b.title = dark ? '切到浅色' : '切到深色';
  b.setAttribute('aria-label', b.title);
  paintSeg('segTheme', THEME);
}
function setTheme(mode) {
  THEME = mode;
  try { localStorage.setItem(LS_THEME, mode); } catch (e) { }
  try {
    document.cookie = 'cuntu_theme=' + encodeURIComponent(mode)
      + '; path=/; max-age=31536000; SameSite=Lax';
  } catch (e) { }
  applyTheme();
  // 插件卡是 iframe，主题不会自己跟着变：重挂一次 src 让它按新主题重画
  [].forEach.call(document.querySelectorAll('.pxc iframe'), f => {
    const pid = f.closest('[data-card]');
    const pp = pid && pinParts(pid.dataset.card);
    if (pp) f.src = pinSrc(pp.pid, pp.cid);
  });
}
/* ---- 皮肤 + 强调色（2026-11-22） --------------------------------------------
   三个约束决定了这套写法：
   1. 存在**服务端**（_工作台/appearance.json），不是 localStorage。插件页各自
      一个端口，localStorage 互不相通；而且换台机器、换个浏览器该是同一个样子。
   2. **不在前端算颜色**。强调色的明度要压到「当正文色也能过对比度」，这套算法
      只在 appearance.py 里有一份；前端只负责把选中的值 POST 上去、把样式重挂一次。
      前端再抄一遍明度公式，两边迟早在某个色值上分叉。
   3. 皮肤切换**立刻生效**（四套皮肤的规则都已经在那份 CSS 里了），强调色要等
      服务端重新生成 CSS，所以换色后会带时间戳重挂 <link>。
--------------------------------------------------------------------------- */
let APPEAR = { skin: 'classic', accent: '#0a84ff', bg: 'auto', skins: [], presets: [], bgs: [] };
let appearLoaded = false;

function skinName(id) {
  const s = (APPEAR.skins || []).filter(x => x.id === id)[0];
  return s ? s.name : id;
}

/* 壁纸真图地址。custom 那张会带 ?v=mtime（服务端给的），换图后不会读到旧缓存。 */
function wallSrc(b) {
  return '/__wall/' + b.key + '.jpg' + (b.ver || '');
}

/* 背景选择器（2026-11-22 晚）
   两颗一等公民：「跟随皮肤」(auto) 和「自定义」；中间是六张预设。
   auto 的缩略图把三套皮肤的默认底并排拼出来 —— 它是「三张」不是「一张」，
   画成一张图会让人以为选了它就只能那样。 */
function renderWalls() {
  const el = $('setWall');
  if (!el) return;
  const auto = APPEAR.bg === 'auto';
  let html = '<button type="button" class="wl' + (auto ? ' on' : '') + '" data-bg="auto"' +
    ' role="radio" aria-checked="' + auto + '"' +
    ' title="每套皮肤用自己的默认底：拟物=晨光、毛玻璃=冷雾、液态玻璃=折射">' +
    '<i></i><b>跟随皮肤</b></button>';
  html += (APPEAR.bgs || []).map(b => {
    const on = APPEAR.bg === b.key;
    const pick = '<label class="wl-pick" title="换一张">' +
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round">' +
      '<path d="M12 5v14M5 12h14"/></svg>' +
      '<input type="file" accept="image/*" aria-label="换一张背景图"></label>';
    if (b.key === 'custom') {
      if (!b.has) {
        // 还没有自定义图时整格就是上传按钮：里面再套一个小角标会有两个「＋」，看着像 bug
        return '<label class="wl wl-empty wl-upload" data-bg="custom" title="上传一张自己的图">' +
          '<i></i><b>自定义</b>' +
          '<input type="file" accept="image/*" aria-label="上传背景图"></label>';
      }
      return '<div class="wl' + (on ? ' on' : '') + '" data-bg="custom" title="' + (b.note || '') + '">' +
        '<i style="background-image:url(' + wallSrc(b) + ')"></i><b>自定义</b>' + pick + '</div>';
    }
    return '<button type="button" class="wl' + (on ? ' on' : '') + '" data-bg="' + b.key + '"' +
      ' role="radio" aria-checked="' + on + '" title="' + (b.note || '') + '">' +
      '<i style="background-image:url(' + wallSrc(b) + ')"></i><b>' + b.name + '</b></button>';
  }).join('');
  el.innerHTML = html;
}

function renderAppearance() {
  const sk = $('setSkins');
  if (sk) {
    sk.innerHTML = (APPEAR.skins || []).map(s =>
      '<button type="button" class="sk' + (s.id === APPEAR.skin ? ' on' : '') + '"' +
      ' data-skin="' + s.id + '" role="radio" aria-checked="' + (s.id === APPEAR.skin) + '"' +
      ' title="' + (s.note || '') + '">' +
      '<span class="sk-pv"><i></i><i></i><i></i></span><b>' + s.name + '</b></button>'
    ).join('');
  }
  const ac = $('setAccent');
  if (ac) {
    const classic = APPEAR.skin === 'classic';
    ac.className = 'accs' + (classic ? ' off' : '');
    ac.innerHTML = (APPEAR.presets || []).map(p =>
      '<button type="button" class="ac' + (p.hex === APPEAR.accent ? ' on' : '') + '"' +
      ' data-hex="' + p.hex + '" style="--c:' + p.hex + '" title="' + p.name + '"' +
      ' aria-label="' + p.name + '"></button>'
    ).join('') +
      '<label class="ac ac-free" title="自定义颜色（取色器）">' +
      '<input type="color" id="acCustom" value="' + APPEAR.accent + '" aria-label="自定义颜色"></label>';
  }
  const note = $('accentNote');
  if (note) {
    note.textContent = APPEAR.skin === 'classic'
      ? '经典皮肤保留原靛紫；选「拟物 / 扁平毛玻璃 / 液态玻璃」后强调色才生效'
      : '四套皮肤共用这一个色，换皮肤颜色跟过去';
  }
  renderWalls();
  const wn = $('wallNote');
  if (wn) {
    wn.textContent = APPEAR.bg === 'auto'
      ? '每套用自己的默认底：拟物晨光 · 毛玻璃冷雾 · 玻璃折射' +
        (APPEAR.skin === 'classic' ? '（经典默认无壁纸）' : '')
      : '四套皮肤共用这一张，换皮肤底不变';
  }
}

async function loadAppearance(force) {
  if (appearLoaded && !force) return;
  try {
    const r = await fetch('/api/appearance', { cache: 'no-store' });
    if (r.ok) { APPEAR = Object.assign(APPEAR, await r.json()); appearLoaded = true; }
  } catch (e) { }
  renderAppearance();
}

/* 换皮之后要让插件卡（同源 iframe）重挂一次：它们引的是自己的
   /__appearance.css，不重挂就一直停在旧皮上。 */
function reloadPxFrames() {
  [].forEach.call(document.querySelectorAll('.pxc iframe'), f => {
    const card = f.closest('[data-card]');
    const pp = card && pinParts(card.dataset.card);
    if (pp) f.src = pinSrc(pp.pid, pp.cid);
  });
}

function reloadAppearanceCss() {
  const l = document.querySelector('link[href*="__appearance.css"]');
  if (l) l.href = '/__appearance.css?t=' + Date.now();
}

async function saveAppearance(patch, say) {
  const before = { skin: APPEAR.skin, accent: APPEAR.accent, bg: APPEAR.bg };
  if (patch.skin) {                       // 皮肤：先落下，界面立刻变
    APPEAR.skin = patch.skin;
    document.documentElement.dataset.skin = patch.skin;
    renderAppearance();
  }
  if (patch.bg) {                         // 背景：也是立刻切（规则都在 CSS 里等着）
    APPEAR.bg = patch.bg;
    renderAppearance();
  }
  try {
    const r = await fetch('/api/appearance', {
      method: 'POST', cache: 'no-store',
      headers: { 'x-token': TOKEN, 'content-type': 'application/json' },
      body: JSON.stringify(patch)
    });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const d = await r.json();
    APPEAR.skin = d.skin || APPEAR.skin;
    APPEAR.accent = d.accent || APPEAR.accent;
    APPEAR.bg = d.bg || APPEAR.bg;
    APPEAR.bg_eff = d.bg_eff || APPEAR.bg_eff;
    document.documentElement.dataset.skin = APPEAR.skin;
    renderAppearance();
    reloadAppearanceCss();                // 强调色/壁纸都是服务端算完写进 CSS 的
    reloadPxFrames();
    if (say) toast(say);
  } catch (e) {
    APPEAR.skin = before.skin; APPEAR.accent = before.accent; APPEAR.bg = before.bg;
    document.documentElement.dataset.skin = before.skin;
    renderAppearance();
    toast('没存上：' + (e.message || '接口不通'));
  }
}

/* 自定义壁纸（2026-11-22 晚）
   缩放在前端做：手机相机原图动辄 8MB / 5000px，服务端这台机器没装 Pillow，
   而浏览器本来就有 canvas。压到 1800 宽、JPEG .84 —— 铺满 2K 屏足够，落盘 200KB 上下。 */
async function uploadWall(file) {
  if (!file) return;
  const box = $('setWall');
  if (box) box.classList.add('bg-busy');
  try {
    const url = URL.createObjectURL(file);
    const img = new Image();
    await new Promise((res, rej) => { img.onload = res; img.onerror = rej; img.src = url; });
    const nw = img.naturalWidth || 1800, nh = img.naturalHeight || 1000;
    const sc = Math.min(1, 1800 / nw);
    const c = document.createElement('canvas');
    c.width = Math.round(nw * sc); c.height = Math.round(nh * sc);
    c.getContext('2d').drawImage(img, 0, 0, c.width, c.height);
    URL.revokeObjectURL(url);
    const data = c.toDataURL('image/jpeg', .84);
    const r = await fetch('/api/appearance/wall', {
      method: 'POST', cache: 'no-store',
      headers: { 'x-token': TOKEN, 'content-type': 'application/json' },
      body: JSON.stringify({ data })
    });
    if (!r.ok) throw new Error('HTTP ' + r.status + (r.status === 413 ? '（图太大）' : ''));
    await loadAppearance(true);           // custom 的 has/ver 变了，清单重拉
    reloadAppearanceCss();
    reloadPxFrames();
    toast('背景已换成这张图');
  } catch (err) {
    toast('这张图用不了（iPhone 的 HEIC 请先导出成 JPEG）：' + (err.message || '解码失败'));
  } finally {
    if (box) box.classList.remove('bg-busy');
  }
}

document.addEventListener('click', e => {
  const sk = e.target.closest && e.target.closest('#setSkins .sk');
  if (sk) { saveAppearance({ skin: sk.dataset.skin }, '皮肤换成「' + skinName(sk.dataset.skin) + '」'); return; }
  const ac = e.target.closest && e.target.closest('#setAccent .ac[data-hex]');
  if (ac && APPEAR.skin !== 'classic') { saveAppearance({ accent: ac.dataset.hex }, '强调色已换'); return; }
  const wl = e.target.closest && e.target.closest('#setWall .wl[data-bg]');
  if (wl) {
    if (wl.classList.contains('wl-upload')) return;  // 空的自定义格：点它就是开文件选择
    if (e.target.closest('.wl-pick')) return;   // 角标 = 换图，不当作选中
    if (wl.classList.contains('no')) return;
    const k = wl.dataset.bg;
    const nm = (APPEAR.bgs || []).filter(x => x.key === k)[0];
    saveAppearance({ bg: k }, k === 'auto' ? '背景跟随皮肤' : '背景换成「' + (nm ? nm.name : '自定义') + '」');
    return;
  }
});
document.addEventListener('change', e => {
  if (e.target && e.target.id === 'acCustom' && APPEAR.skin !== 'classic') {
    saveAppearance({ accent: e.target.value }, '强调色已换');
  }
  // 壁纸上传：input 会随着 renderWalls 重建，只能事件委托
  if (e.target && e.target.type === 'file' &&
      (e.target.closest('.wl-pick') || e.target.closest('.wl-upload'))) {
    uploadWall(e.target.files && e.target.files[0]);
    e.target.value = '';                  // 允许连选同一张
  }
});

function applyMotion() {
  document.documentElement.dataset.motion = PREFS.motion ? 'on' : 'off';
  paintSw('swMotion', PREFS.motion);
}
function startTimer() {
  if (timer) { clearInterval(timer); timer = null; }
  const sec = Number(PREFS.interval) || 0;
  if (!sec) return;
  // 编辑备忘录/日记时不再整页停更：loadAll 里写回笔记那一段自己会用 !dirty 挡，
  // 但监控数据（任务清单/传输助手/服务在线）该照常刷 —— 以前用 !dirty 一挡，
  // 焦点留在备忘录输入框里（或一次保存失败 dirty 再没清掉）整页就冻在那儿。
  timer = setInterval(() => { if (!document.hidden) loadAll(); }, sec * 1000);
}
/* 任务清单单独走 15 秒：它不在 /api/dash 那条链路上，吃的是 /api/tasks
   （后端 6 秒缓存 + 十几毫秒增量扫描）。跟着整页 60 秒刷新走，它就永远比
   旁边实时取数的卡慢一拍。卡片不在当前页 / 页面在后台时不拉。 */
setInterval(() => {
  if (document.hidden) return;
  const card = document.querySelector('[data-card="hostwork"]');
  if (!card || !card.getClientRects().length) return;   // 没摆这张卡 / 在别的页
  loadTasks();
}, 15000);
/* 进行中那几行的秒表：后端一分钟才给一次快照，本地每秒自己走一格 ——
   起点用后端算的 t0（毫秒），所以跟服务端那本账不会越走越偏。
   进度条同一个节奏：它的长度是「已跑 / 同模型中位」，每秒当然也会变，
   这里顺手推一把，别等下一次快照才跳一格。
   两样都取不到时这个定时器什么也不做，成本就是一次 querySelectorAll。 */
setInterval(() => {
  if (document.hidden) return;
  const now = Date.now();
  document.querySelectorAll('[data-rt]').forEach(el => {
    const t0 = Number(el.dataset.rt);
    if (t0 > 0) el.textContent = wlDur(Math.max(0, Math.round((now - t0) / 1000)));
  });
  document.querySelectorAll('.wl-runbar[data-rt0]').forEach(b => {
    const t0 = Number(b.dataset.rt0) || 0, base = Number(b.dataset.rbb) || 0;
    if (!(t0 > 0) || !(base > 0)) return;
    const p = Math.max(0, now - t0) / 1000 / base;
    const pct = Math.min(0.97, Math.max(0.06, p));
    b.style.setProperty('--p', (pct * 100).toFixed(1) + '%');
    b.setAttribute('aria-valuenow', String(Math.round(pct * 100)));
    b.classList.toggle('late', p >= 1);
  });
}, 1000);

/* ---- 设置抽屉 ---- */
let drawerOpen = false;
let drawerFrom = null;
function openDrawer() {
  drawerFrom = document.activeElement;
  const d = $('drawer'), sc = $('scrim');
  d.hidden = false; sc.hidden = false;
  requestAnimationFrame(() => { d.classList.add('on'); sc.classList.add('on'); });
  drawerOpen = true;
  paintSeg('segTheme', THEME); paintSeg('segInt', PREFS.interval);
  paintSw('swMotion', PREFS.motion); paintSw('swPast', PREFS.past);
  loadAppearance();                       // 皮肤清单只在第一次打开时拉一次
  setTimeout(() => $('btnSetClose').focus(), 60);
}
function closeDrawer() {
  if (!drawerOpen) return;
  const d = $('drawer'), sc = $('scrim');
  d.classList.remove('on'); sc.classList.remove('on');
  drawerOpen = false;
  setTimeout(() => { if (!drawerOpen) { d.hidden = true; sc.hidden = true; } }, 280);
  if (drawerFrom && drawerFrom.focus) { try { drawerFrom.focus(); } catch (e) { } }
  drawerFrom = null;
}

/* ---- 布局：卡片可拖动、可收起 ---- */
// 顶区（通栏落点）：两张工作卡各占半列于是并排，工作流水整行。
// 「今日」2026-11-19 搬去顶栏了，不再是这一行的成员。
// 顺序 = 6 列网格展开后的视觉顺序（列只是 DOM 分组，display:contents 之后不影响排版）。
// 「恢复默认」按这张表落位，所以它必须跟 HTML 里的初始顺序一致。
const DEFAULT_COLS = [
  ['pocketwork', 'hostwork', 'flowlog'],
  ['transfer', 'todo', 'event', 'diary', 'ledger'],
  ['memo', 'collect', 'read'],
  ['ops', 'svcgrid', 'trends', 'media', 'llmcost', 'apps']
];
const colEls = () => [].slice.call(document.querySelectorAll('.grid > .col, .topzone'));
const cardsIn = (col) => [].slice.call(col.querySelectorAll(':scope > [data-card]'));
let editing = false;

function layoutSnapshot() {
  // 2026-11-21：插件页那几张（data-hostonly）也一起存 —— 首页能自选它们之后，
  // 「放没放上来、多大、折不折」都得跟普通卡走同一份快照，否则重启就丢。
  const cols = colEls().map(c => cardsIn(c).filter(x => x.style.display !== 'none').map(x => x.dataset.card));
  const hidden = [].filter.call(document.querySelectorAll('[data-card]'), x => x.style.display === 'none')
    .map(x => x.dataset.card);
  // 尺寸只记跟默认不一样的（默认按 SZ_DEF 的列数 + 自动高），压得住 localStorage
  const size = {};
  [].forEach.call(document.querySelectorAll('[data-card]'), c => {
    const s = cardSize(c), d = defSize(c.dataset.card);
    if (s.w !== String(d[0]) || s.h !== String(d[1])) size[c.dataset.card] = [s.w, s.h];
  });
  // v=6：2026-11-20 七改，宽 1~6 列、高按 56px 一行。v5 的 w 是 4 列语义
  // （1/2/3/4），h 是 110px 一格 —— 版本对不上就按换算表迁移，不能直接读。
  // 折叠态单独一栏：它不改 w/h，所以不能塞进 size（塞了会让人以为尺寸变了）
  const fold = {};
  [].forEach.call(document.querySelectorAll('[data-card][data-fold]'), c => {
    fold[c.dataset.card] = c.dataset.fold;
  });
  // 插件卡的名字（px:插件:卡片 只写了 id，重建时得有个人名）
  const pinmeta = {};
  [].forEach.call(document.querySelectorAll('[data-card^="px:"]'), c => {
    pinmeta[c.dataset.card] = { name: c.dataset.title || '' };
  });
  // v7：位置改成显式坐标（pos）。cols 照旧存 —— 「存档的列里有它 = 用户选了它」
  // 这条判据（homeChosen / hidden 池）还靠它，不能因为换了排版就断掉。
  return { v: 7, cols: cols, hidden: hidden, size: size, fold: fold, pos: POS,
           appbar: abSnapshot(), pinmeta: pinmeta };
}
/* 入口条的顺序/收起也在这儿存。数据没回来时（APP_LAYOUT 还没读）不能拿空值覆盖 ——
   那会把用户排好的顺序冲掉，所以退回读盘里那份。 */
function abSnapshot() {
  const o = APP_LAYOUT_READY
    ? { order: APP_LAYOUT.order.slice(), hidden: APP_LAYOUT.hidden.slice() }
    : appLayoutState();
  try { localStorage.setItem(LS_APPBAR, JSON.stringify(o)); } catch (e) { }
  return o;
}
function saveLayout() {
  paintSplit();
  // 巡检页里卡片都被搬进了 .more-wrap，逐列快照会失真（列序是空的）——
  // 这一页只写尺寸 + 这一页自己的上下顺序，首页那份布局原样不动。
  if (document.body.classList.contains('v-more')) { savePageSizes(); savePageOrder(); return; }
  const snap = layoutSnapshot();
  // 清空过的板（一张卡都没摆）要打 empty 标记，否则 applyLayout 会把「cols 全空」当坏档，
  // 下次进来所有卡一起冒出来（2026-11-29 多工作台）
  if (!snap.cols.reduce((n, c) => n + c.length, 0)) snap.empty = 1;
  writeJSON(layoutKey(), snap);   // 一块板一份存档（2026-11-29 多工作台）
}

function applyLayout() {
  // 新板没有存档：给一份「全空」的种子（所有卡都收在「＋ 加卡片」里）；
  // 默认板没存档＝头一次进来，交给 HTML 的初始版面，不造种子。
  const L = readJSON(layoutKey(), null) || boardSeed();
  // 空位块不在 HTML 里，得按存档先造出来 —— 不然 keys 校验一失败，整份布局作废
  const savedGaps = [];
  ((L && L.cols) || []).forEach(col => (col || []).forEach(k => {
    if (String(k).indexOf('__gap') === 0) savedGaps.push(k);
  }));
  savedGaps.forEach(id => {
    if (document.querySelector('[data-card="' + id + '"]')) return;
    const g = makeGap(id);
    (document.querySelector('main') || document.body).appendChild(g);
  });
  // 插件卡片同理：`px:<插件>:<卡片>` 也不在 HTML 里，名字存在存档的 pinmeta 里
  ((L && L.cols) || []).forEach(col => (col || []).forEach(k => {
    if (String(k).indexOf('px:') !== 0) return;
    if (document.querySelector('[data-card="' + k + '"]')) return;
    const pp = pinParts(k);
    if (!pp) return;
    const nm = ((L.pinmeta || {})[k] || {}).name || (pp.pid + ' · ' + pp.cid);
    (document.querySelector('main') || document.body).appendChild(makePin(pp.pid, pp.cid, nm));
  }));
  const all = {};
  // data-hostonly 的卡只在 ?v=host 出现，不参与首页布局与存档
  [].forEach.call(document.querySelectorAll('[data-card]'), c => { all[c.dataset.card] = c; });
  // 尺寸独立于列序：布局整份无效也照样落，免得改坏一次 cols 就把尺寸全丢了。
  // 旧版（v<5）的宽度语义不同，整份不信，全部回 SZ_DEF 默认。
  const size = (L && (L.v >= 6 || L.v === 5) && L.size) || {};
  const legacy = !!(L && L.v === 5);        // v5：宽是 4 列语义、高是 110px 一格
  Object.keys(all).forEach(k => {
    const d = defSize(k);
    all[k].dataset.w = String(d[0]);        // 每张卡都写默认值，CSS 不用再猜
    all[k].dataset.h = String(d[1]);
  });
  Object.keys(size).forEach(k => {
    const c = all[k], s = size[k];
    if (!c || !Array.isArray(s)) return;
    let w = parseInt(s[0], 10), h = parseInt(s[1], 10);
    if (legacy) {
      // 4 列 → 6 列：1/2/3/4 分别约等于 2/3/4/6 列；110px 一格 → 72px 一行
      w = [0, 2, 3, 4, 6][Math.max(0, Math.min(4, w || 0))] || defW(k);
      h = (h > 0) ? Math.round((110 * h + 16) / 72) : defH(k);
    }
    if (w >= 1 && w <= COLS_MAX) c.dataset.w = String(w);
    if (h >= 1 && h <= ROWS_MAX) c.dataset.h = String(h);
  });
  paintSplit();
  if (!L) return;                            // 头一次进来：坐标交给 settlePos()（见下）
  const cols = colEls();
  // 旧布局只有三列（那时今日卡还不在布局里）。若直接判「长度不符」就整份作废，
  // 用户辛辛苦苦排的顺序会一夜回到默认。所以缺一列时在前面补个顶区，
  // 把今日卡放回最上面，其余列原样落位。
  // 旧布局里存过 ['today'] 这一项，但它现在不是卡片了（搬进顶栏）。
  // 直接过滤掉，而不是让 keys 校验失败整份作废 —— 用户排好的顺序不能被一次改版清掉。
  let saved = Array.isArray(L.cols)
    ? L.cols.map(col => (col || []).filter(k => k !== 'today'))
    : null;
  if (saved && saved.length === cols.length - 1 && cols[0] && cols[0].classList.contains('topzone')) {
    saved = [[]].concat(saved);
  }
  // 折叠态跟尺寸一样独立于列序：cols 校验不过也照样落，不然一次改坏列序
  // 就会把「我折起来的那几张」全展开
  const fold = (L && L.fold) || {};
  Object.keys(fold).forEach(k => {
    if (all[k] && (fold[k] === 'pill' || fold[k] === 'bar')) setFold(all[k], fold[k], true);
  });
  // 布局整份无效（旧版本结构、手改坏了、卡片 key 没了）就放弃，别把卡片挪得莫名其妙。
  // 空的 cols 只有在「新建的空板」上才算合法（L.empty）—— 别的空存档一律当坏档。
  const keys = (saved || []).reduce((a, k) => a.concat(k), []);
  const ok = Array.isArray(saved) && saved.length === cols.length
    && (keys.length ? keys.every(k => all[k]) : !!(L && L.empty));
  if (!ok) return;
  const hidden = L.hidden || [];
  // 先全部复位，再按记忆落位：新版加的卡片（旧布局里没有）会留在 HTML 初始位置并显示
  Object.keys(all).forEach(k => { all[k].style.display = ''; });
  saved.forEach((keys, i) => {
    const col = cols[i]; if (!col) return;
    keys.forEach(k => { if (all[k]) col.appendChild(all[k]); });
  });
  // 旧布局里没有的卡（新版本加的）刚才被 appendChild 挤到了列首 —— 挪回它所在列的末尾，
  // 否则记账卡会跑到待办上面，看着像布局自己乱了
  Object.keys(all).forEach(k => {
    if (keys.indexOf(k) >= 0) return;
    const c = all[k], p = c.parentElement;
    if (p && (p.classList.contains('col') || p.classList.contains('topzone'))) p.appendChild(c);
  });
  hidden.forEach(k => { if (all[k]) all[k].style.display = 'none'; });
  paintHiddenN();
  /* 位置（2026-11-22）：v7 起存档里有 pos，直接落；老存档（≤v6）按当前渲染
     反推一次 —— 用户看到的版面一个像素不动，只是从此位置被记下来了，
     下一次拖卡就不会再把整页吸平。 */
  POS = {};
  if (L.pos && typeof L.pos === 'object') {
    Object.keys(L.pos).forEach(k => {
      const v = L.pos[k];
      if (Array.isArray(v) && v.length === 2) POS[k] = [parseInt(v[0], 10) || 1, parseInt(v[1], 10) || 1];
    });
  }
  applyPositions(false);           // 有坐标就先落；没有的等 settlePos 量完再落
  // v5 换算完立刻按新语义回写一份 v6：不然每次都重跑一遍换算，
  // 中间哪次改坏了默认表，用户的尺寸就会被重复折算
  if (legacy) saveLayout();
}

/* ---- 首页自选：插件页的卡默认不摆，抽屉里一键加回来（2026-11-21）----
   判据只有一条：存档的列里有它 = 用户选了它；没有 = 收着。
   收到哪儿去了？编辑态的「隐藏卡片」抽屉 —— paintHiddenN 本来就把所有
   display:none 的卡收进去，所以不用另造一套「可选卡片」列表，也不用改 UI。
   副产物：首页第一次打开跟以前一模一样（这些卡照样不占地方）。 */
function homeGate() {
  if (VIEW_PAGE || document.body.classList.contains('v-more')) return;
  const L = readJSON(layoutKey(), null) || boardSeed();
  const chosen = {};
  ((L && L.cols) || []).forEach(col => (col || []).forEach(k => { chosen[k] = 1; }));
  [].forEach.call(document.querySelectorAll('[data-card][data-hostonly]'), c => {
    const on = !!chosen[c.dataset.card];
    // 只在「该不该摆」这一维上动手，别把用户手动收起的卡翻出来
    if (on) { if (c.style.display === 'none' && !(L && (L.hidden || []).indexOf(c.dataset.card) >= 0)) c.style.display = ''; }
    else if (c.style.display !== 'none') c.style.display = 'none';
  });
  paintHiddenN();
}

function paintHiddenN() {
  const hid = [].filter.call(document.querySelectorAll('[data-card]'), x => x.style.display === 'none');
  // 收起的入口也进这个盒子：× 只负责「从这条里拿掉」，没地方拿回来就成了一次性操作
  const hidApp = (APP_LAYOUT.hidden || []).filter(id => appEntry(id)).map(id => {
    const e = appEntry(id);
    return { id: id, name: e.a.name };
  });
  const n = hid.length + hidApp.length;
  $('ebHiddenN').textContent = n;
  setHTML($('hiddenPool'), n
    ? hid.map(c => {
        // 带一枚来源标签：这些「没摆上首页」的卡里，既有我自己收起来的，也有
        // 本机工作 / 巡检两页的详情卡 —— 不标一下，加的时候分不清它是哪来的。
        const pg = c.getAttribute('data-hostonly');
        const tag = pg === 'host' ? 'Agent 监控' : (pg === 'ops' ? '巡检' : '');
        return '<button type="button" data-show="' + c.dataset.card + '" title="点一下加到首页（跟普通卡一样能拖、能改大小）">'
          + (tag ? '<span class="hp-tag">' + tag + '</span>' : '')
          + '＋ ' + esc(c.dataset.title || c.dataset.card) + '</button>';
      }).join('')
      + hidApp.map(x => '<button type="button" data-showapp="' + esc(x.id) + '" title="收起的入口，点一下放回左栏">'
        + '<span class="hp-tag">入口</span> ＋ ' + esc(x.name) + '</button>').join('')
    : '<span class="hp-empty">全部卡片和插件都在页面上</span>');
  boardPaintEmpty();          // 卡片全收起来 / 全加回来时，主区那条引导跟着来去
}

/* ---- 折叠态（2026-11-20 九改）：胶囊 / 横条 ----
   折叠只动外观，不碰 dataset.w / dataset.h —— 展开回来还是原来那个尺寸。
   存档里也只多一条 fold: {card: 'pill'|'bar'}。
   十二改之后开关是卡头那颗图标，不再需要「点完会变成什么」的图标表。 */

/* 「最主要的信息」取哪一条？
   1. 卡里显式标了 data-sum 的（新卡想自定义就用这个）；
   2. 否则抄卡头右侧那个统计（3 项 / 2 条 / 11-20 …）—— 那是卡片作者
      自己放在最显眼处的摘要，折叠时接着用它，口径不会错；
   3. 卡头没有统计的（巡检 / 趋势 / 媒体），退到主体里第一个小标题。
   注意 .r 里往往混着按钮（历史 / 今天 / 清空示例），必须剔掉，
   否则折叠条上会出现「历史3 项」这种拼接。 */
function foldSum(c) {
  const hit = c.querySelector('[data-sum]');
  if (hit) return (hit.textContent || '').replace(/\s+/g, ' ').trim();
  // 记账：三块金额里最该看的是最后一块（净支出）。直接 textContent 会拼成
  // 「¥822.51一共花的¥0卖回来的…」，所以按 b + span 一组一组读。
  const lg = c.querySelector('.lg-stats');
  if (lg) {
    const b = lg.querySelectorAll('b');
    const sp = lg.querySelectorAll('span');
    if (b.length) {
      const i = b.length - 1;
      return (b[i].textContent + ' ' + (sp[i] ? sp[i].textContent : '')).trim();
    }
  }
  // 卡头右侧那个统计（3 项 / 2 条 / 11-20 …）—— 卡片作者放在最显眼处的摘要，
  // 折叠时接着用它，口径不会错。里面混着按钮（历史 / 今天 / 清空示例），必须剔掉。
  const r = c.querySelector('.card-h .r');
  if (r) {
    const cl = r.cloneNode(true);
    [].forEach.call(cl.querySelectorAll('button,input,select,textarea'), n => n.remove());
    const t = (cl.textContent || '').replace(/\s+/g, ' ').trim();
    if (t) return t;
  }
  // 卡片自己没在卡头放摘要的：优先一行统计（媒体库 / 算价），其次列表第一条。
  // 注意别再退回「整段 textContent」—— 那会把「还没有片子。把视频放进…」
  // 这种引导语整句搬上折叠条，比空着难看多了。
  const cand = c.querySelector('.card-b .mstat .v, .mstat, .lg-item .nm,'
    + ' .li .t, .atk-name, .wl-name, .ev-t');
  if (cand) {
    const t = (cand.textContent || '').replace(/\s+/g, ' ').trim();
    if (t) return t;
  }
  return '';
}

function syncFoldBar(c) {
  const f = c.querySelector('.foldbar');
  if (!f) return;
  f.querySelector('.fs').textContent = foldSum(c);
  syncCardSw(c);
}
function paintFoldSums() {
  [].forEach.call(document.querySelectorAll('[data-card][data-fold]'), syncFoldBar);
}

/* 卡头上的常驻形态开关（2026-11-20 十二改）：**开关就是卡头那颗图标**。
   点一下走一格：展开 → 胶囊 → 横条 → 展开。
   十一改是在「图标 → 名称」中间夹一颗小圆圈，两颗方块并排像两个同款按钮，
   用户说违和 —— 于是那颗按钮取消，功能收进图标本身：图标本来就是这张卡的身份，
   点它换形态不占地方，卡头也回到「图标 + 名字 + 箭头」三件。
   图标画的是卡自己的图形、不能改成「点完会变成什么」，所以提示只靠 title 与
   aria-label（收成胶囊 / 收成横条 / 展开）＋ hover 时那圈描边。 */
const FOLD_LABEL = { pill: '收成胶囊', bar: '收成横条', '': '展开' };
function foldNext(m) {
  // 注意不能写成 `{'': 'pill', bar: ''}[m] || 'pill'`：bar 的下一档是 ''（展开），
  // 空串是 falsy，会被兜底成 pill —— 转一圈永远回不到展开。
  if (m === 'pill') return 'bar';
  if (m === 'bar') return '';
  return 'pill';
}

function syncCardSw(c) {
  const nx = foldNext(c.dataset.fold || '');
  // 卡头一颗、折叠条一颗（折叠时卡头那排是 display:none，真正被点的是条子上那颗），
  // 两颗都按当前形态算下一步，展开回来时提示才是对的。
  [].forEach.call(c.querySelectorAll('.cisw'), b => {
    b.title = FOLD_LABEL[nx];
    b.setAttribute('aria-label', (c.dataset.title || c.dataset.card || '这张卡') + '：' + FOLD_LABEL[nx]);
  });
}

function ensureCardSw(c) {
  const h = c.querySelector(':scope > .card-h') || c.querySelector(':scope > .td-meta');
  if (!h) return;
  // span 升级成 button：键盘能聚焦、有原生点击语义，样子一点不变
  // （.ci 的 26px / 圆角 / 底色全按类走，这里只把 button 的默认样式归零）
  const up = el => {
    if (!el || el.classList.contains('cisw')) return el;
    const b = document.createElement('button');
    b.type = 'button';
    b.className = el.className + ' cisw';
    b.innerHTML = el.innerHTML;
    el.replaceWith(b);
    return b;
  };
  const ci = h.querySelector(':scope > .ci');
  // 没有图标的卡（今日条这类）就没有开关 —— 别为了切换再长出一颗孤零零的按钮
  if (!ci) return;
  up(ci);
  // 折叠条里那颗是卡头图标的克隆，可能先于这一句生成（存档里本来就是折着的），
  // 那时候克隆的还是 span，要补一刀。
  up(c.querySelector(':scope > .foldbar > .ci'));
  syncCardSw(c);
}
function initCardSw() {
  // hostonly 那几张是 host 页专用、不参与首页布局与拖拽，折叠也不给（它们
  // 在 more-wrap 的两列里，折成 36px 会把同排那张拉出个空洞）
  [].forEach.call(document.querySelectorAll('[data-card]'), ensureCardSw);
}

function ensureFold(c) {
  let f = c.querySelector(':scope > .foldbar');
  if (f) return f;
  f = document.createElement('div');
  f.className = 'foldbar';
  // 图标直接搬卡头那颗（各卡自己的图形，现在也是那颗开关），省得再维护对照表
  const ci = c.querySelector('.card-h .ci, .td-meta .ci, .ci');
  f.innerHTML = (ci ? ci.outerHTML : '')
    + '<span class="fn"></span><span class="fs"></span>';
  f.querySelector('.fn').textContent = c.dataset.title || c.dataset.card;
  f.addEventListener('click', e => {
    // 那颗形态按钮交给全局委托（跟卡头里是同一个类名、同一套逻辑），
    // 点条子空白处 = 展开（别让人以为折叠是单向的）
    if (e.target.closest('.cisw')) return;
    e.stopPropagation();
    setFold(c, '');
  });
  c.appendChild(f);
  return f;
}

function setFold(c, mode, silent) {
  if (!c) return;
  const m = (mode === 'pill' || mode === 'bar') ? mode : '';
  if (!m) {
    delete c.dataset.fold;
    if (editing) addResize(c);
  } else {
    ensureFold(c);
    c.dataset.fold = m;
    // 横条宽度＝原来的列宽，胶囊 width:max-content —— 都不写 span，
    // 网格占位一动不动，别的卡也就不会被吸上来。
    const rs = c.querySelector(':scope > .rsz'); if (rs) rs.remove();
    if (editing) addResize(c);              // 折起来也要能改宽，重建一份「只剩左右」的
    syncFoldBar(c);
  }
  syncCardSw(c);          // 三种形态换了一档，图标的 title 也要跟着换
  if (!silent) saveLayout();
}

function addCardTools(c) {
  if (c.querySelector('.card-tools')) return;
  // 普通卡挂在 .card-h 右端；今日卡没有卡头，工具挂到顶上那行日期（.td-meta）——
  // 那一行的系统胶囊是 margin-left:auto，工具接在它后面就落在最右，跟前几张卡对得上。
  // 页面视图以前不给 ×（「收起一张等于留个洞」），2026-11-29 晚用户要了：
  // 同一个按钮，主页＝收起（加回走「＋ 加卡片」），页面视图＝从这页拿掉（右栏加回）。
  const h = c.querySelector('.card-h') || c.querySelector('.td-meta'); if (!h) return;
  const t = document.createElement('div');
  t.className = 'card-tools';
  const home = isHome();
  const xTip = home ? '收起这张卡' : '从这一页拿掉（右栏「本页卡片」里能加回来）';
  // 形态切换不在工具条里：那是卡头那颗图标（常驻，不用进编辑态）
  t.innerHTML = '<button type="button" data-mv="-1" title="上移" aria-label="上移">↑</button>'
    + '<button type="button" data-mv="1" title="下移" aria-label="下移">↓</button>'
    + '<button type="button" data-mv="h" title="' + xTip + '" aria-label="' + (home ? '收起这张卡' : '从这一页拿掉') + '">×</button>';
  h.appendChild(t);
}

function enterEdit() {
  if (editing) return;
  editing = true;
  document.body.classList.add('editing');
  $('editbar').hidden = false;
  // 巡检页（v-more）只开「改大小」这一档：卡片位置在这页没意义（顺序由 PAGES 定），
  // 搬来搬去反而会把首页那份列序弄脏。
  const pg = document.body.classList.contains('v-more');
  // 触屏拖不了 HTML5 DnD，直接告诉用户用 ↑ ↓
  const touch = window.matchMedia('(hover:none)').matches || window.innerWidth <= 760;
  $('ebT').textContent = pg
    ? (touch
      ? '↑↓ 挪位置 · × 从这页拿掉 · 拖四角改大小 · 左栏可上下拖 · 只记在这一页'
      : '拖卡片换位置 · × 从这页拿掉（右栏能加回） · 拖四边 / 四角改大小 · 左栏条目上下拖改序 · 只记在这一页')
    : (touch
      ? '‹ › 挪插件 · ↑↓ 调序 · 拖四角改大小 · 左栏可上下拖'
      : '主页是 6 列方格纸 · 拖边/角按格吸附 · 左栏条目上下拖改序 · 「＋ 空位」留空格');
  paintGrid();
  $('btnLayout').setAttribute('aria-pressed', 'true');
  // 空位 / 插件卡片 / 收起的卡 都是首页的概念，这一页用不上
  ['ebGap', 'ebPin', 'ebAdd'].forEach(id => { const b = $(id); if (b) b.hidden = pg; });
  if (pg) {
    // 页面视图：卡片顺序以前是写死的（PAGES.ids），所以这里只挂了缩放手柄。
    // 用户要的是「跟主页一样能拖」，那就把拖拽 + ↑↓ 都装上：
    //   · draggable 走 HTML5 DnD（桌面），顺序存进 dash_pgorder；
    //   · ↑↓ 是触屏 / 键盘的兜底 —— 手机上没有 DnD 这回事。
    // × （从这页拿掉）2026-11-29 晚给回来了：拿掉的记进 dash_pghide，右栏能点回来。
    [].forEach.call(document.querySelectorAll('.more-wrap > [data-card]'), c => {
      addCardTools(c);
      addResize(c);
    });
  } else {
    [].forEach.call(document.querySelectorAll('[data-card]'), c => {
      addCardTools(c);
      addResize(c);          // 空位块也吃这颗手柄，宽 1~4 列随便拖
    });
    paintHiddenN();
  }
  saveLayout();
  // 顶栏那排胶囊已撤（日常、编辑态都不铺），这里只是让左栏跟着换形态并刷新计数
  renderAppBar();
  sideSortOn();          // 左栏条目：只能上下挪，没有尺寸这一档
}
function exitEdit() {
  if (!editing) return;
  editing = false;
  document.body.classList.remove('editing');
  const mg = document.querySelector('main');
  if (mg) {
    ['--gstepx', '--gstepy', '--glinex', '--gliney', '--gpad'].forEach(
      k => mg.style.removeProperty(k));
  }
  $('editbar').hidden = true;
  $('hiddenPool').hidden = true;
  $('btnLayout').setAttribute('aria-pressed', 'false');
  cancelResize();
  [].forEach.call(document.querySelectorAll('.card-tools'), n => n.remove());
  [].forEach.call(document.querySelectorAll('.rsz'), n => n.remove());
  saveLayout();
  renderAppBar();     // 退出编辑：顶栏一直是那条空带，这里顺手刷左栏与「收起的入口」计数
  sideSortOff();      // 没有编辑态就没有拖序：正常点一行是「打开」，不是「抓着」
  railRender();       // 刚拖过 / 收起过的卡，右边那列按新顺序重排
}

function moveCard(c, dir) {
  if (dir === 'h') {
    // 页面视图的 ×＝「这一页不摆它」，得进名单，否则刷新就全回来（等于按钮没实装）
    if (!isHome()) { hidePageCard(c); return; }
    c.style.display = 'none';
    delete POS[c.dataset.card]; applyPositions(false);
  } else if (isHome() && POS[c.dataset.card]) {
    /* 显式坐标之后，↑↓ 不能再靠「换 DOM 位置」—— DOM 顺序已经不决定版面了。
       改成「跟上下最近那张换格子」，没有就自己挪一格。触屏和键盘走这条。 */
    const mine = POS[c.dataset.card], s = cardSize(c);
    const top = mine[1], bottom = mine[1] + (parseInt(s.h, 10) || 1) - 1;
    const colA = mine[0], colB = mine[0] + (parseInt(s.w, 10) || 1) - 1;
    const others = posCards().filter(x => x !== c && POS[x.dataset.card]).map(x => {
      const xs = cardSize(x), p = POS[x.dataset.card];
      return {el: x, p: p, h: parseInt(xs.h, 10) || 1, w: parseInt(xs.w, 10) || 1};
    }).filter(o => o.p[0] <= colB && colA <= o.p[0] + o.w - 1);
    let cand = null;
    if (dir < 0) {
      cand = others.filter(o => o.p[1] + o.h - 1 < top).sort((a, b) => b.p[1] - a.p[1])[0] || null;
    } else {
      cand = others.filter(o => o.p[1] > bottom).sort((a, b) => a.p[1] - b.p[1])[0] || null;
    }
    if (cand) {
      POS[c.dataset.card] = cand.p.slice();
      POS[cand.el.dataset.card] = mine;
    } else {
      POS[c.dataset.card] = [mine[0], Math.max(1, mine[1] + (dir < 0 ? -1 : 1))];
    }
    resolveCollisions(c.dataset.card);
    applyPositions(true);
  } else {
    const col = c.parentElement, list = cardsIn(col), i = list.indexOf(c), j = i + (dir < 0 ? -1 : 1);
    if (j < 0 || j >= list.length) return;
    col.insertBefore(c, dir < 0 ? list[j] : list[j].nextSibling);
  }
  saveLayout(); paintHiddenN();
}

/* ---- 尺寸：右下角拖着改（2026-11-19 五改）----
   主页是 4 列网格，所以宽有 1~4 四档、高还是自动 + 1~6 格。
   拖手柄：往右下变宽变高，往左上收回去；宽度按列吸附，不写死像素 ——
   换个窗口列宽会变，写死 517px 的布局一刷新就散。 */
/* 每张卡的默认列数。跟当前默认排版对齐：两张工作卡各 2 列并排，
   任务清单 / 工作流水是宽表，通栏 4；小卡（待办/行程/日记/记账）1 列，
   内容多的（传输/备忘/采集/阅读/巡检/趋势/媒体墙/外部插件）2 列。 */
// 每张卡的默认「几列 × 几行」（6 列方格纸）。行 = --row 56 + 间距 16 = 72px，
// 所以 7 行约 488px。数值是按 2026-11-20 改版前的实测高度换算来的，
// 用户升级那一刻看到的排版基本不变，只是从「内容撑高」变成「落在整格上」。
const SZ_DEF = {
  pocketwork: [3, 7], hostwork: [3, 7],
  flowlog: [6, 7],
  transfer: [3, 6], todo: [3, 3], event: [3, 3], diary: [3, 3], ledger: [3, 13],
  memo: [3, 3], collect: [3, 5], read: [3, 5],
  ops: [3, 9], svcgrid: [3, 4], trends: [3, 3], media: [3, 3], llmcost: [3, 4], apps: [3, 3],
  // 插件页那几张：首页默认不摆，但用户从「隐藏卡片」里加回来时要有个像样的尺寸，
  // 否则一律退成 [3,5]，一加进来就把邻卡挤歪。
  hwkpi: [3, 5], hwtok: [3, 7], hwbill: [3, 8], hwproc: [3, 8], mspec: [3, 8],
  // 磁盘文件（2026-11-24）：三层 tab + 一列行，8 行够看到主要内容。
  sysmap: [3, 6], inspLog: [3, 6], diskbrowse: [3, 8], storm: [3, 5],  // 节奏卡组（2026-11-22）：applyLayout() 对每张卡都写 defSize，不登记在这儿
  // 就等于 data-h 白写 —— 一律被 [3,5] 顶掉。
  moon: [3, 5], uptime: [3, 6], hwtime: [3, 5], hwhour: [3, 5], hwstrat: [3, 5], hwindex: [3, 5],
  // 提示词（2026-11-25）：三格 KPI + 一条按天柱，5 行够。
  hwprm: [3, 5],
  // 母任务（2026-11-25）：视角条 + 十几行，挑到首页时给 8 行。
  hwtask: [3, 8],
  // AI 工作计划（2026-11-22）：树 + 底部收件箱 + 输入框，9 行刚好一屏不滚太多。
  aiplan: [3, 10],
};
const defSize = (k) => SZ_DEF[k] || [3, 5];
const defW = (k) => defSize(k)[0];
const defH = (k) => defSize(k)[1];
const COLS_MAX = 6, ROWS_MAX = 40;
let rz = null, rzTip = null;

/* ---- 页面视图自己那份尺寸（2026-11-20 十六改）----
   一开始只有巡检页这么干（十五改），用户随后要求「本机工作 / 工作流水 /
   系统巡检 各页都要跟主页一样能改大小」，于是这套逻辑对所有页面视图通用：
   · 每页一份尺寸，存在 dash_pgsize 里，按页码分开（flow / host / ops / more）；
   · 在首页拖过的卡不会被页面视图覆盖，反过来也一样；
   · 默认值就按「这一页现在的观感」给（基本全宽 + 内容大致撑到的高度），
     所以升级那一刻看到的排版不变，只是从此可以拖了。 */
const LS_PGSZ = 'dash_pgsize';
/* 页面视图的键：具名页用 ?v= 的值，「内容页」（?v=more）没有名字，给它 'more' */
function pageKey() { return VIEW_PAGE || 'more'; }
const PAGE_SZ = {
  // 巡检页：只放机器与服务（2026-11-29 晚第二次拆页后剩十一张）。宽度一律 6：
  // 它们都是「一条主图 + 一列排行」的整幅卡，半宽会把图压成 300px 反而看不清。
  ops:  { ops: [6, 6], svcgrid: [6, 4], hwkpi: [6, 6], mspec: [6, 7], storm: [3, 5],
          inspLog: [6, 7], sysmap: [6, 11], hwproc: [6, 8], hwmemday: [6, 5], pocketwork: [6, 7],
          lifecyc: [6, 8] },
  // Agent 监控页：原 PAGE_SZ.host 那一套（数值一个没改，2026-11-29 并页时搬走过一次，
  // 现在原样搬回来）。顺序跟 PAGES.host.ids 对齐：谁在跑 → 钱 → 说了什么 → 节奏 → 知识。
  host: { hostwork: [6, 10], hwtask: [6, 9],
          hwtok: [6, 7], hwbill: [6, 8],
          hwptok: [6, 3], hwpsec: [6, 5], hwagent: [6, 5],
          hwprm: [6, 5], hwphr: [6, 5], hwlink: [6, 5],
          hwcal: [6, 6], hwhod: [6, 5], hwscreen: [6, 5], hwtime: [6, 5], hwhour: [6, 5],
          hwstrat: [6, 5], hwindex: [6, 5] },
  // 工作流水：四张全宽高卡（行数按改版前的实测高度**向上取整**，
  // 宁可多出十几像素空白，也不能一进来就少一行、把最后一条裁掉）
  flow: { flowlog: [6, 15], ledger: [6, 8], transfer: [6, 12] },
  // 内容页：待办/行程/日记/备忘/趋势/插件
  //   简报给 6×9：五段标题栏（每段 34px）+ 第一段默认展开的五条 + 卡头 + 按钮栏。
  //   矮了就会在卡里滚 —— 早上扫一眼的东西不该还要滚一下才能看完。
  more: { brief: [6, 9], todo: [6, 4], event: [6, 4], diary: [6, 4],
          memo: [6, 3], trends: [6, 4], apps: [6, 2] },
};
/* 这一页这张卡的默认尺寸：先看本页表，没有就退回首页那套 SZ_DEF */
function pageDefSize(page, id) {
  const m = PAGE_SZ[page];
  return (m && m[id]) || defSize(id);
}
function pageSizes(page) {
  const all = readJSON(LS_PGSZ, null);
  return (all && all[page]) || null;
}
function savePageSizes() {
  if (!VIEW_PAGE && !document.body.classList.contains('v-more')) return;
  const all = readJSON(LS_PGSZ, null) || {};
  const box = {};
  [].forEach.call(document.querySelectorAll('.more-wrap > [data-card]'), c => {
    const s = cardSize(c);
    box[c.dataset.card] = [s.w, s.h];
  });
  all[pageKey()] = box;
  writeJSON(LS_PGSZ, all);
}

/* ---- 页面视图自己那份顺序（2026-11-21）----
   在这之前页面视图只让改大小：卡片顺序由 PAGES[页].ids 写死，拖不动。
   用户的原话是「卡片拖动功能没有实装」—— 指的正是这一页（本机工作）。
   顺序单独一份 dash_pgorder，按页码分开，跟首页那份 cols 互不影响：
   首页排的是「哪张卡在哪一列」，页面视图排的是「这一页从上到下谁在前」。 */
const LS_PGORD = 'dash_pgorder';
function pageOrder(page) {
  const all = readJSON(LS_PGORD, null);
  const a = all && all[page];
  return Array.isArray(a) ? a : null;
}
function savePageOrder() {
  if (!VIEW_PAGE && !document.body.classList.contains('v-more')) return;
  const ids = [].map.call(document.querySelectorAll('.more-wrap > [data-card]'),
    c => c.dataset.card);
  if (!ids.length) return;          // 这一页还没搭好（wrap 不在）就别写空数组，免得把顺序抹掉
  const all = readJSON(LS_PGORD, null) || {};
  all[pageKey()] = ids;
  writeJSON(LS_PGORD, all);
}
/* ---- 页面视图「从本页拿掉」的名单（2026-11-29 晚）----
   用户原话：「删除卡片的按钮没了，删除是指卡片不放到这个页面，也可以在右边加回来」。
   以前页面视图故意不给 ×（当时的注释是「收起一张等于留个洞」），所以这里补上：
   拿掉的 id 按页记在 dash_pghide，进门时就不摆回 wrap；右栏「本页卡片」照样列出来，
   点一下加回末尾。跟 dash_pgorder / dash_pgsize 一个德行，只影响这一页。 */
const LS_PGHIDE = 'dash_pghide';
function pageHide(page) {
  const all = readJSON(LS_PGHIDE, null);
  const a = all && all[page];
  return Array.isArray(a) ? a : [];
}
function savePageHide(page, ids) {
  const all = readJSON(LS_PGHIDE, null) || {};
  if (ids.length) all[page] = ids; else delete all[page];
  writeJSON(LS_PGHIDE, all);
}
/* × 落到这里：记名单 → 挪出 wrap 并藏起来 → 右栏跟着刷新（那一行就地变成「点一下加回」）。
   挪出 wrap 而不是只 display:none：savePageOrder 数的是 `.more-wrap > [data-card]`，
   留在里面会把「已经拿掉」的卡继续写进这一页的顺序。卡片不能真删 —— 右栏加回时
   还要按 id 找它，所以挂到 main 末尾藏着就行。 */
function hidePageCard(c) {
  const id = c.dataset.card, page = pageKey();
  const ids = pageHide(page);
  if (ids.indexOf(id) < 0) ids.push(id);
  savePageHide(page, ids);
  c.style.display = 'none';
  const main = document.querySelector('main');
  if (main && c.parentElement !== main) main.appendChild(c);
  railRender();
  toast('已从这页拿掉「' + ((c.dataset.title || '').trim() || id) + '」—— 右栏「本页卡片」里点一下能加回来');
}
/* 右栏那一行点下来的逆操作：从名单里删掉，卡片按本页存档的尺寸摆回末尾 */
function showPageCard(id) {
  const page = pageKey();
  savePageHide(page, pageHide(page).filter(x => x !== id));
  const c = document.querySelector('[data-card="' + id + '"]');
  const wrap = document.querySelector('.more-wrap');
  if (c && wrap) {
    c.style.display = '';
    const d = (pageSizes(page) || {})[id] || pageDefSize(page, id);
    c.dataset.w = String(d[0]);
    c.dataset.h = String(d[1]);
    c.style.setProperty('--hcell', c.dataset.h);
    if (editing) { addCardTools(c); addResize(c); }
    wrap.appendChild(c);          // 加回落在这页最下面，想挪再拖
  }
  railRender();
  toast('「' + (c ? ((c.dataset.title || '').trim() || id) : id) + '」加回这页了');
}
/* 把默认的 ids 按存过的顺序重排：存档里没有的（这一页新加的卡）按默认顺序排在后面 */
function orderIds(ids, page) {
  const saved = pageOrder(page);
  if (!saved || !saved.length) return ids;
  const rank = {};
  saved.forEach((id, i) => { rank[id] = i; });
  return ids.slice().sort((a, b) => {
    const ra = (a in rank) ? rank[a] : 1e6, rb = (b in rank) ? rank[b] : 1e6;
    return ra - rb;      // 相等时 sort 是稳定的，未知卡保持默认相对顺序
  });
}

function cardSize(c) {
  const n = parseInt(c.dataset.w, 10);
  const w = (n >= 1 && n <= COLS_MAX) ? n : defW(c.dataset.card);
  const m = parseInt(c.dataset.h, 10);
  const h = (m >= 1 && m <= ROWS_MAX) ? m : defH(c.dataset.card);
  return { w: String(w), h: String(h) };
}
/* 列宽 / 列数 / 行高 / 间距都从 main 的 computed style 读：
   窄屏列数变了（6→3→1）也不用在 JS 里抄一遍断点 */
function gridMetrics() {
  const g = document.querySelector('main');
  if (!g) return { colW: 200, gap: 16, n: COLS_MAX, row: 56 };
  const cs = getComputedStyle(g);
  const cols = (cs.gridTemplateColumns || '').split(' ').filter(Boolean)
    .map(v => parseFloat(v)).filter(v => v > 0);
  const row = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--row')) || 56;
  return { colW: cols[0] || 200, gap: parseFloat(cs.columnGap) || 16,
           n: cols.length || 1, row: Math.round(row) };
}
/* 列容器已经 display:contents，不再有「切两半」这回事。
   这里负责给没写 data-w / data-h 的卡补上默认档（首屏 CSS 也兜了一层 span 3）。 */
function paintSplit() {
  [].forEach.call(document.querySelectorAll('main [data-card]'), c => {
    const d = defSize(c.dataset.card);
    if (!c.dataset.w) c.dataset.w = String(d[0]);
    if (!c.dataset.h) c.dataset.h = String(d[1]);
    c.style.setProperty('--hcell', c.dataset.h);
  });
}

