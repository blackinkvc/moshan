/* ============================================================
   第五档：合表（2026-11-21 实装，原型见 _test/合表原型.html）
   ------------------------------------------------------------
   前四档是四种「排法」，合表是同一份数据的一张可配列的表：
     行   = 本机工作的一轮（/api/dash 的 worklog.host）
     列   = 四个档位里出现过的字段（日期/时间/状态/项目/任务/指令/详情/客户端/
            模型/token/耗时/步数/花费/…），勾哪些、怎么排、多宽都自己定
     钱   = 按 /api/overview 里每个模型的「花费 ÷ token 总量」折算（估算，
            跟「谁在干活」那张卡报的是同一本账）
   偏好记在 localStorage 的 wst.* 上（跟原型共用一套键）：
     wst.cols      勾了哪些列
     wst.order     现在这一刻的列序
     wst.baseOrder 「默认」的列序 —— 拖一次表头就把它记成新的默认
     wst.w         手动拖过的列宽
   三个词别再混：项目 = 会话所属的空间；任务 = 这条会话叫什么；
                指令 = 这一轮用户实际敲的那句话。
   ============================================================ */
const ST_COLS = [
  { k: 'date',   l: '日期',       w: 62,  min: 52 },
  { k: 'time',   l: '时间',       w: 86,  min: 62 },
  { k: 'status', l: '状态',       w: 80,  min: 56 },
  { k: 'proj',   l: '项目',       w: 128, min: 70 },
  { k: 'stitle', l: '任务',       w: 236, min: 120 },
  { k: 'task',   l: '指令',       w: 280, min: 150, grow: 1 },
  { k: 'detail', l: '详情',       w: 210, min: 110 },
  { k: 'client', l: '客户端',     w: 118, min: 76 },
  { k: 'model',  l: '模型',       w: 130, min: 78 },
  { k: 'tok',    l: 'token',      w: 90,  min: 60, num: 1 },
  { k: 'dur',    l: '耗时',       w: 68,  min: 50, num: 1 },
  { k: 'steps',  l: '步数',       w: 56,  min: 44, num: 1 },
  { k: 'cost',   l: '花费',       w: 78,  min: 54, num: 1 },
  { k: 'src',    l: '来源',       w: 86,  min: 66 },
  { k: 'ctx',    l: '上下文',     w: 132, min: 80 },
  { k: 'tin',    l: '输入',       w: 86,  min: 58, num: 1 },
  { k: 'tout',   l: '输出',       w: 74,  min: 52, num: 1 },
  { k: 'tcache', l: '缓存命中',   w: 88,  min: 58, num: 1 },
  { k: 'ccall',  l: '客户端调用', w: 96,  min: 64, num: 1 },
  { k: 'ctok',   l: '客户端token', w: 104, min: 64, num: 1 },
  { k: 'cshare', l: '占比',       w: 96,  min: 64 },
  { k: 'ckinds', l: '客户端构成', w: 196, min: 110 }
];
const ST_DEF_ON = ['date', 'time', 'status', 'proj', 'stitle', 'task', 'detail',
                   'client', 'model', 'tok', 'dur', 'steps', 'cost'];
/* 列的语义改过（「任务」→「指令」、项目改指向空间、新增「任务」列）：
   老浏览器里存的列集合和列序会把新默认顶掉，版本号不匹配就整批丢掉重来。 */
const ST_VER = '2026-11-21c';
const stLS = {
  get(k, d) { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) : d; } catch (e) { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { /* 无痕模式 */ } }
};
if (stLS.get('wst.ver', '') !== ST_VER) {
  ['wst.cols', 'wst.order', 'wst.baseOrder', 'wst.w'].forEach(k => {
    try { localStorage.removeItem(k); } catch (e) { }
  });
  stLS.set('wst.ver', ST_VER);
}
const stFillOrder = src => {
  const s = (Array.isArray(src) ? src : []).filter(k => ST_COLS.some(c => c.k === k));
  ST_COLS.forEach(c => { if (!s.includes(c.k)) s.push(c.k); });
  return s;
};
const ST_FAB = ST_COLS.map(c => c.k);          // 出厂列序，只给「恢复出厂列序」用
const _stOrd = stLS.get('wst.order', null);
let stBase = stFillOrder(stLS.get('wst.baseOrder', null) || _stOrd);
let stOrder = stFillOrder(_stOrd || stBase);
stLS.set('wst.baseOrder', stBase);             // 这一次就把「现在这份」钉成默认
const _stOn = stLS.get('wst.cols', ST_DEF_ON.slice());
let stOn = (Array.isArray(_stOn) ? _stOn : ST_DEF_ON).filter(k => ST_COLS.some(c => c.k === k));
if (!stOn.length) stOn = ST_DEF_ON.slice();
let stW = stLS.get('wst.w', {});
if (!stW || typeof stW !== 'object') stW = {};

const ST = {
  sort: { k: 'time', dir: -1 },
  q: '', open: new Set(),
  rows: [], byClient: {}, rate: {}, cur: '¥', at: ''
};

