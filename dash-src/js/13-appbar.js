/* ============ 左侧功能列表（2026-11-27）============
   用户原话：「主页一排只留下 3 个，其他全部放到页面左边，可以收起的功能列表，
   跟上面的胶囊可以重复」。
   这一块只做三件事：① 「常用」这一组取 appSeq() 的前几个（APP_BAR_KEEP）；
   ② 把全部入口按「常用 / 全部功能」列出来，点一行＝进那个功能（launchEntry）；
   ③ 记着收没收起。**2026-11-29 起顶栏那排留空，这里是唯一的入口出处。**
   数据一律从 appSeq()/appEntry() 取 —— 那是顶栏已经在用的同一份，别自建一份
   清单，否则新加的插件只会出现在一边。 */
const APP_BAR_KEEP = 3;               // 左栏「常用」这一组几颗（2026-11-27 定；顶栏那排已作废）
const LS_SIDE = 'dash_side';          // '0' = 收起；其它/没有 = 展开
const LS_SIDE_SEC = 'dash_side_sec';  // {top:0, all:0} = 那一组折起来了
let sideDockLast = null;              // 上一次算出的「是不是占位的宽屏形态」
let sdrag = null;                     // 左栏正在上下拖的那一行（编辑态，见文件末尾）
let SIDE_SEC = (() => {
  try { return JSON.parse(localStorage.getItem(LS_SIDE_SEC) || '{}') || {}; } catch (e) { return {}; }
})();

/* 现在是不是「占左侧一列」的形态。窄屏（≤900px）永远不算 —— 那一档是抽屉，
   占位会把手机上本来就窄的内容再挤掉 244px。编辑态也不算（见 renderAppBar 的注释）。 */
function sideDocked() {
  return !editing && !document.body.classList.contains('side-off')
    && window.matchMedia('(min-width:901px)').matches;
}

/* want 省略＝切换；true＝展开、false＝收起。窄屏那档操作的是抽屉。 */
function sideToggle(want) {
  if (window.matchMedia('(max-width:900px)').matches) {
    const cur = document.body.classList.contains('side-open');
    document.body.classList.toggle('side-open', want === undefined ? !cur : !!want);
    return;
  }
  const now = !document.body.classList.contains('side-off');
  const next = want === undefined ? !now : !!want;
  document.body.classList.toggle('side-off', !next);
  try { localStorage.setItem(LS_SIDE, next ? '1' : '0'); } catch (e) { }
  const b = $('btnSide');
  if (b) b.setAttribute('aria-pressed', next ? 'true' : 'false');
  renderAppBar();                 // 让左栏跟着换形态（顶栏那条留空，不靠它）
  // 收起后收成图标窄条（2026-11-29 改）：东西没丢，点图标照样进，悬停出名字
  if (!next) toast('功能列表收成图标条了：点图标直接进，悬停看名字，点顶端那颗面板图标展开');
}

/* 一行。图标与状态点的判定跟卡片的工具条同源（同一个 appTile、同一套 data-up） */
function sideRow(id) {
  const e = appEntry(id);
  if (!e) return '';
  const a = e.a;
  const pg = a.kind === 'page' ? (a.page || '') : (PAGE_OF[id] || '');
  const on = pg && VIEW_PAGE === pg ? ' on' : '';
  const up = (e.bi ? a.up : a.alive) ? 1 : 0;
  const tip = a.soon ? (a.name + ' · 占位，还没做')
    : (a.hint || (e.bi ? (a.name + ' · ' + (a.up ? '在线' : '没在线，点一下先启动')) : a.name));
  return '<button type="button" class="side-row' + on + '" data-side="' + esc(id) + '"'
    + ' data-bi="' + (e.bi ? 1 : 0) + '" data-up="' + up + '"' + (a.soon ? ' data-soon="1"' : '')
    + ' title="' + esc(tip) + '">'
    + appTile(a) + '<span class="sn">' + esc(a.name) + '</span>'
    + (APP_LAYOUT.hidden.indexOf(id) >= 0 ? '<em class="soff">收起</em>' : '')
    + '<i class="st"></i></button>';
}

/* ---- 左栏第一组：工作台（多块板，2026-11-29）----
   用户要的是「放在左边的功能栏目第一部分，专门一个栏目」。
   跟插件行长得一样（同一套 .side-row），差别只在图标、右侧卡数、以及点下去的动作为切板。
   右键有 重命名 / 复制 / 删除，见 bindSideMenu。 */
