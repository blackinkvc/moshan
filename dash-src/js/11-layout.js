/* ============================================================
   位置：显式格子坐标（2026-11-22）
   ------------------------------------------------------------
   以前排版是「DOM 顺序 + CSS grid 自动排」：挪走一张卡，后面那些自己往上补，
   用户排好的版面每次都被吸平。用户要的是「空出来的地方就空着」。
   现在每张卡记一个 [列, 行]（都从 1 起），没被拖过的格子谁也不占。
   · 只对首页生效：页面视图本来就是一条竖列，压紧是对的（那页走 dash_pgorder）
   · 窄屏（列数 < 6）自动退回自动流：那时候一列到底，坐标没有意义
   · 撞上了才让位 —— 而且是「只往下推」，绝不横向填空、绝不全页重排
   ============================================================ */
let POS = {};                       // { 卡片id: [列, 行] }
function isHome() { return !document.body.classList.contains('v-more'); }
/* 参与排版的卡：可见的（含空位块、插件卡）。折叠成胶囊的也参与 ——
   它还是原来的格子，只是自己缩成 36px 高，这一格不给别人。 */
function posCards() {
  // 只认「真的占地方」的卡：页专用卡（data-hostonly）在当前页是被 CSS 藏掉的，
  // 内联 display 还是空字符串 —— 只看内联会把它们当成可见，量出 0×0 的坐标，
  // 把后面的卡一路顶到几十行以外（第一次接坐标就栽在这儿）。
  return [].filter.call(document.querySelectorAll('main [data-card]'),
    c => c.style.display !== 'none' && c.getClientRects().length > 0);
}
/* 网格原点 / 步长：绝对定位的落点框要用它换算，跟卡片共用一套数 */
function gridBox() {
  const main = document.querySelector('main');
  const m = gridMetrics();
  const cs = getComputedStyle(main);
  const r = main.getBoundingClientRect();
  return {main: main, m: m, r: r,
    x0: r.left + parseFloat(cs.paddingLeft),
    y0: r.top + parseFloat(cs.paddingTop),
    sx: m.colW + m.gap, sy: m.row + m.gap};
}
/* 按现在渲染出来的位置反推坐标：老存档第一次升级时用这个「就地接管」，
   用户看到的版面一个像素都不动，只是从此位置被记下来了。 */
function packFromRender() {
  const b = gridBox(), m = b.m;
  if (m.n < COLS_MAX) return;                 // 窄屏量不出坐标，别把已有的清掉
  POS = {};
  posCards().forEach(c => {
    const r = c.getBoundingClientRect();
    POS[c.dataset.card] = [
      Math.max(1, Math.min(m.n, Math.round((r.left - b.x0) / b.sx) + 1)),
      Math.max(1, Math.round((r.top - b.y0) / b.sy) + 1),
    ];
  });
}
/* 写回 DOM：只写 grid-column / grid-row-start 两条内联样式 */
function applyPositions(animate) {
  if (!isHome()) return;
  const b = gridBox(), m = b.m, narrow = m.n < COLS_MAX;
  const cards = posCards();
  if (animate && !narrow) cards.forEach(c => { c.__old = c.getBoundingClientRect(); });
  cards.forEach(c => {
    if (narrow) { c.style.gridColumn = ''; c.style.gridRow = ''; return; }
    const p = POS[c.dataset.card];
    if (!p) { c.style.gridColumn = ''; c.style.gridRow = ''; return; }
    const s = cardSize(c), w = Math.min(parseInt(s.w, 10) || 1, m.n);
    // 必须一次写「起点 / 跨几格」：Chrome 里 `grid-column:span 3` 会把 span 塞进 start，
    // 之后再补 grid-column-start 就把跨列数冲掉了（整页会缩成一列）
    c.style.gridColumn = Math.max(1, Math.min(p[0], m.n - w + 1)) + ' / span ' + w;
    c.style.gridRow = Math.max(1, p[1]) + ' / span ' + (parseInt(s.h, 10) || 1);
  });
  if (animate && !narrow) flipCards(cards);
}
/* FLIP：位置是网格算的，没法 transition；量一遍新旧位置，用 transform 补间。
   只动 transform、只动真的挪了的那几张（通常 0~3 张），别的一律不参与。 */