/* ---- 数据派生（每次渲染重建：worklog 是每次 /api/dash 刷新的新对象） ---- */
function stLoad() {
  const w = (S && S.worklog) || {};
  ST.rows = (w.host || []).map((r, i) => Object.assign({}, r, { _i: i }));
  ST.at = w.at || '';
  const ov = HR.data || {};
  const mo = ov.money || {};
  ST.cur = mo.currency || '¥';
  // 每个模型的「每 token 多少钱」= 这段时间这个模型的花费 ÷ 它的 token 总量。
  // 输入/输出单价不同，这里只取混合单价（列头写的是「估算」），
  // 跟「谁在干活」那张卡同源，不另起一本账。
  const rate = {};
  (mo.rows || []).forEach(r => {
    const m = String(r.model || '').toLowerCase(), t = Number(r.total || 0);
    if (m && t > 0) rate[m] = (Number(r.cost) || 0) / t;
  });
  ST.rate = rate;
  const by = {};
  (ov.clients || []).forEach(c => {
    const id = String(c.id || '').toLowerCase(), nm = String(c.name || '').toLowerCase();
    if (id) by[id] = c;
    if (nm) by[nm] = c;
  });
  ST.byClient = by;
}
const stCli = n => ST.byClient[String(n == null ? '' : n).toLowerCase()] || null;

const stTok = n => {
  n = Number(n) || 0;
  if (!n) return '—';
  if (n >= 1e8) return (n / 1e8).toFixed(n >= 1e9 ? 1 : 2) + '亿';
  if (n >= 1e4) return (n / 1e4).toFixed(n >= 1e6 ? 0 : 1) + '万';
  return String(Math.round(n));
};
const stNum = n => (Number(n) || 0).toLocaleString('zh-CN');
const stDur = s => {
  s = Number(s) || 0;
  if (!s) return '';
  if (s < 60) return s + 's';
  const m = Math.floor(s / 60);
  if (m < 60) return m + 'm' + (s % 60 ? (s % 60) + 's' : '');
  return Math.floor(m / 60) + 'h' + (m % 60 ? (m % 60) + 'm' : '');
};
const stHHMM = s => String(s || '').slice(11, 16) || String(s || '').slice(5, 10);
const stModel = it => {
  const src = it.sources || [];
  const ai = src.find(x => x.kind === 'ai');
  const code = src.find(x => x.kind === 'code');
  const u = ai || code;
  return u ? { name: u.name, ai: !!ai } : null;
};
const stShortModel = n => {
  n = String(n || '').trim();
  if (!n) return '';
  const low = n.toLowerCase();
  if (low.includes('deepseek')) { const m = n.match(/v?(\d+(?:\.\d+)?)/); return 'DS' + (m ? '-' + m[1] : ''); }
  if (low.includes('hunyuan') || /^hy[\d-]/i.test(n)) return 'HY' + ((n.match(/\d+/) || [''])[0]) + (/free/i.test(n) ? ' Free' : '');
  if (/^glm/i.test(n)) { const m = n.match(/(\d+(?:\.\d+)?)/); return 'GLM' + (m ? ' ' + m[1] : '') + (/flash/i.test(n) ? ' F' : ''); }
  if (/^claude/i.test(n)) { const m = n.match(/([\d.]+)/); return 'Claude' + (m ? ' ' + m[1] : ''); }
  return n.length > 11 ? n.slice(0, 10) + '…' : n;
};
const stTokOf = it => it.tokens || {};
const stTokTotal = it => Number(stTokOf(it).total || 0);
const stCost = it => {
  const m = stModel(it);
  const r = m ? (ST.rate[String(m.name).toLowerCase()] || 0) : 0;
  return r ? stTokTotal(it) * r : 0;
};
const stSteps = it => (it.children || []).length + (it.more_steps || 0);
const stProjName = it => {
  let p = String(it.project || '').trim();
  if (!p) return '';
  p = p.replace(/\d{4}[-_]\d{1,2}[-_]\d{1,2}(?:[-_ T]\d{1,2}[-:]\d{2}(?:[-:]\d{2})?)?/g, '')
       .replace(/^[-_\s]+|[-_\s]+$/g, '');
  if (p === String(it.client || '')) return '';       // 项目名跟客户端同名不算项目
  return p.length > 1 ? p : '';
};
/* 项目＝空间（个人中台 / 日程软件 / Call Recordings…），后端已按 sessions.space_id
   取好名字放在 space 里；没会话库的行（TRAE）退回老口径，但它的 project 存的是
   「证据通道名」，那不是项目，宁可空着也不往这列塞。 */
const ST_EVID = /^(进程证据|命令记录|项目会话|代理缓存|截图\s?OCR)$/;
const stSpace = it => {
  const sp = String(it.space || '').trim();
  if (sp) return sp;
  const p = stProjName(it);
  return ST_EVID.test(p) ? '' : p;
};
/* 来源：这行是从哪儿来的。四档 + 一档兜底，判定顺序不能换 ——
   1) 进程证据：TRAE 那种只有采样、没有对话的（sources 里带 code「进程证据」）
   2) 会话：有 ai source 的算正牌；**有 sid 的也算** —— sid 就是会话库那条 jsonl，
      这几轮只是没跑过模型（token 0），不能因为没 usage 就当成脚本
   3) 插件自记：pocket 自己的日志（id = pp + 日期），既不是模型会话也不是命令
   4) 命令记录：真跑过命令、有 code source 的
   5) 剩下才叫脚本 */
