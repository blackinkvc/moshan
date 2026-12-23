/* ================= Agent 监控页：逐日 / 逐时的七张（2026-11-25）=================
   用户 11-25 00:04 列了一串指标（每日、分小时、活跃度格子、屏幕时间、token、
   提示词条数与字数、链接图片、每条 token、每条耗时），17:37 又定「都单独一张卡，
   不要合并」。所以这里是七张独立卡，一个指标一张，不并 tab。
   数据同一份 /api/workstat?days=180 —— 跟 /hostwork 详情页同一份聚合，
   一次拉、七张卡共用：各拉一遍会把同一个聚合算七次，还会几张卡对不上数。 */
const HS = { at: 0, data: null, err: '', loading: false, loadingAt: 0, lens: 'ai', painted: false };

async function loadHS(force) {
  // 单飞锁照样要看门狗：标签被挂起时请求可能永远不落地
  if (HS.loading) {
    if (Date.now() - (HS.loadingAt || 0) < 20000) return;
    HS.loading = false;
  }
  if (!force && HS.at && Date.now() - HS.at < 60000) {
    // 数据还在手里、但卡还没画过（刚从别的页切过来）：补画一次，别留空卡
    if (!HS.painted) renderHS();
    return;
  }
  HS.loading = true; HS.loadingAt = Date.now();
  try {
    // 同 loadHostRes：超时交给 api() 的 timeout，别再自己传 signal ——
    // api() 会覆盖它，那 9 秒从来没生效过（2026-11-26 修）。
    HS.data = await api('/api/workstat?days=180', { timeout: 9000 });
    if (!HS.data || HS.data.ok === false) {
      throw new Error((HS.data && HS.data.error) || '统计层返回失败');
    }
    HS.err = '';
  } catch (e) {
    HS.data = null;
    HS.err = /fetch|Network|load failed|HTTP 5/i.test(e.message) ? '口袋没响应' : e.message;
  }
  HS.at = Date.now();
  HS.loading = false;
  renderHS();
}

function hsSecs(v) { return Math.max(0, Number(v) || 0); }
/* 秒 → 「2 小时 13 分」：读数用，别让人自己换算 */
function hsHm(sec) {
  const m = Math.round(hsSecs(sec) / 60);
  if (m >= 60) return Math.floor(m / 60) + ' 小时 ' + (m % 60) + ' 分';
  return m + ' 分';
}
/* 秒 → 「5.2h」：柱子上那一行窄，用紧凑写法 */
function hsHM(sec) {
  const h = hsSecs(sec) / 3600;
  return h >= 1 ? h.toFixed(1) + 'h' : Math.round(h * 60) + 'm';
}
function hsWait(box) {
  box.innerHTML = HS.loading
    ? '<div class="hr-empty"><span>读取中…</span></div>'
    : '<div class="hr-empty"><span>' + esc(HS.err || '读取中…') + '</span></div>';
}
/* 没有数据就把话说在卡里，不要把卡留成空白（用户会以为是没做完） */
function hsNeed(box, statId) {
  if (HS.data) return true;
  hsWait(box);
  const s = statId && $(statId);
  if (s) s.textContent = '—';
  return false;
}

/* ---- 1. 活跃度：GitHub 那种一天一格 ---- */
function calCells() {
  const d = HS.data || {};
  const chars = {};
  (d.rows || []).forEach(r => { chars[r.d] = Number(r.chars) || 0; });
  return ((d.heat || {}).cells || []).map(c => ({
    d: c.d, has: Number(c.has) || 0,
    ai: hsSecs(c.ai), human: hsSecs(c.human),
    prompts: Number(c.prompts) || 0, chars: chars[c.d] || 0
  }));
}
function calVal(c) {
  if (HS.lens === 'human') return c.human;
  if (HS.lens === 'prompts') return c.prompts;
  if (HS.lens === 'chars') return c.chars;
  return c.ai;
}
function calTxt(v) {
  if (HS.lens === 'prompts') return v + ' 条';
  if (HS.lens === 'chars') return hrN(v) + ' 字';
  return hsHm(v);
}
function renderCal() {
  const box = $('calBody');
  if (!box) return;
  if (!hsNeed(box, 'calStat')) return;
  const cells = calCells();
  if (!cells.length) { hsWait(box); return; }
  const vals = cells.map(calVal);
  const max = Math.max.apply(null, vals.concat([1]));
  // 按周一开头：第一段空位补上，否则整块会往前串一天
  const wd = (new Date(cells[0].d + 'T00:00:00').getDay() + 6) % 7;
  const arr = new Array(wd).fill(null).concat(cells);
  const weeks = [];
  for (let i = 0; i < arr.length; i += 7) weeks.push(arr.slice(i, i + 7));
  let html = '<div class="cal-grid">';
  weeks.forEach(w => {
    html += '<div class="cal-w">';
    for (let i = 0; i < 7; i++) {
      const c = w[i];
      if (!c) { html += '<i class="cal-c off" style="opacity:0"></i>'; continue; }
      const v = calVal(c);
      if (!v) {
        html += '<i class="cal-c off" title="' + esc(c.d + ' · 没有记录') + '"></i>';
        continue;
      }
      // 开方压过：不然只有最忙那天看得见，其余全是一片淡
      const op = (0.16 + Math.sqrt(v / max) * 0.84).toFixed(2);
      html += '<i class="cal-c" style="opacity:' + op + '" title="'
        + esc(c.d + ' · ' + calTxt(v) + ' · ' + c.prompts + ' 条') + '"></i>';
    }
    html += '</div>';
  });
  html += '</div>';
  let act = 0, run = 0, best = 0;
  cells.forEach(c => {
    if (calVal(c) > 0) { act++; run++; if (run > best) best = run; } else run = 0;
  });
  const last = cells[cells.length - 1] || {};
  html += '<div class="hs-x"><span>' + esc(String(cells[0].d).slice(5)) + ' 起 · '
    + cells.length + ' 天</span><span>今天 ' + esc(calTxt(calVal(last)))
    + '</span><span>淡 → 深 = 少 → 多</span></div>';
  box.innerHTML = html;
  $('calStat').textContent = '活跃 ' + act + '/' + cells.length + ' 天 · 连续 ' + best + ' 天';
}

/* ---- 2. 分小时：AI 与人分开（AI 在下、人在上）---- */
function renderHod() {
  const box = $('hodBody');
  if (!box) return;
  if (!hsNeed(box, 'hodStat')) return;
  // hours_win = 整窗各天相加（长期作息）；hours 是今天那 24 桶。
  // 这张卡看的是「我习惯几点干活」，所以优先用整窗那份，缺了才退回今天。
  const h = ((HS.data || {}).hours_win || (HS.data || {}).hours) || [];
  if (h.length !== 24) { box.innerHTML = '<div class="hr-empty"><span>还没有账</span></div>'; return; }
  const winDays = Number((HS.data || {}).hours_win_days) || 0;
  const scope = winDays ? (winDays + ' 天累计') : '今天';
  const ai = h.map(x => hsSecs(x.ai)), hu = h.map(x => hsSecs(x.human));
  const tot = ai.map((v, i) => v + hu[i]);
  const max = Math.max.apply(null, tot.concat([1]));
  let peak = 0;
  tot.forEach((v, i) => { if (v > tot[peak]) peak = i; });
  let html = '<div class="hs-bars">';
  for (let i = 0; i < 24; i++) {
    html += '<div class="hs-bar' + (tot[i] ? '' : ' idle') + '" title="'
      + esc(i + ' 点 · AI ' + hsHm(ai[i]) + ' · 人 ' + hsHm(hu[i])) + '">'
      + (tot[i]
        ? '<i class="h" style="height:' + (hu[i] / max * 100).toFixed(1) + '%"></i>'
          + '<i class="a" style="height:' + (ai[i] / max * 100).toFixed(1) + '%"></i>'
        : '<i class="g" style="height:2px"></i>')
      + '</div>';
  }
  html += '</div><div class="hs-x"><span>0</span><span>6</span><span>12</span>'
    + '<span>18</span><span>23</span></div>';
  const sumA = ai.reduce((x, y) => x + y, 0), sumH = hu.reduce((x, y) => x + y, 0);
  box.innerHTML = '<div class="hs-top"><span class="n">' + peak + '<em>点 最忙</em></span>'
    + '<span class="s">深 = AI <b style="color:var(--tx)">' + hsHm(sumA) + '</b> · 淡 = 人 '
    + hsHm(sumH) + '（' + esc(scope) + '）</span></div>' + html;
  $('hodStat').textContent = '峰值 ' + peak + ' 点';
}

/* ---- 3. 屏幕时间：每个软件分开，像手机上那份 ---- */
function renderScr() {
  const box = $('scrBody');
  if (!box) return;
  if (!hsNeed(box, 'scrStat')) return;
  const s = (HS.data || {}).screen || {};
  if (!s.ok) {
    $('scrStat').textContent = '—';
    box.innerHTML = '<div class="hr-empty"><span>'
      + esc(s.why || '系统使用时间读不到（要给 Python 授「完全磁盘访问」）') + '</span></div>';
    return;
  }
  const apps = (s.apps || []).map(a => [String(a[0] || '?'), hsSecs(a[1])])
    .sort((a, b) => b[1] - a[1]);
  if (!apps.length) {
    $('scrStat').textContent = '今天还没记录';
    box.innerHTML = '<div class="hr-empty"><span>今天还没有屏幕使用记录</span></div>';
    return;
  }
  const total = apps.reduce((x, a) => x + a[1], 0);
  const topN = apps.slice(0, 6), rest = apps.slice(6);
  const restSum = rest.reduce((x, a) => x + a[1], 0);
  const rows = topN.map(a => '<div class="hs-row" title="' + esc(a[0] + ' · ' + hsHm(a[1])) + '">'
    + '<span class="nm">' + esc(a[0]) + '</span>'
    + '<span class="bb"><i style="width:' + (a[1] / total * 100).toFixed(1) + '%"></i></span>'
    + '<span class="vv">' + esc(hsHm(a[1])) + '</span></div>');
  if (restSum > 0) {
    rows.push('<div class="hs-row" title="' + esc('其余 ' + rest.length + ' 个应用') + '">'
      + '<span class="nm">其余 ' + rest.length + ' 个</span>'
      + '<span class="bb"><i style="width:' + (restSum / total * 100).toFixed(1) + '%"></i></span>'
      + '<span class="vv">' + esc(hsHm(restSum)) + '</span></div>');
  }
  box.innerHTML = '<div class="hs-top"><span class="n">' + hsHM(total) + '<em>今天合计</em></span>'
    + '<span class="s">' + esc((s.day || '今天') + ' · ' + apps.length + ' 个应用 · 系统库'
      + (s.from_store ? ' + 存档' : '')) + '</span></div>'
    + '<div class="hs-rows">' + rows.join('') + '</div>';
  $('scrStat').textContent = '今天 ' + hsHM(total);
}