function flipCards(cards) {
  const jobs = [];
  cards.forEach(c => {
    const o = c.__old; c.__old = null;
    if (!o) return;
    const n = c.getBoundingClientRect();
    const dx = o.left - n.left, dy = o.top - n.top;
    if (Math.abs(dx) < 1 && Math.abs(dy) < 1) return;   // 没挪就不参与
    clearTimeout(c.__ft);
    // 先「瞬移回原位」（这一帧还没画，用户看不到），下一帧再开过渡走回来。
    // 同一个 tick 里写 transition:none 再改成有过渡是没用的 —— 浏览器按旧样式
    // 判定「这次变化不需要过渡」，动画根本不会开始（踩过）。
    c.style.transition = 'none';
    // 用 translate（独立属性）而不是 transform：卡片身上那条 `animation:rise`
    // 是 fill:both 的，它把 transform / opacity 锁成终值，内联 transform 根本
    // 不生效（查了半天才发现动画优先级高于内联）。translate 它不管。
    c.style.translate = dx.toFixed(2) + 'px ' + dy.toFixed(2) + 'px';
    jobs.push(c);
  });
  if (!jobs.length) return;
  requestAnimationFrame(() => {
    jobs.forEach(c => {
      c.style.transition = 'translate .19s cubic-bezier(.22,.61,.36,1)';
      c.style.translate = '';
      clearTimeout(c.__ft);
      c.__ft = setTimeout(() => { c.style.transition = ''; c.style.translate = ''; }, 250);
    });
  });
}
/* 撞了才让位：锚（被拖 / 被改大小那张）钉死，其余重叠的往下推，推到不撞为止。
   没有「往上吸」「往左吸」—— 空位就是空位。 */
function resolveCollisions(anchorId) {
  if (!isHome()) return;
  const m = gridMetrics();
  if (m.n < COLS_MAX) return;
  const list = posCards().filter(c => POS[c.dataset.card]).map(c => {
    const s = cardSize(c), p = POS[c.dataset.card];
    return {id: c.dataset.card, c1: p[0], r1: p[1],
            w: parseInt(s.w, 10) || 1, h: parseInt(s.h, 10) || 1};
  });
  const hit = (a, b) => a.c1 < b.c1 + b.w && b.c1 < a.c1 + a.w
                     && a.r1 < b.r1 + b.h && b.r1 < a.r1 + a.h;
  for (let pass = 0; pass < 40; pass++) {
    let moved = false;
    const sorted = list.slice().sort((a, b) => a.r1 - b.r1 || a.c1 - b.c1);
    for (let i = 0; i < sorted.length; i++) {
      for (let j = i + 1; j < sorted.length; j++) {
        const a = sorted[i], b = sorted[j];
        if (!hit(a, b)) continue;
        // 锚不动：b 是锚就推 a（顺序按行号排过，a 在上面），否则推靠下的 b。
        // 这里写错成「永远推 b」，被拖的那张就会被自己撞开（插件卡拖到 50 行变 56 行）
        const tgt = (b.id === anchorId) ? a : b;
        // 只推「刚好让开」的那一点。原来写 max(两卡底边)，等于把下面那张
        // 再往下推它自己一整个高度，级联之后整列能飞出去十几行。
        const next = (tgt === b) ? a.r1 + a.h : b.r1 + b.h;
        if (next > tgt.r1) { tgt.r1 = next; moved = true; }
      }
    }
    if (!moved) break;
  }
  list.forEach(x => { POS[x.id] = [x.c1, x.r1]; });
}
/* 一张卡摆到最下面（新加进来的卡：从隐藏池点回来、钉插件卡、加空位） */
function stackNew(c, col) {
  if (!isHome()) return;
  const m = gridMetrics();
  if (m.n < COLS_MAX) return;
  let bottom = 0;
  posCards().forEach(x => {
    if (x === c) return;
    const p = POS[x.dataset.card];
    if (!p) return;
    bottom = Math.max(bottom, p[1] + (parseInt(cardSize(x).h, 10) || 1) - 1);
  });
  const s = cardSize(c);
  POS[c.dataset.card] = [Math.max(1, Math.min(col || 1, m.n - (+s.w) + 1)), bottom + 1];
}
/* 启动末尾调一次：等 homeGate() 把「这一页不该出现的卡」收起来之后再量。
   顺序反了就是灾难 —— 页专用卡还摆着的时候量，它们会把后面的卡一路顶到几十行。 */
function settlePos() {
  if (!isHome() || !document.querySelector('main')) return;
  if (gridMetrics().n < COLS_MAX) return;
  if (!Object.keys(POS).length) packFromRender();
  ensurePos();
  resolveCollisions('');
  applyPositions(false);
}
/* 每张可见卡都得有坐标：新版本加的卡、刚展开的卡，一律先摞到最下面 */
function ensurePos(col) {
  if (!isHome()) return;
  if (gridMetrics().n < COLS_MAX) return;
  posCards().forEach(c => { if (!POS[c.dataset.card]) stackNew(c, col || 1); });
}

/* 窗口变宽变窄时格子尺寸跟着变，编辑态那张纸要重画 */
let _gridRt = 0, _posRt = 0;
window.addEventListener('resize', () => {
  // 列数变了（6 → 3 → 1）坐标的语义就变了：窄屏退回自动流，宽回来再按坐标落。
  // 这块跟「编辑态」无关，非编辑态窗口被拉窄也要跟着变，否则会横向溢出。
  clearTimeout(_posRt);
  _posRt = setTimeout(() => {
    if (!isHome()) return;
    if (gridMetrics().n >= COLS_MAX) {
      if (!Object.keys(POS).length) packFromRender();
      else { ensurePos(); resolveCollisions(''); }
    }
    applyPositions(false);
  }, 140);
  if (!document.body.classList.contains('editing')) return;
  clearTimeout(_gridRt);
  _gridRt = setTimeout(paintGrid, 120);
});