const stSrc = it => {
  const s = it.sources || [];
  if (s.some(x => x.kind === 'code' && /进程/.test(x.name || ''))) return '进程证据';
  if (s.some(x => x.kind === 'ai')) return '会话';
  if (it.sid) return '会话';
  if (/^pp\d/.test(String(it.id || ''))) return '插件自记';
  if (s.some(x => x.kind === 'code')) return '命令记录';
  return '脚本';
};
const ST_CK = { model: '模型', tool: '工具', skill: '技能', connector: '连接器',
  subagent: '子代理', script: '脚本', expert: '专家', mode: '模式', agent: '代理' };
const stCkAgg = it => {
  const c = stCli(it.client);
  if (!c) return null;
  const g = {};
  (c.kinds || []).forEach(x => {
    const k = ST_CK[x.kind] || x.kind || '其它';
    if (!g[k]) g[k] = { n: 0, calls: 0 };
    g[k].n++;
    g[k].calls += Number(x.n || 0);
  });
  return g;
};
const stCtx = it => {
  const f = it.facets || {}, out = [];
  if (f.mode) out.push({ k: 'mode', l: '模式', v: f.mode });
  if (f.expert) out.push({ k: 'expert', l: '专家', v: f.expert });
  if (f.agent) out.push({ k: 'agent', l: '代理', v: f.agent });
  if (f.skills && f.skills.length) out.push({ k: 'skill', l: '技能', v: [].concat(f.skills).join('、') });
  return out;
};

/* ---- 列宽 ---- */
const stScrollEl = () => $('stScroll');
const stVisCols = () => stOrder.filter(k => stOn.includes(k)).map(k => ST_COLS.find(c => c.k === k));
const stCw = k => {
  const c = ST_COLS.find(x => x.k === k);
  return Math.max(c.min, Number(stW[k]) || c.w);
};
function stApplyCols() {
  const sc = stScrollEl();
  if (!sc) return;
  const vis = stVisCols();
  const room0 = sc.clientWidth;
  if (!room0) return;                       // 卡还收着，等真正画出来再算
  const narrow = room0 < 780;
  // 窄卡：日期/时间/状态/项目/任务各收一点，把「指令」那一列推进视口 ——
  // 首页半列只有 600 多，前五列按原宽度吃满之后，指令永远在视口外，那列有数据也等于没有。
  // 日期别收太狠（收到 50px 会把「11-21」折成两行）。用户手动拖过的宽度不覆盖。
  const widths = vis.map(c => {
    let w = stCw(c.k);
    if (narrow && !stW[c.k]) {
      if (c.k === 'date') w = Math.min(w, 58);
      if (c.k === 'time') w = Math.min(w, 78);
      if (c.k === 'status') w = Math.min(w, 62);
      if (c.k === 'proj') w = Math.min(w, 74);
      if (c.k === 'stitle') w = Math.min(w, 124);
    }
    return w;
  });
  const gi = vis.findIndex(c => c.grow);
  const room = room0 - widths.reduce((a, b) => a + b, 0);
  if (gi >= 0) {
    if (room > 0) widths[gi] += room;       // 有余量：指令列吃满，表尾不留空
    else if (room < 0 && !stW[vis[gi].k]) {
      const c = vis[gi];
      widths[gi] = Math.max(c.min, widths[gi] + room);
    }
  }
  sc.style.setProperty('--cols', widths.map(w => Math.round(w) + 'px').join(' '));
  const cn = $('stColN');
  if (cn) cn.textContent = vis.length + '/' + ST_COLS.length;
}
function stRenderHead() {
  const head = $('stHead');
  if (!head) return;
  head.innerHTML = stVisCols().map(c => {
    const s = ST.sort.k === c.k;
    return `<div class="st-th${c.num ? ' num' : ''}${s ? ' sorted' : ''}" data-th="${c.k}"`
      + ` title="${esc(c.l)}：点一下按这列排序；按住列头左右拖能换位置">`
      + `<span>${esc(c.l)}</span><i class="ar">${s ? (ST.sort.dir > 0 ? '▲' : '▼') : '▼'}</i>`
      + `<i class="st-rz" data-rz="${c.k}"></i></div>`;
  }).join('');
}

