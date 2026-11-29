/* ============ 节奏卡组（2026-11-22）============
   月相 / 时间投入 / 活跃时段 / 知识地层 / 知识指数 五张卡共用 /api/pulse 一份账：
     days   每天 {d, act(分钟), tok, ask, call, tools{名:次数}, space, layers{层:token}}
     hours  7×24 活跃分钟（下标 = 周一0点起，w*24+h）
     weeks  每周 {w(周一), to, tok, act, ask, spaces{层名:token}}
     opts   可切换的范畴清单（spaces 带 token 量，按量降序）
   逐条会话有几万行，前端画图用不上，所以在服务端先折成这三种形状。
   刷新节流 3 分钟：这张账跟 60 秒轮询的「现在在干什么」不是一个频率。 */
const PULSE = { at: 0, loading: false, queued: false, data: null, err: '' };
/* 一次取满 180 天（后端上限 200），四张卡的窗口都在这份数据里切。
   以前每张卡各发一次不同 days 的请求 —— 后端缓存不按 days 分键，先到的会顶掉后到的。 */
const PULSE_DAYS = 180;

/* ---- 时间窗 + 图例开关（2026-11-22）----
   窗口只在前端切片，选完不发请求；选过的窗口 / 展开过的图例都记 localStorage，
   下次进来还是那个样子。图例默认收起：卡上只留一行「图例 ▸」。 */
const pzLS = {
  get(k, d) { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) : d; } catch (e) { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { /* 无痕模式 */ } }
};
const PZ_WIN = {
  time:  { unit: '天', opts: [7, 14, 30, 60, 90], def: 30 },
  index: { unit: '天', opts: [7, 14, 30, 60, 90], def: 30 },
  hour:  { unit: '天', opts: [30, 90, 180], def: 90 },
  strat: { unit: '周', opts: [4, 9, 16, 26], def: 9 }
};
const PZ = pzLS.get('wsp.win', {});
const PZ_LEG = pzLS.get('wsp.leg', {});

/* ---- 范畴筛选（2026-11-22）----
   五张卡共用一份账，所以范畴只设一处：选了「个人中台」，五张一起变成那个空间的账。
   空字符串 = 全部（跨所有空间加总）；"space:<名>" = 只看这一摊。
   跟「时间窗」不同，切范畴要重发请求 —— 服务端按 scope 重新聚合并按 (天数, 范畴)
   分缓存，前端拿不到别的范畴的明细。慢的话也就十几毫秒，本机直连。 */
let PZ_SCOPE = String(pzLS.get('wsp.scope', '') || '');
const PZ_CV = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3"'
  + ' stroke-linecap="round" stroke-linejoin="round"><path d="m9 5 7 7-7 7"/></svg>';

function pzWin(k) {
  const c = PZ_WIN[k];
  if (!c) return 30;
  const v = Number(PZ[k]);
  return c.opts.indexOf(v) >= 0 ? v : c.def;
}
const pzWinLabel = k => '近 ' + pzWin(k) + ' ' + PZ_WIN[k].unit;

function pzChips() {
  document.querySelectorAll('[data-pzwin]').forEach(b => {
    if (PZ_WIN[b.dataset.pzwin]) b.textContent = pzWinLabel(b.dataset.pzwin);
  });
}

/* 范畴芯片：显示当前筛的是哪一摊。opts 里找不到（空间被删了）就直接用冒号后半段，
   不能显示成空的 —— 空芯片看着像坏了。 */
function pzScopeLabel() {
  if (!PZ_SCOPE) return '全部范畴';
  const sp = ((PULSE.data || {}).opts || {}).spaces || [];
  const hit = sp.filter(x => x.k === PZ_SCOPE)[0];
  if (hit) return hit.n;
  return PZ_SCOPE.split(':').slice(1).join(':') || '全部范畴';
}
function pzScopeChips() {
  const t = pzScopeLabel();
  document.querySelectorAll('[data-pzsc]').forEach(b => {
    const tx = b.querySelector('.pz-sct');
    if (tx) tx.textContent = t; else b.textContent = t;
    b.title = PZ_SCOPE ? ('只算「' + t + '」· 点一下换范畴') : '现在算全部范畴，点一下只看某一摊';
    b.classList.toggle('on', !!PZ_SCOPE);
  });
}

/* 卡底一行：左边「图例 ▸」，右边一句合计。图例内容各卡自己拼；
   收起时只剩这一行 —— 五张卡位置统一，扫一眼不会跳。 */
function pzFoot(key, sum, leg) {
  const on = !!PZ_LEG[key];
  return '<div class="pz-foot"><button type="button" class="pz-legt' + (on ? ' on' : '') + '"'
    + ' data-pzleg="' + key + '" aria-expanded="' + (on ? 'true' : 'false') + '">'
    + PZ_CV + '图例</button>'
    + (sum ? '<span class="pz-sum">' + sum + '</span>' : '')
    + '</div><div class="pz-leg' + (on ? ' on' : '') + '" data-pzlegbody="' + key + '">'
    + (leg || '') + '</div>';
}

