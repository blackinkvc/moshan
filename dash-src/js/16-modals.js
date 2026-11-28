/* ---- 数据根：在访达里打开（只开 root / state 两个固定目标）---- */
$('btnOpenRoot').addEventListener('click', async () => {
  try {
    const r = await api('/api/reveal', { method: 'POST', body: JSON.stringify({ target: 'root' }) });
    if (!r.ok) { toast(r.error || '打不开'); return; }
    toast('已在' + (navigator.platform.indexOf('Mac') >= 0 ? '访达' : '文件管理器') + '里打开');
  } catch (e) { toast('打不开：' + e.message); }
});

/* ---- 导入数据弹窗：自动识别本机 agent → 勾选 → 导入 ---- */
const IMO = { data: null, pick: [], busy: false };
const impEsc = function (s) {
  return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c];
  });
};

function impPaint() {
  const box = $('impList');
  const all = (IMO.data && IMO.data.agents) || [];
  const inst = all.filter(function (a) { return a.installed; });
  if (!inst.length && !IMO.pick.length) {
    box.innerHTML = '<div class="imp-empty">本机没找到这些客户端的数据目录。<br>可以点下面「手动选择目录」把它指过来。</div>';
    $('impCnt').textContent = '';
    return;
  }
  const t = (IMO.data && IMO.data.totals) || {};
  $('impCnt').textContent = inst.length + ' 个 · 共 ' + (t.size || '—');
  let h = inst.map(function (a) {
    const ok = !!a.parsable;
    const bits = [a.size, a.files + ' 个文件', a.last ? '最后 ' + a.last : ''].filter(Boolean);
    return '<label class="imp-row' + (ok ? '' : ' off') + '">'
      + '<input type="checkbox" data-imp="' + impEsc(a.name) + '"' + (ok ? ' checked' : ' disabled') + '>'
      + '<div class="imp-meta"><div class="imp-name">' + impEsc(a.name)
      + '<span class="imp-tag' + (ok ? ' ok' : '') + '">' + (ok ? '可导入' : '仅登记路径') + '</span></div>'
      + '<div class="imp-sub">' + impEsc(bits.join(' · ')) + '</div>'
      + '<div class="imp-sub imp-path">' + impEsc(a.path) + '</div>'
      + '</div></label>';
  }).join('');
  h += IMO.pick.map(function (p, i) {
    return '<label class="imp-row">'
      + '<input type="checkbox" data-imppick="' + i + '" checked>'
      + '<div class="imp-meta"><div class="imp-name">' + impEsc(p.name || '手选目录')
      + '<span class="imp-tag">仅登记</span></div>'
      + '<div class="imp-sub">' + impEsc(p.size || '') + ' · ' + (p.files || 0) + ' 个文件</div>'
      + '<div class="imp-sub imp-path">' + impEsc(p.path) + '</div></div></label>';
  }).join('');
  box.innerHTML = h;
}

function impClose() {
  const m = $('impModal');
  m.classList.remove('on');
  setTimeout(function () { m.hidden = true; }, 180);   // 让淡出跑完再藏
}

async function impOpen() {
  const m = $('impModal');
  m.hidden = false;
  m.classList.add('on');
  $('impList').innerHTML = '<div class="imp-empty">正在识别本机的 AI 客户端…</div>';
  $('impCnt').textContent = '正在识别…';
  $('impOut').textContent = '';
  IMO.pick = [];
  try {
    IMO.data = await api('/api/agent/import/detect');
  } catch (e) {
    $('impList').innerHTML = '<div class="imp-empty">识别失败：' + impEsc(e.message) + '</div>';
    $('impCnt').textContent = '';
    return;
  }
  impPaint();
}

$('whImp').addEventListener('click', function (e) { e.preventDefault(); impOpen(); });

/* ---- 配置面：分组 / 任务 / 插件 / Skill / MCP ----
   和数据面（导入数据那个弹窗）分开两个口：那边是「跑过多少活」，这边是
   「被怎么配的」。五面在一处，切人、切面都不重新请求 —— 一次扫完都缓存住。 */
const CGO = { data: null, agent: '', facet: 'groups', busy: false };
const CFG_FACETS = [['groups', '分组'], ['tasks', '任务'], ['plugins', '插件'],
                    ['skills', 'Skill'], ['mcp', 'MCP']];