/* ---- 单元格 ---- */
function stCell(it, k) {
  const T = stTokOf(it), st = it.status || 'ok';
  switch (k) {
    case 'date': {
      const d = String(it.start || it.end || '').slice(5, 10);
      return d ? `<span class="st-mono" style="color:var(--tx3);font-size:11px">${esc(d)}</span>` : '<span class="st-mut">—</span>';
    }
    case 'time': {
      const rt = (st === 'run' && it.t0) ? ` data-rt="${Number(it.t0)}"` : '';
      const d = (st === 'run') ? `<em${rt}>0s</em>`
        : (it.secs && !it.count ? `<em>${stDur(it.secs)}</em>` : '');
      return `<div class="st-tm"><b>${esc(stHHMM(it.start || it.end))}</b>${d}</div>`;
    }
    case 'client': {
      const n = it.client || '手记';
      return `<div class="st-who" title="客户端：${esc(n)}">`
        + idBadge({ name: n, kind: 'sw' }, 'sm') + `<em>${esc(n)}</em></div>`;
    }
    case 'model': {
      const m = stModel(it);
      if (!m) return '<span class="st-mut">—</span>';
      return `<div class="st-mod"${idVars(m.name, m.ai ? 'ai' : 'code')} title="${m.ai ? '模型' : '脚本'}：${esc(m.name)}">`
        + `<i class="st-dot"></i><em>${esc(stShortModel(m.name))}</em></div>`;
    }
    /* 任务 = 这条会话的名字（左侧栏那个）。同一会话的每一轮都写同一个名字，
       靠它才能看出「今天这 20 轮其实都在干同一件事」。 */
    case 'stitle': {
      let s = String(it.sess_title || it.title || '').trim();
      if (s.toLowerCase() === String(it.client || '').toLowerCase()) s = '';
      if (!s) return '<span class="st-mut">—</span>';
      return `<span class="st-ell" title="任务：${esc(s)}${it.sess_gone ? '（会话已删除）' : ''}">`
        + (it.sess_gone ? '<i class="st-gone">已删除</i>' : '') + esc(s) + '</span>';
    }
    /* 指令 = 这一轮用户敲的那句话。短句（「继续」）也照原样留着 ——
       它本来就是「在这种上下文里补一句」，改写成别的反而是伪造。 */
    case 'task': {
      const detOn = stOn.includes('detail');
      const det = String(it.detail || '');
      return `<div class="st-task">`
        + `<div class="st-t1">${st === 'run' ? '<i class="st-pulse"></i>' : ''}`
        + `<span title="${esc(it.task)}">${esc(it.task)}</span></div>`
        + ((!detOn && det) ? `<div class="st-t2" title="${esc(det)}">${esc(det)}</div>` : '')
        + `</div>`;
    }
    case 'detail': {
      const d = String(it.detail || '');
      return d ? `<span class="st-ell" style="color:var(--tx3)" title="${esc(d)}">${esc(d)}</span>` : '<span class="st-mut">—</span>';
    }
    case 'src': {
      const l = stSrc(it);
      return `<span class="st-tag${l === '会话' ? ' mode' : ' k'}">${esc(l)}</span>`;
    }
    case 'ctx': {
      const c = stCtx(it);
      if (!c.length) return '<span class="st-mut">—</span>';
      const first = c[0], rest = c.length - 1;
      return `<span class="st-ell" style="display:flex;gap:4px">`
        + `<span class="st-tag ${first.k}" title="${esc(first.l)}：${esc(first.v)}">${esc(first.v)}</span>`
        + (rest > 0 ? `<span class="st-tag k" title="${esc(c.slice(1).map(x => x.l + '：' + x.v).join('、'))}">+${rest}</span>` : '')
        + `</span>`;
    }
    case 'status': {
      const L = { run: '进行中', ok: '成功', fail: '失败', skip: '跳过' };
      return `<span class="stb ${esc(st)}"><i></i>${L[st] || st}</span>`;
    }
    case 'dur':
      return it.count > 1 ? `<span class="st-mut">×${it.count}</span>`
        : (it.secs ? `<span class="st-mono">${stDur(it.secs)}</span>` : '<span class="st-mut">—</span>');
    case 'steps': {
      const n = stSteps(it);
      return n ? `<span class="st-mono">${n}</span>` : '<span class="st-mut">—</span>';
    }
    case 'tin': return T.in ? `<span class="st-mono">${stTok(T.in)}</span>` : '<span class="st-mut">—</span>';
    case 'tout': return T.out ? `<span class="st-mono">${stTok(T.out)}</span>` : '<span class="st-mut">—</span>';
    case 'tcache': {
      if (!T.cached) return '<span class="st-mut">—</span>';
      const pct = T.in ? Math.round(T.cached / T.in * 100) : 0;
      return `<span class="st-mono" title="缓存命中 ${stNum(T.cached)}（占输入 ${pct}%）">${stTok(T.cached)}</span>`;
    }
    case 'tok': {
      const v = stTokTotal(it);
      return v ? `<b class="st-mono st-hot" style="font-weight:600">${stTok(v)}</b>` : '<span class="st-mut">—</span>';
    }
    case 'cost': {
      const c = stCost(it);
      return c ? `<span class="st-mono" title="按模型混合单价估算">${ST.cur}${c < 1 ? c.toFixed(3) : c.toFixed(2)}</span>`
        : '<span class="st-mut">—</span>';
    }
    case 'proj': {
      const p = stSpace(it);
      return p ? `<span class="st-ell" title="空间：${esc(p)}">${esc(p)}</span>` : '<span class="st-mut">—</span>';
    }
    case 'ccall': {
      const c = stCli(it.client);
      return c ? `<span class="st-mono" title="${esc(c.name)} 累计 ${stNum(c.calls)} 次调用">${stTok(c.calls)}</span>`
        : '<span class="st-mut">—</span>';
    }
    case 'ctok': {
      const c = stCli(it.client);
      if (!c) return '<span class="st-mut">—</span>';
      const v = (c.in || 0) + (c.out || 0);
      return v ? `<span class="st-mono" title="${esc(c.name)} 累计 ${stNum(v)} token">${stTok(v)}</span>`
        : '<span class="st-mut">—</span>';
    }
    case 'cshare': {
      const c = stCli(it.client), v = stTokTotal(it);
      const tot = c ? (c.in || 0) + (c.out || 0) : 0;
      if (!v || !tot) return '<span class="st-mut">—</span>';
      const pct = Math.min(100, v / tot * 100);
      return `<span style="display:flex;align-items:center;gap:6px;min-width:0">`
        + `<span class="st-barmini"><i style="width:${Math.max(1.5, pct).toFixed(1)}%"></i></span>`
        + `<span class="st-mono" style="font-size:10px;color:var(--tx3)">${pct < 0.1 ? '<0.1' : pct.toFixed(1)}%</span></span>`;
    }
    case 'ckinds': {
      const g = stCkAgg(it);
      if (!g) return '<span class="st-mut">—</span>';
      return `<span class="st-ell" style="display:flex;gap:4px">` + Object.keys(g).slice(0, 4).map(x =>
        `<span class="st-tag k" title="${esc(x)}：${g[x].n} 项 · ${stNum(g[x].calls)} 次调用">${esc(x)} ${g[x].n}</span>`
      ).join('') + `</span>`;
    }
    default: return '';
  }
}