/* 时间窗菜单：挂 body 的 fixed 小卡（卡片自己的 rise 动画会让 fixed 按卡定位） */
let pzPopFor = '', pzPopBtn = null;
function pzMenuClose() {
  const pop = $('pzPop');
  if (pop) { pop.classList.remove('on'); pop.innerHTML = ''; }
  document.querySelectorAll('.pz-win.on').forEach(b => b.classList.remove('on'));
  pzPopFor = '';
  pzPopBtn = null;
}
/* 定位单独抽出来：滚动时跟着按钮走，不关菜单（点芯片本身就会先滚一下，
   以前在 scroll 里直接关，菜单刚开就被自己关掉了） */
function pzPopPlace() {
  const pop = $('pzPop');
  if (!pop || !pzPopFor || !pzPopBtn) return;
  const r = pzPopBtn.getBoundingClientRect();
  if (r.bottom < 0 || r.top > window.innerHeight) { pzMenuClose(); return; }
  const h = pop.offsetHeight, w = pop.offsetWidth;
  let top = r.bottom + 6;
  if (top + h > window.innerHeight - 8) top = Math.max(8, r.top - h - 6);
  // 右缘跟芯片对齐：芯片本来就贴卡右侧，菜单往左展开才不显得「飘在右边」
  let left = r.right - w;
  if (left < 8) left = 8;
  if (left + w > window.innerWidth - 8) left = Math.max(8, window.innerWidth - 8 - w);
  pop.style.top = Math.round(top) + 'px';
  pop.style.left = Math.round(left) + 'px';
  pop.style.right = 'auto';
}
function pzMenu(btn) {
  const pop = $('pzPop');
  if (!pop) return;
  if (btn.hasAttribute('data-pzsc')) { pzScopeMenu(btn, pop); return; }
  const k = btn.dataset.pzwin, c = PZ_WIN[k];
  if (!c) return;
  if (pzPopFor === k && pop.classList.contains('on')) { pzMenuClose(); return; }
  pzMenuClose();
  const cur = pzWin(k);
  pop.innerHTML = '<div class="pz-ph">统计窗口</div>' + c.opts.map(v =>
    '<button type="button" data-pzv="' + v + '" data-pzk="' + k + '"'
    + (v === cur ? ' class="on"' : '') + '>近 ' + v + ' ' + c.unit + '</button>').join('');
  pop.classList.add('on');
  btn.classList.add('on');
  pzPopFor = k;
  pzPopBtn = btn;
  pzPopPlace();
}
function pzPick(k, v) {
  PZ[k] = v;
  pzLS.set('wsp.win', PZ);
  pzMenuClose();
  renderPulseAll();
  toast('窗口：近 ' + v + ' ' + (PZ_WIN[k] || {}).unit);
}

/* 范畴菜单：跟窗口菜单共用同一个 #pzPop（都是「点芯片弹小卡」），
   区别只是选项带一个占比 —— 10 个空间里有 6 个的 token 只占千分之几，
   不给数字的话会以为它们是空壳。 */
function pzScopeMenu(btn, pop) {
  if (pzPopFor === 'scope' && pop.classList.contains('on')) { pzMenuClose(); return; }
  pzMenuClose();
  const sp = ((PULSE.data || {}).opts || {}).spaces || [];
  let all = 0;
  sp.forEach(x => { all += Number(x.tok) || 0; });
  if (!all) all = 1;
  let html = '<div class="pz-ph">只看哪一摊工作</div>'
    + '<button type="button" data-pzsv=""' + (PZ_SCOPE ? '' : ' class="on"')
    + '>全部范畴<span class="pz-pc">100%</span></button>';
  html += sp.map(x =>
    '<button type="button" data-pzsv="' + esc(x.k) + '"' + (x.k === PZ_SCOPE ? ' class="on"' : '')
    + '>' + esc(x.n) + '<span class="pz-pc">' + Math.max(1, Math.round((Number(x.tok) || 0) / all * 100))
    + '%</span></button>').join('');
  pop.innerHTML = html;
  pop.classList.add('on');
  btn.classList.add('on');
  pzPopFor = 'scope';
  pzPopBtn = btn;
  pzPopPlace();
}
function pzScopeSet(v) {
  v = String(v || '');
  pzMenuClose();
  if (v === PZ_SCOPE) return;
  PZ_SCOPE = v;
  pzLS.set('wsp.scope', v);
  pzScopeChips();            // 先改芯片：不等接口回来，点完就有反馈
  PULSE.at = 0;              // 破掉 3 分钟节流，否则切了范畴还拿旧数据
  loadPulse(true);
}