function boardRow(b) {
  const on = b.id === BOARDS.active && !VIEW_PAGE;
  const n = boardCardN(b.id);
  return '<button type="button" class="side-row sb-row' + (on ? ' on' : '') + '"'
    + ' data-board="' + esc(b.id) + '" data-on="' + (on ? 1 : 0) + '"'
    + ' title="' + esc(on ? (b.name + ' · 现在这块（右键可改名 / 复制 / 删除）') : ('切到「' + b.name + '」')) + '">'
    + '<span class="ai">' + BOARD_ICON + '</span>'
    + '<span class="sn">' + esc(b.name) + '</span>'
    + (n ? '<em class="sb-n">' + n + '</em>' : '')
    + '</button>';
}
function boardSec() {
  const closed = SIDE_SEC.board === 0;
  return '<div class="side-sec" data-closed="' + (closed ? 1 : 0) + '">'
    + '<button type="button" class="side-cap" data-side-sec="board" aria-expanded="' + (closed ? 'false' : 'true') + '">'
    + '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9l6 6 6-6"/></svg>'
    + '工作台</button>'
    + '<div class="side-rows">' + BOARDS.list.map(boardRow).join('')
    + '<button type="button" class="side-row sb-new" data-board-new="1" title="再开一块工作台：名字随你起，卡片自己从插件里挑">'
    + '<span class="ai"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg></span>'
    + '<span class="sn">新建工作台</span></button>'
    + '</div></div>';
}

function renderSide() {
  const box = $('sideScroll');
  if (!box) return;
  // 手指正按着一行的时候别重建 DOM —— 一 innerHTML，抓着的那一行就没了
  if (sdrag) return;
  // 顶栏那排撤掉之后 renderAppBar() 会提前 return（没有 #appBar），
  // APP_LAYOUT 就没人读 —— 左栏于是永远按服务端原始序排，用户拖过的顺序白存。
  // 左栏现在是唯一的入口列表，它自己得先把这份读出来。
  if (!APP_LAYOUT_READY) {
    APP_LAYOUT = appLayoutState();
    APP_LAYOUT.order = appSeq();
    APP_LAYOUT_READY = true;
  }
  const seq = appSeq();
  const vis = seq.filter(id => APP_LAYOUT.hidden.indexOf(id) < 0);
  const top = vis.slice(0, APP_BAR_KEEP);           // 「常用」那一组
  const rest = seq.filter(id => top.indexOf(id) < 0); // 其余（含手动收起的，标个「收起」）
  const n = $('sideN');
  if (n) n.textContent = seq.length ? seq.length + ' 个' : '';

  const sec = (key, name, ids) => {
    if (!ids.length) return '';
    const closed = SIDE_SEC[key] === 0;
    return '<div class="side-sec" data-closed="' + (closed ? 1 : 0) + '">'
      + '<button type="button" class="side-cap" data-side-sec="' + key + '"'
      + ' aria-expanded="' + (closed ? 'false' : 'true') + '">'
      + '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9l6 6 6-6"/></svg>'
      + esc(name) + '<span class="n">' + ids.length + '</span></button>'
      + '<div class="side-rows">' + ids.map(sideRow).join('') + '</div></div>';
  };
  const html = boardSec() + sec('top', '常用', top) + sec('all', '全部功能', rest);
  // 60 秒一轮的 loadAll 会重跑 renderAppBar → 这里。内容没变就别动 DOM：
  // 一动 innerHTML，鼠标悬停高亮和滚动位置全丢，用户正要点的那行会跳走。
  if (box.dataset.sig !== html) {
    box.innerHTML = html;
    box.dataset.sig = html;
  }
}

