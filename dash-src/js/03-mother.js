/* ================= 母任务（2026-11-25）=================
   用户点名的第五张卡，紧挨着 Agent 监控那张。数据源跟「任务清单」那一档完全一样
   （/api/tasks），只是换一个口径：那边一行一条**会话**；这边先按 WorkBuddy 的
   **空间**归并成母任务，点开是它名下那十几条会话（子任务），再点开是那条会话里
   说过的话。

   为什么空间就是母任务：会话表里只有 space_id 这一层归属（cwd 永远是
   ~/.workbuddy/projects/<slug>，`_session_index` 里那条注释写着），空间名就是
   侧栏那个分组名。用户 18:20 说得很清楚：「个人中台分组下面有 ui调整 / 虫巢思维
   等 10 几个子任务，个人中台分组就是母任务」。没有 space 的老会话归「未归属」，
   别家的（TRAE）再带个 ·TRAE 后缀，免得两个桶混在一起。

   六个视角共用一份数据，切视角只重画、不重新拉接口（拉一次 /api/tasks?range=
   要扫会话库，切个 tab 就重扫一遍是白花的）。 */
const TSK = { at: 0, data: null, err: '', loading: false, loadingAt: 0,
  view: 'list', range: '30d', open: new Set(), kid: new Set(), rank: 'mom', cst: 'mom' };
const TSK_RANGES = [['7d', '7 天'], ['30d', '30 天'], ['all', '全部']];
const TSK_VIEWS = { list: '列表', gantt: '甘特', rank: '消耗', heat: '热图',
  cost: '成本', eff: '效率' };
try {
  const v = localStorage.getItem('dash_tskv');
  if (v && TSK_VIEWS[v]) TSK.view = v;
  const r = localStorage.getItem('dash_tskr');
  if (r && TSK_RANGES.some(x => x[0] === r)) TSK.range = r;
} catch (e) { /* 隐身模式：用默认值就行 */ }

/* 序号：切范围时上一次请求可能还在路上。以前用「单飞锁」挡重复请求，结果连点
   7 天 → 全部 时第二次直接被锁吃掉，页面上停在上一档的数（2026-11-25 实测：
   两档都显示 131 条）。现在谁后发谁算数，回来的旧结果直接丢。 */
let tskSeq = 0;
async function loadTSK(force) {
  if (!force && TSK.at && Date.now() - TSK.at < 30000) return;
  const id = ++tskSeq;
  const range = TSK.range;
  TSK.loading = true;
  TSK.loadingAt = Date.now();
  let data = null, err = '';
  try {
    data = await api('/api/tasks?range=' + range, { timeout: 25000 });
    if (data && data.ok === false) throw new Error(data.error || '接口报错');
  } catch (e) {
    err = /fetch|Network|load failed|超时/i.test(e.message)
      ? '读不到任务清单：' + e.message : e.message;
  }
  if (id !== tskSeq) return;          // 已经有更新的一次在跑：这份结果作废
  TSK.data = err ? null : data;
  TSK.err = err;
  TSK.at = Date.now();
  TSK.loading = false;
  renderTSK();
}

function tskToday() {
  const d = new Date(), p = x => String(x).padStart(2, '0');
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
}

/* 母任务：把同空间的会话并一桶。
   所有数字都**只算这个窗口**：切到 7 天就该看到 7 天的量。以前直接拿任务对象上的
   `tok` / `asks`（那是这条会话一辈子的累计），换档时数字纹丝不动，看着像没生效
   （2026-11-25 实测 7 天和 30 天都是 8.37B）。所以这里先按 win 把每天的量筛一遍，
   再把筛出来的 wtok / wasks / wdays 挂到任务副本上，视图只认这三个字段。 */
