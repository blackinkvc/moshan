/* ============ 左侧功能列表（2026-11-27）============
   用户原话：「主页一排只留下 3 个，其他全部放到页面左边，可以收起的功能列表，
   跟上面的胶囊可以重复」。
   这一块只做三件事：① 顶上那排留几颗（APP_BAR_KEEP）；② 把全部入口按「常用 /
   全部功能」列出来，点一行＝点顶上的药丸（同一个 launchEntry）；③ 记着收没收起。
   数据一律从 appSeq()/appEntry() 取 —— 那是顶栏已经在用的同一份，别自建一份
   清单，否则新加的插件只会出现在一边。 */
const APP_BAR_KEEP = 3;               // 顶上那排留几颗（用户 2026-11-27 定：3）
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
  renderAppBar();                 // 收起 → 顶上那排当场恢复成「全部 + 更多」
  // 收起后整列消失，得告诉人「东西没丢、在顶上那排 + 这颗按钮能叫回来」
  if (!next) toast('功能列表收起了：顶上那排恢复成全部，点这颗按钮再展开');
}

/* 一行。图标与状态点的判定跟顶上的药丸一模一样（同一个 appTile、同一套 data-up） */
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
  const top = vis.slice(0, APP_BAR_KEEP);           // 顶上那排的那几颗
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
  const html = sec('top', '常用', top) + sec('all', '全部功能', rest);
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
      if (!b) return;
      if (b.dataset.noclick) return;      // 刚上下拖完，这一下不算点
      // 窄屏点完就收抽屉，否则抽屉挡着刚打开的页面
      if (window.matchMedia('(max-width:900px)').matches) {
        document.body.classList.remove('side-open');
      }
      launchEntry(b.dataset.side, b.dataset.bi === '1');
    });
  }
  const mask = $('sideMask');
  if (mask) mask.addEventListener('click', () => document.body.classList.remove('side-open'));
  const fold = $('sideFold');
  if (fold) fold.addEventListener('click', () => sideToggle(false));
  const btn = $('btnSide');
  if (btn) btn.addEventListener('click', () => sideToggle());
  const add = $('sideAdd');
  if (add) add.addEventListener('click', () => openAppModal());
  document.addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    if (document.body.classList.contains('side-open')) document.body.classList.remove('side-open');
  });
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
/* 跨过 900px 断点时顶上那排要换形态（三颗 ↔ 整排），只在这个时刻重排，别每次 resize 都动 */
window.addEventListener('resize', () => {
  clearTimeout(sideBoot._t);
  sideBoot._t = setTimeout(() => {
    if (sideDocked() === sideDockLast) return;
    renderAppBar();
  }, 160);
});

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


/* ---- 编辑态：左栏条目上下拖（2026-11-29）----
   用户原话：「左边的功能，这些入口可以上下自由移动，在编辑模式下，但这些不能换大小」。
   所以这里只做「序」：按住一行上下拖，落点用一条虚线槽表示，松手就落在槽里。
   没有缩放手柄 —— 一行就是 31px 的定宽条，能改大小就不是「一列列表」了。
   序写进 APP_LAYOUT.order（顶栏那排用的同一份），拖动后顶上那三颗会跟着换。

   为什么用 pointer 而不是 HTML5 DnD：这列在手机上是要滑的，DnD 在触屏根本不触发；
   而且拖动时要让行跟着手指走（DnD 只有一个半透明鬼影）。 */
function sideSortOn() {
  const box = $('sideScroll');
  if (!box || box.dataset.sort === '1') return;
  box.dataset.sort = '1';
  box.addEventListener('pointerdown', sideDragDown);
}
function sideSortOff() {
  const box = $('sideScroll');
  if (!box) return;
  box.removeEventListener('pointerdown', sideDragDown);
  delete box.dataset.sort;
  if (sdrag) sideDragEnd(true);
}