/* ---- 行 ---- */
function stXRow(it) {
  const kids = it.children || [];
  const steps = kids.map(k => `<div class="st-step"><span class="t">${esc(stHHMM(k.start))}</span>`
    + `<span class="d" title="${esc(k.detail || '')}">${esc(k.detail || '—')}</span></div>`).join('');
  const ck = stCkAgg(it);
  const ctx = stCtx(it).map(x => `<span class="st-tag ${x.k}">${esc(x.l)} · ${esc(x.v)}</span>`).join('')
    + `<span class="st-tag k">来源 · ${esc(stSrc(it))}</span>`;
  const agg = ck ? Object.keys(ck).map(x =>
    `<span class="st-tag k" title="${esc(x)}：${ck[x].n} 项 · ${stNum(ck[x].calls)} 次调用">${esc(x)} ${ck[x].n}</span>`).join('') : '';
  const T = stTokOf(it), pj = stSpace(it);
  const tj = String(it.sess_title || it.title || '').trim();
  const more = it.more_steps ? `<div class="st-more">共 ${kids.length + it.more_steps} 步，这里列最近 ${kids.length} 步</div>` : '';
  return `<div class="st-x">`
    + (tj ? `<div class="st-xt" title="${esc(tj)}"><i>任务</i>${esc(tj)}`
      + (it.sess_gone ? '<span class="st-gone">已删除</span>' : '') + `</div>` : '')
    + (ctx ? `<div class="st-xc">${ctx}</div>` : '')
    + (agg ? `<div class="st-xc agg"><i class="st-xl">${esc(it.client || '手记')} 全部</i>${agg}</div>` : '')
    + (steps ? `<div class="st-steps">${steps}</div>` : '<div class="st-more">这轮没有分步明细（聚合记录）</div>')
    + more
    + `<div class="st-tk">`
    + `<span>输入 <b>${stNum(T.in || 0)}</b></span><span>输出 <b>${stNum(T.out || 0)}</b></span>`
    + `<span>缓存 <b>${stNum(T.cached || 0)}</b></span><span>合计 <b>${stNum(T.total || 0)}</b></span>`
    + (pj ? `<span>空间 <b>${esc(pj)}</b></span>` : '')
    + `<span>起 <b>${esc(it.start || '—')}</b>　止 <b>${esc(it.end || '—')}</b></span>`
    + `</div></div>`;
}
function stRowHTML(it) {
  const id = it.id || ('r' + it._i);
  const st = it.status || 'ok';
  const isOpen = ST.open.has(id);
  return `<div class="st-rowx${isOpen ? ' on' : ''}${st === 'run' ? ' run' : ''}" data-stid="${esc(id)}">`
    + `<div class="st-row">` + stVisCols().map(c => `<div class="st-td${c.num ? ' num' : ''} t-${c.k}">${stCell(it, c.k)}</div>`).join('') + `</div>`
    + (isOpen ? stXRow(it) : '') + `</div>`;
}