/* 竖列自己的点击：行＝launchEntry；组标题＝折/展；空白遮罩＝关抽屉 */
(function bindSide() {
  const nav = $('sideNav');
  if (nav) {
    nav.addEventListener('click', e => {
      const cap = e.target.closest('[data-side-sec]');
      if (cap) {
        const k = cap.dataset.sideSec;
        SIDE_SEC[k] = SIDE_SEC[k] === 0 ? 1 : 0;
        try { localStorage.setItem(LS_SIDE_SEC, JSON.stringify(SIDE_SEC)); } catch (err) { }
        cap.closest('.side-sec').dataset.closed = SIDE_SEC[k] === 0 ? '1' : '0';
        cap.setAttribute('aria-expanded', SIDE_SEC[k] === 0 ? 'false' : 'true');
        return;
      }
      const b = e.target.closest('[data-side]');
      if (!b) {
        // 工作台那组（2026-11-29）：新建 / 切板。改名时不切（输入框里点一下不该跳页）
        if (e.target.closest('[data-board-new]')) {
          const nb = boardCreate();
          if (nb) { toast('新建了「' + nb.name + '」：点右上角布局 → ＋ 加卡片 挑卡片'); boardSwitch(nb.id); }
          return;
        }
        const br = e.target.closest('[data-board]');
        if (br && !br.classList.contains('renaming')) boardSwitch(br.dataset.board);
        return;
      }
      if (b.dataset.noclick) return;        // 刚上下拖完，这一下不算点
      // 窄屏点完就收抽屉，否则抽屉挡着刚打开的页面
      if (window.matchMedia('(max-width:900px)').matches) {
        document.body.classList.remove('side-open');
      }
      launchEntry(b.dataset.side, b.dataset.bi === '1');
    });
  }
  const mask = $('sideMask');
  if (mask) mask.addEventListener('click', () => document.body.classList.remove('side-open'));
  // 网页模式：让服务端去 `open` 系统浏览器（WebView 里的 window.open 开不出真浏览器）
  const web = $('sideWeb');
  if (web) web.addEventListener('click', async () => {
    if (web.dataset.busy) return;
    web.dataset.busy = '1';
    try {
      await api('/api/webmode/open', { method: 'POST', body: '{}', timeout: 8000 });
      toast('已在浏览器里打开工作台：这边关掉窗口，它照样能用');
    } catch (e) {
      toast('没打开浏览器：' + ((e && e.message) || '服务没应答'));
    } finally {
      setTimeout(() => { delete web.dataset.busy; }, 1500);
    }
  });
  const fold = $('sideFold');
  if (fold) fold.addEventListener('click', () => sideToggle());   // 收/展都靠它（2026-11-29：顶栏那颗已不再管左栏，写死 false 就收不回来了）
  const btn = $('btnSide');
  if (btn) btn.addEventListener('click', () => sideToggle());
  const add = $('sideAdd');
  if (add) add.addEventListener('click', () => openAppModal());
  document.addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    if (document.body.classList.contains('side-open')) document.body.classList.remove('side-open');
  });
})();

/* ---- 左栏右键：停止服务 / 卸载 / 收起（2026-11-29）----
   内置插件是包里的独立进程（各自一个端口），第三方「包插件」才谈得上卸载。
   停止走 /api/apps/stop：服务端按端口反查 PID 再 TERM，不按进程名杀 ——
   同一台机器上跑着好几个 python，按名字杀一定误杀。 */