function cfgCur() {
  const list = (CGO.data && CGO.data.agents) || [];
  return list.find(function (a) { return a.id === CGO.agent; }) ||
         list.find(function (a) { return a.installed; }) || list[0] || null;
}

function cfgPaintAgents() {
  const list = ((CGO.data && CGO.data.agents) || []).filter(function (a) { return a.installed; });
  $('cfgAgents').innerHTML = list.map(function (a) {
    const g = (a.counts || {}).groups || 0;
    return '<button type="button" class="cfg-ag' + (a.id === CGO.agent ? ' on' : '') +
           '" data-cga="' + impEsc(a.id) + '">' + impEsc(a.name) +
           (g ? '<i>' + g + ' 组</i>' : '') + '</button>';
  }).join('') || '<span class="cfg-at">本机没找到已装的客户端</span>';
}

function cfgPaintFacets() {
  const a = cfgCur();
  if (!a) { $('cfgFacets').innerHTML = ''; return; }
  $('cfgFacets').innerHTML = CFG_FACETS.map(function (f) {
    const n = (a.counts || {})[f[0]] || 0;
    return '<button type="button" class="cfg-fc' + (f[0] === CGO.facet ? ' on' : '') +
           '" data-cgf="' + f[0] + '">' + f[1] + '<b>' + n + '</b></button>';
  }).join('');
}

function cfgRow(name, sub, right, tag) {
  return '<div class="cfg-row"><div class="cfg-meta"><div class="cfg-name">' +
    impEsc(name) + (tag ? '<span class="cfg-tag ' + (tag.cls || '') + '">' +
    impEsc(tag.text) + '</span>' : '') + '</div>' +
    (sub ? '<div class="cfg-sub">' + impEsc(sub) + '</div>' : '') +
    '</div>' + (right ? '<div class="cfg-cnt">' + impEsc(right) + '</div>' : '') + '</div>';
}

function cfgPaintList() {
  const a = cfgCur();
  const box = $('cfgList');
  $('cfgNote').innerHTML = '';
  if (!a) { box.innerHTML = '<div class="imp-empty">没有可看的客户端</div>'; return; }

  let rows = [];
  if (CGO.facet === 'groups') {
    rows = (a.groups || []).map(function (g) {
      // from=cwd 的那些，名字本身就是真路径，副行再打一遍目录名是重复噪音；
      // from=slug 的（TRAE/千问）名字是猜出来的，才需要把原始目录名摊开。
      const sub = [g.last ? '最后 ' + g.last : '',
                   g.from === 'cwd' ? '' : (g.path || '')].filter(Boolean).join(' · ');
      return cfgRow(g.name, sub, g.count ? g.count + ' 个会话' : '',
                    g.from === 'slug' ? { text: '名不全', cls: 'warn' } : null);
    });
  } else if (CGO.facet === 'tasks') {
    const t = a.tasks || {};
    rows = (t.items || []).map(function (x) {
      const sub = [x.group ? '会话 ' + x.group : '', x.at, x.note].filter(Boolean).join(' · ');
      return cfgRow(x.name, sub, '',
                    x.status ? { text: x.status, cls: /完成|completed/i.test(x.status) ? 'ok' : '' } : null);
    });
    if (t.by_status && Object.keys(t.by_status).length) {
      $('cfgNote').innerHTML = '按状态：' + Object.keys(t.by_status).map(function (k) {
        return '<b>' + impEsc(k) + '</b> ' + t.by_status[k];
      }).join(' · ') + (t.runs ? '<br>执行记录：' + Object.keys(t.runs).map(function (k) {
        return '<b>' + impEsc(k) + '</b> ' + t.runs[k];
      }).join(' · ') : '');
    }
  } else if (CGO.facet === 'plugins') {
    rows = (a.plugins || []).map(function (p) {
      const d = p.desc && p.desc.length > 70 ? p.desc.slice(0, 70) + '…' : (p.desc || '');
      const sub = [p.market, p.ver ? 'v' + p.ver : '', d].filter(Boolean).join(' · ');
      return cfgRow(p.name, sub, '', { text: p.on === false ? '关闭' : '启用',
                                       cls: p.on === false ? 'off' : 'ok' });
    });
  } else if (CGO.facet === 'skills') {
    rows = (a.skills || []).map(function (s) {
      // 技能说明普遍是一整段，全摊开一行能占四五行，截断到两句
      let d = s.desc || s.path || '';
      if (d.length > 96) d = d.slice(0, 96) + '…';
      const sub = [s.src, d].filter(Boolean).join(' · ');
      const right = s.used ? '用过 ' + s.used + ' 次' : (s.at || '');
      return cfgRow(s.name, sub, right, s.last_used ? { text: s.last_used, cls: 'off' } : null);
    });
  } else {
    rows = (a.mcp || []).map(function (m) {
      return cfgRow(m.name, m.target, m.tools ? m.tools + ' 个工具' : '',
                    m.kind ? { text: m.kind, cls: 'off' } : null);
    });
  }

  if (!rows.length) {
    const why = (a.notes || []).join('；') || '这家没有这一面（或还没接过）';
    box.innerHTML = '<div class="imp-empty">' + impEsc(why) + '</div>';
    return;
  }
  const cap = 40;
  box.innerHTML = rows.slice(0, cap).join('') +
    (rows.length > cap ? '<div class="cfg-more">还有 ' + (rows.length - cap) + ' 项，没全列</div>' : '');
}