function tskMothers(win) {
  const groups = (TSK.data && TSK.data.groups) || [];
  const inWin = d => (!win || !d) ? true : (d >= win.from && d <= win.to);
  const map = new Map();
  groups.forEach(g => (g.tasks || []).forEach(t => {
    const td = t.tok_day || {};
    const days = ((t.span && t.span.days) || []).filter(x => x && x.d && inWin(x.d));
    let wtok = 0;
    const wday = new Set();
    Object.keys(td).forEach(d => {
      const v = Number(td[d]) || 0;
      if (!v || !inWin(d)) return;
      wtok += v;
      wday.add(d);
    });
    days.forEach(x => wday.add(x.d));
    const wasks = days.length
      ? days.reduce((a, x) => a + (Number(x.a) || 1), 0)
      : (wtok ? (Number(t.asks) || 0) : 0);
    if (!wtok && !wday.size) return;         // 这个窗口里没动过：不占一行
    const sp0 = String(t.space || '').trim();
    const name = sp0 || ('未归属' + (g.agent === 'WorkBuddy' ? '' : ' · ' + g.agent));
    let m = map.get(name);
    if (!m) {
      m = { name: name, agent: g.agent, subs: [], tok: 0, tin: 0, tout: 0, cached: 0,
        asks: 0, working: 0, done: 0, tokDay: {}, act: {}, from: '', to: '', last: '' };
      map.set(name, m);
    }
    const cp = Object.assign({}, t, { wtok: wtok, wasks: wasks, wdays: wday.size,
      wtin: 0, wtout: 0 });
    m.subs.push(cp);
    m.tok += wtok;
    m.asks += wasks;
    if (t.state === 'working') m.working += 1;
    else if (t.state) m.done += 1;
    Object.keys(td).forEach(d => {
      const v = Number(td[d]) || 0;
      if (!v || !inWin(d)) return;
      m.tokDay[d] = (m.tokDay[d] || 0) + v;
    });
    days.forEach(x => { m.act[x.d] = (m.act[x.d] || 0) + (Number(x.a) || 1); });
  }));
  const out = [];
  map.forEach(m => {
    // 去重：同一天可能两边都有（有活动、也有 token 账），concat 会把天数数两遍
    const ds = Array.from(new Set(Object.keys(m.act).concat(Object.keys(m.tokDay))
      .filter(Boolean))).sort();
    m.days = ds;
    m.nDays = ds.length;
    m.from = ds[0] || '';
    m.to = ds[ds.length - 1] || '';
    m.subs.sort((a, b) => (b.wtok || 0) - (a.wtok || 0)
      || String(a.name).localeCompare(String(b.name)));
    out.push(m);
  });
  out.sort((a, b) => (b.tok - a.tok) || (b.nDays - a.nDays)
    || String(a.name).localeCompare(String(b.name)));
  return out;
}

/* 窗口：7 天 / 30 天取日历天；「全部」取数据里最早的活跃日（最多回看 120 天，
   再长一根柱子不到 2px，画出来只是噪音） */
function tskWin0() {
  const today = tskToday();
  if (TSK.range === '7d') return { from: ymdAdd(today, -6), to: today };
  if (TSK.range === '30d') return { from: ymdAdd(today, -29), to: today };
  let from = today;
  ((TSK.data && TSK.data.groups) || []).forEach(g => (g.tasks || []).forEach(t => {
    const td = t.tok_day || {};
    Object.keys(td).forEach(d => {
      if ((Number(td[d]) || 0) > 0 && d < from) from = d;
    });
    ((t.span && t.span.days) || []).forEach(x => {
      if (x && x.d && x.d < from) from = x.d;
    });
  }));
  if (ymdOffset(today, from) > 119) from = ymdAdd(today, -119);
  return { from: from, to: today };
}

function tskTok(v) { return Number(v) > 0 ? hwTokN(v) : '—'; }
/* 一格的颜色档：按这一屏所有「有量的格子」的四分位分 4 档 ——
   固定阈值在这儿没用（不同的人 token 差三个数量级） */
function tskQuart(vals) {
  const s = vals.filter(v => v > 0).sort((a, b) => a - b);
  if (!s.length) return [1, 2, 3];
  const q = p => s[Math.min(s.length - 1, Math.floor(s.length * p))];
  return [q(0.25), q(0.55), q(0.82)];
}