/* ---- 4. 提示词分时：24 个钟点各几条、每条多少字 ---- */
function renderPhr() {
  const box = $('phrBody');
  if (!box) return;
  if (!hsNeed(box, 'phrStat')) return;
  const h = ((HS.data || {}).hours_win || (HS.data || {}).hours) || [];
  if (h.length !== 24) { box.innerHTML = '<div class="hr-empty"><span>还没有账</span></div>'; return; }
  const winDays = Number((HS.data || {}).hours_win_days) || 0;
  const n = h.map(x => Number(x.prompts) || 0);
  const ch = h.map(x => Number(x.chars) || 0);
  const per = n.map((v, i) => (v ? ch[i] / v : 0));
  const max = Math.max.apply(null, n.concat([1]));
  let peak = 0;
  n.forEach((v, i) => { if (v > n[peak]) peak = i; });
  let html = '<div class="hs-bars">';
  for (let i = 0; i < 24; i++) {
    // 高度 = 条数。原来还想用颜色深浅表示「这一小时每条多少字」，实测各小时
    // 差得不多（40～200 字），深浅肉眼分不出，反而把整排柱子压淡了 —— 字数
    // 留在 tooltip 和顶部读数里，图只画条数这一个量。
    html += '<div class="hs-bar' + (n[i] ? '' : ' idle') + '" title="'
      + esc(i + ' 点 · ' + n[i] + ' 条 · 每条 ' + Math.round(per[i]) + ' 字') + '">'
      + (n[i]
        ? '<i style="height:' + (n[i] / max * 100).toFixed(1) + '%;background:var(--pri);opacity:.72"></i>'
        : '<i class="g" style="height:2px"></i>')
      + '</div>';
  }
  html += '</div><div class="hs-x"><span>0</span><span>6</span><span>12</span>'
    + '<span>18</span><span>23</span></div>';
  const sumN = n.reduce((x, y) => x + y, 0);
  const sumC = ch.reduce((x, y) => x + y, 0);
  box.innerHTML = '<div class="hs-top"><span class="n">' + peak + '<em>点 最多</em></span>'
    + '<span class="s">' + n[peak] + ' 条 · 每条 ' + Math.round(per[peak])
    + ' 字 ｜ 全窗 ' + hrN(sumN) + ' 条 · 每条 ' + Math.round(sumN ? sumC / sumN : 0) + ' 字</span></div>'
    + html;
  $('phrStat').textContent = '峰值 ' + peak + ' 点 · ' + n[peak] + ' 条';
}

/* ---- 5. 链接与图片：每天各多少（近 30 天）---- */
function renderLink() {
  const box = $('lnkBody');
  if (!box) return;
  if (!hsNeed(box, 'lnkStat')) return;
  const rows = ((HS.data || {}).rows || []).slice(-30);
  if (!rows.length) { box.innerHTML = '<div class="hr-empty"><span>还没有账</span></div>'; return; }
  const lk = rows.map(r => Number(r.links) || 0);
  const im = rows.map(r => Number(r.imgs) || 0);
  const max = Math.max.apply(null, rows.map((_, i) => lk[i] + im[i]).concat([1]));
  let html = '<div class="hs-bars">';
  rows.forEach((r, i) => {
    html += '<div class="hs-bar' + ((lk[i] + im[i]) ? '' : ' idle') + '" title="'
      + esc(r.d + ' · ' + lk[i] + ' 链接 · ' + im[i] + ' 图') + '">'
      + ((lk[i] + im[i])
        ? '<i class="h" style="height:' + (im[i] / max * 100).toFixed(1) + '%"></i>'
          + '<i class="a" style="height:' + (lk[i] / max * 100).toFixed(1) + '%"></i>'
        : '<i class="g" style="height:2px"></i>')
      + '</div>';
  });
  html += '</div><div class="hs-x"><span>' + esc(String(rows[0].d).slice(5)) + '</span>'
    + '<span>深 = 链接 / 淡 = 图片</span>'
    + '<span>' + esc(String(rows[rows.length - 1].d).slice(5)) + '</span></div>';
  const sumL = lk.reduce((x, y) => x + y, 0), sumI = im.reduce((x, y) => x + y, 0);
  box.innerHTML = '<div class="hs-top"><span class="n">' + sumL + '<em>链接</em></span>'
    + '<span class="s">近 30 天 · 图 <b style="color:var(--tx)">' + sumI
    + '</b> 张 · 每天平均 ' + (sumI / rows.length).toFixed(1) + ' 张</span></div>' + html;
  $('lnkStat').textContent = sumL + ' 链接 · ' + sumI + ' 图';
}

/* ---- 6. 每条 token：一条提示词摊到多少 ---- */
function renderPtk() {
  const box = $('ptkBody');
  if (!box) return;
  if (!hsNeed(box, 'ptkStat')) return;
  const t = (HS.data || {}).tot || {};
  const n = Number(t.prompts) || 0;
  if (!n) { box.innerHTML = '<div class="hr-empty"><span>还没有提示词记录</span></div>'; return; }
  const tin = Number(t.tin) || 0, tout = Number(t.tout) || 0;
  const per = (v) => hwTokN(Math.round(v / n));
  box.innerHTML = '<div class="hw-prm">'
    + '<div><b>' + per(tin) + '<em>入/条</em></b><i>含缓存重发</i></div>'
    + '<div><b>' + per(tout) + '<em>出/条</em></b><i>真实新写出来的</i></div>'
    + '<div><b>' + per(tin + tout) + '<em>合计/条</em></b><i>' + hrN(n) + ' 条摊下来</i></div>'
    + '</div>'
    + '<div class="hs-x"><span>180 天：入 ' + hwTokN(tin) + ' · 出 ' + hwTokN(tout) + '</span>'
    + '<span>缓存读入也算「入」</span></div>';
  $('ptkStat').textContent = per(tin + tout) + '/条';
}

/* ---- 7. 每条耗时：分 agent / 专家 / 插件 ---- */
function renderPsec() {
  const box = $('psecBody');
  if (!box) return;
  if (!hsNeed(box, 'psecStat')) return;
  const d = HS.data || {};
  const a = d.avg || {};
  const sec = Number(a.sec_per_prompt) || 0;
  const groups = [
    ['分 agent', (d.agents || []).filter(x => Number(x.prompts) > 0 && Number(x.avg_sec) > 0)
      .sort((x, y) => y.avg_sec - x.avg_sec).slice(0, 3).map(x => [x.name, x.avg_sec])],
    ['分专家', (d.experts || []).filter(x => Number(x.avg_sec) > 0)
      .sort((x, y) => y.avg_sec - x.avg_sec).slice(0, 3).map(x => [x.label || x.name, x.avg_sec])],
    ['分插件 / MCP', (d.mcps || []).filter(x => Number(x.avg_sec) > 0)
      .sort((x, y) => y.avg_sec - x.avg_sec).slice(0, 3).map(x => [x.name, x.avg_sec])]
  ];
  const flat = groups.reduce((acc, g) => acc.concat(g[1]), []);
  if (!flat.length) {
    $('psecStat').textContent = '—';
    box.innerHTML = '<div class="hr-empty"><span>还没有够细的耗时账</span></div>';
    return;
  }
  const max = Math.max.apply(null, flat.map(x => Number(x[1]) || 0).concat([1]));
  let rows = '';
  groups.forEach(g => {
    if (!g[1].length) return;
    rows += '<div class="hs-grp">' + esc(g[0]) + '</div>';
    g[1].forEach(x => {
      const v = Number(x[1]) || 0;
      rows += '<div class="hs-row" title="' + esc(x[0] + ' · 每条 ' + hsHm(v)) + '">'
        + '<span class="nm">' + esc(x[0]) + '</span>'
        + '<span class="bb"><i style="width:' + (v / max * 100).toFixed(1) + '%"></i></span>'
        + '<span class="vv">' + esc(hsHm(v)) + '</span></div>';
    });
  });
  box.innerHTML = '<div class="hs-top"><span class="n">'
    + (sec >= 60 ? (sec / 60).toFixed(1) + '<em>分钟/条</em>' : Math.round(sec) + '<em>秒/条</em>')
    + '</span><span class="s">从发出去到收尾 · 分请求 ' + hsHm(a.sec_per_req)
    + '（一条提示词常带好几轮工具调用）</span></div>'
    + '<div class="hs-rows">' + rows + '</div>';
  $('psecStat').textContent = (sec >= 60 ? (sec / 60).toFixed(1) + ' 分' : Math.round(sec) + ' 秒') + '/条';
}

/* ---- 8. 分 agent：谁在干活、各占多少（按 token 排）---- */
function renderAgt() {
  const box = $('agtBody');
  if (!box) return;
  if (!hsNeed(box, 'agtStat')) return;
  // 以前这里把 tok=0 且 secs=0 的 agent 整条滤掉、再 slice(0,6)，于是
  // 「分 agent」只剩两三个（TRAE 有 259 条提示词但本地不记 token，一直被隐藏）。
  // 现在：有记录（prompts/secs/tok 任一 > 0）就列，'.hs-rows' 自己滚。
  const list = ((HS.data || {}).agents || [])
    .filter(x => (Number(x.tok) || 0) > 0 || (Number(x.secs) || 0) > 0 || (Number(x.prompts) || 0) > 0)
    .slice().sort((a, b) => (Number(b.tok) || 0) - (Number(a.tok) || 0)
      || (Number(b.prompts) || 0) - (Number(a.prompts) || 0));
  if (!list.length) {
    $('agtStat').textContent = '—';
    box.innerHTML = '<div class="hr-empty"><span>还没有 agent 记录</span></div>';
    return;
  }
  const max = Math.max.apply(null, list.map(x => Number(x.tok) || 0).concat([1]));
  const rows = list.map(x => {
    const tok = Number(x.tok) || 0;
    const tokTxt = tok ? hwTokN(tok) : '—';
    return '<div class="hs-row" title="' + esc(x.name + ' · ' + x.prompts + ' 条 · '
      + (Number(x.secs) ? hsHm(x.secs) : '无耗时账') + ' · ' + (tok ? hwTokN(tok) + ' token' : '本地没记 token'))
      + '">'
      + '<span class="nm">' + esc(x.name) + '</span>'
      + '<span class="bb"><i style="width:' + (tok / max * 100).toFixed(1) + '%"></i></span>'
      + '<span class="vv">' + esc((Number(x.secs) ? hsHM(x.secs) : '—') + ' · ' + tokTxt) + '</span></div>';
  }).join('');
  const sumP = list.reduce((s, x) => s + (Number(x.prompts) || 0), 0);
  box.innerHTML = '<div class="hs-top"><span class="n">' + list.length + '<em>个 agent</em></span>'
    + '<span class="s">共 ' + hrN(sumP) + ' 条 · 时间 = 本轮从发到收尾 · token 含缓存读入</span></div>'
    + '<div class="hs-rows">' + rows + '</div>';
  $('agtStat').textContent = list.length + ' 个 · ' + hrN(sumP) + ' 条';
}

function renderHS() {
  renderCal(); renderHod(); renderScr(); renderPhr(); renderLink(); renderPtk(); renderPsec(); renderAgt();
  HS.painted = true;
}