/* 编辑态那张方格纸：列宽 / 行高 / 间距都是算出来的，CSS 只负责画 */
function paintGrid() {
  const g = document.querySelector('main');
  if (!g) return;
  const m = gridMetrics();
  const cs = getComputedStyle(g);
  g.style.setProperty('--gstepx', (m.colW + m.gap).toFixed(2) + 'px');
  g.style.setProperty('--gstepy', (m.row + m.gap).toFixed(2) + 'px');
  // 纸只铺内容区（跟卡片网格对齐），否则左边padding里会多出一列没来由的点
  g.style.setProperty('--gpad', [cs.paddingTop, cs.paddingRight,
                                 cs.paddingBottom, cs.paddingLeft].join(' '));
  // 点在缝的十字中心：一列宽 + 半个间距（再 .5 让 1px 的点对中）
  const lx = m.colW + m.gap / 2 - 0.5;
  const ly = m.row + m.gap / 2 - 0.5;
  g.style.setProperty('--glinex', lx.toFixed(2) + 'px');
  g.style.setProperty('--gliney', ly.toFixed(2) + 'px');
}

/* 四边 + 四角共 8 个把手（2026-11-19 六改）。
   边条只改一个方向，角块同时改两个；上/左是「反向」——往左上拖是变大，往右下拖是收回去。 */