/* 委托：窗口芯片 / 菜单项 / 图例开关三件事走同一条路，render 重画之后也不用重挂 */
document.addEventListener('click', e => {
  const pick = e.target.closest('#pzPop [data-pzv]');
  if (pick) { e.preventDefault(); pzPick(pick.dataset.pzk, Number(pick.dataset.pzv)); return; }
  // 范畴项：data-pzsv="" 是「全部」，空串也算有效取值，所以只能判属性在不在
  const spick = e.target.closest('#pzPop [data-pzsv]');
  if (spick) { e.preventDefault(); pzScopeSet(spick.getAttribute('data-pzsv')); return; }
  const chip = e.target.closest('[data-pzwin],[data-pzsc]');
  if (chip) { e.preventDefault(); pzMenu(chip); return; }
  const lg = e.target.closest('[data-pzleg]');
  if (lg) {
    e.preventDefault();
    const k = lg.dataset.pzleg;
    PZ_LEG[k] = !PZ_LEG[k];
    pzLS.set('wsp.leg', PZ_LEG);
    lg.classList.toggle('on', !!PZ_LEG[k]);
    lg.setAttribute('aria-expanded', PZ_LEG[k] ? 'true' : 'false');
    const body = document.querySelector('[data-pzlegbody="' + k + '"]');
    if (body) body.classList.toggle('on', !!PZ_LEG[k]);
    return;
  }
  if (!e.target.closest('#pzPop')) pzMenuClose();
});
/* 卡片自己会滚（body 里 overflow:auto），所以菜单要跟手：滚动只重定位，不关 */
window.addEventListener('scroll', () => { if (pzPopFor) pzPopPlace(); }, true);
window.addEventListener('resize', () => { if (pzPopFor) pzPopPlace(); });

function pz(n) { return (n < 10 ? '0' : '') + n; }

async function loadPulse(force) {
  if (PULSE.loading) { PULSE.queued = true; return; }
  if (!force && PULSE.at && Date.now() - PULSE.at < 180000) return;
  PULSE.loading = true;
  try {
    const q = '/api/pulse?days=' + PULSE_DAYS
      + (PZ_SCOPE ? '&scope=' + encodeURIComponent(PZ_SCOPE) : '');
    const d = await api(q);
    if (!d || d.ok === false) throw new Error((d && d.error) || '接口报错');
    PULSE.data = d;
    PULSE.err = '';
  } catch (e) {
    PULSE.err = (e && e.message) || '读取失败';
    // 切范畴失败要吭一声：芯片已经换成新名字了，卡片却还是旧数据，不提示等于骗人
    if (force) toast('范畴读取失败：' + PULSE.err);
  }
  PULSE.at = Date.now();
  PULSE.loading = false;
  renderPulseAll();
  if (PULSE.queued) { PULSE.queued = false; loadPulse(true); }
}

function renderPulseAll() {
  pzChips();
  pzScopeChips();
  renderMoon();
  renderTime();
  renderHours();
  renderStrata();
  renderIndex();
}

function pulseEmpty(box, txt) {
  if (box) box.innerHTML = '<div class="mn-empty">' + esc(txt) + '</div>';
}

/* 筛到没有记录的小范畴时，窗口里每天都是 0 —— 照常画就是一条贴底的直线
   加一句「合计 0.0」，看着像图坏了。这里直接写一句话，并说清数据到底在多远之前：
   10 个空间里有 6 个近 30 天是空的，只写「没有记录」会让人以为筛选坏了。
   maxDays 是这张图最长的窗口 —— 数据比它还早的话，说「拉长窗口」就是骗人。 */
function pzBlank(box, n, unit, maxDays) {
  const D = PULSE.data || {};
  const ld = String(D.last_day || '');
  let extra = '';
  if (PZ_SCOPE && /^\d{4}-\d{2}-\d{2}$/.test(ld)) {
    const back = Math.round((Date.now() - new Date(ld + 'T12:00:00').getTime()) / 864e5);
    extra = (maxDays && back > maxDays)
      ? ' —— 最近一次记录在 ' + ld.slice(5) + '，比这张图最长的 ' + maxDays + ' 天窗口还早'
      : ' —— 最近一次记录在 ' + ld.slice(5) + '（' + back + ' 天前），把窗口拉长就能看到';
  } else if (PZ_SCOPE) {
    extra = ' —— 换个更长的窗口，或切回全部范畴';
  }
  if (box) box.innerHTML = '<div class="pz-blank">' + esc('近 ' + n + ' ' + unit + ' 没有记录' + extra) + '</div>';
}
/* 这张卡最长能看多少天：窗口档位里最大的那个，别再手写 90 / 180 */
function pzMaxDays(k) {
  const c = PZ_WIN[k];
  if (!c || !c.opts.length) return 0;
  const m = Math.max.apply(null, c.opts);
  return c.unit === '周' ? m * 7 : m;
}

/* ---------------- 月相 ---------------- */
const MOON = { ym: '' };

/* 月亮的亮面 = 当天投入在当月峰值里的占比。
   画法是「亮圆 + 一个同半径的暗圆往右挪」：占比 0 时两圆重合（全暗），
   1 时暗圆挪出两个半径（全亮），中间就是月牙 / 半月。比真月相简单，
   但形状和「投入越多越圆」的直觉一致。 */