/* 活跃度卡的口径 chip：挂 document 上，卡片被页面视图搬来搬去也不丢 */
document.addEventListener('click', e => {
  const b = e.target && e.target.closest ? e.target.closest('[data-cal]') : null;
  if (!b) return;
  HS.lens = b.getAttribute('data-cal') || 'ai';
  const box = $('calRng');
  if (box) [].forEach.call(box.querySelectorAll('[data-cal]'), x => {
    const on = x === b;
    x.classList.toggle('on', on);
    x.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
  renderCal();
});

/* ---- 24 小时：逐小时堆叠柱 ----
   会话日志的粒度到分钟，所以「每小时烧了多少」是真能算出来的；按天柱状图看不出
   「凌晨三点还在跑」这种事，这张图能。同一份数据两种劈法：
     model = 段是 agent（模型），看是谁烧的
     type  = 段是 token 类型（缓存命中 / 输入未命中 / 输出），看钱花在哪
   注意缓存命中是**输入的子集**（后端 cache_hit = cached / in，日常 99%），
   所以类型口径里输入要减掉命中，否则一根柱子会比实际多出一倍。 */
function hwNiceMax(v) {
  const raw = Math.max(1, v || 1);
  const pow = Math.pow(10, Math.floor(Math.log(raw) / Math.LN10));
  // 档位放细：原来只有 1 / 2 / 2.5 / 5，105M 的峰会被抬到 200M，图上小半截全是空的。
  // 补上 1.2 / 1.5 / 3 / 4 / 6 / 8 之后，柱顶基本落在 85%～90% 的高度，既贴顶又不会
  // 顶到「上限」那个小字上（1.75 那一档就太贴了，故意不取）。
  return ([1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].map(k => k * pow)
    .find(x => x >= raw - 1e-9)) || raw;
}
/* 堆叠柱里同一族的颜色（DeepSeek / GLM / 混元 官方都是蓝）只推明度，一档 11 ——
   色相一律不动：挪色相就是给人家现编一个品牌色，比撞色更糟。 */
function hwStackPaint(meta, k) {
  const dark = document.documentElement.dataset.theme === 'dark';
  if (!meta || !meta.c) return 'var(--tx3)';
  const q = idHsl(meta.c);
  if (q.s < 12) return _idPaint(meta, k * 26, dark);
  const base = dark ? Math.min(80, Math.max(q.l, 58)) : Math.min(54, Math.max(q.l, 38));
  const l = Math.max(24, base - k * 13);
  return 'hsl(' + Math.round(q.h) + ' ' + Math.round(Math.min(q.s, 72)) + '% ' + Math.round(l) + '%)';
}
function hwStackSvg(series, opt) {
  opt = opt || {};
  // 只画柱子，横轴刻度交给 HTML：viewBox 用 preserveAspectRatio="none" 横向拉伸，
  // SVG 里的字会被拉扁，所以这里一个 <text> 都不放。
  const w = 640, h = opt.h || 148;
  const up = opt.up || hwNiceMax(Math.max.apply(null, series.map(s =>
    s.segs.reduce((a, g) => a + (g.v || 0), 0)).concat([1])));
  const bw = w / Math.max(1, series.length);
  const iw = Math.max(1.6, bw - 3);
  let body = '';
  [0.25, 0.5, 0.75, 1].forEach(f => {
    body += '<line x1="0" y1="' + (h - f * h).toFixed(1) + '" x2="' + w + '" y2="'
      + (h - f * h).toFixed(1) + '" stroke="currentColor" stroke-opacity="'
      + (f === 1 ? 0.22 : 0.09) + '" stroke-width="1" vector-effect="non-scaling-stroke"/>';
  });
  series.forEach((s, i) => {
    const x = i * bw + (bw - iw) / 2;
    let acc = 0;
    s.segs.forEach(g => {
      if (!(g.v > 0)) return;
      const y = h - (acc + g.v) / up * h;
      acc += g.v;
      body += '<rect x="' + x.toFixed(1) + '" y="' + Math.max(0, y).toFixed(1)
        + '" width="' + iw.toFixed(1) + '" height="' + Math.max(0.8, g.v / up * h).toFixed(1)
        + '" fill="' + g.color + '"'
        + (g.op != null && g.op < 1 ? ' fill-opacity="' + g.op + '"' : '')
        // 段与段之间留一道 1px 的卡面缝：两个同族蓝上下叠着时，没有缝就是一块
        + ' stroke="var(--card)" stroke-width="1" vector-effect="non-scaling-stroke"'
        + '><title>' + esc(s.h + ' 点 · ' + g.n + ' ' + hwTokN(g.v)) + '</title></rect>';
    });
  });
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none" style="height:'
    + h + 'px" role="img">' + body + '</svg>';
}
function hwHourSrc() {
  // 今天那份跟着 /api/overview 一起来（首屏不用多跑一趟）；翻别的日子单独拉。
  const t = (HR.data && HR.data.tokens) || {};
  const today = t.hour_day || '';
  const days = t.hour_days || [];
  if (HW.hday && HW.hhours && HW.hhours.day === HW.hday) {
    return { day: HW.hday, hours: HW.hhours.hours || [], days: HW.hhours.days || days, today };
  }
  return { day: today, hours: t.hourly || [], days, today };
}
const HW_WD = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
function hwWeekday(day) {
  const d = new Date(day + 'T00:00:00');
  return isNaN(d.getTime()) ? '' : HW_WD[d.getDay()];
}
/* 日期条：‹ 11-20 周四 ›。只在「有账的日子」之间翻（dates 来自后端聚合），
   不会翻到一整天空白；右边的「今天」只在不在今天时出现。 */
function hwHourBar(src) {
  const list = (src.days && src.days.length) ? src.days : [src.today];
  const i = list.indexOf(src.day);
  const isToday = src.day === src.today;
  const canPrev = i >= 0 && i < list.length - 1;     // 更早
  const canNext = i > 0;                             // 更晚
  const label = isToday ? '今天 ' + String(src.day).slice(5)
    : String(src.day).slice(5) + ' ' + hwWeekday(src.day);
  return '<div class="hwh-d">'
    + '<button type="button" data-hwday="-1"' + (canPrev ? '' : ' disabled')
    + ' title="前一天" aria-label="前一天">‹</button>'
    + '<b>' + esc(label) + '</b>'
    + '<button type="button" data-hwday="1"' + (canNext ? '' : ' disabled')
    + ' title="后一天" aria-label="后一天">›</button>'
    + (isToday ? '' : '<button type="button" class="hwh-today" data-hwday="0">回到今天</button>')
    + '</div>';
}
async function hwHourLoad(day) {
  try {
    const j = await api('/api/hourly?d=' + encodeURIComponent(day), { timeout: 12000 });
    if (j && j.hours) {
      HW.hhours = j;
      HW.hday = j.day === j.today ? '' : j.day;
    }
  } catch (e) {
    HW.hhours = null; HW.hday = '';
  }
  renderHWHour();
}
function renderHWHour() {
  const box = $('hwhBody'), stat = $('hwhStat');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; if (stat) stat.textContent = '—'; return; }
  const src = hwHourSrc();
  const hs = src.hours || [];
  const narrow = (box.clientWidth || 640) < 560;
  const mode = HW.hmode === 'type' ? 'type' : (HW.hmode === 'agent' ? 'agent' : 'model');
  const bar = src.day ? hwHourBar(src) : '';
  if (!hs.length) {
    box.innerHTML = bar + '<div class="hr-empty"><span>还没有小时级的 token 记录</span></div>';
    if (stat) stat.textContent = '—';
    return;
  }
  let sumIn = 0, sumOut = 0, sumCached = 0, sumCalls = 0, peak = hs[0], peakV = -1;
  hs.forEach(x => {
    sumIn += x.in || 0; sumOut += x.out || 0; sumCached += x.cached || 0;
    sumCalls += x.calls || 0;
    const v = (x.in || 0) + (x.out || 0);
    if (v > peakV) { peakV = v; peak = x; }
  });
  const total = sumIn + sumOut;
  if (stat) {
    // 标题跟着日期走：翻到 11-19 就写「11-19」，别一律说「24 小时」
    const label = src.day === src.today ? '今天' : String(src.day).slice(5);
    stat.textContent = total
      ? label + ' ' + hwTokN(total) + ' tok · 峰值 ' + peak.h + ' 点 ' + hwTokN(peakV)
        + ' · ' + sumCalls + ' 轮'
      : label + ' 没有调用';
  }
  // 三个维度的总榜：决定图例顺序、颜色，以及「前几名单独画、其余并成其他」
  const mt = {}, at = {};
  hs.forEach(x => {
    Object.keys(x.models || {}).forEach(m => {
      const v = x.models[m] || {};
      mt[m] = (mt[m] || 0) + (v.in || 0) + (v.out || 0);
    });
    Object.keys(x.apps || {}).forEach(a => {
      const v = x.apps[a] || {};
      at[a] = (at[a] || 0) + (v.in || 0) + (v.out || 0);
    });
  });
  const mRanked = Object.keys(mt).sort((a, b) => mt[b] - mt[a]);
  const aRanked = Object.keys(at).sort((a, b) => at[b] - at[a]);
  // 窄卡少画一段，否则一根柱子切成七层全是头发丝
  const TOPN = narrow ? 4 : 6;
  const mKeep = mode === 'model' ? mRanked.slice(0, TOPN) : [];
  const aKeep = mode === 'agent' ? aRanked.slice(0, TOPN) : [];
  // 品牌色；同族撞色（三个蓝）按出现顺序压明度，色相一个都不动
  const colOf = {}, gseen = {};
  const paint = (key, id, kind) => {
    const meta = idMeta(id, kind);
    const hk = meta.h >= 0 ? Math.round(meta.h / 14) : -1;
    const k = gseen[hk] = (gseen[hk] == null ? 0 : gseen[hk] + 1);
    colOf[key] = hwStackPaint(meta, k);
  };
  mKeep.forEach(m => paint('m:' + m, m, 'ai'));
  aKeep.forEach(a => paint('a:' + a, a, 'sw'));
  const series = hs.map(x => {
    let segs;
    const cached = Math.min(x.cached || 0, x.in || 0);
    if (mode === 'type') {
      segs = [{ n: '缓存命中', v: cached, color: 'var(--pri)', op: 0.45 },
        { n: '输入（未命中）', v: Math.max(0, (x.in || 0) - cached), color: 'var(--pri)', op: 0.72 },
        { n: '输出', v: x.out || 0, color: 'var(--pri)', op: 1 }];
    } else if (mode === 'agent') {
      const acc = {};
      let other = 0;
      Object.keys(x.apps || {}).forEach(a => {
        const v = x.apps[a] || {};
        const t = (v.in || 0) + (v.out || 0);
        if (aKeep.indexOf(a) >= 0) acc[a] = (acc[a] || 0) + t; else other += t;
      });
      segs = aKeep.map(a => ({ n: a, v: acc[a] || 0, color: colOf['a:' + a] }));
      if (other > 0) segs.push({ n: '其他', v: other, color: 'var(--tx3)' });
    } else {
      const acc = {};
      let other = 0;
      Object.keys(x.models || {}).forEach(m => {
        const v = x.models[m] || {};
        const t = (v.in || 0) + (v.out || 0);
        if (mKeep.indexOf(m) >= 0) acc[m] = (acc[m] || 0) + t; else other += t;
      });
      segs = mKeep.map(m => ({ n: m, v: acc[m] || 0, color: colOf['m:' + m] }));
      if (other > 0) segs.push({ n: '其他', v: other, color: 'var(--tx3)' });
    }
    return { h: x.h, segs: segs };
  });
  // 图例：颜色跟柱子严格同一套（模型/客户端用品牌色，类型用主色三档明度）
  const legend = mode === 'type'
    ? [{ n: '缓存命中', v: sumCached, color: 'var(--pri)', op: 0.45 },
      { n: '输入（未命中）', v: Math.max(0, sumIn - sumCached), color: 'var(--pri)', op: 0.72 },
      { n: '输出', v: sumOut, color: 'var(--pri)', op: 1 }]
    : (mode === 'agent'
      ? aKeep.map(a => ({ n: a, v: at[a], color: colOf['a:' + a] }))
        .concat(aRanked.length > aKeep.length
          ? [{ n: '其他', v: aRanked.slice(TOPN).reduce((s, a) => s + at[a], 0), color: 'var(--tx3)' }]
          : [])
      : mKeep.map(m => ({ n: m, v: mt[m], color: colOf['m:' + m] }))
        .concat(mRanked.length > mKeep.length
          ? [{ n: '其他', v: mRanked.slice(TOPN).reduce((s, m) => s + mt[m], 0), color: 'var(--tx3)' }]
          : []));
  // 纵轴上限取整（1 / 2 / 2.5 / 5 × 10ⁿ）：图上没有刻度字，得给一个参照
  const up = hwNiceMax(Math.max.apply(null, series.map(s =>
    s.segs.reduce((a, g) => a + (g.v || 0), 0)).concat([1])));
  // 客户端只有一家时，「按 agent」画出来就是一根整柱 —— 说明白为什么，别让人以为图坏了
  const soloAgent = mode === 'agent' && aRanked.length === 1;
  box.innerHTML = bar
    + '<div class="hw-chart hwh"><div class="cap"><span>每小时烧了多少 token</span>'
    + '<span class="hwh-m"><button type="button" data-hwmode="agent"'
    + (soloAgent ? ' title="本机只有一个客户端有 token 账，这一档现在等于总量；等第二个客户端落账就自动分层"' : '')
    + (mode === 'agent' ? ' class="on"' : '') + ' aria-pressed="' + (mode === 'agent') + '">按 agent</button>'
    + '<button type="button" data-hwmode="model"'
    + (mode === 'model' ? ' class="on"' : '') + ' aria-pressed="' + (mode === 'model') + '">按模型</button>'
    + '<button type="button" data-hwmode="type"'
    + (mode === 'type' ? ' class="on"' : '') + ' aria-pressed="' + (mode === 'type') + '">按类型</button>'
    + '</span></div>'
    + '<div class="box"><span class="hwh-max">' + hwTokN(up) + '</span>'
    + hwStackSvg(series, { h: narrow ? 108 : 146, up: up }) + '</div>'
    + '<div class="hwh-x">' + series.map(s => '<span>' + esc(s.h) + '</span>').join('') + '</div>'
    + '</div>'
    + '<div class="hwh-leg">' + legend.map(g =>
      '<span class="hleg"><i style="background:' + g.color + (g.op != null && g.op < 1
        ? ';opacity:' + g.op : '') + '"></i>' + esc(g.n)
      + '<b>' + hwTokN(g.v) + '</b></span>').join('') + '</div>'
    + '<div class="hw-note"><span>' + (mode === 'type'
      ? '段 = token 类型；缓存命中是输入的子集，别把它加到输入上'
      : mode === 'agent'
        ? (soloAgent
          ? '段 = 客户端 · 此刻只有一家在写 token 账（Trae 的库加密，靠它自己上报），所以这档等于总量'
          : '段 = 客户端（谁在跑）· 前 ' + aKeep.length + ' 名，其余并成「其他」')
        : '段 = 模型（谁烧的）· 前 ' + mKeep.length + ' 名，其余并成「其他」')
    + '</span><span>本机时区 · 只算会话日志里的真实调用</span></div>';
}

/* ---- 额度中断：积分花完 / 周期额度用完 ----
   用户的原话：「积分花完了导致任务暂停也要记录」「试用的额度没了也要记录」。
   这跟 token、钱是三本账，别混：
     token     → 花了多少
     积分/金额 → 折合多少
     额度中断  → 哪一刻被迫停下来、几点能接着干
   数据来自会话日志里 providerData.error 的 429：14018 额度已用尽（积分花完，
   只能买加量包）、6004 使用量超限（等窗口重置）。同项目 10 分钟内的连续重试
   后端已合并成一条，n 是重试次数 —— 否则一次中断会被数成五次。 */
const QUOTA_KIND = {
  credit: { t: '积分花完', cls: 'credit', tip: '额度已用尽（14018）：只能买加量包，不会自己恢复' },
  quota: { t: '额度超限', cls: 'quota', tip: '频率/周期额度到顶（6004）：等重置，或换个模型继续' },
  // 免费模型的额度超频也是 6004，只是前端把它改写成「您使用 X 模型的免费额度已
  // 超出频率限制……您可以消耗积分继续使用该模型」。后端在 message 里看到「免费」
  // 二字就单独归到这一类，页面上才分得清「等一等就好」和「要花积分」。
  free: { t: '免费额度', cls: 'quota', tip: '免费模型的额度用完了：等重置，或「消耗积分继续用」' },
  queue: { t: '队列满', cls: 'hwq-mute', tip: '队列排满（6021），重试一下就行' },
  unavailable: { t: '模型不可用', cls: 'hwq-mute', tip: '服务端临时故障（11134）：提示是「请稍后重试或切换其他模型」' },
  net: { t: '网络中断', cls: 'hwq-mute', tip: '连接断了（ECONNRESET 之类），重发一次一般就恢复' },
  other: { t: '其他中断', cls: 'hwq-mute', tip: '不认识的错误码，原样留着备查' },
};
function renderHWQuota() {
  const box = $('hwqBody'), stat = $('hwqStat');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; if (stat) stat.textContent = '—'; return; }
  const q = (HR.data && HR.data.quota) || {};
  const evs = q.events || [];
  const sws = q.switches || [];
  if (stat) {
    // 窄卡这行会把「花费与用量」挤成两行，而下面四格写的是一模一样的数，
    // 这里只留「数据跑到几点」就够 —— 以前写「最近 15:06」，那是**最后一次
    // 中断**的时间，读起来像「卡片停在 15:06 没更新」，白白被误会一场。
    const okAt = q.last_ok_s ? String(q.last_ok_s).slice(-5) : '';
    const full = (q.credit_n || 0) + ' 次积分花完 · ' + (q.quota_n || 0)
      + ' 次额度超限 · ' + (q.switch_n || 0) + ' 次换模型'
      + (q.last_s ? ' · 最后一次中断 ' + String(q.last_s).slice(-5) : '');
    stat.textContent = (box.clientWidth || 640) < 430
      ? (okAt ? '跑到 ' + okAt : (q.last_s ? '中断 ' + String(q.last_s).slice(-5) : '—'))
      : full;
  }
  if (!evs.length && !sws.length) {
    box.innerHTML = '<div class="hr-empty"><span>最近 90 天既没被打断过，也没换过模型</span></div>';
    return;
  }
  // tab 上的红点：最近一周有「积分花完」才亮。额度超限会自己恢复，不值得催。
  const dot = document.querySelector('#hwTab [data-hwtab="quota"] .hwq-dot');
  if (dot) {
    const fresh = q.last_kind === 'credit' && (Date.now() - (q.last || 0)) < 7 * 864e5;
    dot.style.display = fresh ? 'inline-block' : 'none';
  }
  // 中断和换模型混成一条时间线：人想知道的是「被打断之后换成了什么」，
  // 拆成两张表反而要自己来回对时间。
  const items = [];
  evs.forEach(e => items.push({ at: e.at || 0, ev: e }));
  sws.forEach(s => items.push({ at: s.at || 0, sw: s }));
  items.sort((a, b) => b.at - a.at);
  const rows = items.slice(0, 40);
  box.innerHTML =
    (q.blocked_until_s
      ? '<div class="hwq-alert">现在还被卡着 · 额度用完，' + esc(q.blocked_until_s) + ' 重置</div>'
      : '')
    + '<div class="hw-toksum">'
    + '<div><b>' + (q.credit_n || 0) + '</b><span>积分花完</span></div>'
    + '<div><b>' + (q.quota_n || 0) + '</b><span>额度超限</span></div>'
    + '<div><b>' + (q.other_n || 0) + '</b><span>其他中断</span></div>'
    + '<div><b>' + (q.switch_n || 0) + '</b><span>换模型</span></div>'
    + '</div>'
    + '<div class="hwq-list">' + rows.map(it => {
      // 换模型这几行跟中断共用一套栅格，「从哪换到哪」占主文本的位置。
      // 自动还是手动，只能靠「切之前 5 分钟有没有报错」判断 —— 日志里长得一样。
      if (it.sw) {
        const s = it.sw;
        const name = s.title || s.proj || '—';
        const was = s.was && s.was !== name ? String(s.was) : '';
        const tip = (s.title ? s.title + ' · ' : '') + (s.proj || '')
          + '\n' + s.frm + ' → ' + s.to
          + (s.auto ? '\n切换前 5 分钟内有报错，判断是系统自动兜底换的'
                    : '\n切换前没有报错，判断是自己选的')
          + (was ? '\n当时叫：' + was : '')
          + (s.gone ? '\n这个会话在 app 里已删除（日志还留着，所以账还在）' : '');
        return '<div class="hwq-row hwq-sw" title="' + esc(tip) + '">'
          + '<span class="hwq-t">' + esc(s.at_s || '') + '</span>'
          + '<span class="hwq-b">' + (s.auto ? '自动切' : '手动切') + '</span>'
          + '<span class="hwq-p"><b>' + esc(s.frm) + ' → ' + esc(s.to) + '</b>'
          + '<i' + (s.gone ? ' class="gdel"' : '') + '>' + esc(name) + '</i>'
          + (s.proj ? '<i class="prj">' + esc(s.proj) + '</i>' : '') + '</span>'
          + '<span class="hwq-r"></span>'
          + '</div>';
      }
      const e = it.ev;
      const k = QUOTA_KIND[e.kind] || QUOTA_KIND.other;
      // 主文本优先会话标题：路径只回答「在哪个目录」，标题才回答「哪个活被停了」
      // 标题有两个来源：日志里的 ai-title（当时叫的）和 app 库里的现名（改过的）。
      // 改过就写「现名（原 旧名）」；会话删了写「已删除」——账不因为删了就消失。
      const name = e.title || e.proj || '—';
      const was = e.was && e.was !== name ? String(e.was) : '';
      const gone = !!e.gone;
      const tip = (e.title ? e.title + ' · ' : '') + (e.proj || '')
        + (was ? '\n当时叫：' + was : '')
        + (gone ? '\n这个会话在 app 里已删除（日志还留着，所以账还在）' : '')
        + '\n' + k.tip
        + (e.n > 1 ? '\n连着重试了 ' + e.n + ' 次，算一次中断' : '');
      return '<div class="hwq-row ' + k.cls + '" title="' + esc(tip) + '">'
        + '<span class="hwq-t">' + esc(e.at_s || '') + '</span>'
        + '<span class="hwq-b">' + esc(k.t) + '</span>'
        + '<span class="hwq-p"><b' + (gone ? ' class="del"' : '') + '>' + esc(name) + '</b>'
        + (was ? '<i class="was">（原 ' + esc(was) + '）</i>' : '')
        + (gone ? '<i class="gdel">已删除</i>' : '')
        + (e.proj ? '<i class="prj">' + esc(e.proj) + '</i>' : '')
        + (e.n > 1 ? '<i>×' + e.n + '</i>' : '') + '</span>'
        + '<span class="hwq-r">' + (e.reset_s ? esc(e.reset_s) + ' 重置' : '') + '</span>'
        + '</div>';
    }).join('') + '</div>'
    + '<div class="hw-note"><span>最近 90 天 · 积分花完＝要买加量包，额度超限＝等重置</span>'
    + '<span>同轮重试算一次 · 来源：会话日志 providerData.error</span></div>';
}