const RZ_DIRS = ['n', 's', 'w', 'e', 'nw', 'ne', 'sw', 'se'];
const RZ_TIP = {
  n: '拖上边：改高', s: '拖下边：改高', w: '拖左边：改宽', e: '拖右边：改宽',
  nw: '拖左上角：同时改宽高', ne: '拖右上角：同时改宽高',
  sw: '拖左下角：同时改宽高', se: '拖右下角：同时改宽高',
};
const RZ_CUR = {
  n: 'ns-resize', s: 'ns-resize', w: 'ew-resize', e: 'ew-resize',
  nw: 'nwse-resize', se: 'nwse-resize', ne: 'nesw-resize', sw: 'nesw-resize',
};
function addResize(c) {
  if (c.querySelector(':scope > .rsz')) return;
  const g = document.createElement('div');
  g.className = 'rsz';
  g.setAttribute('aria-hidden', 'true');
  g.draggable = false;
  // 折叠成胶囊 / 横条了也照样能改宽 —— 以前这里直接 return，用户折起来那几张
  // 就永远拖不动了（「很多卡片不能改大小」里最直观的一类）。折起来只有 36px 高，
  // 八个把手会挤成一坨，所以只留左右两条；改的是 data-w，展开后就是新宽度。
  const dirs = c.dataset.fold ? ['w', 'e'] : RZ_DIRS;
  g.innerHTML = dirs.map(d => '<i class="rz-' + d + '" data-rzdir="' + d + '" title="'
    + RZ_TIP[d] + '"></i>').join('');
  c.appendChild(g);
  g.addEventListener('pointerdown', startResize);
}
function startResize(e) {
  if (!editing) return;
  const hd = e.target.closest('[data-rzdir]');
  const c = hd && hd.closest('[data-card]');
  if (!c) return;
  e.preventDefault(); e.stopPropagation();
  const r = c.getBoundingClientRect();
  const m = gridMetrics();
  const step = m.row + m.gap;
  rz = {
    c: c, hd: hd, dir: hd.dataset.rzdir,
    x0: e.clientX, y0: e.clientY, w0: r.width, h0: r.height, pid: e.pointerId,
    colW: m.colW, gap: m.gap, maxW: m.n, row: m.row,
    // 上限只认 ROWS_MAX（40）：以前按「一屏能放多少行」算，950px 的屏幕上
    // 顶多 13 行 —— 已经 13 行的卡（记账 3×13、页面视图的流水 6×15）就再也
    // 拖不高了，看着就是「这张卡改不了大小」。现在贴边会自动滚，能一路拖。
    maxH: ROWS_MAX,
  };
  hd.classList.add('on');
  c.classList.add('rszing');
  document.body.classList.add('rszing');
  // 抓住指针：插件卡片里是 iframe，鼠标划到 iframe 上面之后 pointerup 会被
  // iframe 自己的文档吃掉、window 上根本收不到，rz 就一直留着 —— 松手后随便
  // 点一下页面，卡片会继续按那一下的坐标缩成一列。抓住指针就不会跑。
  try { hd.setPointerCapture(e.pointerId); } catch (_) { }
  document.body.style.setProperty('cursor', RZ_CUR[rz.dir] || 'nwse-resize', 'important');
  if (!rzTip) { rzTip = document.createElement('div'); rzTip.className = 'rztip'; document.body.appendChild(rzTip); }
  rzTip.hidden = false;
  paintTip(e.clientX, e.clientY);
  window.addEventListener('pointermove', onResize, true);
  window.addEventListener('pointerup', endResize, true);
  window.addEventListener('pointercancel', endResize, true);
}
const clampN = (v, a, b) => Math.max(a, Math.min(b, v));
function onResize(e) {
  if (!rz) return;
  // 贴到窗口上下边就自己滚一点：不然 40 行明明给了，手指却走不到那儿
  if (e.clientY < 52) window.scrollBy(0, -Math.ceil((52 - e.clientY) / 3));
  else if (e.clientY > window.innerHeight - 52) {
    window.scrollBy(0, Math.ceil((e.clientY - (window.innerHeight - 52)) / 3));
  }
  const c = rz.c, d = rz.dir, gap = rz.gap;
  const dx = e.clientX - rz.x0, dy = e.clientY - rz.y0;
  let w = cardSize(c).w, h = cardSize(c).h;
  // 宽：跨 n 列 = n*列宽 + (n-1)*间距，反解就是下面这个；6 是硬上限
  const stepX = rz.colW + gap;
  if (d.indexOf('e') >= 0) w = String(clampN(Math.round((rz.w0 + dx + gap) / stepX), 1, rz.maxW));
  if (d.indexOf('w') >= 0) w = String(clampN(Math.round((rz.w0 - dx + gap) / stepX), 1, rz.maxW));
  // 高：跨 n 行 = n*行高 + (n-1)*间距，同样反解；往上拖减行，往下拖加行
  const stepY = rz.row + gap;
  if (d.indexOf('s') >= 0) h = String(clampN(Math.round((rz.h0 + dy + gap) / stepY), 1, rz.maxH));
  if (d.indexOf('n') >= 0) h = String(clampN(Math.round((rz.h0 - dy + gap) / stepY), 1, rz.maxH));
  if (w !== cardSize(c).w || h !== cardSize(c).h) {
    setCardSize(c, w, h, true);
    paintTip(e.clientX, e.clientY);
  }
}
function paintTip(x, y) {
  if (!rzTip || !rz) return;
  const cs = cardSize(rz.c);
  rzTip.innerHTML = '<b>' + cs.w + '</b><u>列</u><s>×</s><b>' + cs.h + '</b><u>行</u>';
  // 贴右下会出屏，所以靠边时翻到左上；宽高按气泡实际尺寸算，不猜
  const bw = rzTip.offsetWidth || 104, bh = rzTip.offsetHeight || 26;
  let lx = x + 16, ly = y + 18;
  if (lx + bw > window.innerWidth - 8) lx = x - bw - 14;
  if (ly + bh > window.innerHeight - 8) ly = y - bh - 14;
  rzTip.style.left = Math.max(8, lx) + 'px';
  rzTip.style.top = Math.max(8, ly) + 'px';
}
function endResize() {
  if (!rz) return;
  rz.c.classList.remove('rszing');
  if (rz.hd) rz.hd.classList.remove('on');
  document.body.classList.remove('rszing');
  document.body.style.removeProperty('cursor');
  if (rzTip) rzTip.hidden = true;
  releaseRzPointer();
  rz = null;
  window.removeEventListener('pointermove', onResize, true);
  window.removeEventListener('pointerup', endResize, true);
  window.removeEventListener('pointercancel', endResize, true);
  saveLayout();
}
function releaseRzPointer() {
  try { if (rz && rz.hd && rz.pid != null) rz.hd.releasePointerCapture(rz.pid); } catch (_) { }
}
function cancelResize() {
  if (!rz) return;
  if (rzTip) rzTip.hidden = true;
  rz.c.classList.remove('rszing');
  if (rz.hd) rz.hd.classList.remove('on');
  document.body.classList.remove('rszing');
  document.body.style.removeProperty('cursor');
  releaseRzPointer();
  rz = null;
  window.removeEventListener('pointermove', onResize, true);
  window.removeEventListener('pointerup', endResize, true);
  window.removeEventListener('pointercancel', endResize, true);
}

function setCardSize(c, w, h, silent) {
  c.dataset.w = String(Math.max(1, Math.min(COLS_MAX, parseInt(w, 10) || defW(c.dataset.card))));
  c.dataset.h = String(Math.max(1, Math.min(ROWS_MAX, parseInt(h, 10) || defH(c.dataset.card))));
  c.style.setProperty('--hcell', c.dataset.h);
  paintSplit();
  // 变大之后压到谁，谁往下让一格 —— 拖的过程中就让它让，松手不会看到二次跳动
  if (isHome() && POS[c.dataset.card]) { resolveCollisions(c.dataset.card); applyPositions(true); }
  if (!silent) saveLayout();
}

/* ---- 空位块 ----
   布局是 4 列网格，卡片排不满一行时本来就会留白；但「留白」跟着卡片顺序漂，
   想要一个固定的空档就插一块空位：1~4 列、能拖能调宽，存档里跟卡片一视同仁
   （data-card="__gapN"），刷新时按存档重建。 */