function cfgPaint() {
  cfgPaintAgents();
  cfgPaintFacets();
  cfgPaintList();
  const t = (CGO.data && CGO.data.totals) || {};
  const unit = { groups: ' 组', tasks: ' 任务', plugins: ' 插件',
                 skills: ' 技能', mcp: ' MCP' };
  $('cfgTot').innerHTML = CGO.data && t.installed
    ? '全机合计 ' + CFG_FACETS.map(function (f) {
        return '<b>' + (t[f[0]] || 0) + '</b>' + unit[f[0]];
      }).join(' · ')
    : '';
  $('cfgAt').textContent = CGO.data
    ? (CGO.data.cached ? '缓存 ' : '扫描 ') + (CGO.data.at || '') + ' · ' + (CGO.data.ms || 0) + 'ms'
    : '';
}

async function cfgLoad(force) {
  if (CGO.busy) return;
  CGO.busy = true;
  $('cfgList').innerHTML = '<div class="imp-empty">正在读各家配置…</div>';
  try {
    const d = await api('/api/agent/config/scan' + (force ? '?force=1' : ''));
    if (!d || !d.ok) throw new Error((d && d.error) || '扫不出来');
    CGO.data = d;
    const inst = (d.agents || []).filter(function (a) { return a.installed; });
    if (!inst.some(function (a) { return a.id === CGO.agent; })) {
      CGO.agent = inst.length ? inst[0].id : '';
      CGO.facet = 'groups';
    }
    cfgPaint();
  } catch (e) {
    $('cfgList').innerHTML = '<div class="imp-empty">读失败：' + impEsc(e.message) + '</div>';
  } finally {
    CGO.busy = false;
  }
}

async function cfgOpen() {
  const m = $('cfgModal');
  m.hidden = false;
  m.classList.add('on');
  await cfgLoad(false);
}

function cfgClose() {
  const m = $('cfgModal');
  m.classList.remove('on');
  setTimeout(function () { m.hidden = true; }, 180);
}

$('whCfg').addEventListener('click', function (e) { e.preventDefault(); cfgOpen(); });
$('cfgX').addEventListener('click', cfgClose);
$('cfgClose').addEventListener('click', cfgClose);
$('cfgRefresh').addEventListener('click', function () { cfgLoad(true); });
$('cfgAgents').addEventListener('click', function (e) {
  const b = e.target.closest('[data-cga]');
  if (!b) return;
  CGO.agent = b.dataset.cga;
  cfgPaint();
});
$('cfgFacets').addEventListener('click', function (e) {
  const b = e.target.closest('[data-cgf]');
  if (!b) return;
  CGO.facet = b.dataset.cgf;
  cfgPaintFacets();
  cfgPaintList();
});

$('impX').addEventListener('click', impClose);
$('impCancel').addEventListener('click', impClose);

$('impPick').addEventListener('click', async function () {
  let p = '';
  try {
    const r = await api('/api/pick/dir', { method: 'POST', body: '{}' });
    if (r && r.ok) p = r.path;
    else if (r && r.cancelled) return;
  } catch (e) { /* 弹不出来就走手输 */ }
  if (!p) p = (prompt('客户端数据目录的绝对路径：', '~/Library/Application Support/') || '').trim();
  if (!p) return;
  const pr = await api('/api/agent/probe', { method: 'POST', body: JSON.stringify({ path: p }) });
  if (!pr.ok) { toast(pr.error || '这个路径读不了'); return; }
  IMO.pick.push({ path: pr.path, size: pr.size, files: pr.files, name: pr.path.split('/').pop() });
  impPaint();
});