/* ---- 中台在做的事：口袋脚本（pocket.jsonl 按脚本归类） ----
   原 8775 那张卡，数据一直在 /api/overview 的 pocket 字段里，只是并入时漏了画。
   「—」是那个脚本没记耗时（老事件没这个字段），不是零。 */
/* ---- 模型与 Agent 速查 ----------------------------------------------------
   账单上那串名字（hy4 / glm-5.3 / Agent 模式 / 全栈自动化脚本工程师）对人是
   黑话。这张小卡就是那份词典：名字 + 一句「它是干什么的、贵不贵」。
   边界说清楚：数字全部来自 /api/overview（点数 / 金额 / 调用次数是真账），
   厂商与定位是写死的知识 —— 表里没有的名字绝不去猜厂商，宁可写「表里没记」。
   ---------------------------------------------------------------------- */
/* ---- 模型与 Agent 速查（第五个 tab）----------------------------------------
   账单上那串名字（hy4 / glm-5.3 / minimax-m3-pay / Agent 模式 / 全栈自动化脚本
   工程师）对人是黑话。这一栏就是那份词典：名字 + 一句「它是干什么的、贵不贵」。
   边界说清楚：数字全部来自 /api/overview（点数 / 金额 / 调用次数是真账），
   厂商与定位是写死的知识 —— 表里没有的名字绝不去猜厂商，宁可写「表里没记」。
   ---------------------------------------------------------------------- */