function moonSvg(ratio, has) {
  const r = 7.3;
  const lit = 'color-mix(in srgb,var(--pri) 38%,#efc87a)';
  // 没记录：只有一个小点。别画底色圆 —— 那个浅色实心圆看着就是个白月亮，
  // 「这天没动」和「这天动了」在缩略图里根本分不出来
  if (!has) {
    return '<svg viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="2.1" fill="var(--line)"/></svg>';
  }
  let s = '<svg viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="' + r
    + '" fill="var(--chip)"/>';
  if (ratio <= 0) {
    // 有会话、但这天没落下 token：虚线圈。不画实心，免得冒充「这天有贡献」
    s += '<circle cx="10" cy="10" r="' + r
      + '" fill="none" stroke="var(--tx3)" stroke-width="1" stroke-dasharray="2 2.3" opacity=".7"/>';
  } else {
    const dx = 2 * r * Math.min(1, ratio);
    s += '<circle cx="10" cy="10" r="' + r + '" fill="' + lit + '"/>'
      + '<circle cx="10" cy="10" r="' + r + '" fill="color-mix(in srgb,var(--tx3) 22%,var(--card))" transform="translate('
      + dx.toFixed(2) + ' 0)"/>'
      + '<circle cx="10" cy="10" r="' + r + '" fill="none" stroke="color-mix(in srgb,var(--pri) 28%,transparent)" stroke-width="1"/>';
  }
  return s + '</svg>';
}

function moonStep(k) {
  if (!MOON.ym) return;
  const [y, m] = MOON.ym.split('-').map(Number);
  const d = new Date(y, m - 1 + k, 1);
  MOON.ym = d.getFullYear() + '-' + pz(d.getMonth() + 1);
  renderMoon();
}

function renderMoon() {
  const box = $('mnBody');
  if (!box) return;                      // 老页面 / 其它页没有这张卡
  const D = PULSE.data;
  if (!D) { pulseEmpty(box, PULSE.err || '读取中…'); return; }
  const days = D.days || [];
  const byDay = {};
  days.forEach(r => { byDay[r.d] = r; });
  const yesterday = (S && S.today) || '';
  const lastD = days.length ? String(days[days.length - 1].d || '') : yesterday;
  if (!MOON.ym) MOON.ym = (lastD || yesterday || '').slice(0, 7);
  if (!/^\d{4}-\d{2}$/.test(MOON.ym)) { pulseEmpty(box, '还没有账'); return; }

  const [y, m] = MOON.ym.split('-').map(Number);
  const dim = new Date(y, m, 0).getDate();
  const lead = (new Date(y, m - 1, 1).getDay() + 6) % 7;    // 周一当第一列
  let max = 0, full = 0, sum = 0, hasN = 0;
  const cells = [];
  for (let i = 1; i <= dim; i++) {
    const k = MOON.ym + '-' + pz(i);
    const r = byDay[k];
    const tok = r ? Number(r.tok) || 0 : 0;
    if (r) { hasN++; sum += tok; }
    if (tok > max) max = tok;
    cells.push({ i, k, r, tok });
  }
  cells.forEach(c => { if (max > 0 && Math.pow(c.tok / max, 0.55) >= 0.7) full++; });

  const firstYm = days.length ? String(days[0].d || '').slice(0, 7) : MOON.ym;
  const lastYm = (lastD || MOON.ym).slice(0, 7);
  const ttl = $('mnTitle');
  if (ttl) ttl.textContent = y + ' 年 ' + m + ' 月';
  const pv = $('mnPrev'), nx = $('mnNext');
  if (pv) pv.disabled = MOON.ym <= firstYm;
  if (nx) nx.disabled = MOON.ym >= lastYm;

  let html = '<div class="mn-wk">'
    + ['一', '二', '三', '四', '五', '六', '日'].map(x => '<span>' + x + '</span>').join('')
    + '</div><div class="mn-grid">';
  for (let i = 0; i < lead; i++) html += '<div class="mn-cell void"></div>';
  cells.forEach(c => {
    // 开方：峰值只有 1/6 的那天也能画成小半个月牙 —— 线性映射的话，一个月里
    // 只有最贵的那天看得见月亮，其余全是一条细牙
    const ratio = max > 0 ? Math.pow(c.tok / max, 0.55) : 0;
    const cls = 'mn-cell' + (c.k === yesterday ? ' today' : '') + (ratio >= 0.5 ? ' hot' : '');
    const act = c.r ? Math.round(Number(c.r.act) || 0) : 0;
    const tip = c.r
      ? c.k + ' · ' + hwTokN(c.tok) + ' token · ' + act + ' 分钟 · ' + (Number(c.r.ask) || 0) + ' 轮'
      : c.k + ' · 没有记录';
    html += '<div class="' + cls + '" title="' + esc(tip) + '">'
      + moonSvg(ratio, !!c.r) + '<i>' + c.i + '</i></div>';
  });
  html += '</div>';
  // 图例默认收起：卡上只留「图例」+ 一句月合计；展开才看新月/满月怎么读
  html += pzFoot('moon',
    '<b>' + hwTokN(sum) + '</b> token · <b>' + full + '</b> 天满月',
    '<div class="pz-row"><span class="pz-it">' + moonSvg(0, false) + '没动</span>'
    + '<span class="pz-it">' + moonSvg(0, true) + '有会话没 token</span>'
    + '<span class="pz-it">' + moonSvg(0.55, true) + '半满</span>'
    + '<span class="pz-it">' + moonSvg(1, true) + '满月</span></div>'
    + '<p>亮面 = 当天 token 占这个月峰值的比例（开方压过，小日子也看得见），越大越圆。</p>');
  if (!hasN) html += '<div class="stl-note">这个月还没有记录</div>';
  box.innerHTML = html;
}