function gapEls() { return [].slice.call(document.querySelectorAll('[data-gap]')); }
function nextGapId() {
  const used = gapEls().map(g => g.dataset.card);
  let i = 1;
  while (used.indexOf('__gap' + i) >= 0) i++;
  return '__gap' + i;
}
function makeGap(id) {
  const g = document.createElement('div');
  g.className = 'card gapph';
  g.dataset.card = id;
  g.dataset.gap = '1';
  g.dataset.title = '空位';
  g.dataset.w = '2';
  g.dataset.h = '4';
  g.style.setProperty('--hcell', '4');
  g.innerHTML = '<button type="button" class="gdel" title="删掉这个空位" aria-label="删掉这个空位">×</button>';
  return g;
}
function addGap() {
  const g = makeGap(nextGapId());
  const last = [].slice.call(document.querySelectorAll('main [data-card]')).pop();
  (last ? last.parentElement : document.querySelector('main')).appendChild(g);
  if (editing) { addResize(g); addCardTools(g); }
  stackNew(g, 1); applyPositions(false);        // 摞到最下面，别压在别人身上
  saveLayout();
  toast('加了一个空位，拖着摆到想留空的地方');
  return g;
}
function removeGap(g) {
  if (!g) return;
  delete POS[g.dataset.card];
  g.remove();
  applyPositions(false);
  saveLayout(); paintHiddenN();
}
document.addEventListener('click', e => {
  const d = e.target.closest && e.target.closest('.gdel');
  if (!d) return;
  e.preventDefault(); e.stopPropagation();
  removeGap(d.closest('[data-gap]'));
});

/* ---- 插件卡片：把插件页里的某张卡挂到主页（2026-11-20 加） ----
   插件页是独立服务（8774 / 8776 / 8777 / 8778 / 8780），它们那张卡里的数据都在
   自己进程里。主页要显示，最省事又最不会走样的办法就是嵌一层 iframe：
   插件页认 ?embed=<卡片id>（shell.js 会给它剥成单卡），这里只负责摆位。
   走 /px/<插件>/ 反代，而不是直接 iframe 那个 http 端口 —— 主页从 8321 https
   进来时直连 http 会被浏览器按混合内容拦掉。
   data-card 的 id 就是 `px:<插件>:<卡片>`，存档/尺寸/折叠跟别的卡一套逻辑。 */