const HW_GL_M = [
  [/deepseek.*flash/i, 'DeepSeek', '快速档',
    '日常主力：读文件、跑命令、写小段代码。缓存命中 99% 时单价约 0.03 元/百万 token，只有混元 / GLM 全量档的几十分之一，所以大头 token 都给了它。'],
  [/deepseek/i, 'DeepSeek', '标准档',
    '同一家的全量档：比 flash 稳一点、慢一点、贵一些，难一点的推理才值得换。'],
  [/hy\S*free/i, '腾讯混元', '免费档',
    '不扣积分，只受频率限制。适合不着急的小活；量一大就被卡住，只能等重置或换模型。'],
  [/hy\S*preview/i, '腾讯混元', '预览档',
    '新模型放出来先让人试，能力比上一代强；单价反而只有混元标准档的三分之一左右（约 16 点/百万 token）。'],
  [/^hy|hunyuan|混元/i, '腾讯混元', '标准档',
    '中文理解、长文档更稳。按点计费，单价是 DeepSeek 快速档的二十几倍 —— 一句话能说清的活别让它跑。'],
  [/glm.*flash/i, '智谱 GLM', '快速档',
    '智谱的轻量档：便宜、响应快，改错别字、写短文案这种活用它不心疼。'],
  [/glm-5\.2/i, '智谱 GLM', '上一代',
    '5.3 之前的版本，能力和价格都低一档；留着是为了知道旧账花在哪。'],
  [/glm/i, '智谱 GLM', '全量档',
    '中文推理和代码都更强，也是这张账单上最贵的档（约 1 元 / 百万 token）。'],
  [/minimax.*pay/i, 'MiniMax', '付费档',
    'MiniMax 的按量付费档：长文本与角色化表达见长，单价中上。'],
  [/minimax/i, 'MiniMax', '标准档', 'MiniMax 的标准档，长文本处理是它的强项。'],
  [/kimi.*highspeed/i, '月之暗面', '极速档',
    'Kimi 的高速档：同样的模型走快通道，用价格换响应速度。'],
  [/kimi|moonshot/i, '月之暗面', '标准档', '长文档阅读见长，中文长上下文是它的强项。'],
  [/claude|anthropic/i, 'Anthropic', '备选',
    '长文与代码质量口碑最好的一档，价格也最高，适合重活。'],
  [/gpt|openai/i, 'OpenAI', '备选', '通用能力强，价格中上。'],
  [/gemini/i, 'Google', '备选', '超长上下文的活适合它。'],
  [/qwen|通义|千问/i, '阿里', '备选', '国内开源系，便宜、中文稳。'],
  [/doubao|豆包/i, '字节', '备选', '国内价格低、速度快。'],
];
/* Agent 这一栏认三种名字：mode（页面上的「Agent 模式」）、expert（专家）、
   agent（子代理）。同一个名字在不同客户端出现时次数合并 —— 人只想知道
   「这东西是干嘛的、跑过几次」，不关心是哪个壳子发起的。 */
const HW_GL_A = [
  [/^agent$/i, '模式',
    '我本人：自己拆步骤、连着调工具、边做边改，不是一问一答。你正在看的这段对话就是它在跑。'],
  [/全栈|automation/i, '专家',
    '前后端、脚本、爬虫、自动化都干；先诊断报错再动手，优先给能直接跑的完整代码。'],
  [/ui-?design/i, '专家',
    '界面与版式：布局、配色、组件方案，也会盯窄屏会不会挤。'],
  [/小台/, '专家', '本地自定义的小助手，管这台机器上的杂事。'],
  [/explore/i, '子代理',
    '只读的翻代码专手：找文件、查实现，不改任何东西，所以又快又便宜。'],
  [/general-purpose|通用/i, '子代理', '通用跑腿：多步调研、连着执行一长串命令。'],
  [/sheet-?agent|表格/i, '子代理', '表格专手：读 xlsx、改单元格、套公式、出汇总。'],
  [/doc-writer/i, '子代理', 'Word 流水线第一段：把材料写成正文，交给排版那一段。'],
  [/doc-formatter/i, '子代理', 'Word 流水线第二段：定版式（合同 / 论文 / 研报各有惯例）。'],
  [/doc-converter/i, '子代理', 'Word 流水线收尾：HTML → docx，并打开预览。'],
  [/playwright/i, '技能', '开一个真浏览器：照着页面点、填表、截图。'],
  [/pocket|口袋/i, '技能', '操作本机口袋服务：存图、查收藏、跑脚本。'],
  [/资料库|library/i, '技能', '在资料库里建、改、搜、分享文档和表格。'],
];
function hwGlHit(tbl, name) {
  const k = String(name || '');
  for (let i = 0; i < tbl.length; i++) if (tbl[i][0].test(k)) return tbl[i];
  return null;
}
function renderHWGloss() {
  const box = $('hwgBody');
  if (!box) return;
  const d = HR.data || {}, mo = d.money || {};
  const cur = mo.currency || '¥';
  const rows = (mo.rows || []).filter(r => r && r.model);
  const totTok = rows.reduce((s, r) => s + (r.total || 0), 0);

  // 模型按 token 从多到少：这一栏要答的是「钱花给谁了」，字母序看不出主次。
  const msHtml = rows.slice().sort((a, b) => (b.total || 0) - (a.total || 0)).map(r => {
    const meta = hwGlHit(HW_GL_M, r.model);
    // 三态：正数 / 0（免费档）/ null（单价表里没这档）。null 不能当 0 ——
    // 「不知道花了多少」和「一分没花」是两件事，写成 0 点会把账算错。
    const priced = r.points != null;
    const pts = Number(r.points) || 0;
    const money = !priced ? '未定价'
      : (pts > 0 ? hrN(Math.round(pts)) + ' 点'
        : (r.cost != null && Number(r.cost) > 0 ? cur + Number(r.cost).toFixed(2) : '0 点'));
    const bits = [];
    if (priced && pts > 0 && r.cost != null) bits.push(cur + Number(r.cost).toFixed(2));
    if (!priced) bits.push('单价表里没这档');
    if (totTok && r.total) {
      const pc = r.total / totTok * 100;
      bits.push((pc < 1 ? '<1%' : Math.round(pc) + '%') + ' token');
    }
    if (!meta) bits.push('厂商表里没记');
    return '<div class="hw-gl-i' + (priced && pts > 0 ? '' : ' off') + '">'
      + '<span class="hw-gl-n"><b>' + esc(r.model) + '</b>'
      + (meta ? '<i>' + esc(meta[1] + ' · ' + meta[2]) + '</i>' : '') + '</span>'
      + '<span class="hw-gl-v">' + esc(money)
      + (bits.length ? '<br>' + esc(bits.join(' · ')) : '') + '</span>'
      + '<span class="hw-gl-d">'
      + esc(meta ? meta[3] : '这个模型的厂商和定位还没写进表里；数字是真的，解释暂时缺。')
      + '</span></div>';
  }).join('');

  const ind = {};
  (d.clients || []).forEach(c => (c.kids || []).forEach(k => {
    if (k.kind !== 'mode' && k.kind !== 'expert' && k.kind !== 'agent') return;
    const nm = String(k.name || '').trim();
    if (!nm) return;
    const e = ind[nm] = ind[nm] || { n: 0, kind: k.kind };
    e.n += Number(k.n) || 0;
  }));
  const list = Object.keys(ind).map(nm => ({ nm: nm, n: ind[nm].n, kind: ind[nm].kind }))
    .sort((a, b) => b.n - a.n);
  // 子代理不一定每次都被派出去，但人会在日志里看见它们 —— 补三条「是什么」，
  // 次数写「没跑过」，不假装有数据。
  ['Explore', 'general-purpose', 'sheet-agent'].forEach(nm => {
    if (!ind[nm]) list.push({ nm: nm, n: 0, kind: 'agent' });
  });
  const KIND_T = { mode: '模式', expert: '专家', agent: '子代理' };
  const asHtml = list.map(a => {
    const meta = hwGlHit(HW_GL_A, a.nm);
    const tag = (meta && meta[1]) || KIND_T[a.kind] || '';
    return '<div class="hw-gl-i' + (a.n > 0 ? '' : ' off') + '">'
      + '<span class="hw-gl-n"><b>' + esc(a.nm) + '</b>'
      + (tag ? '<i>' + esc(tag) + '</i>' : '') + '</span>'
      + '<span class="hw-gl-v">' + (a.n > 0 ? esc(hrN(a.n)) + ' 次' : '没跑过') + '</span>'
      + '<span class="hw-gl-d">'
      + esc(meta ? meta[2] : '还没写简介；名字来自会话日志里真实的调用记录。')
      + '</span></div>';
  }).join('');

  // 数据定时刷新会把 innerHTML 重建一遍：不接住 scrollTop，正在往下翻的人
  // 每次刷新都被弹回第一条。接住再放回去，翻到哪还在哪。
  const keepTop = box.scrollTop;
  const st = $('hwgStat');
  if (st) {
    st.textContent = rows.length
      ? rows.length + ' 个模型 · ' + list.length + ' 个 Agent'
      : '—';
  }
  if (!rows.length && !list.length) {
    box.innerHTML = '<div class="hr-empty" style="padding:12px 0"><span>还没读到数据</span></div>';
    return;
  }
  box.innerHTML =
    (rows.length
      ? '<div class="hw-gl-sec">模型<em>按烧掉的 token 排</em></div>' + msHtml
      : '')
    + '<div class="hw-gl-sec">Agent<em>谁在替你干活</em></div>' + asHtml;
  box.scrollTop = keepTop;
}