/* ---------------- 时间投入 ---------------- */
function renderTime() {
  const box = $('tmBody');
  if (!box) return;
  const D = PULSE.data;
  if (!D) { pulseEmpty(box, PULSE.err || '读取中…'); return; }
  const nWin = pzWin('time');
  const days = (D.days || []).slice(-nWin);
  if (!days.length) { pulseEmpty(box, '还没有账'); return; }
  const act = days.map(r => Number(r.act) || 0);
  const sum = act.reduce((a, b) => a + b, 0);
  if (sum <= 0) {
    pzBlank(box, nWin, '天', pzMaxDays('time'));
    const s0 = $('tmStat');
    if (s0) s0.textContent = '近 ' + nWin + ' 天';
    return;
  }
  const max = Math.max(30, Math.max.apply(null, act));
  const last = days[days.length - 1] || {};
  const todayAct = Number(last.act) || 0;
  const W = 600, H = 92, pad = 6;
  const n = act.length;
  // 两端各留 2px：不留的话末点的圆会被 viewBox 裁一半，圆一内缩又与线错开一小段
  const xs = i => (n <= 1 ? W / 2 : 2 + (i / (n - 1)) * (W - 4));
  const ys = v => H - pad - (v / max) * (H - pad * 2);
  const pts = act.map((v, i) => [xs(i), ys(v)]);
  const line = pts.map((p, i) => (i ? 'L' : 'M') + p[0].toFixed(1) + ' ' + p[1].toFixed(1)).join(' ');
  const area = line + ' L' + xs(n - 1).toFixed(1) + ' ' + H + ' L' + xs(0).toFixed(1) + ' ' + H + ' Z';
  const step = n > 1 ? W / (n - 1) : W;
  const hits = pts.map((p, i) =>
    '<rect x="' + Math.max(0, p[0] - step / 2).toFixed(1) + '" y="0" width="' + step.toFixed(1)
    + '" height="' + H + '" fill="transparent"><title>'
    + esc(days[i].d + ' · ' + Math.round(act[i]) + ' 分钟 · ' + hwTokN(days[i].tok) + ' token')
    + '</title></rect>').join('');
  const dot = pts[pts.length - 1];

  box.innerHTML = '<div class="tm-top">'
    + '<span class="tm-big">' + sum.toFixed(1) + '<em>分钟</em></span>'
    + '<span class="tm-side">今天 <b>' + Math.round(todayAct) + '</b> 分钟<br>'
    + (sum / n).toFixed(0) + ' 分钟 / 天</span></div>'
    + '<div class="tm-chart"><svg viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="none">'
    + '<defs><linearGradient id="tmGrad" x1="0" y1="0" x2="0" y2="1">'
    + '<stop offset="0" stop-color="var(--pri)" stop-opacity=".26"/>'
    + '<stop offset="1" stop-color="var(--pri)" stop-opacity="0"/></linearGradient></defs>'
    + '<path d="' + area + '" fill="url(#tmGrad)"/>'
    + '<path d="' + line + '" fill="none" stroke="var(--pri-solid)" stroke-width="1.7"'
    + ' stroke-linejoin="round" stroke-linecap="round" vector-effect="non-scaling-stroke"/>'
    + '<circle cx="' + dot[0].toFixed(1) + '" cy="' + dot[1].toFixed(1)
    + '" r="2.4" fill="var(--pri-solid)" vector-effect="non-scaling-stroke"/>'
    + hits + '</svg></div>'
    + '<div class="tm-x"><span>' + esc(String(days[0].d).slice(5)) + '</span>'
    + '<span>峰值 ' + Math.round(max) + ' 分钟</span>'
    + '<span>' + esc(String(last.d).slice(5)) + '</span></div>'
    + pzFoot('time',
      '合计 <b>' + sum.toFixed(1) + '</b> · 峰值 <b>' + Math.round(max) + '</b> 分钟',
      '<div class="hr-leg" style="margin:0"><span class="pz-line"><i class="pz-ln"></i>每天投入</span>'
      + '<span class="pz-line"><i class="pz-dot"></i>今天</span></div>'
      + '<p>只累加相邻两次操作间隔 ≤5 分钟的小段 —— 挂机不算投入（跟「活跃时段」同一把尺子）。</p>');
  const st = $('tmStat');
  if (st) st.textContent = '近 ' + nWin + ' 天';
}