$('impGo').addEventListener('click', async function () {
  if (IMO.busy) return;
  const names = [].slice.call(document.querySelectorAll('#impList input[data-imp]:checked'))
    .map(function (el) { return el.getAttribute('data-imp'); });
  const paths = [].slice.call(document.querySelectorAll('#impList input[data-imppick]:checked'))
    .map(function (el) { return IMO.pick[+el.getAttribute('data-imppick')].path; })
    .filter(Boolean);
  if (!names.length && !paths.length) { toast('先勾一个能导入的来源'); return; }
  const b = $('impGo');
  IMO.busy = true; b.disabled = true; b.textContent = '导入中…';
  $('impOut').textContent = '';
  try {
    const r = await api('/api/agent/import', {
      method: 'POST', body: JSON.stringify({ sources: names, paths: paths }) });
    if (!r.ok) { $('impOut').textContent = r.error || '没导进去'; return; }
    const ok = (r.imported || []).join(' / ') || '无';
    $('impOut').innerHTML = '已导入 <b>' + impEsc(ok) + '</b>，共 ' + r.lines + ' 条基线账'
      + (r.registered && r.registered.length
         ? '；登记了 ' + r.registered.length + ' 个目录（格式还没支持，先记着）' : '');
    toast('导入完成：' + ok);
    await loadHostRes(true, true);
    if (typeof renderHost === 'function') renderHost();
    setTimeout(function () { IMO.data = null; }, 800);
  } catch (e) {
    $('impOut').textContent = '导入失败：' + e.message;
  } finally {
    IMO.busy = false; b.disabled = false; b.textContent = '再导一次';
  }
});

/* ---- AI 历史账：先扫描看数字，确认再写进数据根 ---- */
let impData = null;
function impRender() {
  const row = $('impRow'), sum = $('impSum'), det = $('impDetail');
  if (!impData) { row.hidden = true; return; }
  if (!impData.ok) {
    row.hidden = false;
    sum.textContent = '扫描失败';
    det.textContent = impData.error || '采集层没给出原因';
    $('btnImpDo').disabled = true;
    return;
  }
  const src = impData.sources || [];
  const good = src.filter(s => s.ok);
  sum.textContent = (impData.totals.calls || 0) + ' 次调用 · '
    + hrN(impData.totals.tokens || 0) + ' token';
  det.textContent = src.map(s => s.ok
    ? (s.name + '：' + [s.sessions ? s.sessions + ' 会话' : '', s.calls ? s.calls + ' 次调用' : '']
        .filter(Boolean).join(' · '))
    : (s.name + '：' + (s.err || '没有数据'))
  ).join('；') || '没有可导入的来源';
  row.hidden = false;
  $('btnImpDo').disabled = !good.length;
}
$('btnImpScan').addEventListener('click', async () => {
  const b = $('btnImpScan');
  b.disabled = true; b.textContent = '扫描中…';
  try {
    impData = await api('/api/agent/import/scan');
    impRender();
  } catch (e) {
    toast('扫描失败：' + e.message);
  } finally {
    b.disabled = false; b.textContent = '重新扫描';
  }
});
$('btnImpDo').addEventListener('click', async () => {
  const b = $('btnImpDo');
  b.disabled = true; b.textContent = '导入中…';
  try {
    const r = await api('/api/agent/import', { method: 'POST', body: JSON.stringify({}) });
    if (!r.ok) { toast(r.error || '没导进去'); return; }
    toast('已导入 ' + (r.imported || []).join(' / ') + '，共 ' + r.lines + ' 条基线账');
    $('impHint').textContent = '已写入 ' + r.path + '；卡片刷新后可见';
    await loadHostRes(true, true);
    if (typeof renderHost === 'function') renderHost();
  } catch (e) {
    toast('导入失败：' + e.message);
  } finally {
    b.disabled = false; b.textContent = '再导一次';
  }
});
$('ebDone').addEventListener('click', exitEdit);
$('ebReset').addEventListener('click', () => {
  if (document.body.classList.contains('v-more')) resetPageSizes(); else resetLayout();
});
$('ebGap').addEventListener('click', addGap);
$('ebPin').addEventListener('click', openPinModal);
$('pinClose').addEventListener('click', closePinModal);
$('pinModal').addEventListener('click', e => {
  if (e.target === $('pinModal')) { closePinModal(); return; }
  const it = e.target.closest && e.target.closest('.pin-item');
  if (!it) return;
  pinCard(it.dataset.pid, it.dataset.cid, it.dataset.nm,
          parseInt(it.dataset.w, 10) || 2, parseInt(it.dataset.h, 10) || 5);
  closePinModal();
});
$('ebAdd').addEventListener('click', () => {
  const pool = $('hiddenPool');
  pool.hidden = !pool.hidden;
});