function renderHWPocket() {
  const box = $('hpkBody'), stat = $('hpkStat');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; if (stat) stat.textContent = '—'; return; }
  const rows = ((HR.data && HR.data.pocket) || {}).scripts || [];
  if (!rows.length) {
    box.innerHTML = '<div class="hr-empty"><span>还没有脚本运行记录</span></div>';
    if (stat) stat.textContent = '—';
    return;
  }
  const fail = rows.reduce((n, r) => n + (r.fail || 0), 0);
  if (stat) stat.textContent = rows.length + ' 个脚本' + (fail ? ' · 失败 ' + fail : '');
  box.innerHTML = '<table class="hw-tbl"><thead><tr><th>脚本</th><th>次数</th>'
    + '<th>失败</th><th>最近</th></tr></thead><tbody>'
    + rows.map(r => '<tr><td class="hw-mono" title="' + esc(r.script) + '">'
      + '<span class="hw-mdl">' + idBadge({ name: r.script, kind: 'code' }, 'xs')
      + '<em>' + esc(r.script) + '</em></span></td>'
      + '<td>' + (r.n || 0) + '</td>'
      + '<td' + (r.fail ? '' : ' class="dash"') + '>' + (r.fail || '—') + '</td>'
      + '<td class="dash hw-mono">'
      + esc(String(r.last || '').slice(5, 16).replace('T', ' ') || '—') + '</td></tr>').join('')
    + '</tbody></table>';
}

/* 时间范围那颗 chip：四档，跟 8775 原来一致 */
function renderHWRange() {
  const html = HR_RANGES.map(r =>
    '<button type="button" class="hw-rg' + (r[0] === HR.range ? ' on' : '') + '"'
    + ' data-hwrange="' + r[0] + '" aria-pressed="' + (r[0] === HR.range) + '">'
    + r[1] + '</button>').join('');
  // 两处都要画：巡检「这台机器」一份，本机工作「花费与用量」一份（同一份状态，两个出口）
  ['hwRng', 'hwRng2', 'hwRng3'].forEach(id => {
    const box = $(id);
    if (box) box.innerHTML = html;
  });
}

/* ---- 花费与用量：三个 tab ----
   花费 = 钱 / 单价 / 按模型明细（原「Token 与折算」）
   用量 = 每天烧多少 token（原「用量走势」；CPU 多折线 2026-11-21 搬去「进程消耗」）
   24 小时 = 最近 24 小时逐小时堆叠柱，能按 agent（模型）拆，也能按 token 类型拆
   三个 body 一直都在，切 tab 只切 hidden，不重渲染 —— 数据是同一份，重画纯浪费。 */
const HWTAB_BODY = [['cost', 'hwtBody', 'hwtStat'], ['use', 'hwcBody', 'hwcStat'],
  ['hour', 'hwhBody', 'hwhStat'], ['quota', 'hwqBody', 'hwqStat'],
  ['gloss', 'hwgBody', 'hwgStat']];