/* ---------------- 活跃时段（7×24） ---------------- */
function renderHours() {
  const box = $('hrBody');
  if (!box) return;
  const D = PULSE.data;
  if (!D) { pulseEmpty(box, PULSE.err || '读取中…'); return; }
  const nWin = pzWin('hour');
  // hours_by 是后端按窗口分好的三份（30/90/180），缺了就退回全窗那份
  const hb = (D.hours_by || {})[String(nWin)];
  const h = (hb && hb.length === 168) ? hb : (D.hours || []);
  if (h.length !== 168) { pulseEmpty(box, '还没有账'); return; }
  if (Math.max.apply(null, h) <= 0) { pzBlank(box, nWin, '天', pzMaxDays('hour')); return; }
  const max = Math.max(1, Math.max.apply(null, h));
  const WK = ['一', '二', '三', '四', '五', '六', '日'];
  let top = '<div class="hr-x"><span></span>';
  for (let i = 0; i < 24; i++) {
    top += '<span>' + ([0, 6, 12, 18, 23].indexOf(i) >= 0 ? i : '') + '</span>';
  }
  top += '</div>';
  let rows = '';
  for (let w = 0; w < 7; w++) {
    rows += '<div class="hr-grid"><span class="hr-lab">' + WK[w] + '</span>';
    for (let hh = 0; hh < 24; hh++) {
      const v = Number(h[w * 24 + hh]) || 0;
      const pct = v <= 0 ? 0 : Math.round(12 + Math.pow(v / max, 0.42) * 88);
      const bg = pct ? 'background:color-mix(in srgb,var(--pri) ' + pct + '%,var(--chip))' : '';
      rows += '<i class="hr-c"' + (bg ? ' style="' + bg + '"' : '') + ' title="'
        + WK[w] + ' ' + pz(hh) + ':00 · ' + Math.round(v) + ' 分钟"></i>';
    }
    rows += '</div>';
  }
  let bi = 0;
  h.forEach((v, i) => { if (Number(v) > Number(h[bi])) bi = i; });
  const bw = Math.floor(bi / 24), bh = bi % 24;
  box.innerHTML = top + rows
    + pzFoot('hour',
      '最常 <b>周' + WK[bw] + ' ' + pz(bh) + ':00</b> · <b>' + Math.round(h[bi]) + '</b> 分钟',
      '<div class="hr-leg" style="margin:0"><span>少</span><i class="hr-grad"></i><span>多</span>'
      + '<span style="flex:1"></span><span>单格最多 ' + Math.round(max) + ' 分钟</span></div>'
      + '<p>每格是「这一周几的这个钟点」累计投入的分钟（跟「时间投入」同一把尺子）；'
      + '颜色越深，这个钟点越常在工作。</p>');
  const st = $('hrStat');
  if (st) st.textContent = '近 ' + nWin + ' 天';
}

/* ---------------- 知识地层 ---------------- */
const STL_COLOR = ['var(--pri-solid)', 'color-mix(in srgb,var(--pri) 50%,#6aa9ff)',
  '#7cc6a0', '#e0a45e', '#c98bd4', '#9aa7b5', '#d98b8b'];

function renderStrata() {
  const box = $('stlBody');
  if (!box) return;
  const D = PULSE.data;
  if (!D) { pulseEmpty(box, PULSE.err || '读取中…'); return; }
  const nWin = pzWin('strat');
  const weeks = (D.weeks || []).slice(-nWin);
  if (!weeks.length) { pulseEmpty(box, '还没有账'); return; }
  if (!weeks.some(w => Number(w.tok) > 0)) { pzBlank(box, nWin, '周', pzMaxDays('strat')); return; }
  const spaces = D.spaces || [];
  const colorOf = k => STL_COLOR[Math.max(0, spaces.indexOf(k)) % STL_COLOR.length];
  const nowW = weeks[weeks.length - 1].w;
  let html = '';
  weeks.forEach(w => {
    const ent = Object.keys(w.spaces || {})
      .map(k => [k, Number(w.spaces[k]) || 0]).filter(x => x[1] > 0);
    let tot = 0;
    ent.forEach(x => { tot += Math.sqrt(x[1]); });
    if (!tot) tot = 1;
    const segs = ent.map(x =>
      '<i style="flex:' + (Math.sqrt(x[1]) / tot).toFixed(4) + ' 0 0;background:' + colorOf(x[0])
      + '" title="' + esc(x[0] + ' · ' + hwTokN(x[1]) + ' token') + '"></i>').join('');
    html += '<div class="stl-row"><span class="stl-w">' + esc(String(w.w).slice(5)) + '</span>'
      + '<span class="stl-bar' + (w.w === nowW ? ' now' : '') + '">'
      + (segs || '') + '</span></div>';
  });
  let wsum = 0;
  weeks.forEach(w => { wsum += Number(w.tok) || 0; });
  const bySess = (D.layer_of === 'sess');
  html += pzFoot('strat',
    '<b>' + hwTokN(wsum) + '</b> token · <b>' + spaces.length + '</b> ' + (bySess ? '个会话' : '个空间'),
    '<div class="stl-leg">' + spaces.slice(0, 8).map(k =>
      '<span><i style="background:' + colorOf(k) + '"></i>' + esc(k) + '</span>').join('') + '</div>'
    + '<p>一条 = 一周，段长按 √token 归一 —— 不这么算，小的那摊会被大的压成一条线。'
    + (bySess
      ? '筛到单个范畴后颜色换成「会话标题」，一眼看得出精力压在哪个任务上；'
        + '会话太多时只留量最大的 7 个，其余并成一档。'
      : '连续几周贯穿同一个颜色，说明那阵子一直泡在同一个空间里。')
    + '</p>');
  box.innerHTML = html;
  const st = $('stlStat');
  if (st) st.textContent = '近 ' + nWin + ' 周';
}