$('segTheme').addEventListener('click', e => {
  const b = e.target.closest('button[data-v]'); if (b) setTheme(b.dataset.v);
});
$('segInt').addEventListener('click', e => {
  const b = e.target.closest('button[data-v]'); if (!b) return;
  PREFS.interval = Number(b.dataset.v);
  writeJSON(LS_PREFS, PREFS);
  paintSeg('segInt', PREFS.interval);
  startTimer();
  toast(PREFS.interval ? '刷新间隔 ' + PREFS.interval + ' 秒' : '已关闭自动刷新');
});
$('swMotion').addEventListener('click', () => {
  PREFS.motion = !PREFS.motion;
  writeJSON(LS_PREFS, PREFS);
  applyMotion();
});
$('swPast').addEventListener('click', () => {
  PREFS.past = !PREFS.past;
  writeJSON(LS_PREFS, PREFS);
  paintSw('swPast', PREFS.past);
  showAllEv = PREFS.past;
  if (S) renderEvents();
});

// 卡片工具按钮 + 隐藏池里的「＋」
document.addEventListener('click', e => {
  // 卡头 / 折叠条上那颗形态按钮：点一下走一格（展开 → 胶囊 → 横条 → 展开）
  const sw = e.target.closest && e.target.closest('.cisw');
  if (sw) {
    const c = sw.closest('[data-card]');
    if (c) {
      e.preventDefault(); e.stopPropagation();
      setFold(c, foldNext(c.dataset.fold || ''));
    }
    return;
  }
  const mv = e.target.closest && e.target.closest('[data-mv]');
  if (mv) {
    const c = mv.closest('[data-card]');
    if (c) { e.preventDefault(); moveCard(c, mv.dataset.mv); }
    return;
  }
  const sh = e.target.closest && e.target.closest('[data-show]');
  if (sh) {
    const c = document.querySelector('[data-card="' + sh.dataset.show + '"]');
    if (c) {
      c.style.display = '';
      // 之前收起时坐标被清掉了（或者本来就是页专用卡），给它一个不压人的位置
      if (!POS[c.dataset.card]) stackNew(c, 1);
      resolveCollisions(''); applyPositions(true);
      saveLayout(); paintHiddenN();
    }
  }
  const sa = e.target.closest && e.target.closest('[data-showapp]');
  if (sa) appShow(sa.dataset.showapp);
});

document.addEventListener('keydown', e => {
  if (e.key !== 'Escape') return;
  if (!$('appModal').hidden) { closeAppModal(); e.preventDefault(); }
  else if (!$('evPanel').hidden) { evClose(); e.preventDefault(); }
  else if (drawerOpen) {
    // 两个抽屉共用这个状态位；谁开着就关谁
    if ($('lgDrawer') && !$('lgDrawer').hidden) closeLgDrawer(); else closeDrawer();
    e.preventDefault();
  }
  else if (editing) { exitEdit(); e.preventDefault(); }
});

// 系统深浅色变化时，auto 模式要跟上
try {
  window.matchMedia('(prefers-color-scheme:dark)').addEventListener('change', () => {
    if (THEME === 'auto') applyTheme();
  });
} catch (e) { }

function applyPrefs() {
  document.documentElement.dataset.motion = PREFS.motion ? 'on' : 'off';
  showAllEv = !!PREFS.past;
  applyTheme();
  paintSw('swMotion', PREFS.motion);
  paintSw('swPast', PREFS.past);
  paintSeg('segInt', PREFS.interval);
}