(function bindSideMenu() {
  const nav = $('sideNav');
  if (!nav) return;
  let menu = null;

  const close = () => { if (menu) { menu.remove(); menu = null; } };

  // 能不能卸：只有装进来的第三方包（plugins.json 里带 pack:true 的那类）
  // 「能不能卸载」不能看 source:plugin —— 手工写进 plugins.json 的启动器
  // （虫巢 / 游戏记录 / 智能设备 …）也是 plugin，但没有 _插件/<id> 目录。
  // 真判据是 /api/pack/list 的已装列表，也就是 _插件/ 下真有这个目录。
  let PACK_HAVE = null;
  async function packHave() {
    if (PACK_HAVE) return PACK_HAVE;
    try {
      const r = await api('/api/pack/list', { timeout: 8000 });
      PACK_HAVE = ((r && r.plugins) || []).map(p => p && p.id).filter(Boolean);
    } catch (e) {
      PACK_HAVE = [];
    }
    return PACK_HAVE;
  }

  const mkItem = (act, label, opt) => {
    opt = opt || {};
    const b = document.createElement('button');
    b.type = 'button';
    b.dataset.act = act;
    if (opt.danger) b.className = 'danger';
    if (opt.disabled) b.disabled = true;
    b.appendChild(document.createTextNode(label));
    if (opt.hint) {
      const k = document.createElement('span');
      k.className = 'rmk';
      k.textContent = opt.hint;
      b.appendChild(k);
    }
    return b;
  };

  const after = (id) => { close(); loadAll(false); };

  async function doStop(id, name) {
    try {
      const r = await api('/api/apps/stop', {
        method: 'POST', body: JSON.stringify({ id }), timeout: 15000
      });
      if (r && r.ok) toast(r.already ? (name + ' 本来就没在跑') : ('已停止「' + name + '」'));
      else toast('没停掉：' + ((r && r.error) || '服务没应答'));
    } catch (e) {
      toast('没停掉：' + ((e && e.message) || '服务没应答'));
    }
    after(id);
  }

  async function doUninstall(id, name) {
    if (!confirm('卸载「' + name + '」？\n\n插件目录会挪进 _插件/.history，数据目录不动。')) return;
    try { await api('/api/apps/stop', { method: 'POST', body: JSON.stringify({ id }), timeout: 15000 }); } catch (e) { }
    try {
      const r = await api('/api/pack/uninstall', {
        method: 'POST', body: JSON.stringify({ id }), timeout: 30000
      });
      if (r && r.ok) {
        toast('已卸载「' + name + '」');
        PACK_HAVE = (PACK_HAVE || []).filter(x => x !== id);
      }
      else toast('没卸掉：' + ((r && r.error) || '服务没应答'));
    } catch (e) {
      toast('没卸掉：' + ((e && e.message) || '服务没应答'));
    }
    after(id);
  }

  function open(id, x, y) {
    close();
    const e = appEntry(id);
    if (!e) return;
    const a = e.a;
    const up = !!(e.bi ? a.up : a.alive);
    const pack = a.source === 'plugin' && (PACK_HAVE || []).indexOf(id) >= 0;
    const hidden = APP_LAYOUT.hidden.indexOf(id) >= 0;
    const noSvc = !pack && !(a.port > 0);

    const box = document.createElement('div');
    box.className = 'rowmenu';
    box.setAttribute('role', 'menu');
    box.dataset.rid = id;

    const cap = document.createElement('div');
    cap.className = 'rm-cap';
    cap.textContent = a.name + ' · ' + (a.soon ? '占位' : (noSvc ? '只是一页' : (up ? '在线' : '离线')));
    box.appendChild(cap);

    if (up) {
      box.appendChild(mkItem('stop', '停止服务', { hint: a.port ? ':' + a.port : '' }));
    } else if (!noSvc) {
      box.appendChild(mkItem('start', '启动服务'));
    }
    if (pack) {
      box.appendChild(mkItem('uninstall', '卸载插件', { danger: true }));
    }
    box.appendChild(document.createElement('hr'));
    box.appendChild(mkItem('toggle', hidden ? '在左栏显示' : '从左栏收起'));

    document.body.appendChild(box);
    // 贴着鼠标放，碰到视口边就翻到另一侧
    const r = box.getBoundingClientRect();
    const left = Math.min(x + 2, window.innerWidth - r.width - 8);
    const top = Math.min(y + 2, window.innerHeight - r.height - 8);
    box.style.left = Math.max(8, left) + 'px';
    box.style.top = Math.max(8, top) + 'px';
    menu = box;

    box.addEventListener('click', ev => {
      const b = ev.target.closest('button[data-act]');
      if (!b || b.disabled) return;
      const act = b.dataset.act;
      if (act === 'start') { close(); launchEntry(id, e.bi); return; }
      if (act === 'stop') { doStop(id, a.name); return; }
      if (act === 'uninstall') { doUninstall(id, a.name); return; }
      if (act === 'toggle') {
        if (hidden) appShow(id);
        else { appMove(id, 'h'); toast('已收起「' + a.name + '」，右键还能放回来'); }
        close();
      }
    });

    // 第一次右键时还没拉过已装列表：拉回来重画一次，卸载项才出得来。
    if (!PACK_HAVE && a.source === 'plugin') {
      packHave().then(() => {
        if (menu && menu.dataset.rid === id) open(id, x, y);
      });
    }
  }

  /* 工作台行的右键：改名 / 复制 / 删除（2026-11-29）。
     不用 confirm()：WKWebView 没挂 UI 委托，confirm 会直接返回 false，删除永远按不动。
     改成「再点一次」—— 第一次点把按钮变成红字「再点一次删除」，3 秒不点就退回。 */
  function openBoard(id, x, y) {
    close();
    const b = boardById(id);
    if (!b) return;
    const box = document.createElement('div');
    box.className = 'rowmenu';
    box.setAttribute('role', 'menu');
    box.dataset.bid = id;

    const cap = document.createElement('div');
    cap.className = 'rm-cap';
    cap.textContent = b.name + ' · ' + boardCardN(id) + ' 张卡';
    box.appendChild(cap);

    box.appendChild(mkItem('rename', '重命名'));
    box.appendChild(mkItem('dup', '复制一份'));
    box.appendChild(document.createElement('hr'));
    const delBtn = mkItem('del', '删除这块', {
      danger: true,
      disabled: BOARDS.list.length <= 1,
      hint: BOARDS.list.length <= 1 ? '至少留一块' : ''
    });
    box.appendChild(delBtn);
    if (BOARDS.list.length <= 1) delBtn.title = '只做一块的时候删不掉';

    document.body.appendChild(box);
    const r = box.getBoundingClientRect();
    box.style.left = Math.max(8, Math.min(x + 2, window.innerWidth - r.width - 8)) + 'px';
    box.style.top = Math.max(8, Math.min(y + 2, window.innerHeight - r.height - 8)) + 'px';
    menu = box;

    let armed = false, disarm = 0;
    box.addEventListener('click', ev => {
      const btn = ev.target.closest('button[data-act]');
      if (!btn || btn.disabled) return;
      const act = btn.dataset.act;
      if (act === 'rename') { close(); boardRename(id); return; }
      if (act === 'dup') { close(); boardDuplicate(id); return; }
      if (act === 'del') {
        if (!armed) {
          armed = true;
          delBtn.textContent = '再点一次删除';
          disarm = setTimeout(() => {
            armed = false;
            delBtn.textContent = '删除这块';
          }, 3000);
          return;
        }
        clearTimeout(disarm);
        close();
        boardDelete(id);
      }
    });
  }

  nav.addEventListener('contextmenu', ev => {
    const row = ev.target.closest('[data-side]');
    if (!row) {
      const bd = ev.target.closest('[data-board]');
      if (!bd) return;
      ev.preventDefault();
      ev.stopPropagation();
      openBoard(bd.dataset.board, ev.clientX, ev.clientY);
      return;
    }
    ev.preventDefault();
    ev.stopPropagation();
    open(row.dataset.side, ev.clientX, ev.clientY);
  });

  // 点别处、滚动、缩放、Esc 都收掉
  document.addEventListener('pointerdown', ev => {
    if (menu && !menu.contains(ev.target)) close();
  }, true);
  document.addEventListener('scroll', close, true);
  document.addEventListener('keydown', ev => { if (ev.key === 'Escape') close(); });
  window.addEventListener('resize', close);
})();