function renderTSK() {
  const box = $('tskBody'), stat = $('tskStat'), hint = $('tskHint');
  if (!box) return;
  // 视角 / 范围芯片（静态 HTML 里只放了列表那几颗，范围是这儿画的）
  const rng = $('tskRng');
  if (rng && !rng.dataset.painted) {
    rng.innerHTML = TSK_RANGES.map(r =>
      '<button type="button" class="hw-rg' + (r[0] === TSK.range ? ' on' : '') + '"'
      + ' data-tskr="' + r[0] + '" aria-pressed="' + (r[0] === TSK.range) + '">'
      + r[1] + '</button>').join('');
    rng.dataset.painted = '1';
  }
  const vb = $('tskView');
  if (vb) [].forEach.call(vb.querySelectorAll('[data-tskv]'), x => {
    const on = x.getAttribute('data-tskv') === TSK.view;
    x.classList.toggle('on', on);
    x.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
  if (TSK.loading && !TSK.data) {
    setHTML(box, '<div class="hr-empty"><span>正在读会话库…</span></div>');
    if (stat) stat.textContent = '—';
    return;
  }
  if (TSK.err && !TSK.data) {
    setHTML(box, '<div class="hr-empty"><span>' + esc(TSK.err) + '</span></div>');
    if (stat) stat.textContent = '—';
    return;
  }
  const win = tskWin0();
  const ms = tskMothers(win);
  if (!ms.length) {
    setHTML(box, '<div class="hr-empty"><span>这个范围里还没有任务</span></div>');
    if (stat) stat.textContent = '—';
    return;
  }
  const nSub = ms.reduce((a, m) => a + m.subs.length, 0);
  const tokAll = ms.reduce((a, m) => a + m.tok, 0);
  if (stat) {
    stat.textContent = ms.length + ' 个母任务 · ' + nSub + ' 个子任务'
      + (tokAll ? ' · ' + hwTokN(tokAll) : '');
  }
  let html = '', h = '';
  if (TSK.view === 'list') { const r = tskList(ms); html = r[0]; h = r[1]; }
  else if (TSK.view === 'gantt') { const r = tskGantt(ms, win); html = r[0]; h = r[1]; }
  else if (TSK.view === 'rank') { const r = tskRank(ms); html = r[0]; h = r[1]; }
  else if (TSK.view === 'heat') { const r = tskHeat(ms, win); html = r[0]; h = r[1]; }
  else if (TSK.view === 'cost') { const r = tskCost(ms); html = r[0]; h = r[1]; }
  else { const r = tskEff(ms); html = r[0]; h = r[1]; }
  // 整页 60 秒刷新一次会把 body 重画：不接住滚动位置的话，正滚到一半就被弹回顶部
  const sc = box.scrollTop;
  setHTML(box, html);
  box.scrollTop = sc;
  if (hint) hint.textContent = h || '';
}

/* ---- 1. 列表：母任务 → 子任务 → 说过的话 ---- */
function tskList(ms) {
  const max = Math.max.apply(null, ms.map(m => m.tok).concat([1]));
  let h = '<div class="tsk-tb"><div class="tsk-hd"><span></span><span>母任务 / 子任务</span>'
    + '<span>子任务</span><span>跨天</span><span>轮数</span><span>token</span>'
    + '<span>占比</span></div>';
  ms.forEach(m => {
    const open = TSK.open.has(m.name);
    const tok = m.tok;
    h += '<div class="tsk-r tsk-m' + (open ? ' on' : '') + '" data-tskm="' + esc(m.name) + '">'
      + '<span class="tsk-cv' + (m.subs.length ? '' : ' off') + '">▶</span>'
      + '<span class="tsk-nm"><i class="tsk-dot' + (m.working ? ' w' : '') + '"'
      + (m.working ? ' title="还有 ' + m.working + ' 条在办"' : '') + '></i>'
      + esc(m.name) + (m.agent === 'WorkBuddy' ? '' : '<em>' + esc(m.agent) + '</em>')
      + (m.working ? '<em>在办 ' + m.working + '</em>' : '') + '</span>'
      + '<span class="tsk-n">' + m.subs.length + '</span>'
      + '<span class="tsk-n">' + (m.nDays || 0) + ' 天</span>'
      + '<span class="tsk-n">' + hrN(m.asks) + '</span>'
      + '<span class="tsk-t">' + esc(tskTok(tok)) + '</span>'
      + '<span class="tsk-bw"><i style="width:' + (tok / max * 100).toFixed(1) + '%"></i></span>'
      + '</div>';
    if (!open) return;
    m.subs.forEach(t => {
      const key = m.name + '\u0001' + (t.name || '');
      const kopen = TSK.kid.has(key);
      const kids = t.children || [];
      const tt = Number(t.wtok) || 0;
      h += '<div class="tsk-r tsk-s" data-tsks="' + esc(key) + '"'
        + (kids.length ? '' : ' title="这条没有对话正文（TRAE 对话库加密 / 云端会话）"') + '>'
        + '<span class="tsk-cv' + (kids.length ? '' : ' off') + '"'
        + (kopen ? ' style="transform:rotate(90deg)"' : '') + '>▶</span>'
        + '<span class="tsk-nm" title="' + esc(t.name || '') + '">' + esc(t.name || '—') + '</span>'
        + '<span class="tsk-n"></span>'
        + '<span class="tsk-n">' + ((t.wdays || 0) || '') + '</span>'
        + '<span class="tsk-n">' + hrN(t.wasks || 0) + '</span>'
        + '<span class="tsk-t" title="输入 ' + hwTokN(t.tok_in || 0) + ' / 输出 '
        + hwTokN(t.tok_out || 0) + ' / 缓存命中 ' + hwTokN(t.tok_cached || 0) + '">'
        + esc(tskTok(tt)) + '</span>'
        + '<span class="tsk-bw"><i style="width:'
        + (max ? (tt / max * 100).toFixed(1) : 0) + '%"></i></span></div>';
      if (!kopen) return;
      const shown = kids.slice(-8);
      h += shown.length
        ? shown.map(k => '<div class="tsk-k"><span class="at">' + esc(k.at || '') + '</span>'
          + '<span class="tx">' + esc(k.text || '') + '</span></div>').join('')
        : '<div class="tsk-k"><span class="tx">这条的对话没留下来（每条只留最近 14 段）</span></div>';
    });
  });
  h += '</div>';
  return [h, '点母任务看子任务 · 点子任务看它里面说过的话'];
}

/* ---- 2. 甘特：母任务一根汇总条，展开后子任务各一根 ---- */
function tskGantt(ms, win) {
  const today = tskToday();
  const N = ymdOffset(win.to, win.from) + 1;
  if (N < 1) return ['<div class="hr-empty"><span>这个范围里没有活着的日子</span></div>', ''];
  const inWin = ms.filter(m => {
    if (m.to < win.from) return false;
    if (m.tok > 0) return true;
    // 没 token 账的（TRAE 那种）：窗口里得有动过的日子才画，否则一排空行只是噪音
    return Object.keys(m.act).some(d => d >= win.from);
  });
  if (!inWin.length) {
    return ['<div class="hr-empty"><span>这个范围里没有活动</span></div>', ''];
  }
  const all = [];
  inWin.forEach(m => {
    Object.keys(m.tokDay).forEach(d => { if (d >= win.from) all.push(m.tokDay[d]); });
  });
  const [q1, q2, q3] = tskQuart(all);
  const lv = v => (v >= q3 ? ' a3' : v >= q2 ? ' a2' : v >= q1 ? ' a1' : '');
  const cols = 'display:grid;grid-template-columns:repeat(' + N + ',minmax(4px,1fr))';
  // 轴刻度：跟任务清单那张同一个规矩（格太窄塞不下字，用绝对定位）
  const step = N <= 16 ? 1 : N <= 40 ? 5 : 10;
  let ticks = '';
  for (let i = 0; i < N; i += step) {
    const d = ymdAdd(win.from, i);
    if (!i && N > 16) continue;
    const pct = N === 1 ? 0 : (i / N) * 100;
    ticks += '<span style="left:' + pct.toFixed(3) + '%;transform:translateX('
      + (pct > 88 ? '-100%' : '-8%') + ');' + (d.slice(8) === '01'
        ? 'color:var(--tx2);font-weight:600' : '') + '">'
      + d.slice(5).replace('-', '/') + '</span>';
  }
  let body = '';
  inWin.forEach(m => {
    const open = TSK.open.has(m.name);
    const cells = [];
    for (let i = 0; i < N; i++) {
      const d = ymdAdd(win.from, i);
      const v = m.tokDay[d] || 0;
      const act = m.act[d] || 0;
      let cls = 'gt-cell';
      const filled = v > 0 || act;
      if (v > 0) cls += ' d' + lv(v);
      else if (act) cls += ' f';            // 动过但没 token 账：画斜纹，不冒充精确
      // 甘特不标「今天」：这一屏最后一天就是今天（轴上也写着），给每条都套一圈
      // 描边反而在空日子上留一堆白框 —— 实测像缺数据。热图那边才需要这个标记。
      cells.push('<i class="' + cls + '"></i>');
    }
    body += '<div class="gt-row tsk-gm' + (open ? ' on' : '') + '" data-tskm="'
      + esc(m.name) + '" title="' + esc(m.name + '\n' + (m.from || '—') + ' → '
        + (m.to || '—') + ' · ' + m.nDays + ' 天有记录 · ' + m.subs.length + ' 个子任务') + '">'
      + '<span class="gt-name">' + esc(m.name) + '</span>'
      + '<span class="gt-tok' + (m.tok >= 1e8 ? ' b' : '') + '">' + esc(tskTok(m.tok)) + '</span>'
      + '<span class="gt-track" style="' + cols + '">' + cells.join('') + '</span></div>';
    if (!open) return;
    m.subs.forEach(t => {
      const td = t.tok_day || {};
      const sp = t.span || {};
      const cnt = {};
      ((sp.days) || []).forEach(x => { if (x && x.d) cnt[x.d] = Number(x.a) || 1; });
      const cs = [];
      for (let i = 0; i < N; i++) {
        const d = ymdAdd(win.from, i);
        const v = Number(td[d]) || 0;
        let cls = 'gt-cell';
        if (v > 0) cls += ' d' + lv(v);
        else if (cnt[d]) cls += ' f';
        cs.push('<i class="' + cls + '"></i>');
      }
      body += '<div class="gt-row tsk-gs' + (TSK.kid.has(m.name + '\u0001' + (t.name || ''))
        ? ' on' : '') + '" data-tsks="' + esc(m.name + '\u0001' + (t.name || '')) + '" title="'
        + esc((t.name || '') + '\n' + (sp.from || '—') + ' → ' + (sp.to || '—')
          + (t.wdays ? ' · 这个范围 ' + t.wdays + ' 天' : '')
          + '\n这个范围 ' + hwTokN(t.wtok || 0) + ' token')
        + '"><span class="gt-name">' + esc(t.name || '—') + '</span>'
        + '<span class="gt-tok">' + esc(tskTok(t.wtok)) + '</span>'
        + '<span class="gt-track" style="' + cols + '">' + cs.join('') + '</span></div>';
    });
  });
  const h = '<div class="gt"><div class="gt-axis"><span class="lab">'
    + esc(win.from.slice(5)) + ' → ' + esc(win.to.slice(5)) + ' · ' + N + ' 天</span>'
    + '<span class="gt-th">合计</span>'
    + '<span class="gt-ticks" style="padding-right:0">' + ticks + '</span></div>'
    + body + '</div>';
  return [h, '色深 = 当天烧的 token · 斜纹 = 动过但没 token 账 · 点母任务展开子任务'];
}

/* ---- 3. 消耗：一条一条横比（母任务 / 子任务两档） ---- */
function tskRank(ms) {
  const bySub = TSK.rank === 'sub';
  const rows = [];
  if (bySub) {
    ms.forEach(m => m.subs.forEach(t => rows.push({
      name: t.name || '—', mom: m.name, tok: Number(t.wtok) || 0,
      asks: Number(t.wasks) || 0, days: Number(t.wdays) || 0 })));
  } else {
    ms.forEach(m => rows.push({ name: m.name, mom: '', tok: m.tok, asks: m.asks,
      days: m.nDays, subs: m.subs.length }));
  }
  rows.sort((a, b) => b.tok - a.tok);
  const max = Math.max.apply(null, rows.map(r => r.tok).concat([1]));
  const list = rows.slice(0, 14);
  let h = '<div class="tsk-sec">按 token 总量'
    + '<span class="tsk-sw"><button type="button" data-tskrk="mom" class="'
    + (bySub ? '' : 'on') + '">母任务</button><button type="button" data-tskrk="sub" class="'
    + (bySub ? 'on' : '') + '">子任务</button></span></div><div class="tsk-rk">';
  list.forEach(r => {
    h += '<div class="tsk-rk-r" title="' + esc(r.name + (r.mom ? '\n归属：' + r.mom : '')
      + '\n' + hrN(r.asks) + ' 轮 · ' + r.days + ' 天 · ' + hwTokN(r.tok) + ' token') + '">'
      + '<span class="tsk-rk-nm"><b>' + esc(r.name) + '</b>'
      + '<i>' + esc((r.mom ? r.mom + ' · ' : '') + hrN(r.asks) + ' 轮 · ' + r.days
        + ' 天') + '</i></span>'
      + '<span class="tsk-rk-v">' + esc(tskTok(r.tok)) + '</span>'
      + '<span class="tsk-rk-bb" style="grid-column:1/-1;margin-top:2px"><i style="width:'
      + (r.tok / max * 100).toFixed(1) + '%"></i></span></div>';
  });
  h += '</div>';
  if (rows.length > list.length) {
    h += '<div class="tsk-sec" style="justify-content:center">还有 ' + (rows.length - list.length)
      + ' 条没画（按量排在后头）</div>';
  }
  return [h, (bySub ? '子任务' : '母任务') + ' ' + rows.length + ' 条 · 合计 '
    + hwTokN(rows.reduce((a, r) => a + r.tok, 0)) + ' token'];
}

/* ---- 4. 热图：母任务 × 天，色深 = 当天 token ---- */
function tskHeat(ms, win) {
  const today = tskToday();
  const N = ymdOffset(win.to, win.from) + 1;
  const rows = ms.filter(m => m.tok > 0 || m.nDays);
  if (!rows.length || N < 1) return ['<div class="hr-empty"><span>这个范围里没有活动</span></div>', ''];
  const vals = [];
  rows.forEach(m => Object.keys(m.tokDay).forEach(d => vals.push(m.tokDay[d])));
  const [q1, q2, q3] = tskQuart(vals);
  const lv = v => (v >= q3 ? 'd4' : v >= q2 ? 'd3' : v >= q1 ? 'd2' : 'd1');
  const cols = 'grid-template-columns:repeat(' + N + ',minmax(3px,1fr))';
  let h = '<div class="tsk-hm">';
  rows.slice(0, 9).forEach(m => {
    let cs = '';
    for (let i = 0; i < N; i++) {
      const d = ymdAdd(win.from, i);
      const v = m.tokDay[d] || 0;
      const act = m.act[d] || 0;
      // 空格子不描「今天」的框：那会变成一个白方块，比没数据还显眼
      cs += '<i class="' + (v > 0 ? lv(v) : act ? 'd1' : '')
        + ((v || act) && d === today ? ' now' : '')
        + '" title="' + esc(m.name + ' · ' + d + (v ? '\n' + hwTokN(v) + ' token'
          : act ? '\n动过 ' + act + ' 轮（没 token 账）' : '')) + '"></i>';
    }
    h += '<div class="tsk-hm-r"><span class="tsk-hm-nm">' + esc(m.name) + '</span>'
      + '<span class="tsk-hm-cs" style="' + cols + '">' + cs + '</span>'
      + '<span class="tsk-hm-v">' + esc(tskTok(m.tok)) + '</span></div>';
  });
  h += '<div class="tsk-hm-x"><span></span><span class="mid"><span style="position:absolute;'
    + 'left:0">' + esc(win.from.slice(5)) + '</span><span style="position:absolute;right:0">'
    + esc(win.to.slice(5)) + '</span></span><span></span></div></div>';
  if (rows.length > 9) {
    h += '<div class="tsk-sec">还有 ' + (rows.length - 9) + ' 个母任务（token 少，没画）</div>';
  }
  return [h, '一格 = 一天 · 颜色越深当天烧得越多 · 右框 = 今天'];
}

/* ---- 5. 成本：token 折成 ¥（按本窗口混合单价）+ 僵尸任务 ---- */
function tskCost(ms) {
  const money = (HR.data || {}).money || {};
  let cost = 0, tok = 0;
  (money.rows || []).forEach(r => {
    if (r && r.cost != null) { cost += Number(r.cost) || 0; tok += Number(r.total) || 0; }
  });
  const rate = tok > 0 ? cost / tok : 0;      // ¥ / token
  const cur = money.currency || '¥';
  const bySub = TSK.cst === 'sub';
  const rows = [];
  if (bySub) {
    ms.forEach(m => m.subs.forEach(t => rows.push({ name: t.name || '—', mom: m.name,
      tok: Number(t.wtok) || 0, asks: Number(t.wasks) || 0, last: t.span && t.span.to })));
  } else {
    ms.forEach(m => rows.push({ name: m.name, mom: '', tok: m.tok, asks: m.asks,
      last: m.to, subs: m.subs.length }));
  }
  rows.sort((a, b) => b.tok - a.tok);
  const today = tskToday();
  // 僵尸：在办（state=working）但 7 天没动 —— 这是「忘了收尾」，不是「还在做」
  const zombies = [];
  ms.forEach(m => m.subs.forEach(t => {
    if (t.state !== 'working') return;
    const last = (t.span && t.span.to) || '';
    if (last && ymdOffset(today, last) >= 7) {
      zombies.push({ name: t.name || '—', mom: m.name, days: ymdOffset(today, last),
        tok: Number(t.wtok) || 0 });
    }
  }));
  const money1 = v => cur + (v >= 100 ? Math.round(v) : v >= 1 ? v.toFixed(1) : v.toFixed(2));
  let h = '<div class="tsk-sec">按 token 折' + (rate ? '（混合单价 ' + cur
    + (rate * 1e6).toFixed(2) + ' / 百万 token）' : '（没价表，只有 token）')
    + '<span class="tsk-sw"><button type="button" data-tskcst="mom" class="'
    + (bySub ? '' : 'on') + '">母任务</button><button type="button" data-tskcst="sub" class="'
    + (bySub ? 'on' : '') + '">子任务</button></span></div>';
  h += '<div class="tsk-rows">';
  const maxC = rows.length ? rows[0].tok : 1;     // 已按量排过序
  rows.slice(0, 10).forEach(r => {
    h += '<div class="tsk-row2" title="' + esc(r.name + '\n' + hwTokN(r.tok) + ' token · '
      + hrN(r.asks) + ' 轮') + '"><i class="fill" style="width:'
      + (r.tok / Math.max(1, maxC) * 100).toFixed(1) + '%"></i>'
      + '<span class="nm">' + esc(r.name) + '</span>'
      + '<span>' + esc(rate && r.tok ? money1(r.tok * rate) : '—') + '</span>'
      + '<span>' + esc(tskTok(r.tok)) + '</span>'
      + '<span>' + esc(hrN(r.asks) + ' 轮') + '</span></div>';
  });
  h += '</div>';
  h += '<div class="tsk-sec">在办但 7 天没动 <i>' + (zombies.length || '没有') + '</i></div>';
  if (zombies.length) {
    h += '<div class="tsk-rows">';
    zombies.sort((a, b) => b.days - a.days).slice(0, 6).forEach(z => {
      h += '<div class="tsk-row2" title="' + esc(z.name + '\n归属 ' + z.mom) + '">'
        + '<span class="nm">' + esc(z.name) + '<em>' + esc(z.mom) + '</em></span>'
        + '<span>' + esc(z.days + ' 天没动') + '</span>'
        + '<span>' + esc(tskTok(z.tok)) + '</span><span></span></div>';
    });
    h += '</div>';
  }
  return [h, rate ? ('单价取自计费卡 · ' + cur + (rate * 1e6).toFixed(2) + '/M token')
    : '没配价表，只显示 token'];
}

/* ---- 6. 效率：每条多少 token / 每天多少 token ---- */
function tskEff(ms) {
  const rows = ms.filter(m => m.tok > 0).map(m => ({
    name: m.name, tok: m.tok, asks: m.asks || 0, days: m.nDays || 1,
    perAsk: m.asks ? m.tok / m.asks : 0, perDay: m.tok / Math.max(1, m.nDays || 1),
    subs: m.subs.length,
  }));
  if (!rows.length) return ['<div class="hr-empty"><span>还没有 token 账</span></div>', ''];
  const maxA = Math.max.apply(null, rows.map(r => r.perAsk).concat([1]));
  const maxD = Math.max.apply(null, rows.map(r => r.perDay).concat([1]));
  rows.sort((a, b) => b.perAsk - a.perAsk);
  let h = '<div class="tsk-rows"><div class="tsk-row2" style="color:var(--tx3);font-size:9px">'
    + '<span class="nm">母任务</span><span>每条 token</span><span>每天 token</span>'
    + '<span>活跃天</span></div>';
  rows.slice(0, 9).forEach(r => {
    h += '<div class="tsk-row2" title="' + esc(r.name + '\n每条 ' + hwTokN(r.perAsk)
      + ' token（' + hrN(r.asks) + ' 轮）\n每天 ' + hwTokN(r.perDay)
      + ' token（' + r.days + ' 天）\n' + r.subs + ' 个子任务') + '">'
      + '<span class="nm">' + esc(r.name) + '</span>'
      + '<span>' + esc(hwTokN(r.perAsk)) + '</span>'
      + '<span>' + esc(hwTokN(r.perDay)) + '</span>'
      + '<span>' + esc(r.days + ' 天') + '</span></div>';
  });
  h += '</div>';
  // 早就画过一版「两条迷你条」，问题是两条各自归一 —— 左边的条跟右边的条
  // 长度没有可比性，看图的人却一定会去比。表格里两个数已经并排写着了，
  // 这里只补一句「谁最贵」，不再画第二条轴。
  const top = rows[0];
  h += '<div class="tsk-sec">最贵的一条：' + esc(top.name) + ' <i>每条 '
    + esc(hwTokN(top.perAsk)) + ' token · 共 ' + esc(hrN(top.asks)) + ' 轮</i></div>';
  return [h, '每条 = token ÷ 轮数 · 每天 = token ÷ 活跃天（同一个母任务两种节奏）'];
}

/* 交互：视角 / 范围 / 展开折叠 / 母↔子切换，全挂 document（卡片会被页面视图搬走） */
document.addEventListener('click', e => {
  const t = e.target;
  if (!t || !t.closest) return;
  const v = t.closest('[data-tskv]');
  if (v) {
    const k = v.getAttribute('data-tskv');
    if (TSK_VIEWS[k]) {
      TSK.view = k;
      try { localStorage.setItem('dash_tskv', k); } catch (e2) { }
      renderTSK();
    }
    return;
  }
  const r = t.closest('[data-tskr]');
  if (r) {
    const k = r.getAttribute('data-tskr');
    if (k !== TSK.range) {
      TSK.range = k;
      try { localStorage.setItem('dash_tskr', k); } catch (e2) { }
      const rng = $('tskRng');
      if (rng) {
        delete rng.dataset.painted;
        [].forEach.call(rng.querySelectorAll('[data-tskr]'), x => {
          const on = x.getAttribute('data-tskr') === k;
          x.classList.toggle('on', on);
          x.setAttribute('aria-pressed', on ? 'true' : 'false');
        });
        rng.dataset.painted = '1';
      }
      TSK.at = 0;              // 换范围必须重新拉：range 是后端的参数
      loadTSK(true);
    }
    return;
  }
  const rk = t.closest('[data-tskrk]');
  if (rk) { TSK.rank = rk.getAttribute('data-tskrk') === 'sub' ? 'sub' : 'mom'; renderTSK(); return; }
  const cs = t.closest('[data-tskcst]');
  if (cs) { TSK.cst = cs.getAttribute('data-tskcst') === 'sub' ? 'sub' : 'mom'; renderTSK(); return; }
  const sub = t.closest('[data-tsks]');
  if (sub) {
    const k = sub.getAttribute('data-tsks');
    if (TSK.kid.has(k)) TSK.kid.delete(k); else TSK.kid.add(k);
    renderTSK();
    return;
  }
  const m = t.closest('[data-tskm]');
  if (m) {
    const k = m.getAttribute('data-tskm');
    if (TSK.open.has(k)) TSK.open.delete(k); else TSK.open.add(k);
    renderTSK();
  }
});
document.addEventListener('click', e => {
  const b = e.target.closest('.whost [data-agent]');
  if (!b) return;
  ATK.agent = b.dataset.agent;
  ATK.expanded = false;
  ATK.open.clear();
  renderTasks();
});$('atkList').addEventListener('click', e => {
  const row = e.target.closest('[data-atk]');
  if (!row) return;
  const key = row.dataset.atk;
  if (ATK.open.has(key)) ATK.open.delete(key); else ATK.open.add(key);
  renderTasks();
});
$('atkMore').addEventListener('click', () => { ATK.expanded = !ATK.expanded; renderTasks(); });
// 数据源：这台机器上找到了哪些 agent 的目录。别人电脑上装完先看这里。
$('atkSrc') && $('atkSrc').addEventListener('click', async () => {
  const box = $('atkSrcBox');
  if (!box.hidden) { box.hidden = true; return; }
  box.hidden = false;
  box.innerHTML = '<div class="atk-srcrow"><span></span><span class="p">正在查…</span><span></span></div>';
  let d;
  try { d = await api('/api/sources'); } catch (e) { d = null; }
  if (!d || d.ok === false) {
    box.innerHTML = '<div class="atk-srcrow"><span></span><span>读不到数据源清单</span><span></span></div>';
    return;
  }
  box.innerHTML = (d.items || []).map(x =>
    '<div class="atk-srcrow' + (x.found ? '' : ' off') + '"><span>' + (x.found ? '✓' : '·') + '</span>'
    + '<span><b>' + esc(x.name) + '</b> <span class="p">' + esc(x.path) + '</span></span>'
    + '<span class="n">' + (x.found ? (x.count ? x.count + ' 条' : '在') : (x.hint || '没找到'))
    + '</span></div>').join('')
    + '<div class="atk-srcrow off"><span></span><span class="p">数据根：' + esc(d.root)
    + '（' + esc(d.root_from || '') + '）</span><span class="n">' + (d.found || 0) + '/'
    + (d.items || []).length + ' 个源</span></div>';
});
// 列表 / 甘特：两种看法，同一份数据。切过去不重新请求。
$('atkSeg') && $('atkSeg').addEventListener('click', e => {
  const b = e.target.closest('[data-v]');
  if (!b || b.dataset.v === ATK.view) return;
  ATK.view = b.dataset.v;
  [].forEach.call($('atkSeg').querySelectorAll('button'),
    x => x.classList.toggle('on', x.dataset.v === ATK.view));
  renderTasks();
});
// 甘特的窗口（14 / 30 / 全部）和「点一行跳回清单展开」
$('atkGantt') && $('atkGantt').addEventListener('click', e => {
  const w = e.target.closest('[data-win]');
  if (w) { ATK.win = Number(w.dataset.win); renderTasks(); return; }
  const row = e.target.closest('[data-atk-name]');
  if (!row) return;
  // 点条 → 回清单，展开这条任务最后一天那一段（甘特只给「多久」，明细在清单）
  const name = row.dataset.atkName;
  const g = (ATK.data.groups || []).find(x => x.agent === ATK.agent);
  const t = g && (g.tasks || []).find(x => x.name === name);
  const ds = t ? atkDays(t) : [];
  const dk = ds.length ? ds[ds.length - 1] : '历史任务';
  ATK.open.clear();
  ATK.open.add(ATK.agent + '\u0001' + name + '\u0001' + dk);
  ATK.expanded = true;       // 那天可能在折叠后面，展开才看得见
  ATK.view = 'list';
  [].forEach.call($('atkSeg').querySelectorAll('button'),
    x => x.classList.toggle('on', x.dataset.v === 'list'));
  renderTasks();
});