/* ---- 过滤 / 排序 ---- */
function stFiltered() {
  const k = ST.q.trim().toLowerCase();
  return ST.rows.filter(it => {
    if (whFilter === '__run') { if (it.status !== 'run') return false; }
    else if (whFilter !== 'all' && whKind(it) !== whFilter) return false;
    if (!k) return true;
    const m = stModel(it);
    // 搜索也要能搜到「任务名」和「空间」：想找「日程软件里改的那几轮」就靠这两个词
    const hay = [it.task, it.sess_title, it.title, it.detail, it.space,
                 it.project, it.client, m && m.name].join(' ').toLowerCase();
    return hay.includes(k);
  });
}
function stSorted(list) {
  const { k, dir } = ST.sort;
  const val = it => {
    switch (k) {
      case 'time': return String(it.start || '');
      case 'client': case 'model': case 'task': case 'stitle': case 'detail':
      case 'proj': case 'status': case 'src': case 'date':
        return String(k === 'model' ? ((stModel(it) || {}).name || '')
          : k === 'proj' ? stSpace(it)
          : k === 'stitle' ? (it.sess_title || it.title || '')
          : k === 'src' ? stSrc(it)
          : k === 'date' ? String(it.start || '').slice(0, 10)
          : it[k] || '');
      case 'tok': return stTokTotal(it);
      case 'tin': return Number(stTokOf(it).in || 0);
      case 'tout': return Number(stTokOf(it).out || 0);
      case 'tcache': return Number(stTokOf(it).cached || 0);
      case 'cost': return stCost(it);
      case 'dur': return Number(it.secs || 0);
      case 'steps': return stSteps(it);
      case 'ctx': return stCtx(it).length;
      case 'ccall': { const c = stCli(it.client); return c ? c.calls : 0; }
      case 'ctok': { const c = stCli(it.client); return c ? (c.in || 0) + (c.out || 0) : 0; }
      case 'cshare': {
        const c = stCli(it.client), t = c ? (c.in || 0) + (c.out || 0) : 0;
        return t ? stTokTotal(it) / t : 0;
      }
      default: return '';
    }
  };
  return list.slice().sort((a, b) => {
    const x = val(a), y = val(b);
    if (typeof x === 'number' || typeof y === 'number') return (x - y) * dir;
    return String(x).localeCompare(String(y), 'zh') * dir;
  });
}

/* ---- 渲染 ---- */
function renderWhSmart() {
  if (!HR.data) loadHostRes();              // 客户端聚合 / 单价在这份数据里
  stLoad();
  // 筛选条复用卡片原有那排客户端 chip（跟表格 / 流水共用一个 whFilter）：
  // 不另造一套 chip 样式，切档位时筛选也不会丢
  const w = (S && S.worklog) || {};
  const all = w.host || [];
  const chips = whChips(all, w);
  if (whFilter !== 'all' && !chips.some(c => c.k === whFilter)) whFilter = 'all';
  $('whTabs').innerHTML = chips.map(c =>
    `<button type="button" class="wl-tab${c.k === whFilter ? ' on' : ''}${c.run ? ' run' : ''}" data-wh="${esc(c.k)}">`
    + `<span class="d"></span>${esc(c.label)}<span class="n">${c.n}</span></button>`).join('');

  stApplyCols();
  stRenderHead();
  const list = stSorted(stFiltered());
  const body = $('stBody');
  body.innerHTML = list.length ? list.map(stRowHTML).join('')
    : `<div style="padding:26px 14px;text-align:center;color:var(--tx3);font-size:12px">没有匹配的记录</div>`;

  // 卡头统计：条数 / 在跑 / token / 估算花费
  let tok = 0, cost = 0, runs = 0;
  list.forEach(it => { tok += stTokTotal(it); cost += stCost(it); if (it.status === 'run') runs++; });
  // 单价还没到（首屏 / 接口失败）时别报 ¥0.00，那看着像真花了一分没花
  const hasRate = Object.keys(ST.rate).length > 0;
  const money = hasRate ? ST.cur + cost.toFixed(2) : '—';
  $('whStat').innerHTML = `${list.length} 条`
    + (runs ? `<b class="wh-live"><i></i>${runs} 个在跑</b>` : '')
    + ` · <b>${stTok(tok)}</b> token · <b>${money}</b>`;

  // 底栏合计（跟着筛选走，像 Excel 的合计行）
  const tin = list.reduce((s, it) => s + Number(stTokOf(it).in || 0), 0);
  const tout = list.reduce((s, it) => s + Number(stTokOf(it).out || 0), 0);
  const cache = list.reduce((s, it) => s + Number(stTokOf(it).cached || 0), 0);
  const sum = $('stSum');
  if (sum) sum.innerHTML = `<span>合计 <b>${list.length}</b> 条</span>`
    + `<span>输入 <b>${stTok(tin)}</b></span><span>输出 <b>${stTok(tout)}</b></span>`
    + `<span>缓存 <b>${stTok(cache)}</b></span><span>花费 <b>${money}</b></span>`;
  const at = String(ST.at || '');
  const atEl = $('stAt');
  if (atEl) atEl.textContent = (at.length > 11 ? at.slice(11, 16) : at.slice(0, 5)) || '—';
  const rowsEl = $('stRows');
  if (rowsEl) rowsEl.textContent = `${list.length}/${ST.rows.length} 行 · ${stVisCols().length} 列`;
  kickLive(runs);
}