/* 首屏把「收没收起」定下来：晚一点再定会先闪出一整列再消失。
   注意 localStorage 在 file:// 或某些隐私模式下会抛，全部包 try。 */
function sideBoot() {
  let on = true;
  try { on = localStorage.getItem(LS_SIDE) !== '0'; } catch (e) { }
  document.body.classList.toggle('side-off', !on);
  const b = $('btnSide');
  if (b) b.setAttribute('aria-pressed', on ? 'true' : 'false');
  sideDockLast = sideDocked();
}
/* 跨过 900px 断点时左栏形态会变（占位 ↔ 抽屉），只在这个时刻重排，别每次 resize 都动 */
window.addEventListener('resize', () => {
  clearTimeout(sideBoot._t);
  sideBoot._t = setTimeout(() => {
    if (sideDocked() === sideDockLast) return;
    renderAppBar();
  }, 160);
});

/* ============ 右侧「本页卡片」直达（2026-11-29）============
   用户原话：「整个页面的右边加个可以收起的栏目，放这个页面的卡片直达」。
   这块只做四件事：① 扫出「当前页看得见的卡」并按屏幕位置排；② 一行一条；
   ③ 点一行 = focusCard()（跟 ?v=xxx#card=id 那条深链同一个动作：滚过去 + 闪一下）；
   ④ 滚动时点亮正看着的那张。
   清单不写死：卡片是同一份 DOM，分页靠 display 开关，「看得见」就等于「属于这一页」。
   加一张卡、拖一次位置，这里自动跟着变，不用维护第二份表（维护两份是上个坑）。 */
const LS_RAIL = 'dash_rail';        // '0' = 收成窄条；其它/没有 = 展开
const RAIL_WIDE = 1181;             // 跟 CSS 里那个断点是同一个数
let RAIL_LIST = [];                 // [{id, el, row}]：渲染时建好，滚动时只查这张表
let RAIL_AT = '';                   // 当前点亮的那张
let railFrame = 0;

function railDrawer() { return window.matchMedia('(max-width:' + (RAIL_WIDE - 1) + 'px)').matches; }

/* 当前页看得见的卡。offsetParent === null 有两种情况：不在这一页（display:none）、
   被布局收起来了 —— 两种都不该进清单。顺序按屏幕位置排，不按 DOM 顺序：
   用户拖过的卡，DOM 里的先后和眼睛看到的早就不是一回事了。 */
function railCards() {
  const out = [];
  [].forEach.call(document.querySelectorAll('main .card[data-card]'), c => {
    if (c.offsetParent === null) return;
    const r = c.getBoundingClientRect();
    if (r.height < 2) return;
    out.push({ id: c.dataset.card, t: (c.dataset.title || '').trim() || c.dataset.card, el: c, x: r.left, y: r.top });
  });
  // 页面视图：被 × 拿掉的卡也进清单（排最后），点一下加回这一页 ——
  // 不然「拿掉」就是单向的，用户只能去翻 localStorage 才能找回（2026-11-29 晚）。
  if (!isHome()) {
    pageHide(pageKey()).forEach(id => {
      if (out.some(o => o.id === id)) return;
      const c = document.querySelector('main [data-card="' + id + '"]');
      out.push({ id: id, t: (c && (c.dataset.title || '').trim()) || id, el: c, x: 0, y: 1e9, off: true });
    });
  }
  out.sort((a, b) => Math.round(a.y) - Math.round(b.y) || Math.round(a.x) - Math.round(b.x));
  return out;
}