/* ---------------- 知识指数（每天四类动作） ---------------- */
const IX_READ = /^(Read|Grep|Glob|ViewImage|WebFetch|WebSearch|LS|ToolSearch|NotebookRead)$/;
const IX_WRITE = /^(Write|Edit|MultiEdit|NotebookEdit|apply_patch)$/;

function renderIndex() {
  const box = $('ixBody');
  if (!box) return;
  const D = PULSE.data;
  if (!D) { pulseEmpty(box, PULSE.err || '读取中…'); return; }
  const nWin = pzWin('index');
  const days = (D.days || []).slice(-nWin);
  if (!days.length) { pulseEmpty(box, '还没有账'); return; }
  const rows = days.map(r => {
    const t = r.tools || {};
    let rd = 0, wr = 0, rn = 0;
    Object.keys(t).forEach(k => {
      const v = Number(t[k]) || 0;
      if (IX_WRITE.test(k)) wr += v;
      else if (IX_READ.test(k)) rd += v;
      else rn += v;
    });
    const ask = Number(r.ask) || 0;
    return { d: r.d, ask: ask, rd: rd, wr: wr, rn: rn, tot: ask + rd + wr + rn };
  });
  const max = Math.max(10, Math.max.apply(null, rows.map(x => x.tot)));
  if (!rows.some(x => x.tot > 0)) { pzBlank(box, nWin, '天', pzMaxDays('index')); return; }
  const C = {
    ask: 'color-mix(in srgb,var(--warn) 62%,transparent)',
    wr: 'var(--pri-solid)',
    rd: 'color-mix(in srgb,var(--pri) 42%,transparent)',
    rn: 'color-mix(in srgb,var(--tx2) 58%,transparent)'
  };
  const bars = rows.map(x => {
    const hgt = Math.max(2, Math.round(x.tot / max * 100));
    const seg = (v, c) => (v > 0 ? '<i style="flex:' + v + ' 0 0;background:' + c + '"></i>' : '');
    return '<div class="ix-col" title="' + esc(x.d + ' · 问 ' + x.ask + ' / 写 ' + x.wr
      + ' / 读 ' + x.rd + ' / 跑 ' + x.rn) + '">'
      + '<div class="ix-stack" style="height:' + hgt + '%">'
      + seg(x.ask, C.ask) + seg(x.wr, C.wr) + seg(x.rd, C.rd) + seg(x.rn, C.rn)
      + '</div></div>';
  }).join('');
  const sm = rows.reduce((a, x) => ({
    ask: a.ask + x.ask, rd: a.rd + x.rd, wr: a.wr + x.wr, rn: a.rn + x.rn
  }), { ask: 0, rd: 0, wr: 0, rn: 0 });
  box.innerHTML = '<div class="ix-bars">' + bars + '</div>'
    + '<div class="ix-x"><span>' + esc(String(rows[0].d).slice(5)) + '</span>'
    + '<span>' + esc(String(rows[rows.length - 1].d).slice(5)) + '</span></div>'
    + pzFoot('index',
      '<b>' + (sm.ask + sm.wr + sm.rd + sm.rn) + '</b> 个动作',
      '<div class="ix-leg">'
      + '<span><i style="background:' + C.ask + '"></i>问 <b>' + sm.ask + '</b></span>'
      + '<span><i style="background:' + C.wr + '"></i>写 <b>' + sm.wr + '</b></span>'
      + '<span><i style="background:' + C.rd + '"></i>读 <b>' + sm.rd + '</b></span>'
      + '<span><i style="background:' + C.rn + '"></i>跑 <b>' + sm.rn + '</b></span></div>'
      + '<p>读 = Read / Grep / 看图 / 检索；写 = Write / Edit；跑 = Bash / 子代理 / 其余工具；'
      + '问 = 我敲的每一轮。单位是动作次数，不是 token。</p>');
  const st = $('ixStat');
  if (st) st.textContent = '近 ' + nWin + ' 天';
}