/* ---- 列面板 ---- */
function stPopRender() {
  const pop = $('stPop');
  if (!pop) return;
  pop.innerHTML = `<div class="st-ph">显示哪些列 <span>${stOn.length}/${ST_COLS.length}</span></div>`
    + `<div class="st-grid">` + stOrder.map(k => ST_COLS.find(c => c.k === k)).filter(Boolean).map(c =>
      `<label class="${stOn.includes(c.k) ? 'on' : ''}"><input type="checkbox" data-col="${c.k}"${stOn.includes(c.k) ? ' checked' : ''}>${esc(c.l)}</label>`
    ).join('') + `</div>`
    + `<div class="st-pf"><button type="button" class="st-btn" data-preset="all">全部 ${ST_COLS.length} 列</button>`
    + `<button type="button" class="st-btn" data-preset="def">默认</button>`
    + `<button type="button" class="st-btn" data-preset="lite">精简</button></div>`
    + `<div class="st-pf st-pf2"><button type="button" class="st-btn" data-preset="orderfab">恢复出厂列序</button></div>`
    + `<div class="st-note">列表按当前列顺序排，拖表头就能改顺序 —— 拖完这份会自动成为「默认」。<br>`
    + `「指令」列在「详情」列关闭时会把详情当副标显示，两个都开也不重复；拖列头右缘改宽度，双击那条边恢复该列默认宽。</div>`;
}
function stPopPlace() {
  const pop = $('stPop'), btn = $('stCols');
  if (!pop || !btn) return;
  const r = btn.getBoundingClientRect();
  const h = pop.offsetHeight || 320;
  // 面板挂在 body 上（见 stBind）：卡上的 rise 动画留着 transform，
  // 卡就成了 fixed 的包含块，面板会按卡的坐标算 —— 那就飞到卡外面去了。
  let top = Math.round(r.bottom + 6);
  if (top + h > window.innerHeight - 8) top = Math.max(8, window.innerHeight - 8 - h);
  pop.style.top = top + 'px';
  pop.style.left = 'auto';
  pop.style.right = Math.max(8, Math.round(window.innerWidth - r.right)) + 'px';
}
function stBind() {
  const head = $('stHead'), body = $('stBody'), pop = $('stPop');
  if (!head || !body || !pop) return;      // 老页面没有这一片，静默跳过
  document.body.appendChild(pop);          // 脱离卡片，fixed 才按视口定位

  /* 拖宽：起点取「屏幕上真正的宽度」，不是列定义宽度（grow 列会被容器撑宽） */
  head.addEventListener('mousedown', e => {
    const rz = e.target.closest('.st-rz');
    if (!rz) return;
    e.preventDefault();
    e.stopPropagation();
    const k = rz.dataset.rz;
    const th = rz.closest('.st-th');
    const startX = e.clientX, startW = Math.round(th.getBoundingClientRect().width);
    const col = ST_COLS.find(c => c.k === k);
    document.body.classList.add('st-rzing');
    th.classList.add('drag');
    const move = ev => {
      stW[k] = Math.max(col.min, Math.round(startW + ev.clientX - startX));
      stApplyCols();
    };
    const up = () => {
      document.body.classList.remove('st-rzing');
      th.classList.remove('drag');
      window.removeEventListener('mousemove', move);
      window.removeEventListener('mouseup', up);
      stLS.set('wst.w', stW);
    };
    window.addEventListener('mousemove', move);
    window.addEventListener('mouseup', up);
  });
  head.addEventListener('dblclick', e => {
    const rz = e.target.closest('.st-rz');
    if (!rz) return;
    delete stW[rz.dataset.rz];
    stLS.set('wst.w', stW);
    stApplyCols();
    toast('这一列宽度已复位');
  });
  /* 拖列头挪顺序：跟拖宽并存，拖宽热区优先。位移超 4px 才算拖，
     否则交给 click 去排序 —— 不然想排序会误触换位。 */
  let drag = null, justDragged = false;
  const thRects = () => [].slice.call(head.querySelectorAll('.st-th'))
    .map(n => ({ k: n.dataset.th, n, r: n.getBoundingClientRect() }));
  const clearIns = () => [].forEach.call(head.querySelectorAll('.ins-l,.ins-r'), n => n.classList.remove('ins-l', 'ins-r'));
  const insAt = x => {
    const rs = thRects();
    for (let i = 0; i < rs.length; i++) if (x < rs[i].r.left + rs[i].r.width / 2) return i;
    return rs.length;
  };
  const markIns = x => {
    clearIns();
    const rs = thRects();
    if (!rs.length) return;
    const i = insAt(x);
    if (i >= rs.length) rs[rs.length - 1].n.classList.add('ins-r');
    else rs[i].n.classList.add('ins-l');
  };
  head.addEventListener('mousedown', e => {
    if (e.button !== 0 || e.target.closest('.st-rz')) return;
    const th = e.target.closest('.st-th');
    if (!th || !th.dataset.th) return;
    const k = th.dataset.th, x0 = e.clientX;
    drag = { k, moved: false };
    const move = ev => {
      if (!drag) return;
      if (!drag.moved) {
        if (Math.abs(ev.clientX - x0) < 4) return;
        drag.moved = true;
        document.body.classList.add('st-colmoving');
        th.classList.add('moving');
      }
      markIns(ev.clientX);
    };
    const up = ev => {
      window.removeEventListener('mousemove', move);
      window.removeEventListener('mouseup', up);
      document.body.classList.remove('st-colmoving');
      th.classList.remove('moving');
      clearIns();
      if (drag && drag.moved) {
        stMoveCol(k, insAt(ev.clientX));
        justDragged = true;
        setTimeout(() => { justDragged = false; }, 0);
      }
      drag = null;
    };
    window.addEventListener('mousemove', move);
    window.addEventListener('mouseup', up);
  });
  head.addEventListener('click', e => {
    if (justDragged || e.target.closest('.st-rz')) return;
    const th = e.target.closest('[data-th]');
    if (!th) return;
    const k = th.dataset.th;
    if (ST.sort.k === k) ST.sort.dir = -ST.sort.dir;
    else ST.sort = { k, dir: -1 };
    stRenderHead();
    const list = stSorted(stFiltered());
    $('stBody').innerHTML = list.length ? list.map(stRowHTML).join('')
      : `<div style="padding:26px 14px;text-align:center;color:var(--tx3);font-size:12px">没有匹配的记录</div>`;
  });

  /* 行展开 */
  body.addEventListener('click', e => {
    const row = e.target.closest('.st-rowx');
    if (!row) return;
    const id = row.dataset.stid;
    if (ST.open.has(id)) ST.open.delete(id); else ST.open.add(id);
    row.outerHTML = stRowHTML(ST.rows.find(x => (x.id || ('r' + x._i)) === id) || {});
  });

  /* 搜索 */
  let qT = null;
  $('stQ').addEventListener('input', e => {
    clearTimeout(qT);
    const v = e.target.value;
    qT = setTimeout(() => { ST.q = v; renderWhSmart(); }, 120);
  });

  /* 列面板 */
  $('stCols').addEventListener('click', e => {
    e.stopPropagation();
    pop.hidden = !pop.hidden;
    $('stCols').classList.toggle('on', !pop.hidden);
    if (!pop.hidden) { stPopRender(); stPopPlace(); }
  });
  pop.addEventListener('change', e => {
    const cb = e.target.closest('[data-col]');
    if (!cb) return;
    const k = cb.dataset.col;
    if (cb.checked) { if (!stOn.includes(k)) stOn.push(k); }
    else stOn = stOn.filter(x => x !== k);
    if (!stOn.length) stOn = ['task'];
    stOn = stOrder.filter(x => stOn.includes(x));   // 归位成用户排的列顺序
    stLS.set('wst.cols', stOn);
    stPopRender(); renderWhSmart();
  });
  pop.addEventListener('click', e => {
    const b = e.target.closest('[data-preset]');
    if (!b) return;
    const p = b.dataset.preset;
    if (p === 'orderfab') {                  // 撤销「拖一次=记成默认」，退回 COLS 定义顺序
      stBase = ST_FAB.slice(); stOrder = stBase.slice();
      stLS.set('wst.baseOrder', stBase);
      stLS.set('wst.order', stOrder);
      renderWhSmart(); toast('列顺序已恢复出厂');
      return;
    }
    stOn = p === 'all' ? stOrder.slice() : p === 'def' ? ST_DEF_ON.slice() : ['time', 'client', 'task', 'status', 'tok'];
    stLS.set('wst.cols', stOn);
    stPopRender(); renderWhSmart();
  });
  document.addEventListener('click', e => {
    if (pop.hidden) return;
    if (e.target.closest('#stPop') || e.target.closest('#stCols')) return;
    pop.hidden = true;
    $('stCols').classList.remove('on');
  });
  $('stReset').addEventListener('click', () => {
    stOn = ST_DEF_ON.slice(); stW = {}; ST.sort = { k: 'time', dir: -1 };
    stOrder = stBase.slice();                // 顺序回「你排的那套」，不是出厂那套
    stLS.set('wst.cols', stOn);
    stLS.set('wst.w', {});
    stLS.set('wst.order', stOrder);
    renderWhSmart(); toast('列宽、列显示和列顺序已恢复默认');
  });

  /* 窄卡时列宽重算 */
  let rzT = null;
  window.addEventListener('resize', () => {
    clearTimeout(rzT);
    rzT = setTimeout(() => { if (whView === 'smart') stApplyCols(); }, 120);
  });
}
/* 拖完这份就是新的默认：「重置」「默认」以后都回这里，不是回出厂顺序。
   只重排「显示中的列」之间的先后，隐藏列留在原来的槽位 —— 切回来不会跑位。 */
function stMoveCol(k, to) {
  const vis = stVisCols().map(c => c.k);
  const from = vis.indexOf(k);
  if (from < 0) return;
  let at = to > from ? to - 1 : to;
  if (at < 0) at = 0;
  if (at === from) return;
  const seq = vis.slice();
  seq.splice(from, 1);
  seq.splice(at, 0, k);
  let j = 0;
  stOrder = stOrder.map(key => (vis.indexOf(key) >= 0 ? seq[j++] : key));
  stBase = stOrder.slice();
  stLS.set('wst.order', stOrder);
  stLS.set('wst.baseOrder', stBase);
  renderWhSmart();
  toast('列顺序已调整 · 已记为默认');
}
stBind();