function railRender() {
  const rows = $('railRows'), mini = $('railMini'), n = $('railN');
  if (!rows) return;
  const list = railCards();
  const onN = list.filter(c => !c.off).length;
  const offN = list.length - onN;
  // 有被拿掉的卡时写成「17/20 张」：一眼看出这页原本几张、现在摆了几张
  if (n) n.textContent = onN ? (offN ? onN + '/' + list.length + ' 张' : onN + ' 张') : '';
  if (mini) {
    mini.innerHTML = list.length
      ? '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 6.5h10"/><path d="M4 12h10"/><path d="M4 17.5h7"/><circle cx="18.6" cy="6.5" r="1.5"/><circle cx="18.6" cy="12" r="1.5"/><circle cx="18.6" cy="17.5" r="1.5"/></svg>'
        + '<span class="rm-t">本页卡片</span><b>' + onN + '</b>'
      : '';
  }
  const html = list.length
    ? list.map(c => c.off
      // 被 × 拿掉的：点一下加回，不滚（它现在压根不在页面上）
      ? '<button type="button" class="rail-row off" data-rail="' + esc(c.id) + '" data-off="1"'
        + ' title="点一下把「' + esc(c.t) + '」加回这一页"><i class="rd"></i><span class="rn">'
        + esc(c.t) + '</span><i class="rp">＋</i></button>'
      : '<button type="button" class="rail-row" data-rail="' + esc(c.id) + '"'
        + ' title="点一下滚到「' + esc(c.t) + '」"><i class="rd"></i><span class="rn">' + esc(c.t) + '</span></button>').join('')
    // 宽屏这一档整列会收掉（rail-empty），只有窄屏的抽屉还能打开，得有句话
    : '<div class="rail-none">这一页没有卡片</div>';
  if (rows.dataset.sig !== html) { rows.innerHTML = html; rows.dataset.sig = html; }
  RAIL_LIST = list.map(c => ({ id: c.id, el: c.el, off: !!c.off, row: rows.querySelector('[data-rail="' + c.id + '"]') }))
    .filter(o => o.row && (o.el || o.off));
  RAIL_AT = '';
  // 这一页一张卡都没有（虫巢那种整页舞台）：整列没内容，收掉，别留个空盒子
  document.body.classList.toggle('rail-empty', !list.length);
  railMark();
}

/* 点亮「当前在看的」那张：视口 42% 以上最后一张过了线的是谁。
   高亮行跑出列表可视区时，只滚 .rail-rows 自己 —— 不去动 body 的滚动，
   否则 scroll 监听会自己触发自己。 */
function railMark() {
  if (!RAIL_LIST.length) return;
  const mid = window.innerHeight * 0.42;
  let at = '';
  RAIL_LIST.forEach(o => { if (o.off || !o.el) return; if (o.el.getBoundingClientRect().top <= mid) at = o.id; });
  if (at === RAIL_AT) return;
  RAIL_AT = at;
  RAIL_LIST.forEach(o => o.row.classList.toggle('on', o.id === at));
  const box = $('railRows'), cur = RAIL_LIST.find(o => o.id === at);
  if (!box || !cur) return;
  const rb = box.getBoundingClientRect(), cr = cur.row.getBoundingClientRect();
  if (cr.top < rb.top + 2) box.scrollTop -= (rb.top + 2 - cr.top);
  else if (cr.bottom > rb.bottom - 2) box.scrollTop += (cr.bottom - rb.bottom + 2);
}

/* want 省略＝切换。抽屉档（≤1180）只开关抽屉；宽屏档记进 dash_rail。 */
function railToggle(want) {
  if (railDrawer()) {
    const next = want === undefined ? !document.body.classList.contains('rail-open') : !!want;
    document.body.classList.toggle('rail-open', next);
    const b = $('btnRail');
    if (b) b.setAttribute('aria-pressed', next ? 'true' : 'false');
    if (next && !RAIL_LIST.length) railRender();
    return;
  }
  const next = want === undefined ? document.body.classList.contains('rail-off') : !!want;
  document.body.classList.toggle('rail-off', !next);
  try { localStorage.setItem(LS_RAIL, next ? '1' : '0'); } catch (e) { }
  const b = $('btnRail');
  // aria-pressed 记的是「这列现在露着没有」，跟 sideToggle 同一套约定：
  // 上面那个 next 反过来说才是结果（next＝刚才是不是窄条），所以直接看切换后的类名。
  if (b) b.setAttribute('aria-pressed', document.body.classList.contains('rail-off') ? 'false' : 'true');
  if (!next) toast('卡片直达收成了窄条，点顶栏那颗面板图标再展开');
}