function applyHWTab() {
  const tab = HWTAB_BODY.some(x => x[0] === HW.tab) ? HW.tab : 'cost';
  [].forEach.call(document.querySelectorAll('#hwTab button'), b => {
    const on = b.dataset.hwtab === tab;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
  HWTAB_BODY.forEach(([k, body, stat]) => {
    const b = $(body), s = $(stat);
    if (b) b.hidden = k !== tab;
    if (s) s.hidden = k !== tab;   // 卡头那行统计跟着 tab 走，别三个数字挤在一起
  });
  // 时间范围（今天 / 7 天 / 30 天）对逐小时图没有意义：那张图按「某一天 0-23 点」画，
  // 日期在图上自己翻，留着 chip 会让人以为点 30 天就会画 30 天。额度那档固定 90 天，同理。
  const rg = $('hwRng2');
  if (rg) rg.classList.toggle('off', tab === 'hour' || tab === 'quota');
}
function setHWTab(v) {
  HW.tab = HWTAB_BODY.some(x => x[0] === v) ? v : 'cost';
  try { localStorage.setItem('dash_hwtab', HW.tab); } catch (e) { }
  applyHWTab();
}
function setHWMode(v) {
  HW.hmode = v === 'type' ? 'type' : (v === 'agent' ? 'agent' : 'model');
  try { localStorage.setItem('dash_hwmode', HW.hmode); } catch (e) { }
  renderHWHour();
}
/* 日期条：-1 = 前一天（更早）/ 1 = 后一天 / 0 = 回到今天。
   翻的是「有账的日子」，不是日历 —— 中间断了三天就直接跳到上一个有数据的天。 */
async function setHWDay(dir) {
  const src = hwHourSrc();
  const today = src.today;
  if (String(dir) === '0') { if (HW.hday) { HW.hday = ''; await hwHourLoad(today); } return; }
  const list = (src.days && src.days.length) ? src.days : [today];
  let i = list.indexOf(src.day);
  if (i < 0) i = 0;
  const nxt = list[i + (String(dir) === '-1' ? 1 : -1)];
  if (!nxt || nxt === src.day) return;
  await hwHourLoad(nxt);
}

/* ---- 中台在做的事：任务 / 口袋脚本 ----
   任务 = 中台各插件现算的账（S.worklog，按插件分栏：可搜、可切表格 / 流水、可展开）
   口袋脚本 = pocket.jsonl 按脚本归的类（HR.data.pocket.scripts：次数 / 失败 / 最近）
      —— 这一档只有口袋有，别的插件没有「脚本」这个概念，所以 tab 名写清归属。
   两套控件（筛选条、表头、列表、页脚）都是卡的直接子元素，切 tab 就整组 hidden，
   这样表格 / 流水视图的 CSS 一条都不用动。 */
function applyPKTab() {
  const script = PK.tab === 'script';
  [].forEach.call(document.querySelectorAll('#pkTab button'), b => {
    const on = (b.dataset.pktab === 'script') === script;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
  ['pkPlug', 'pkBar', 'pkHead', 'wlList', 'pkFoot'].forEach(id => {
    const el = $(id);
    if (el) el.hidden = script;
  });
  const body = $('hpkBody');
  if (body) body.hidden = !script;
  const st = $('wlStat'), sc = $('hpkStat');
  if (st) st.hidden = script;
  if (sc) sc.hidden = !script;
}
function setPKTab(v) {
  PK.tab = v === 'script' ? 'script' : 'task';
  try { localStorage.setItem('dash_pktab', PK.tab); } catch (e) { }
  applyPKTab();
}

/* ---- 本体启停（2026-12-04）----
   数据：S.lifecycle（/api/dash 的 lifecycle 段，源头 _本机工作/本体事件.jsonl）。
   口径：boots = 窗口内服务启动次数；crashes = 上一段没跟 quit 就重启了（换版本的那种
   断开不算）；uptime_avg = 已收尾会话的平均连续运行时长；running = 当前这一段。 */
function lcDur(sec) {
  const n = Math.max(0, Math.round(sec || 0));
  if (n < 60) return n + ' 秒';
  if (n < 3600) return Math.round(n / 60) + ' 分';
  if (n < 86400) {
    const h = Math.floor(n / 3600), m = Math.round((n % 3600) / 60);
    return h + ' 时' + (m ? ' ' + m + ' 分' : '');
  }
  const d = Math.floor(n / 86400), h = Math.round((n % 86400) / 3600);
  return d + ' 天' + (h ? ' ' + h + ' 时' : '');
}
function lcYmd(d) {
  const p = n => (n < 10 ? '0' : '') + n;
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
}
function renderLife() {
  const L = (S && S.lifecycle) || null;
  const kpi = $('lifeKpi'), band = $('lifeBand'), axis = $('lifeAxis');
  const list = $('lifeList'), foot = $('lifeFoot'), stat = $('lifeStat'), tip = $('lifeBandTip');
  if (!kpi) return;
  if (!L) {
    kpi.innerHTML = '';
    band.innerHTML = '<div class="lc-empty">本体还没记过启停（这张卡要有过一次启动之后才有账）</div>';
    axis.innerHTML = ''; list.innerHTML = ''; foot.textContent = '';
    if (stat) stat.textContent = '—';
    return;
  }
  const run = L.running || null;
  if (stat) {
    stat.textContent = run
      ? '在跑 ' + lcDur(run.secs) + ' · v' + (run.ver || L.ver || '')
      : '未在跑 · v' + (L.ver || '');
  }

  // —— 四格 KPI：启动 / 崩溃 / 平均连续 / 换版本
  const cells = [
    { k: '启动', v: L.boots || 0, u: ' 次', s: '近 ' + (L.days || 30) + ' 天',
      cls: '' },
    { k: '崩溃', v: L.crashes || 0, u: ' 次', s: (L.crashes ? '没跟正常退出就重启了' : '一次没崩'),
      cls: L.crashes > 2 ? 'bad' : (L.crashes ? 'warn' : 'ok') },
    { k: '平均连续', v: lcDur(L.uptime_avg), u: '', s: '最长 ' + lcDur(L.uptime_max),
      cls: '' },
    { k: '换版本', v: L.updates || 0, u: ' 次', s: '现 v' + (L.ver || '—'),
      cls: L.updates > 5 ? 'warn' : '' }
  ];
  kpi.innerHTML = cells.map(c =>
    '<div class="lc-k ' + c.cls + '"><b>' + esc(c.v) + esc(c.u) + '</b>'
    + '<span>' + esc(c.k) + ' · ' + esc(c.s) + '</span></div>').join('');

  // —— 30 天在线带：按日历补齐（没启动的那天也得留个缺口，不能把日子挤掉）
  const map = {};
  (L.days_arr || []).forEach(d => { map[d.d] = d; });
  const today = new Date();
  const N = Math.min(60, Math.max(7, L.days || 30));
  const bars = [];
  for (let i = N - 1; i >= 0; i--) {
    const d = new Date(today.getFullYear(), today.getMonth(), today.getDate() - i);
    const key = lcYmd(d);
    const row = map[key] || { d: key, n: 0, mins: 0 };
    bars.push({ key: key, n: row.n, mins: row.mins, today: i === 0 });
  }
  const maxMin = Math.max(60, ...bars.map(b => b.mins));
  band.innerHTML = bars.map(b => {
    // 有启动但几乎没在线（比如刚起来就换包）也要看得见：给个 6% 的底；
    // 连启动都没有的那天才算「没在线」，画成 100% 高的灰底当缺口。
    const on = b.mins > 0 || b.n > 0;
    const h = on ? Math.max(6, Math.round(b.mins / maxMin * 100)) : 100;
    const cls = on ? (b.today ? 'today' : '') : 'zero';
    const t = b.key.slice(5) + ' · 启动 ' + b.n + ' 次 · 在线 ' + lcDur(b.mins * 60);
    return '<div class="lc-b ' + cls + '" title="' + esc(t) + '" style="height:' + h + '%">'
      + '<i style="opacity:' + (on ? Math.min(.95, .35 + b.mins / maxMin * .6).toFixed(2) : 1) + '"></i>'
      + '</div>';
  }).join('');
  axis.innerHTML = bars.map((b, i) => '<span>' +
    (i === 0 || i === bars.length - 1 || i === Math.floor(bars.length / 2) ? b.key.slice(5) : '') +
    '</span>').join('');
  if (tip) {
    const off = bars.filter(b => b.mins === 0 && b.n === 0).length;
    tip.textContent = off ? off + ' 天没在线' : '每天都开着';
  }

  // —— 最近事件：一条启动一段，`secs` 是这一段跑了多久
  const evs = (L.events || []).slice(0, 9);
  if (!evs.length) {
    list.innerHTML = '<div class="lc-empty">还没有事件记录。</div>';
  } else {
    list.innerHTML = evs.map(e => {
      const isApp = e.role === 'app';
      const crash = !isApp && !e.ok && e.secs != null;
      const badge = isApp ? '桌面壳' : (crash ? '崩了' : (e.ok ? '正常退出' : '在跑'));
      const bcls = isApp ? 'app' : (crash ? 'crash' : (e.ok ? '' : 'run'));
      const dur = e.secs == null ? '在跑' : (crash ? '跑了 ' : '') + lcDur(e.secs);
      return '<div class="lc-row">'
        + '<span class="lc-t">' + esc((e.t || '').slice(5, 16)) + '</span>'
        + '<span class="lc-ev ' + bcls + '">' + esc(badge) + '</span>'
        + '<span class="lc-ver">' + esc(e.ver ? 'v' + e.ver : '') + '</span>'
        + '<span class="lc-dur">' + esc(dur) + '</span>'
        + '</div>';
    }).join('');
  }
  if (foot) {
    foot.textContent = '共 ' + (L.total || 0) + ' 段启停记录 · 文件 _本机工作/本体事件.jsonl'
      + (L.app_opens ? ' · 桌面壳开过 ' + L.app_opens + ' 次' : '');
  }
}
function renderHW() {
  hwSeedColors(HR.data);     // 先发色板：进程榜和走势图必须认同一套颜色
  renderHWRange();
  renderHWKpi(); renderHWWho(); renderHWTol(); renderHWProc(); renderHWChart();
  renderHWPrm();             // 提示词：字数 / 条数 / 活跃天数（单独一张卡）
  // 逐日 / 逐时那七张（活跃度 / 分小时 / 屏幕时间 / 提示词分时 / 链接与图片 /
  // 每条 token / 每条耗时）：吃 /api/workstat，一次拉 180 天，七张共用。
  // 只在 Agent 监控页拉 —— 首页和巡检页没这七张卡，不该替它们付这份开销。
  if (VIEW_PAGE === 'host') loadHS();
  // 母任务（2026-11-25）：紧挨着 Agent 监控那张，吃 /api/tasks —— 它比 workstat
  // 便宜（增量扫会话库 + 6 秒缓存），但也不必替首页/巡检页拉。
  if (VIEW_PAGE === 'host') loadTSK();
  // WorkBuddy 后台任务（2026-12-23）：独立轻量接口，不搭 overview 的慢车
  if (VIEW_PAGE === 'host') loadWBT();
  // 今天内存曲线（2026-11-29）：一天的桶，5 分钟才一笔，60 秒刷一次足够；
  // 走巡检的接口，跟 /api/overview 那套不是一条路 —— 中台重启也不该让它空着。
  if (VIEW_PAGE === 'ops') loadMemDay();
  renderTSK();
  renderHWHour();
  renderHWQuota();
  renderHWGloss();
  renderHWBil();             // 计费账号：官方余额 / 账单 + 跟估算对账
  renderMSpec();
  renderHwkSubs();           // 「这台机器」卡下面那两个折叠栏（规格摘要 / 展开的规格表）
  renderHWPocket();
  paintHostCaps();           // 本机工作卡头那两枚胶囊（磁盘/内存）—— 同一份机器数据
  renderLife();              // 本体启停：只吃 /api/dash 的 lifecycle 段，巡检页才有
}
/* 本机工作卡头的两枚胶囊：磁盘 / 内存。
   只报两个数，详细版（趋势、外置盘、网络、功耗、显存、CPU 核数）全在巡检
   「这台机器」那张卡里，点胶囊就过去 —— 一台机器不要再画五遍。 */
function paintHostCaps() {
  const box = $('whCap');
  if (!box) return;
  const m = (HR.data || {}).machine || {};
  const disk = m.disk || {}, mem = m.mem || {};
  const href = pageHref('ops', 'hwkpi');
  const paint = (el, v) => {
    if (!el) return;
    const ok = v != null && isFinite(v);
    el.querySelector('b').textContent = ok ? Math.round(v) + '%' : '—';
    // 阈值跟巡检判据同口径：85 黄、92 红
    el.className = 'hcp' + (!ok ? ' off' : (v >= 92 ? ' bad' : (v >= 85 ? ' warn' : '')));
    if (el.getAttribute('href') !== href) el.setAttribute('href', href);
  };
  paint($('capDisk'), disk.disk_pct);
  paint($('capMem'), mem.mem_pct);
  box.hidden = !(disk.disk_pct != null || mem.mem_pct != null);
}
/* 机器规格的搜索框：只重画列表，不重建输入框 —— 重建会丢焦点，
   中文输入法还在组字时被换掉就直接丢字。 */
document.addEventListener('input', e => {
  if (!e.target) return;
  if (e.target.id === 'msQ') {
    MS.q = e.target.value || '';
    msPaintList();
  } else if (e.target.id === 'msSvcQ') {
    MS.sq = e.target.value || '';
    msPaintSvc();
  }
});

/* 五张卡上的点：客户端 chip / 折叠客户端 / 折叠类别。挂 document 上，
   卡片被页面视图搬来搬去也不会丢监听。 */
document.addEventListener('click', e => {
  const ptb = e.target.closest('[data-pktab]');
  if (ptb) { setPKTab(ptb.dataset.pktab); return; }
  const tb = e.target.closest('[data-hwtab]');
  if (tb) { setHWTab(tb.dataset.hwtab); return; }
  const hm = e.target.closest('[data-hwmode]');
  if (hm) { setHWMode(hm.dataset.hwmode); return; }
  const hd = e.target.closest('[data-hwday]');
  if (hd) { setHWDay(hd.dataset.hwday); return; }
  const pm = e.target.closest('[data-hwpm]');
  if (pm) { setHwpMetric(pm.dataset.hwpm); return; }
  // 今天内存曲线：‹ › 翻日子；点中间的日期回今天
  const mdd = e.target.closest('[data-mdd]');
  if (mdd) { if (!mdd.disabled) mdShift(Number(mdd.dataset.mdd)); return; }
  const mdt = e.target.closest('#mdDate');
  if (mdt) { if (MD.date) { MD.date = ''; loadMemDay(true); } return; }
  const mt = e.target.closest('[data-mstab]');
  if (mt) { setMSTab(mt.dataset.mstab); return; }
  const ms = e.target.closest('[data-mssrc]');
  if (ms) {
    const v = ms.dataset.mssrc;
    if (v && v !== MS.src) {
      MS.src = v;
      try { localStorage.setItem('dash_mssrc', v); } catch (err) { }
      renderMSSw(HR.data || {});
    }
    return;
  }
  const mj = e.target.closest('[data-msjump]');
  if (mj) {
    const k = mj.dataset.msjump;
    if (k === 'svc') { setMSTab('svc'); return; }
    MS.src = (k === 'cmd' ? 'cmd' : 'app');
    try { localStorage.setItem('dash_mssrc', MS.src); } catch (err) { }
    renderMSSw(HR.data || {});
    setMSTab('sw');
    return;
  }
  const rg = e.target.closest('[data-hwrange]');
  if (rg) {
    const v = rg.dataset.hwrange;
    if (v && v !== HR.range) {
      HR.range = v;
      HR.userRange = true;             // 人自己选的，别再被空窗口自愈改掉
      try { localStorage.setItem('dash_hwrange', v); } catch (err) { }
      HR.at = 0;                       // 缓存作废，立刻按新范围重拉
      renderHWRange();
      loadHostRes(true);
    }
    return;
  }
  const chip = e.target.closest('[data-hwcl]');
  if (chip) { HW.client = chip.dataset.hwcl; renderHWWho(); return; }
  // 类别筛选：再点一次就关掉；全关说明只想看空的，那就别关最后一类
  const kc = e.target.closest('[data-hwkind]');
  if (kc) {
    const k = kc.dataset.hwkind;
    if (HW.kinds.has(k)) {
      if (HW.kinds.size > 1) HW.kinds.delete(k);
    } else HW.kinds.add(k);
    hwKindSave();
    renderHWWho();
    return;
  }
  const head = e.target.closest('[data-hwclopen]');
  if (head) {
    HW.touched = true;                 // 用户自己点过，就不再默认展开第一个
    const id = head.dataset.hwclopen;
    if (HW.open.has(id)) HW.open.delete(id); else HW.open.add(id);
    renderHWWho();
    return;
  }
  const kg = e.target.closest('[data-hwkg]');
  if (kg) {
    const id = kg.dataset.hwkg;
    if (HW.closed.has(id)) HW.closed.delete(id); else HW.closed.add(id);
    renderHWWho();
  }
});

/* 筛选 chips 由后端给的 worklog.clients 生成 —— 多接一个客户端（Trae /
   Cursor…）这里自动多一颗，不用改页面代码。 */
function whChips(all, w) {
  const chips = [{ k: 'all', label: '全部', n: all.length }];
  // 「进行中」排在最前：正在跑的那几行才是这张卡要回答的问题，
  // 客户端筛选是「谁干的」，这是「还在干」—— 两种维度，各一颗。
  const nRun = all.filter(it => it.status === 'run').length;
  if (nRun) chips.push({ k: '__run', label: '进行中', n: nRun, run: true });
  (w.clients || []).forEach(c => {
    const name = c.name || '手记';        // 老数据可能是空名，别显示成「未标来源」
    chips.push({ k: name, label: name, n: c.n });
  });
  return chips;
}

function renderHost() {
  // 流水表头只在流水档出现。必须放在最前面：下面几档各有各的 return，
  // 放在后面的话「流水 → 谁在干活 / 合表 / 任务清单」会把它留在页面上。
  const flowHead0 = $('whFlowHead');
  if (flowHead0 && whView !== 'flow') flowHead0.hidden = true;
  // 任务清单吃 /api/tasks，跟下面那份 worklog 也不同源，整块交给 renderTasks
  // （它自己会写卡头统计、agent 标签、列表 / 甘特）。切走时下面照旧重建。
  if (whView === 'tasks') {
    const t = $('whTabs'); if (t) t.innerHTML = '';   // 这一档的标签在 atk-bar 里，卡头这一行留空
    if (!ATK.at || Date.now() - ATK.at > 25000) loadTasks();
    renderTasks();
    return;
  }
  // 谁在干活吃的是 /api/overview（clients），跟表格 / 流水那份 worklog 不同源，
  // 所以这一档的筛选条、统计、列表全交给 renderHWWho；切走时下面照旧重建。
  if (whView === 'who') { renderHWWho(); return; }
  // 合表（第五档）：行还是 worklog.host，客户端聚合成借 /api/overview 那份，
  // 自己一套渲染（选列 / 排序 / 拖宽），整块交给 renderWhSmart。
  if (whView === 'smart') { renderWhSmart(); return; }
  const w = (S && S.worklog) || {};
  const all = w.host || [];
  const chips = whChips(all, w);
  if (whFilter !== 'all' && !chips.some(c => c.k === whFilter)) whFilter = 'all';
  $('whTabs').innerHTML = chips.map(c =>
    `<button type="button" class="wl-tab${c.k === whFilter ? ' on' : ''}${c.run ? ' run' : ''}" data-wh="${esc(c.k)}">`
    + `<span class="d"></span>${esc(c.label)}<span class="n">${c.n}</span></button>`).join('');
  // 卡头：总数 + 「几个在跑」。进行中的数另外算一遍，不靠客户端分栏去凑
  const nRun = all.filter(it => it.status === 'run').length;
  $('whStat').innerHTML = all.length
    ? all.length + ' 条' + (nRun ? `<b class="wh-live"><i></i>${nRun} 个在跑</b>` : '')
    : '—';
  const list = whFilter === '__run' ? all.filter(it => it.status === 'run')
    : whFilter === 'all' ? all : all.filter(it => whKind(it) === whFilter);
  const empty = `<div class="wl-empty">${whFilter === 'all'
    ? '这两天电脑上没别的活'
    : whFilter === '__run' ? '现在没有在跑的任务' : '这个客户端这两天没记录'}</div>`;

  let html = '';
  // 流水表头只在流水档出现（别的档位它只会是一条空白的横杠）
  const flowHead = $('whFlowHead');
  if (flowHead) flowHead.hidden = whView !== 'flow';
  if (whView === 'flow') {
    whfBind(); whfGrid();
    const vis = whOpen ? list : list.slice(0, WH_PAGE);
    html = vis.length
      ? `<div class="wl-flow">${vis.map(whFlowRow).join('')}</div>` : empty;
  } else {
    // 先分组再边走边截：收起时不留一个底下一行都没有的日期条
    const order = [], byDay = new Map();
    list.forEach(it => {
      const k = wlDayKey(it);
      if (!byDay.has(k)) { byDay.set(k, []); order.push(k); }
      byDay.get(k).push(it);
    });
    let left = whOpen ? Infinity : WH_PAGE;
    order.forEach(k => {
      if (left <= 0) return;
      const rows = byDay.get(k), vis = rows.slice(0, left);
      if (!vis.length) return;
      left -= vis.length;
      html += `<div class="wl-day"><span>${esc(wlDayLabel(k))}</span><span class="ln"></span>`
        + `<span class="ct">${rows.length} 条</span></div>`
        + vis.map(it => whTableRow(it, k)).join('');
    });
    html = html || empty;
  }
  // 进行中那条的进度条是实时账（12.1% → 12.2%），而它每秒已经由本地定时器
  // 推着走了，不值得为 0.1% 重建整块列表。形状里抹掉这个小数，结构不变就不重画。
  setHTML($('whList'), html,
    html.replace(/--p:[\d.]+%/g, '--p:#')
        .replace(/aria-valuenow="\d+"/g, 'aria-valuenow="#"')
        .replace(/title="[^"]*已跑[^"]*"/g, 'title="#"')  // 「已跑 21s（1%）」也是秒级账，且各档前缀不同
        .replace(/<em data-rt="\d+">[^<]*<\/em>/g, '<em data-rt="#"></em>'));  // 同理：时长文本每秒自己走

  // 表格档：表头 / 列宽跟着这一次的行重建（筛选、刷新后列序和宽度都还在）
  if (whView === 'table') { whtBind(); whtApply(); }

  const more = $('whMore');
  more.hidden = list.length <= WH_PAGE;
  more.textContent = whOpen ? '收起列表' : `展开全部 ${list.length} 条`;
  kickLive(nRun);
}

/* 进行中的行要「跑完就变回成功」：整页 60 秒刷一次太慢，看着像卡住。
   有活的时候另开一条 15 秒的快刷，**只在「谁在跑」这份名单变了才重绘** ——
   否则展开的行、滚到一半的位置每 15 秒被打断一次，比不准更烦人。 */
let liveTimer = null, liveSig = '';
function kickLive(nRun) {
  const sig = () => ((S && S.worklog && S.worklog.host) || [])
    .filter(x => x.status === 'run').map(x => x.id).sort().join('|');
  if (!liveSig) liveSig = sig();
  if (!nRun) {
    if (liveTimer) { clearInterval(liveTimer); liveTimer = null; }
    liveSig = '';
    return;
  }
  if (liveTimer) return;
  liveTimer = setInterval(async () => {
    if (document.hidden) return;
    const card = document.querySelector('.card.whost');
    if (!card || card.offsetParent === null) return;    // 已经翻到别的页了
    try {
      const d = await api('/api/dash');
      const wl = d.worklog || { host: [] };
      const runs = (wl.host || []).filter(x => x.status === 'run');
      const now = runs.map(x => x.id).sort().join('|');
      if (now !== liveSig) {           // 有人开始 / 结束了才重绘
        liveSig = now;
        S.worklog = wl;
        renderHost();
      }
      if (!runs.length) { clearInterval(liveTimer); liveTimer = null; liveSig = ''; }
    } catch (e) { /* 快刷失败不打扰：下一次整页轮询会补上 */ }
  }, 15000);
}


/* ---- WorkBuddy 后台任务（2026-12-23）----
   数据走 /api/wbtasks，跟 /api/overview 分开：overview 慢，后台任务不该被它拖住。
   服务端落 _本机工作/后台任务.jsonl，页面只显示运行中 + 最近结束。 */
const WBT = { at: 0, data: null, err: '', loading: false, tab: 'running', proj: '' };
async function loadWBT(force) {
  if (WBT.loading) return;
  if (!force && WBT.at && Date.now() - WBT.at < 20000) { renderWBT(); return; }
  WBT.loading = true;
  try {
    const d = await api('/api/wbtasks' + (force ? '?fresh=1' : ''), { timeout: 30000 });
    if (!d || d.ok === false) throw new Error((d && d.error) || '后台任务读取失败');
    WBT.data = d; WBT.err = '';
    fillWBTProjects(d);
  } catch (e) {
    WBT.err = e.message || '读取失败';
  }
  WBT.at = Date.now();
  WBT.loading = false;
  renderWBT();
}
function fillWBTProjects(d) {
  const sel = $('wbtProj');
  if (!sel) return;
  const cur = WBT.proj, list = d.projects || [];
  sel.innerHTML = '<option value="">全部项目</option>' + list.map(function (p) {
    return '<option value="' + esc(p) + '"' + (p === cur ? ' selected' : '') + '>' + esc(p) + '</option>';
  }).join('');
  sel.value = cur;
}
function wbtDur(sec) {
  const s = Math.max(0, Math.round(Number(sec) || 0));
  if (s >= 86400) return Math.floor(s / 86400) + '天' + Math.floor((s % 86400) / 3600) + '时';
  if (s >= 3600) return Math.floor(s / 3600) + 'h' + String(Math.floor((s % 3600) / 60)).padStart(2, '0') + 'm';
  if (s >= 60) return Math.floor(s / 60) + '分' + String(s % 60).padStart(2, '0') + '秒';
  return s + '秒';
}
function wbtRows(d) {
  if (WBT.tab === 'history') return d.history || [];
  if (WBT.tab === 'recent') return d.recent || [];
  return d.running || [];
}
function renderWBT() {
  const box = $('wbtList'), stat = $('wbtStat'), foot = $('wbtFoot');
  if (!box) return;
  const d = WBT.data;
  if (!d) {
    box.innerHTML = '<div class="hr-empty"><span>' + esc(WBT.err || '读取中…') + '</span></div>';
    if (stat) stat.textContent = '—';
    return;
  }
  let rows = wbtRows(d);
  if (WBT.proj) rows = rows.filter(function (r) { return r.project === WBT.proj; });
  if (stat) stat.textContent = (d.running_n || 0) + ' 运行中 · 共 ' + (d.total || 0) + ' 条';
  if (foot) foot.textContent = '留档 ' + (d.total || 0) + ' 条 · ' + (d.projects_n || 0) + ' 个项目 · ' + (d.file || '');
  if (!rows.length) {
    box.innerHTML = '<div class="hr-empty"><span>' + (WBT.tab === 'running' ? '这会儿没有后台任务在跑' : '没有符合条件的记录') + '</span></div>';
    return;
  }
  box.innerHTML = rows.map(function (r) {
    const st = String(r.status || '');
    const cls = st === 'running' ? '' : (st === 'failed' ? 'failed' : 'done');
    const title = r.title || r.command || r.task_id;
    const meta = [r.project, r.session_title].filter(Boolean).join(' · ');
    const mem = (r.rss_mb === null || r.rss_mb === undefined) ? '' : Number(r.rss_mb).toFixed(1) + ' MB';
    return '<div class="wbt-row ' + cls + '" title="' + esc(r.command || title) + '">'
      + '<i class="dt"></i>'
      + '<span class="tt"><b>' + esc(title) + '</b>'
      + '<span class="wbt-meta">' + esc(meta || (r.command || ('任务 ' + r.task_id))) + '</span></span>'
      + '<span class="el"><span>' + esc(wbtDur(r.elapsed_sec)) + '</span>' + (mem ? '<span class="mem">' + esc(mem) + '</span>' : '') + '</span></div>';
  }).join('');
}

$('wbtTabs') && $('wbtTabs').addEventListener('click', function (e) {
  const b = e.target.closest('button[data-wbttab]');
  if (!b) return;
  WBT.tab = b.dataset.wbttab;
  [].forEach.call(this.querySelectorAll('button'), x => x.classList.toggle('on', x === b));
  renderWBT();
});
$('wbtProj') && $('wbtProj').addEventListener('change', function (e) {
  WBT.proj = e.target.value; renderWBT();
});
$('wbtRefresh') && $('wbtRefresh').addEventListener('click', function (e) {
  e.preventDefault(); loadWBT(true);
});