const PIN_W = [0, 2, 3, 4, 6];    // 插件是 4 列语义，主页是 6 列
function pinSrc(pid, cid) {
  return '/px/' + encodeURIComponent(pid) + '/?embed=' + encodeURIComponent(cid)
    + '&k=' + encodeURIComponent(TOKEN)
    + '&theme=' + (document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light');
}
function pinParts(id) {
  const p = String(id || '').split(':');
  return p.length >= 3 ? { pid: p[1], cid: p[2] } : null;
}
function makePin(pid, cid, name) {
  const sec = document.createElement('section');
  sec.className = 'card pxc';
  sec.dataset.card = 'px:' + pid + ':' + cid;
  sec.dataset.title = name || (pid + ' · ' + cid);
  sec.innerHTML = '<div class="card-h">'
    + '<span class="ci"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" '
    + 'stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2"/>'
    + '<path d="M3 9h18"/></svg></span>'
    + esc(sec.dataset.title)
    + '<span class="r"><button type="button" class="pxc-x" title="从主页拿掉" aria-label="从主页拿掉">×</button></span>'
    + '</div><div class="card-b flush pxc-b"><iframe loading="lazy" title="'
    + esc(sec.dataset.title) + '"></iframe></div>';
  const f = sec.querySelector('iframe');
  // 这五个插件都是按需服务（关页就退），挂卡时可能压根没起 —— 先叫一声再挂，
  // 不然 iframe 里是「插件没响应」。launch 是幂等的，已经在跑就立刻返回。
  api('/api/apps/launch', {method: 'POST', body: JSON.stringify({id: pid, builtin: true})})
    .catch(() => null)
    .then(() => { f.src = pinSrc(pid, cid); });
  f.addEventListener('load', () => { sec.classList.add('pxready'); });
  // 卡头那颗图标要跟别的卡一样能点（折叠/胶囊/横条）。
  // 页面里其它卡是启动时统一升级的，这张是运行中长出来的，得自己叫一声。
  ensureCardSw(sec);
  const x = sec.querySelector('.pxc-x');
  if (x) x.addEventListener('click', e => {
    e.preventDefault(); e.stopPropagation();
    sec.remove();
    saveLayout(); paintHiddenN();
    toast('已从主页拿掉（插件本身没动）');
  });
  return sec;
}
function pinCard(pid, cid, name, w, h) {
  const id = 'px:' + pid + ':' + cid;
  if (document.querySelector('[data-card="' + id + '"]')) { toast('这张卡已经在主页上了'); return; }
  const el = makePin(pid, cid, name);
  el.dataset.w = String(PIN_W[w] || 3);
  el.dataset.h = String(h || 5);
  el.style.setProperty('--hcell', el.dataset.h);
  const last = [].slice.call(document.querySelectorAll('main [data-card]')).pop();
  (last ? last.parentElement : document.querySelector('main')).appendChild(el);
  if (editing) { addResize(el); addCardTools(el); }
  stackNew(el, 1); applyPositions(false);
  saveLayout();
  toast('已挂到主页：' + (name || cid));
}


/* 插件卡片选择弹层：按插件分组列出所有可挂的卡 */
let PIN_LIST = null;
async function openPinModal() {
  $('pinModal').hidden = false;
  requestAnimationFrame(() => $('pinModal').classList.add('on'));
  const box = $('pinList');
  box.innerHTML = '<div class="pin-empty">读插件卡片清单…</div>';
  try {
    PIN_LIST = await api('/api/plugincards?fresh=1');
    if (!PIN_LIST || PIN_LIST.ok === false) throw new Error((PIN_LIST && PIN_LIST.error) || '接口报错');
  } catch (e) {
    box.innerHTML = '<div class="pin-empty">读不到：' + esc(e.message) + '</div>';
    return;
  }
  const groups = PIN_LIST.items || [];
  if (!groups.length) {
    box.innerHTML = '<div class="pin-empty">没有可挂的插件卡片</div>';
    return;
  }
  box.innerHTML = groups.map(g => '<div class="pin-grp">'
    + '<div class="pin-gn">' + esc(g.name)
    + '<span class="pin-gd">' + (g.up ? '在线' : '没起 · 挂上去会自动拉起') + '</span></div>'
    + g.cards.map(c => '<button type="button" class="pin-item" data-pid="' + esc(g.id)
      + '" data-cid="' + esc(c.id) + '" data-nm="' + esc(c.name) + '" data-w="' + (c.w || 2)
      + '" data-h="' + (c.h || 5) + '">'
      + '<b>' + esc(c.name) + '</b><span>' + (c.w || 2) + ' 列 · ' + (c.h || 5) + ' 行</span></button>').join('')
    + '</div>').join('');
}
function closePinModal() {
  const m = $('pinModal');
  m.classList.remove('on');
  setTimeout(() => { m.hidden = true; }, 160);
}

/* 页面视图的「恢复默认」：只把这一页的卡片尺寸 + 顺序打回本页默认，别去动首页布局 */
function resetPageSizes() {
  if (!VIEW_PAGE && !document.body.classList.contains('v-more')) return;
  const all = readJSON(LS_PGSZ, null) || {};
  delete all[pageKey()];
  writeJSON(LS_PGSZ, all);
  const ord = readJSON(LS_PGORD, null) || {};
  delete ord[pageKey()];
  writeJSON(LS_PGORD, ord);
  // 顺序也回默认：拖过的顺序不能只清存档、页面上还乱着
  const wrap = document.querySelector('.more-wrap');
  const defIds = VIEW_PAGE ? PAGES[VIEW_PAGE].ids : moreIds();
  if (wrap) defIds.forEach(id => {
    const c = wrap.querySelector('[data-card="' + id + '"]');
    if (c) wrap.appendChild(c);
  });
  [].forEach.call(document.querySelectorAll('.more-wrap > [data-card]'), c => {
    const d = pageDefSize(pageKey(), c.dataset.card);
    c.dataset.w = String(d[0]);
    c.dataset.h = String(d[1]);
    c.style.setProperty('--hcell', c.dataset.h);
  });
  cancelResize();
  toast('这一页的卡片大小和顺序已恢复默认');
}

function resetLayout() {
  // 自定义的板没有「出厂版面」这回事：它的「恢复默认」= 清空，卡片全收回「＋ 加卡片」池子。
  // 直接落一份空存档（cols 全空 + hidden 全量），不整页重载 —— 重载会丢掉正在编辑的日记草稿。
  if (activeBoard().id !== BOARD_SEED) {
    gapEls().forEach(g => g.remove());
    [].forEach.call(document.querySelectorAll('[data-card]'), c => { c.style.display = 'none'; });
    POS = {};
    applyPositions(false);
    saveLayout();
    paintHiddenN();
    toast('「' + activeBoard().name + '」清空了：卡片都在「＋ 加卡片」里');
    return;
  }
  gapEls().forEach(g => g.remove());
  const all = {};
  // data-hostonly 的卡只在 ?v=host 出现，不参与首页布局与存档
  [].forEach.call(document.querySelectorAll('[data-card]'), c => { all[c.dataset.card] = c; });
  const cols = colEls();
  Object.keys(all).forEach(k => {
    all[k].style.display = '';
    const d = defSize(k);
    all[k].dataset.w = String(d[0]);                       // 宽度回各自默认列数
    all[k].dataset.h = String(d[1]);                       // 高度回各自默认行数
    all[k].style.setProperty('--hcell', all[k].dataset.h);
  });
  paintSplit();
  cancelResize();
  DEFAULT_COLS.forEach((keys, i) => keys.forEach(k => { if (all[k] && cols[i]) cols[i].appendChild(all[k]); }));
  try { localStorage.removeItem(LS_LAYOUT); } catch (e) { }
  // 坐标一起清掉：不清的话内联的 grid-column-start 还压着，DOM 回去了也白回
  POS = {};
  applyPositions(false);
  void document.body.offsetWidth;          // 让它先按默认顺序排一遍，再量坐标
  packFromRender();
  applyPositions(false);
  // 插件条也回默认：顺序按服务端给的来，收起的全部放回
  APP_LAYOUT = { order: [], hidden: [] };
  if (S) renderAppBar();
  paintHiddenN();
  toast('布局已恢复默认');
}

/* ---- 拖卡片换位置：指针跟手，网格一格都不动（2026-11-22 重写）----
   旧版是 HTML5 DnD + 把占位块「插进网格」：每 dragover 一次，整页重排一次，
   而落点又是拿「重排之后」的卡片位置算的 —— 占位块在两张卡之间来回跳，
   这就是那个一直频闪的东西。

   现在：
   · 起手用 pointer，判 5px 才开始算「拖」（点一下不会误触发）
   · 拖动期间只加一层全屏遮罩（挡住插件卡的 iframe，省掉每次 pointermove
     跨文档命中测试）+ 一个绝对定位的虚线框（只改 left/top，不碰网格）
   · 被拖的卡只降透明度，不做 cloneNode 快照 —— 克隆一张 iframe 卡就是几 MB
   · 松手才写坐标，然后只让真的挪了的那几张做 0.2s 的 transform 补间
   · 首页按格子落位（显式坐标，空位留着）；页面视图按「插在哪张前/后」 */
let drg = null, drgPh = null, drgShade = null, drgRaf = 0, drgEdgeRaf = 0;
function dragScope() { return document.querySelector('.more-wrap') || document.querySelector('main'); }
function killDragLayers() {
  if (drgShade) { drgShade.remove(); drgShade = null; }
  if (drgPh) { drgPh.remove(); drgPh = null; }
}
/* 页面视图里只有「插在哪两张之间」，所以重排顺序；首页有坐标，直接落格子 */
function moveNear(src, tgt, after) {
  if (!src || !tgt || src === tgt || !tgt.parentElement) return false;
  tgt.parentElement.insertBefore(src, after ? tgt.nextSibling : tgt);
  return true;
}

document.addEventListener('pointerdown', e => {
  if (!editing || e.button) return;
  const t = e.target;
  if (!t || !t.closest) return;
  // 手柄 / 工具条 / 按钮 / 输入框 / 空位的删除钮都不是「起手拖」的地方
  if (t.closest('.rsz, .card-tools, .gdel, button, a, input, select, textarea, label')) return;
  const c = t.closest('[data-card]');
  if (!c || !c.closest('main')) return;
  drg = {c: c, id: e.pointerId, x0: e.clientX, y0: e.clientY,
         r0: c.getBoundingClientRect(), scroll0: window.scrollY,
         dx: 0, dy: 0, px: e.clientX, py: e.clientY, moved: false,
         page: !isHome()};
});
document.addEventListener('pointermove', e => {
  if (!drg) return;
  if (drg.id !== undefined && e.pointerId !== undefined && e.pointerId !== drg.id) return;
  drg.dx = e.clientX - drg.x0; drg.dy = e.clientY - drg.y0;
  drg.px = e.clientX; drg.py = e.clientY;
  if (!drg.moved) {
    if (Math.abs(drg.dx) + Math.abs(drg.dy) < 5) return;
    startCardDrag();
  }
  autoScrollEdge(e.clientY);
  if (!drgRaf) drgRaf = requestAnimationFrame(paintSlot);
});
function startCardDrag() {
  drg.moved = true;
  drgShade = document.createElement('div');
  drgShade.className = 'dragshade';
  document.body.appendChild(drgShade);
  drgPh = document.createElement('div');
  drgPh.className = 'slot-ph' + (drg.page ? ' line' : '');
  (document.querySelector('main') || document.body).appendChild(drgPh);
  drg.c.classList.add('dragsrc', 'moving');
  document.body.classList.add('carddrag');
  // 起手那一下没 preventDefault（不然卡里的按钮、链接就点不动了），
  // 所以拖起来时把已经选中的文字清掉，否则整段正文会跟着手变蓝
  try { const sel = window.getSelection(); if (sel && sel.rangeCount) sel.removeAllRanges(); } catch (_) { }
  try { drg.c.setPointerCapture(drg.id); } catch (_) { }
}
function paintSlot() {
  drgRaf = 0;
  if (!drg || !drg.moved || !drgPh) return;
  // 卡自己跟着指针走（只写 translate，走合成层，不触发布局）。
  // 它是半透明的，底下的落点框看得见。
  // 贴边滚动时页面在动，卡片得补上这段位移，否则会从指尖滑走
  const sdy = window.scrollY - drg.scroll0;
  drg.c.style.translate = drg.dx.toFixed(1) + 'px ' + (drg.dy + sdy).toFixed(1) + 'px';
  if (drg.page) { paintSlotLine(); return; }
  const b = gridBox();
  const s = cardSize(drg.c);
  const w = Math.min(parseInt(s.w, 10) || 1, b.m.n), h = parseInt(s.h, 10) || 1;
  // 卡片跟着指针走到哪，格子就跟到哪：拿卡片的左上角去吸附
  const left = drg.r0.left + drg.dx;
  const top = drg.r0.top + drg.dy - (window.scrollY - drg.scroll0);
  let col = Math.round((left - b.x0) / b.sx) + 1;
  let row = Math.round((top - b.y0) / b.sy) + 1;
  col = Math.max(1, Math.min(col, b.m.n - w + 1));
  row = Math.max(1, row);
  drg.col = col; drg.row = row;
  drgPh.style.left = (b.x0 - b.r.left + (col - 1) * b.sx) + 'px';
  drgPh.style.top = (b.y0 - b.r.top + (row - 1) * b.sy) + 'px';
  drgPh.style.width = (w * b.m.colW + (w - 1) * b.m.gap) + 'px';
  drgPh.style.height = (h * b.m.row + (h - 1) * b.m.gap) + 'px';
}
function paintSlotLine() {
  const scope = dragScope(), b = gridBox();
  let best = null, bd = Infinity;
  [].forEach.call(scope.querySelectorAll('[data-card]'), x => {
    if (x === drg.c || x.style.display === 'none') return;
    const r = x.getBoundingClientRect();
    if (!r.width && !r.height) return;
    const cx = Math.max(r.left, Math.min(drg.px, r.right));
    const cy = Math.max(r.top, Math.min(drg.py, r.bottom));
    const d = (drg.px - cx) * (drg.px - cx) + (drg.py - cy) * (drg.py - cy);
    if (d < bd) { bd = d; best = {el: x, r: r}; }
  });
  if (!best) { drgPh.style.display = 'none'; drg.tgt = null; return; }
  drgPh.style.display = '';
  drg.tgt = best.el;
  drg.after = drg.py > best.r.top + best.r.height / 2;
  const y = drg.after ? best.r.bottom + b.m.gap / 2 : best.r.top - b.m.gap / 2;
  drgPh.style.left = (best.r.left - b.r.left) + 'px';
  drgPh.style.top = (y - b.r.top) + 'px';
  drgPh.style.width = best.r.width + 'px';
}
/* 贴边自动滚：长页面上拖到屏幕边上要能继续往下走（原来是 HTML5 DnD 白送的） */
function autoScrollEdge(y) {
  const edge = 56;
  let v = 0;
  if (y < edge) v = -Math.ceil((edge - y) / 4);
  else if (y > window.innerHeight - edge) v = Math.ceil((y - (window.innerHeight - edge)) / 4);
  drg.scrollBy = v;
  if (v && !drgEdgeRaf) drgEdgeRaf = requestAnimationFrame(stepScroll);
}
function stepScroll() {
  drgEdgeRaf = 0;
  if (!drg || !drg.scrollBy) return;
  window.scrollBy(0, drg.scrollBy);
  if (!drgRaf) drgRaf = requestAnimationFrame(paintSlot);
  drgEdgeRaf = requestAnimationFrame(stepScroll);
}
document.addEventListener('pointerup', endCardDrag);
document.addEventListener('pointercancel', endCardDrag);
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape' || !drg) return;
  e.preventDefault(); e.stopImmediatePropagation();
  const d = drg; drg = null;
  if (drgRaf) { cancelAnimationFrame(drgRaf); drgRaf = 0; }
  if (drgEdgeRaf) { cancelAnimationFrame(drgEdgeRaf); drgEdgeRaf = 0; }
  try { d.c.releasePointerCapture(d.id); } catch (_) { }
  d.c.classList.remove('dragsrc', 'moving');
  d.c.style.translate = '';
  document.body.classList.remove('carddrag');
  killDragLayers();
});
function endCardDrag() {
  if (!drg) return;
  const d = drg;
  drg = null;
  if (drgRaf) { cancelAnimationFrame(drgRaf); drgRaf = 0; }
  if (drgEdgeRaf) { cancelAnimationFrame(drgEdgeRaf); drgEdgeRaf = 0; }
  try { d.c.releasePointerCapture(d.id); } catch (_) { }
  d.c.classList.remove('dragsrc', 'moving');
  document.body.classList.remove('carddrag');
  killDragLayers();
  // 页面视图不落坐标，跟着走的那点位移要自己撤掉；首页交给 FLIP 从当前位置补间
  if (d.page) d.c.style.translate = '';
  if (!d.moved) { d.c.style.translate = ''; return; }   // 只是点了一下，什么都没变
  if (d.page) {
    if (d.tgt) moveNear(d.c, d.tgt, d.after);
  } else if (d.col) {
    POS[d.c.dataset.card] = [d.col, d.row];
    resolveCollisions(d.c.dataset.card);
    applyPositions(true);                     // 只有真的挪了的那几张会动
  }
  saveLayout(); paintHiddenN();
}