/* 月份翻页：脚本在 body 末尾，DOM 已经在了，直接挂 */
$('mnPrev') && $('mnPrev').addEventListener('click', () => moonStep(-1));
$('mnNext') && $('mnNext').addEventListener('click', () => moonStep(1));

function renderFoot() {
  const root = S.root || '';
  const short = root ? (root.split('/').filter(Boolean).pop() || root) : '';
  const el = $('footPath');
  el.textContent = short ? '数据根 ' + short : '';
  el.title = root;
  const sr = $('setRoot');
  if (sr) { sr.textContent = root || '—'; sr.title = root; }
}

/* ---- 保存（debounce 800ms；整份覆盖，服务端原子落盘） ---- */
function scheduleSave() {
  dirty = true;
  $('diarySaved').textContent = '保存中…';
  clearTimeout(saveTimer);
  saveTimer = setTimeout(saveNow, 800);
}
async function saveNow() {
  try {
    const r = await api('/api/notes', {
      method: 'POST',
      body: JSON.stringify({ todos: N.todos, events: N.events, memo: N.memo, diary: N.diary })
    });
    if (r.ok === false) throw new Error(r.error || '保存被拒');
    dirty = false;
    notesStamp = r.updated_at || notesStamp;
    $('diarySaved').textContent = '已保存';
    setTimeout(() => { if (!dirty) $('diarySaved').textContent = ''; }, 1500);
  } catch (e) {
    // 存不上就 5 秒后自己再试一次：dirty 一直挂着的话，以前整页会自动刷新停摆，
    // 关页面还会弹「未保存」—— 但人根本没在打字，只是刚才那一下就失败了。
    $('diarySaved').textContent = '保存失败';
    toast('保存失败：' + e.message);
    clearTimeout(saveRetry);
    saveRetry = setTimeout(() => { if (dirty) saveNow(); }, 5000);
  }
}

function uid() {
  return Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
}

/* 首次打开是空页面最容易让人以为「不好用」，所以先放几条能直接上手的示例。
   全部带 demo 标记，卡片头上有个「清空示例」一键删干净。 */
function seedIfEmpty() {
  const hasAny = (N.todos || []).length || (N.events || []).length
    || (N.memo || []).length || Object.keys(N.diary || {}).length;
  if (hasAny) return;
  const td = TODAY();
  const yd = ymd(new Date(Date.now() - 86400000));
  const ym = ymd(new Date(Date.now() + 86400000));
  N.todos = [
    { id: uid(), text: '把收件箱里今天的截图归到对应项目', done: false, due: td, demo: true },
    { id: uid(), text: '点开看图，确认实况图（LIVE）能播', done: false, due: td, demo: true },
    { id: uid(), text: '清掉上周没读完的那篇长文', done: false, due: yd, demo: true }
  ];
  N.events = [
    { id: uid(), title: '取快递', date: td, time: '18:30', place: '菜鸟驿站', done: false, demo: true },
    { id: uid(), title: '牙医复查', date: ym, time: '10:00', place: '口腔医院', done: false, demo: true }
  ];
  N.memo = [{ id: uid(), text: '待办/行程/日记/备忘都在数据根的 09-个人工作台/，json 和 markdown 各一份', at: td, demo: true }];
  N.diary[td] = '第一天用工作台：上午收了几条链接，下午整理收件箱。';
  scheduleSave();
}

/* ---- 交互绑定（全部在 DOM 就绪后执行） ---- */
$('btnRefresh').addEventListener('click', () => loadAll(true));

$('todoDemoClear').addEventListener('click', () => {
  N.todos = N.todos.filter(t => !t.demo);
  N.events = N.events.filter(x => !x.demo);
  N.memo = N.memo.filter(m => !m.demo);
  refresh(); renderDiaryMeta(); scheduleSave();
  toast('示例已清空');
});

$('todoAdd').addEventListener('click', addTodo);
$('todoInput').addEventListener('keydown', e => { if (e.key === 'Enter') addTodo(); });
function addTodo() {
  const el = $('todoInput');
  const v = el.value.trim();
  if (!v) return;
  N.todos.push({ id: uid(), text: v, done: false, due: TODAY(), created: new Date().toISOString() });
  el.value = '';
  renderTodo(); renderUrgent(); scheduleSave();
}

$('todoList').addEventListener('click', e => {
  const btn = e.target.closest('button[data-act]');
  if (!btn) return;
  const row = btn.closest('.todo');
  const t = N.todos.find(x => x.id === row.dataset.id);
  if (!t) return;
  if (btn.dataset.act === 'toggle') t.done = !t.done;
  else N.todos = N.todos.filter(x => x.id !== t.id);
  renderTodo(); renderUrgent(); scheduleSave();
});