(function bindRail() {
  const nav = $('cardRail');
  if (!nav) return;
  nav.addEventListener('click', e => {
    const r = e.target.closest('[data-rail]');
    if (!r) return;
    // 带「＋」的那几行＝本页被拿掉的卡，这一下是加回来，不是滚过去
    if (r.dataset.off === '1') {
      if (railDrawer()) railToggle(false);        // 加回来是要看它，抽屉别挡着
      showPageCard(r.dataset.rail);
      return;
    }
    if (railDrawer()) railToggle(false);          // 抽屉挡着内容，点完先收
    focusCard(r.dataset.rail);
    // focusCard 是平滑滚动，spy 会在半路乱跳；落定后再点亮
    setTimeout(() => { RAIL_AT = ''; railMark(); }, 460);
  });
  const fold = $('railFold');
  // 这颗在展开态是「收起」、在窄条态是「展开」—— 所以用切换，不写死 false
  if (fold) fold.addEventListener('click', () => railToggle());
  const btn = $('btnRail');
  if (btn) btn.addEventListener('click', () => railToggle());
  const mask = $('railMask');
  if (mask) mask.addEventListener('click', () => railToggle(false));
  const mini = $('railMini');
  if (mini) mini.addEventListener('click', () => railToggle(true));
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && document.body.classList.contains('rail-open')) railToggle(false);
  });
  window.addEventListener('scroll', () => {
    if (railFrame) return;
    railFrame = requestAnimationFrame(() => { railFrame = 0; railMark(); });
  }, { passive: true });
  window.addEventListener('resize', () => {
    clearTimeout(railBoot._t);
    railBoot._t = setTimeout(railRender, 180);
  });
})();

/* 首屏就把收没收起定下来（同 sideBoot：晚定会先闪出一整列）。 */
function railBoot() {
  if (!$('cardRail')) return;
  document.body.classList.add('rail-on');
  let off = false;
  try { off = localStorage.getItem(LS_RAIL) === '0'; } catch (e) { }
  document.body.classList.toggle('rail-off', off);
  const rb = $('btnRail');                       // 首屏就把「露着没有」写准，别让它跟实际反着
  if (rb) rb.setAttribute('aria-pressed', off ? 'false' : 'true');
  railRender();
  // 首屏卡片内容还在填（列表 / 图片回流会让页面重新变高），布局落定后再扫两遍，
  // 顺序才不会按「当时全是 0 高」的假位置排。
  setTimeout(railRender, 400);
  setTimeout(railRender, 1600);
}

/* ---- 编辑态：插件的挪位 / 收起 / 拖拽 ----
   跟卡片同一套手感，只是没有「大小」——插件是定尺寸的药丸，不提供 ⤢。 */
/* 装不下的插件收进「更多」。按可用宽度量，不猜数量：
   放得下就一颗都不收；放不下就从尾部一个个搬进浮层，直到这条不再溢出。
   编辑态不收（那时候要看见全部、好挪位置）。 */
function appFit() {
  const bar = $('appBar');
  if (!bar) return;
  const wraps = [...bar.querySelectorAll(':scope > .app-wrap')];
  let more = bar.querySelector('.app-more-wrap');
  if (more) {
    // 上一次收进去的先搬回来（顺序即 DOM 顺序，靠 renderAppBar 重建保证不乱）
    [...more.querySelectorAll('.app-wrap')].forEach(w => bar.insertBefore(w, more));
  } else {
    more = document.createElement('div');
    more.className = 'app-more-wrap';
    more.innerHTML = '<button type="button" class="app-more-b" id="btnAppMore" aria-expanded="false" aria-haspopup="true">'
      + '<span>更多</span><span class="n">0</span>'
      + '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9l6 6 6-6"/></svg>'
      + '</button><div class="app-more-pop" id="appMorePop"></div>';
    const add = $('btnAddApp');
    if (add) bar.insertBefore(more, add); else bar.appendChild(more);
    const btn = more.querySelector('.app-more-b'), pop = more.querySelector('.app-more-pop');
    btn.addEventListener('click', () => {
      if (pop.classList.contains('on')) { pop.classList.remove('on'); btn.setAttribute('aria-expanded', 'false'); return; }
      pop.classList.add('on');
      btn.setAttribute('aria-expanded', 'true');
      const r = btn.getBoundingClientRect(), pr = pop.getBoundingClientRect();
      pop.style.left = Math.max(10, Math.min(window.innerWidth - pr.width - 12, r.left)) + 'px';
      pop.style.top = (r.bottom + 6) + 'px';
    });
    document.addEventListener('click', e => {
      if (more.contains(e.target)) return;
      pop.classList.remove('on');
      btn.setAttribute('aria-expanded', 'false');
    });
    document.addEventListener('keydown', e => {
      if (e.key !== 'Escape') return;
      pop.classList.remove('on');
      btn.setAttribute('aria-expanded', 'false');
    });
    window.addEventListener('resize', () => { clearTimeout(appFit._t); appFit._t = setTimeout(appFit, 140); });
  }
  const pop = more.querySelector('.app-more-pop');
  const btn = more.querySelector('.app-more-b');
  pop.classList.remove('on');
  btn.setAttribute('aria-expanded', 'false');
  if (document.body.classList.contains('editing')) { more.classList.remove('on'); return; }
  if (bar.scrollWidth <= bar.clientWidth + 1) { more.classList.remove('on'); return; }
  more.classList.add('on');
  let n = 0;
  for (let i = wraps.length - 1; i >= 5 && bar.scrollWidth > bar.clientWidth + 1; i--) {
    pop.insertBefore(wraps[i], pop.firstChild);      // 从尾部搬，插到最前 → 浮层里仍是原顺序
    n++;
  }
  btn.querySelector('.n').textContent = n;
  if (!n) more.classList.remove('on');
}