function sideDragDown(e) {
  if (!editing || e.button > 0) return;
  const row = e.target.closest && e.target.closest('.side-row');
  // 只认「功能」那几行（工作台那组是板子，有它自己的顺序）
  if (!row || !row.dataset.side) return;
  const y0 = e.clientY;
  let live = false;
  const move = ev => {
    if (!live) {
      if (Math.abs(ev.clientY - y0) < 5) return;   // 手指抖一下不算拖
      live = true;
      sideDragStart(row);
    }
    ev.preventDefault();
    sideDragMove(ev.clientY);
  };
  const up = () => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', up);
    if (!live) return;
    sideDragEnd(false);
    // 松手后浏览器还会补一个 click，别让它顺手把这一行 launch 了
    row.dataset.noclick = '1';
    setTimeout(() => { delete row.dataset.noclick; }, 0);
  };
  window.addEventListener('pointermove', move, { passive: false });
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', up);
}

function sideDragStart(row) {
  const r = row.getBoundingClientRect();
  const ph = document.createElement('div');
  ph.className = 'side-ph';
  ph.style.height = r.height + 'px';
  row.parentElement.insertBefore(ph, row);
  // 行本体拔出来跟着指针：fixed 定位 + 原来的宽度（宽度不跟着变，只跟 Y）
  row.style.position = 'fixed';
  row.style.left = r.left + 'px';
  row.style.top = r.top + 'px';
  row.style.width = r.width + 'px';
  row.style.margin = '0';
  row.classList.add('side-dragging');
  document.body.classList.add('side-sorting');
  sdrag = { row, ph, top0: r.top };
}

function sideDragMove(y) {
  const d = sdrag;
  if (!d) return;
  d.row.style.transform = 'translateY(' + (y - d.top0) + 'px)';
  // 落点：第一行「中线在指针下面」的，就是我该待的位置。
  // 跨组也算 —— 从「全部功能」拖进「常用」是常事，只按同组算的话拖到边就顶住了。
  // 折起来的那组没有 rect（高 0），跳过，不然它会把落点永远算在最上面。
  const sibs = [].filter.call(document.querySelectorAll('#sideScroll .side-row[data-side]'),
    n => n !== d.row && n.getBoundingClientRect().height > 0);
  let after = null;
  for (let i = 0; i < sibs.length; i++) {
    const b = sibs[i].getBoundingClientRect();
    if (y < b.top + b.height / 2) { after = sibs[i]; break; }
  }
  if (after) after.parentElement.insertBefore(d.ph, after);
  else {
    const tail = sibs[sibs.length - 1];
    (tail ? tail.parentElement : d.row.parentElement).appendChild(d.ph);
  }
  // 拖到上下边缘时替用户滚：一列二十行，不滚根本挪不到头
  const box = $('sideScroll');
  if (box) {
    const b = box.getBoundingClientRect();
    if (y < b.top + 24) box.scrollTop -= 12;
    else if (y > b.bottom - 24) box.scrollTop += 12;
  }
}

function sideDragEnd(cancel) {
  const d = sdrag;
  sdrag = null;
  if (!d) return;
  document.body.classList.remove('side-sorting');
  d.row.classList.remove('side-dragging');
  ['position', 'left', 'top', 'width', 'margin', 'transform'].forEach(k => d.row.style.removeProperty(k));
  // 取消了就放回原位，正常松手就落在槽的位置
  if (d.ph.parentElement) d.ph.parentElement.insertBefore(d.row, cancel ? d.ph.nextSibling : d.ph);
  if (d.ph.parentElement) d.ph.remove();
  if (!cancel) sideSaveOrder();
}

/* 按屏幕上的实际顺序记下来（两个分组各扫一遍，合起来就是全局序）。
   APP_LAYOUT.order 只装「看见过的 id」，服务端后来才加的插件由 appSeq() 补在后面。 */
function sideSaveOrder() {
  const box = $('sideScroll');
  if (!box) return;
  const ids = [].map.call(box.querySelectorAll('.side-row'), r => r.dataset.side).filter(Boolean);
  if (!ids.length) return;
  APP_LAYOUT.order = ids;
  // 直接写 dash_appbar：页面视图（v-more）里 saveLayout() 会早退到 savePageSizes，
  // 那条路不写入口顺序 —— 只调 saveLayout 的人会看到「拖了、没记住」。
  abSnapshot();
  saveLayout();
  renderAppBar();          // 左栏重排 + 计数刷新，别等下一次轮询
}