function appSyncDom() {
  const bar = $('appBar');
  if (!bar) return;
  APP_LAYOUT.order = [].map.call(bar.querySelectorAll(':scope > .app-wrap'), w => w.dataset.id);
  saveLayout();
  paintHiddenN();
}

function appMove(id, dir) {
  const bar = $('appBar');
  const w = bar && bar.querySelector('.app-wrap[data-id="' + id + '"]');
  if (!w) return;
  if (dir === 'h') {                       // 收起：只从这条里拿掉，顺序还留着，复原回原位
    if (APP_LAYOUT.hidden.indexOf(id) < 0) APP_LAYOUT.hidden.push(id);
    appSyncDom();
    renderAppBar();
    toast('已收起「' + (appEntry(id) ? appEntry(id).a.name : id) + '」，「＋插件」里能加回');
    return;
  }
  const sib = dir < 0 ? w.previousElementSibling : w.nextElementSibling;
  if (!sib || !sib.classList.contains('app-wrap')) return;   // 到头了
  if (dir < 0) bar.insertBefore(w, sib); else bar.insertBefore(sib, w);
  appSyncDom();
}

function appShow(id) {
  APP_LAYOUT.hidden = (APP_LAYOUT.hidden || []).filter(x => x !== id);
  saveLayout();
  renderAppBar();
}

let appDragKey = null, aph = null;
document.addEventListener('dragstart', e => {
  const w = e.target.closest && e.target.closest('.app-wrap[data-id]');
  if (!w) return;
  if (!editing) { e.preventDefault(); return; }   // 不在编辑态就别把药丸拖成一张鬼影
  appDragKey = w.dataset.id;
  w.classList.add('dragging');
  e.dataTransfer.effectAllowed = 'move';
  try { e.dataTransfer.setData('text/plain', 'app:' + appDragKey); } catch (err) { }
});
document.addEventListener('dragover', e => {
  if (!appDragKey) return;
  const bar = e.target.closest && e.target.closest('#appBar');
  if (!bar) return;
  e.preventDefault();
  e.dataTransfer.dropEffect = 'move';
  const src = bar.querySelector('.app-wrap.dragging');
  if (!src) return;
  if (!aph) { aph = document.createElement('span'); aph.className = 'drop-ph chip-ph'; }
  aph.style.width = src.offsetWidth + 'px';
  aph.style.height = src.offsetHeight + 'px';
  const list = [].filter.call(bar.querySelectorAll('.app-wrap'), x => x !== src);
  let after = null;
  for (let i = 0; i < list.length; i++) {
    const r = list[i].getBoundingClientRect();
    if (e.clientX < r.left + r.width / 2) { after = list[i]; break; }
  }
  const add = bar.querySelector('#btnAddApp');   // 「＋插件」永远排最后
  if (after) bar.insertBefore(aph, after); else bar.insertBefore(aph, add || null);
});
document.addEventListener('drop', e => {
  if (!appDragKey) return;
  e.preventDefault();
  const src = document.querySelector('.app-wrap.dragging');
  if (src && aph && aph.parentElement) aph.replaceWith(src);
  appFinishDrag();
});
document.addEventListener('dragend', () => { if (appDragKey) appFinishDrag(); });
function appFinishDrag() {
  const src = document.querySelector('.app-wrap.dragging');
  if (src) src.classList.remove('dragging');
  if (aph) { if (aph.parentElement) aph.remove(); aph.style.width = ''; aph.style.height = ''; }
  appDragKey = null;
  appSyncDom();
}

