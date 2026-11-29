/* ================= AI 工作计划（2026-11-22） =================
   数据在口袋服务端（19-AI工作计划/计划.json），前端只做渲染和动作。三个原则：

     1. 每次写完拿服务端回的**整份视图**覆盖 PL。别的标签页 / agent 也可能在改，
        本地猜状态迟早对不上；重取一次是本机毫秒级的开销，换的是一致性。
     2. 与 token / AI 项目的对应关系由服务端算（纯代码打分），前端只显示，
        另外给一个手绑面板 —— 自动匹配错了，人能直接纠正，不用改代码。
     3. 删除二次点击：这份数据没有回收站，误点一下就少一条。
*/
let PL = null;
let plParseCache = null;
const plFold = new Set(JSON.parse(localStorage.pl_fold || '[]'));     // 折叠的任务 id
const plPopen = new Set(JSON.parse(localStorage.pl_popen || '[]'));   // 展开的项目 id（默认折叠）
function plSaveFold() {
  localStorage.pl_fold = JSON.stringify([...plFold].slice(-500));
  localStorage.pl_popen = JSON.stringify([...plPopen]);
}
function plTok(n) {
  n = Number(n) || 0;
  if (n >= 1e9) return (n / 1e9).toFixed(2) + 'B';
  if (n >= 1e6) return (n / 1e6).toFixed(1) + 'M';
  if (n >= 1e3) return (n / 1e3).toFixed(0) + 'K';
  return String(Math.round(n));
}
function plFlat(nodes, d, out) {
  out = out || [];
  (nodes || []).forEach(n => {
    out.push({ id: n.id, t: n.t, depth: d || 0, done: n.done });
    plFlat(n.children, (d || 0) + 1, out);
  });
  return out;
}
let plLoading = false;                 // refresh 可能连着触发几次，别发一串一样的请求
async function loadPlan() {
  if (plLoading) return;
  plLoading = true;
  try {
    PL = await api('/api/plan');
    renderPlan();
  } catch (e) {
    const el = $('plList');
    if (el) el.innerHTML = '<div class="pl-none">计划读不到：' + esc(e.message) + '</div>';
  } finally {
    plLoading = false;
  }
}
async function plAct(body) {
  try {
    const r = await api('/api/plan/act', { method: 'POST', body: JSON.stringify(body) });
    if (!r.ok) { toast(r.error || '操作没成功'); return r; }
    if (r.view) { PL = r.view; renderPlan(); }
    return r;
  } catch (e) { toast('操作没成功：' + e.message); return { ok: false }; }
}
function plArm(btn, fn) {           // 二次点击确认，不弹 confirm
  if (btn.dataset.arm) { delete btn.dataset.arm; fn(); return; }
  btn.dataset.arm = '1';
  const old = btn.textContent;
  btn.textContent = '确定';
  setTimeout(() => { if (btn.dataset.arm) { delete btn.dataset.arm; btn.textContent = old; } }, 2600);
}

function renderPlan() {
  const list = $('plList');
  if (!list) return;
  if (!PL || !PL.ok) {
    $('plStat').textContent = '–';
    $('plBar').style.width = '0';
    list.innerHTML = '<div class="pl-none">' + esc((PL && PL.error) || '计划数据读不到') + '</div>';
    renderPlanIb();
    return;
  }
  const st = PL.stat || {};
  $('plStat').textContent = (st.done || 0) + '/' + (st.total || 0);
  $('plStat').title = '已完成 / 全部' + (st.done_today ? '　今日完成 ' + st.done_today : '');
  $('plBar').style.width = (st.pct || 0) + '%';
  const ps = PL.projects || [];
  const body = (ps.length
    ? ps.map(plProjHtml).join('')
    : '<div class="pl-none">还没有计划。<br>点右上「导入」把 AI 写的表粘进来，<br>或在下面直接写一条。</div>')
    + '<div class="pl-newproj" data-act="newproj">＋ 新建计划</div>';
  // token 徽标是实时账（878.5M → 878.7M 这种），每轮都在涨。把它从「形状」里
  // 抹掉，于是只有增删任务 / 改名字 / 改完成状态才重画这棵树；数字由下面就地改。
  // 没有这一条，一个数字的跳动就要重建 116 KB、上千个节点。
  setHTML(list, body, body.replace(/<span class="pl-tok[^>]*>[^<]*<\/span>/g,
    '<span class="pl-tok"></span>'));
  paintPlanTok();
  renderPlanIb();
}

/* 只改 token 徽标的数字/颜色/提示，不动树结构。每轮都会跑，成本是一次
   querySelector（按 data-tok 找），跟重画 116 KB 不是一个量级。 */
function paintPlanTok() {
  const list = $('plList');
  if (!list || !PL || !PL.ok) return;
  (PL.projects || []).forEach(p => {
    const el = list.querySelector('[data-tok="' + p.id + '"]');
    if (!el) return;
    const tok = (p.usage && p.usage.tok) || 0;
    const txt = tok ? plTok(tok) : '未绑定';
    if (el.textContent !== txt) el.textContent = txt;
    el.classList.toggle('hot', tok > 5e8);
    el.classList.toggle('ghost', !tok);
    el.title = tok
      ? '已关联 ' + (p.usage.n || 0) + ' 个 AI 项目/空间，点这里改'
      : '还没关联到 AI 项目，点这里绑定';
  });
}

function plProjHtml(p) {
  const open = plPopen.has(p.id);
  const tok = (p.usage && p.usage.tok) || 0;
  const badge = tok
    ? `<span class="pl-tok${tok > 5e8 ? ' hot' : ''}" data-tok="${p.id}" data-act="bind" title="已关联 ${p.usage.n} 个 AI 项目/空间，点这里改">${plTok(tok)}</span>`
    : `<span class="pl-tok ghost" data-tok="${p.id}" data-act="bind" title="还没关联到 AI 项目，点这里绑定">未绑定</span>`;
  const kids = (p.tasks || []).length ? plRowsHtml(p.tasks, p.id, 0) : '<div class="pl-none" style="padding:8px">还没有任务</div>';
  return `<div class="pl-proj${open ? ' open' : ''}" data-pid="${p.id}" data-pstat="${p.status || 'active'}">
    <div class="pl-ph" data-act="pfold">
      <svg class="pl-caret" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M9 6l6 6-6 6"/></svg>
      <span class="pl-pname" title="${esc(p.name)}">${esc(p.name)}</span>
      ${badge}
      <span class="pl-pct">${p.stat.done}/${p.stat.total}</span>
    </div>
    <div class="pl-pbody">${kids}</div>
  </div>`;
}

function plRowsHtml(nodes, pid, depth) {
  return (nodes || []).map(n => {
    const has = (n.children || []).length > 0;
    const closed = plFold.has(n.id);
    const late = n.due && !n.done && n.due < PL_TODAY;
    return `<div class="pl-row${n.done ? ' done' : ''}${has && closed ? ' closed' : ''}" data-id="${n.id}" data-pid="${pid}" style="--d:${depth}">
      ${has
        ? '<svg class="pl-askid" data-act="fold" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M6 9l6 6 6-6"/></svg>'
        : '<span style="width:9px;flex:0 0 auto"></span>'}
      <button class="pl-box${n.done ? ' on' : ''}" data-act="toggle" title="${n.done ? '标回未完成' : '完成'}">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M4 12.5l5 5L20 6.5"/></svg>
      </button>
      <span class="pl-t">${esc(n.t)}</span>
      ${n.due ? `<span class="pl-due${late ? ' late' : ''}">${esc(String(n.due).slice(5))}</span>` : ''}
      <span class="pl-act">
        ${n.done ? '' : `<button data-act="push" class="push${n.a ? ' on' : ''}" title="${n.a ? '已在 Agent 总线里（改名后会再推一次）' : '推给 Agent 总线'}">↑</button>`}
        <button data-act="child" title="加一条子任务">＋</button>
        <button data-act="del" class="danger" title="删除">×</button>
      </span>
    </div>` + (has && !closed ? `<div class="pl-kids">${plRowsHtml(n.children, pid, depth + 1)}</div>` : '');
  }).join('');
}

function renderPlanIb() {
  const items = (PL && PL.ok && PL.inbox) || [];
  const n = $('plIbN');
  if (n) n.textContent = items.length ? items.length + ' 条待归位' : '';
  const t = $('plTriage');
  if (t) t.disabled = !items.length;
  const box = $('plIbList');
  if (!box) return;
  setHTML(box, items.length ? items.map(it => {
    const h = it.hint || {};
    const why = h.why ? `<span class="why">${esc(h.why)}${h.ai ? '　· 模型判断' : ''}</span>` : '';
    const ag = it.agent_at ? '<i class="pl-ib-ag" title="已写进 Agent 总线，别的 AI 读得到">↑</i>' : '';
    return `<div class="pl-ib" data-id="${it.id}">
      <span class="t">${ag}${esc(it.t)}${why}</span>
      <button class="go" data-act="open">归位</button>
      <button class="x" data-act="del" title="删掉这条">×</button>
    </div>`;
  }).join('') : '<div class="pl-none" style="padding:4px 4px 2px;text-align:left;font-size:11px">想到什么先写，不用管放哪。</div>');
}

/* ---- 任务行：勾选 / 折叠 / 加子任务 / 删除 ---- */
$('plList').addEventListener('click', async e => {
  const np = e.target.closest('[data-act="newproj"]');
  if (np) { plNewProj(np); return; }
  const projEl = e.target.closest('.pl-proj');
  if (!projEl) return;
  const pid = projEl.dataset.pid;
  const act = e.target.closest('[data-act]');
  if (!act) return;
  const what = act.dataset.act;

  if (what === 'pfold') {
    if (plPopen.has(pid)) plPopen.delete(pid); else plPopen.add(pid);
    plSaveFold();
    projEl.classList.toggle('open');
    return;
  }
  if (what === 'bind') { openBind(projEl, pid); return; }

  const row = act.closest('.pl-row');
  if (!row) return;
  const tid = row.dataset.id;

  if (what === 'fold') {
    if (plFold.has(tid)) plFold.delete(tid); else plFold.add(tid);
    plSaveFold();
    renderPlan();
    return;
  }
  if (what === 'toggle') {
    const done = !row.classList.contains('done');
    // 先本地翻一下，勾选框立刻有反应；服务端回的视图再对齐一次
    row.classList.toggle('done', done);
    act.classList.toggle('on', done);
    await plAct({ action: 'task.toggle', proj: pid, id: tid, done });
    return;
  }
  if (what === 'child') {
    plNewRow(row, pid, tid, Number((row.style.getPropertyValue('--d') || 0)) + 1);
    return;
  }
  if (what === 'push') {
    const r = await plAct({ action: 'agent.export', proj: pid, id: tid });
    if (r && r.ok) toast(r.written ? '已推给 Agent 总线' : '这条已经在总线里了');
    return;
  }
  if (what === 'del') {
    plArm(act, () => plAct({ action: 'task.del', proj: pid, id: tid }));
  }
});

/* 双击改名：任务标题、项目名都能改。计划是活的 —— 立项时那句话往往只是草稿，
   后面一定会被改写成更准的表述，不给改名的入口，人只能删了重建。 */
$('plList').addEventListener('dblclick', e => {
  const t = e.target.closest('.pl-t');
  if (t) { plEditText(t, (row, v) => plAct({ action: 'task.rename', proj: row.dataset.pid, id: row.dataset.id, title: v })); return; }
  const nm = e.target.closest('.pl-pname');
  if (nm) { plEditText(nm, (projEl, v) => plAct({ action: 'proj.rename', id: projEl.dataset.pid, name: v })); }
});

/* 把一个 span 换成输入框，回车提交、Esc/失焦放弃。dblclick 用它，+新建也用它。 */
function plEditText(el, save) {
  const host = el.closest('.pl-row') || el.closest('.pl-proj');
  if (!host || host.querySelector('.pl-edit')) return;
  const old = el.textContent;
  const inp = document.createElement('input');
  inp.className = 'pl-edit';
  inp.value = old;
  el.replaceWith(inp);
  inp.focus();
  inp.select();
  let done = false;
  const finish = async ok => {
    if (done) return;
    done = true;
    const v = inp.value.trim();
    if (ok && v && v !== old) await save(host, v);
    else renderPlan();
  };
  inp.addEventListener('keydown', ev => {
    if (ev.key === 'Enter') { ev.preventDefault(); finish(true); }
    else if (ev.key === 'Escape') finish(false);
  });
  inp.addEventListener('blur', () => setTimeout(() => finish(false), 120));
}

/* 「＋ 新建计划」：一份空计划，名字先给，任务后面慢慢加。
   空计划也允许存在 —— 立项那一刻本来就只有一个名字。 */
function plNewProj(el) {
  document.querySelectorAll('.pl-newrow').forEach(x => x.remove());
  const box = document.createElement('div');
  box.className = 'pl-newrow';
  box.style.setProperty('--d', 0);
  box.innerHTML = '<input placeholder="计划名，如「影音室 v2」，回车创建" autocomplete="off">';
  el.replaceWith(box);
  const inp = box.querySelector('input');
  inp.focus();
  let busy = false;
  const finish = async ok => {
    if (busy) return;
    busy = true;
    const v = inp.value.trim();
    if (ok && v) {
      const r = await plAct({ action: 'proj.add', name: v });
      const np = r && r.view && (r.view.projects || []).find(x => x.name === v);
      if (np) { plPopen.add(np.id); plSaveFold(); renderPlan(); }
    }
    else renderPlan();
  };
  inp.addEventListener('keydown', ev => {
    if (ev.key === 'Enter') { ev.preventDefault(); finish(true); }
    else if (ev.key === 'Escape') finish(false);
  });
  inp.addEventListener('blur', () => setTimeout(() => { if (document.contains(box)) finish(false); }, 160));
}

function plNewRow(afterEl, pid, parentId, depth) {  document.querySelectorAll('.pl-newrow').forEach(x => x.remove());
  const box = document.createElement('div');
  box.className = 'pl-newrow';
  box.style.setProperty('--d', depth);
  box.innerHTML = '<input placeholder="子任务标题，回车保存，Esc 取消" autocomplete="off">';
  afterEl.after(box);
  const inp = box.querySelector('input');
  inp.focus();
  let busy = false;
  const finish = async ok => {
    if (busy) return;
    busy = true;
    const v = inp.value.trim();
    if (ok && v) await plAct({ action: 'task.add', proj: pid, parent: parentId, title: v });
    box.remove();
  };
  inp.addEventListener('keydown', ev => {
    if (ev.key === 'Enter') { ev.preventDefault(); finish(true); }
    else if (ev.key === 'Escape') finish(false);
  });
  inp.addEventListener('blur', () => setTimeout(() => { if (document.contains(box)) finish(false); }, 140));
}

/* ---- 绑定面板：这个计划对应哪几个 AI 项目 / 空间 ---- */
function openBind(projEl, pid) {
  projEl.querySelectorAll('.pl-bind').forEach(x => x.remove());
  const p = (PL.projects || []).find(x => x.id === pid);
  if (!p) return;
  const m = p.match || {};
  const sp = new Set(m.spaces || []), pj = new Set(m.projs || []);
  const host = PL.host || {};
  const one = (x, on) => `<label><input type="checkbox" data-k="${esc(x.k)}"${on ? ' checked' : ''}>${esc(x.sn || x.n)}<i>${plTok(x.tok)}</i></label>`;
  const body = [
    (host.spaces || []).length ? '<div class="d">空间</div>' + host.spaces.map(x => one(x, sp.has(x.k))).join('') : '',
    (host.projs || []).length ? '<div class="d">项目目录</div>' + host.projs.map(x => one(x, pj.has(x.k))).join('') : ''
  ].join('') || `<div class="d">没有可绑的 AI 项目${host.err ? '（' + esc(host.err) + '）' : ''}</div>`;
  const box = document.createElement('div');
  box.className = 'pl-bind';
  box.innerHTML = `<div class="h">勾上这个计划对应的 AI 项目 / 空间，token 就记到它头上（同源的账，纯按名字和目录对，不经模型）</div>
    <div class="l">${body}</div>
    <div class="row"><button data-role="save">保存</button><button data-role="close" class="ghost">关闭</button>
      <button data-role="del" class="danger" style="margin-left:auto">删除计划</button></div>`;
  const ph = projEl.querySelector('.pl-ph');
  ph.after(box);
  box.addEventListener('click', async e => {
    const b = e.target.closest('button[data-role]');
    if (!b) return;
    if (b.dataset.role === 'close') { box.remove(); return; }
    if (b.dataset.role === 'del') {
      // 删计划会连整棵树一起没，必须二次点击（这一次点完按钮自己变成「确定删」）
      if (!b.dataset.arm) {
        b.dataset.arm = '1'; b.textContent = '确定删？'; b.style.background = 'var(--bad)';
        setTimeout(() => { if (b.dataset.arm) { delete b.dataset.arm; b.textContent = '删除计划'; b.style.background = ''; } }, 3000);
        return;
      }
      const r = await plAct({ action: 'proj.del', id: pid });
      if (r.ok) box.remove();
      return;
    }
    const checked = [...box.querySelectorAll('input:checked')].map(x => x.dataset.k);
    const spaces = checked.filter(k => k.startsWith('space:'));
    const projs = checked.filter(k => k.startsWith('proj:'));
    const r = await plAct({ action: 'proj.link', id: pid, spaces, projs });
    if (r.ok) box.remove();
  });
}

/* ---- 收件箱：自由添加 / 归位 / AI 判断 ---- */
$('plSync').addEventListener('click', async e => {
  const b = e.currentTarget;
  if (b.disabled) return;
  b.disabled = true;
  const r = await plAct({ action: 'agent.export' });
  b.disabled = false;
  if (!r || !r.ok) return;
  toast(r.written ? '已同步 ' + r.written + ' 条到 Agent 总线' : '全部已同步，没有新条目');
});

$('plAdd').addEventListener('click', plAddInbox);
$('plInput').addEventListener('keydown', e => {
  // 中文输入法用回车选候选词，那一下不能当成「添加」（isComposing / 229 都要挡）
  if (e.key !== 'Enter' || e.isComposing || e.keyCode === 229) return;
  e.preventDefault();
  plAddInbox();
});
async function plAddInbox() {
  const el = $('plInput');
  const v = el.value.trim();
  if (!v) return;
  el.value = '';
  await plAct({ action: 'inbox.add', text: v });
}

$('plIbList').addEventListener('click', async e => {
  const row = e.target.closest('.pl-ib');
  if (!row) return;
  const id = row.dataset.id;
  const btn = e.target.closest('[data-act]');
  if (!btn) return;
  const it = ((PL && PL.inbox) || []).find(x => x.id === id);
  if (!it) return;
  if (btn.dataset.act === 'open') { plIbEdit(row, it, it.hint || {}); return; }
  if (btn.dataset.act === 'del') plArm(btn, () => plAct({ action: 'inbox.del', id }));
});

function plIbEdit(row, it, h) {
  const open = row.nextElementSibling;
  if (open && open.classList.contains('pl-ibed')) { open.remove(); return; }
  document.querySelectorAll('.pl-ibed').forEach(x => x.remove());
  const box = document.createElement('div');
  box.className = 'pl-ibed';
  const opts = (PL.projects || []).map(p => `<option value="${p.id}"${h.proj === p.id ? ' selected' : ''}>${esc(p.name)}</option>`).join('');
  box.innerHTML = `
    <select data-role="proj"><option value="">（新建一个计划）</option>${opts}</select>
    <select data-role="task"></select>
    <input class="full" data-role="title" value="${esc(h.task || it.t)}" placeholder="任务标题" autocomplete="off">
    <div class="row">
      <button data-role="ok">放进去</button>
      <button class="ghost" data-role="ai">AI 判断</button>
      <button class="ghost" data-role="cancel">取消</button>
    </div>`;
  row.after(box);
  const sp = box.querySelector('[data-role="proj"]');
  const st = box.querySelector('[data-role="task"]');
  const fill = () => {
    const p = (PL.projects || []).find(x => x.id === sp.value);
    st.innerHTML = '<option value="">（新建一条子任务）</option>' + (p
      ? plFlat(p.tasks).map(n => `<option value="${n.id}"${h.task_id === n.id ? ' selected' : ''}>${'　'.repeat(Math.min(n.depth, 4))}${esc(n.t)}</option>`).join('')
      : '');
    st.disabled = !p;
  };
  sp.addEventListener('change', fill);
  fill();
  box.addEventListener('click', async e => {
    const b = e.target.closest('button[data-role]');
    if (!b) return;
    const role = b.dataset.role;
    if (role === 'cancel') { box.remove(); return; }
    if (role === 'ai') {
      b.disabled = true; b.textContent = '想…';
      try {
        const r = await api('/api/plan/triage', { method: 'POST', body: JSON.stringify({ ids: [it.id], ai: 1 }) });
        const got = ((r.items || [])[0] || {}).hint || {};
        if (got.proj) {
          sp.value = got.proj; fill();
          if (got.task_id) st.value = got.task_id;
          box.querySelector('[data-role="title"]').value = got.task || it.t;
          toast(got.why || '按模型判断预填好了，确认一下');
        } else if (got.new_proj) {
          box.querySelector('[data-role="title"]').value = got.new_proj;
          sp.value = '';
          fill();
          toast('模型建议新建计划「' + got.new_proj + '」');
        } else {
          toast(r.note || '模型没给可用判断');
        }
      } catch (err) { toast('判断失败：' + err.message); }
      b.disabled = false; b.textContent = 'AI 判断';
      return;
    }
    if (role === 'ok') {
      const r = await plAct({
        action: 'inbox.assign', id: it.id, proj: sp.value, parent: st.value || '',
        title: (box.querySelector('[data-role="title"]').value || '').trim()
      });
      if (r.ok) box.remove();
    }
  });
}

$('plTriage').addEventListener('click', async () => {
  const btn = $('plTriage');
  if (!PL || !(PL.inbox || []).length) return;
  btn.disabled = true; btn.textContent = '判断中…';
  try {
    const r = await api('/api/plan/triage', { method: 'POST', body: JSON.stringify({ ai: 1 }) });
    if (!r.ok) { toast(r.error || '判断失败'); return; }
    const items = (r.items || []).filter(x => x.hint && x.hint.proj);
    if (!items.length) {
      PL.inbox = r.items || [];
      renderPlanIb();
      toast(r.note || '没有能直接归位的，手动点每条右边的「归位」');
      return;
    }
    const res = await api('/api/plan/assign', {
      method: 'POST',
      body: JSON.stringify({ items: items.map(x => ({ id: x.id, proj: x.hint.proj, parent: x.hint.task_id || '', title: x.hint.task || x.t })) })
    });
    if (res.view) { PL = res.view; renderPlan(); }
    toast('归位 ' + (res.applied || 0) + ' 条' + (r.note ? '（' + r.note + '）' : ''));
  } catch (e) { toast('判断失败：' + e.message); }
  finally { btn.disabled = false; btn.textContent = 'AI 归位'; }
});

/* ---- 导入 ---- */
$('plImportBtn').addEventListener('click', () => {
  const b = $('plImp');
  b.hidden = !b.hidden;
  // 面板展开时把树收起来：一张 7 行的卡塞不下「树 + textarea + 预览」，挤成一条缝更没法看
  const card = b.closest('[data-card="aiplan"]');
  if (card) card.classList.toggle('imp-open', !b.hidden);
  if (!b.hidden) $('plImpText').focus();
});
$('plImpCancel').addEventListener('click', () => {
  $('plImp').hidden = true;
  $('plImp').closest('[data-card="aiplan"]').classList.remove('imp-open');
  $('plImpPrevBox').hidden = true;
  $('plImpGo').disabled = true;
  plParseCache = null;
});
$('plImpPrev').addEventListener('click', async () => {
  const text = $('plImpText').value.trim();
  if (!text) { toast('先把计划粘进来'); return; }
  try {
    const r = await plAct({ action: 'import', text, name: $('plImpName').value.trim(), apply: 0 });
    if (!r.ok) return;
    plParseCache = { text, name: $('plImpName').value.trim() };
    const p = r.parsed;
    const box = $('plImpPrevBox');
    box.hidden = false;
    box.innerHTML = '<div class="d">' + esc(p.name) + '　共 ' + p.stats.total + ' 条，已完成 ' + p.stats.done + '</div>' + plPrevHtml(p.tasks, 0);
    $('plImpGo').disabled = false;
  } catch (e) { toast('解析失败：' + e.message); }
});
$('plImpGo').addEventListener('click', async () => {
  if (!plParseCache) { toast('先点「预览」看解析结果'); return; }
  const r = await plAct({ action: 'import', text: plParseCache.text, name: plParseCache.name, apply: 1 });
  if (!r.ok) return;
  $('plImp').hidden = true;
  $('plImpPrevBox').hidden = true;
  $('plImpGo').disabled = true;
  $('plImpText').value = '';
  $('plImp').closest('[data-card="aiplan"]').classList.remove('imp-open');
  plParseCache = null;
  toast('已导入 ' + (r.added || 0) + ' 条');
});
function plPrevHtml(nodes, d) {
  return (nodes || []).map(n =>
    `<div>${'　'.repeat(d)}${n.done ? '☑' : '☐'} ${esc(n.t)}</div>` + plPrevHtml(n.children, d + 1)
  ).join('');
}


/* 首屏四个数字：点哪个滚到哪张卡 —— 数字只给「多少」，细节在卡里，
   中间不该再放一份可以勾的清单（那就是原来那张「今天要处理」）。
   scroll-margin-top 让卡片别贴死在粘性顶栏下面。 */
const TD_GO = {
  todo: '.card[data-card="todo"]', event: '.card[data-card="event"]',
  flow: '.card.fw', collect: '.card[data-card="collect"]', ops: '.card[data-card="ops"]'
};
function tdScrollTo(card) {
  const el = document.querySelector(TD_GO[card] || '.card[data-card="' + card + '"]');
  if (!el) return;
  el.style.display = '';
  el.scrollIntoView({ behavior: 'smooth', block: 'center' });
  el.classList.remove('flash'); void el.offsetWidth; el.classList.add('flash');
  setTimeout(() => el.classList.remove('flash'), 1400);
}
$('tdKpis').addEventListener('click', e => {
  const b = e.target.closest('[data-go]');
  if (b) tdScrollTo(b.dataset.go);
});
$('tdSys').addEventListener('click', () => tdScrollTo('ops'));

/* 速记：一句话进今天的流水。
   只写 json 不行 —— 下次跑 _build.py 会按底稿重建，把这里补的冲掉，
   所以服务端同时往 原始流水.md 的今天那段补一行（见 dash.py::flow_add）。 */
$('tdCapForm').addEventListener('submit', async e => {
  e.preventDefault();
  const inp = $('tdCapInput'), btn = $('tdCapBtn');
  const text = inp.value.trim();
  if (!text) { inp.focus(); return; }
  btn.disabled = true;
  try {
    const r = await api('/api/flow/add', { method: 'POST', body: JSON.stringify({ text: text }) });
    if (!r.ok) { toast(r.error || '没记上'); return; }
    inp.value = '';
    toast('已记进今天的流水');
    tdCapToggle(false);
    await loadAll();
  } catch (err) {
    toast('没记上：' + err.message);
  } finally {
    btn.disabled = false;
  }
});
/* 速记现在是浮层（顶栏里没有一整行给它了）：点那支笔才展开，
   回车存，Esc 或点别处收起。浮层固定 340 宽，占位符一句短的就够，
   不用再按卡片宽度换文案 —— 原来那套 ResizeObserver 可以撤了。 */
function tdCapToggle(on) {
  const f = $('tdCapForm'), pen = $('tdbPen');
  if (!f || !pen) return;
  const show = on === undefined ? f.hidden : !!on;
  f.hidden = !show;
  pen.setAttribute('aria-expanded', show ? 'true' : 'false');
  if (show) setTimeout(() => $('tdCapInput').focus(), 0);
}
$('tdbPen').addEventListener('click', () => tdCapToggle());
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape') return;
  const f = $('tdCapForm');
  if (f && !f.hidden) { tdCapToggle(false); $('tdbPen').focus(); }
});
document.addEventListener('click', e => {
  const f = $('tdCapForm');
  if (!f || f.hidden) return;
  if (f.contains(e.target) || $('tdbPen').contains(e.target)) return;
  tdCapToggle(false);
});

$('memoAdd').addEventListener('click', addMemo);
$('memoInput').addEventListener('keydown', e => { if (e.key === 'Enter') addMemo(); });
function addMemo() {
  const el = $('memoInput');
  const v = el.value.trim();
  if (!v) return;
  N.memo.push({ id: uid(), text: v, at: new Date().toISOString().slice(0, 10) });
  el.value = '';
  renderMemo(); scheduleSave();
}

$('memoList').addEventListener('click', e => {
  const btn = e.target.closest('button[data-act="del"]');
  if (!btn) return;
  const id = btn.closest('.memo').dataset.id;
  N.memo = N.memo.filter(m => m.id !== id);
  renderMemo(); scheduleSave();
});

/* ---- 行程交互 ----
   两条路并存：
   ① 快加 —— 一句话 + 日期时间，回车就存，沿用「@地点」「14:30」的老写法
   ② 详细面板 —— 出发/途经/到达、跨天、航班、路费、延误，也是编辑已有行程的地方
   面板顶部那段文字可以交给本机 4B 读成字段（POST /api/parse-event）。 */
let evEdit = null;                       // 正在编辑的行程 id（null = 新建）
const EV_STOPS = () => [].slice.call(document.querySelectorAll('#evpStops .evp-stop input'));

$('evAdd').addEventListener('click', addEvent);
$('evTitle').addEventListener('keydown', e => { if (e.key === 'Enter') addEvent(); });
$('evAll').addEventListener('click', () => { showAllEv = !showAllEv; renderEvents(); });
$('evDate').value = TODAY();                       // 日期默认今天，少点两下

/* 快加时的轻解析：只抓「从A到B」「航班号」「钱」「延误」这几样确定的东西，
   不调模型 —— 回车要立刻有反应，等 3 秒会让人以为卡住了。要模型就走「详细」。
   顺手把抽掉的片段从标题里剔干净，否则列表里一条标题拖得老长。 */
const QP_ROUTE = [
  /从\s*([^\s，,。]{1,12}?)\s*(?:飞|坐|乘|开车|出发|前往|开往|到|至)\s*(?:到|至)?\s*([^\s，,。]{1,12})/,
  /([^\s，,。]{1,12}?)\s*(?:→|->|飞往|前往|到|至)\s*([^\s，,。]{1,12})/
];
function quickParse(s) {
  const out = { from: '', to: '', flight: '', fee: null, delay: null, title: s };
  let rest = s;
  for (let k = 0; k < QP_ROUTE.length; k++) {
    const m = rest.match(QP_ROUTE[k]);
    if (m) {
      out.from = m[1].trim(); out.to = m[2].trim();
      rest = rest.replace(m[0], ' ');
      break;
    }
  }
  const fl = rest.match(/(?:^|[\s，,、])([A-Za-z]{2}\d{3,4}|[GDCKZTL]\d{1,4}|\d{2,4}\s*次)(?=$|[\s，,。])/);
  if (fl) { out.flight = fl[1].replace(/\s*次$/, '').toUpperCase(); rest = rest.replace(fl[0], ' '); }
  const fee = rest.match(/(?:路费|票价|机票|车费|花了|费用)\s*(\d+(?:\.\d+)?)\s*元?/);
  if (fee) { out.fee = Number(fee[1]); rest = rest.replace(fee[0], ' '); }
  const dl = rest.match(/(?:延误|晚点)\s*(\d+)\s*分钟?/);
  if (dl) { out.delay = Number(dl[1]); rest = rest.replace(dl[0], ' '); }
  const rest2 = rest.replace(/^[的，,\s]+/, '').replace(/\s{2,}/g, ' ').trim();
  out.title = rest2 || (out.to ? '去' + out.to : (out.from ? out.from + ' 出发' : s));
  return out;
}

function addEvent() {
  const ti = $('evTitle'), dt = $('evDate'), tm = $('evTime');
  let title = ti.value.trim();
  if (!title) { ti.focus(); return; }
  let time = tm.value || '', to = '';

  /* 手输比点选快的时候，允许在标题里带上地点和时间：
     「牙医 14:30 @口腔医院」→ 标题=牙医、时间=14:30、到达地=口腔医院
     两段都只在对应输入框为空时生效，填了框里的一律以框为准。 */
  const pm = title.match(/^(.*?)\s*[@＠]\s*(.+)$/);
  if (pm && pm[1].trim()) { title = pm[1].trim(); to = pm[2].trim(); }
  if (!time) {
    const hm = title.match(/\s+(\d{1,2})[:：](\d{2})\s*$/);
    if (hm) {
      const h = +hm[1], m = +hm[2];
      if (h <= 23 && m <= 59) {
        time = String(h).padStart(2, '0') + ':' + String(m).padStart(2, '0');
        title = title.slice(0, hm.index).trim();
      }
    }
  }
  if (!title) { ti.focus(); return; }

  const q = quickParse(title);
  title = q.title || title;                       // 路线/航班/钱从标题里剔干净
  const date = dt.value || TODAY();
  N.events.push({
    id: uid(), title, date, time, place: to || q.to || '',
    from: q.from, to: to || q.to, stops: [], endDate: '', endTime: '',
    flight: q.flight, fee: q.fee, delay: q.delay, delayNote: '',
    done: false, created: new Date().toISOString()
  });
  ti.value = ''; tm.value = ''; dt.value = TODAY();
  // 存了过去的日子、又正好关着「历史」，加完看不见会以为没存上
  if (date < TODAY()) showAllEv = true;
  renderEvents(); renderUrgent(); scheduleSave();
  toast(date === TODAY() ? '已加入今天' : '已加入 ' + date.slice(5).replace('-', '/'));
}

/* ---- 详细 / 编辑面板 ---- */
function evStopsRender(list) {
  $('evpStops').innerHTML = (list || []).map(s =>
    '<span class="evp-stop"><input value="' + esc(s) + '" placeholder="途经地" autocomplete="off">'
    + '<button type="button" data-i="0" aria-label="删掉这一站">×</button></span>').join('');
}
function evOpen(ev) {
  evEdit = ev ? ev.id : null;
  $('evpHead').textContent = ev ? '编辑行程' : '新行程';
  const set = (id, v) => { $(id).value = (v == null) ? '' : v; };
  set('evpTitle', ev && ev.title); set('evpText', '');
  set('evpFrom', ev && ev.from); set('evpTo', ev && ev.to);
  set('evpDate', (ev && ev.date) || TODAY()); set('evpTime', ev && ev.time);
  set('evpEndDate', ev && ev.endDate); set('evpEndTime', ev && ev.endTime);
  set('evpFlight', ev && ev.flight);
  set('evpFee', ev && ev.fee); set('evpDelay', ev && ev.delay);
  set('evpDelayNote', ev && ev.delayNote);
  $('evpNote').textContent = '';
  evStopsRender((ev && Array.isArray(ev.stops)) ? ev.stops : []);
  const sc = $('evScrim');
  sc.hidden = false;
  $('evPanel').hidden = false;
  requestAnimationFrame(() => sc.classList.add('on'));
  $('evMore').classList.add('on');
  setTimeout(() => { const t = ev ? $('evpTitle') : $('evpText'); if (t) t.focus(); }, 40);
}
function evClose() {
  const sc = $('evScrim'), pnl = $('evPanel');
  evEdit = null;
  pnl.hidden = true;
  sc.classList.remove('on');
  setTimeout(() => { if (pnl.hidden) sc.hidden = true; }, 180);
  $('evMore').classList.remove('on');
  $('evpNote').textContent = '';
}
function evSave() {
  const val = (id) => String($(id).value || '').trim();
  const from = val('evpFrom'), to = val('evpTo');
  let title = val('evpTitle');
  const stops = EV_STOPS().map(x => x.value.trim()).filter(Boolean);
  if (!title) title = to ? '去' + to : (from ? from + ' 出发' : '');
  if (!title) { $('evpTitle').focus(); toast('至少给个标题或到达地'); return; }

  const date = val('evpDate') || TODAY();
  const time = val('evpTime'), endTime = val('evpEndTime');
  let endDate = val('evpEndDate');
  // 跨天：只填了到达时刻，且比出发时刻早 → 自动算成第二天
  if (endTime && !endDate && time && endTime < time) {
    const d = new Date(date + 'T00:00:00'); d.setDate(d.getDate() + 1);
    endDate = ymd(d);
  }
  if (!endTime) endDate = '';

  const data = {
    title, date, time,
    from, stops, to,
    endDate, endTime,
    flight: val('evpFlight').toUpperCase(),
    fee: val('evpFee') === '' ? null : Number(val('evpFee')),
    delay: val('evpDelay') === '' ? null : Number(val('evpDelay')),
    delayNote: val('evpDelayNote'),
    place: to || ''
  };
  const isEdit = !!evEdit;
  if (isEdit) {
    const ev = N.events.find(x => x.id === evEdit);
    if (ev) Object.assign(ev, data);
  } else {
    N.events.push(Object.assign({ id: uid(), done: false, created: new Date().toISOString() }, data));
  }
  if (date < TODAY()) showAllEv = true;
  evClose(); renderEvents(); renderUrgent(); scheduleSave();
  toast(isEdit ? '已更新' : '已保存');
}

/* 一段话交给本机 4B。解析慢（3~8 秒，冷启动更久），按钮要能看出在干活；
   失败也会落到规则解析，所以这里只负责把结果铺进表单，判定在后端。 */
async function evReadAI() {
  const text = $('evpText').value.trim();
  if (!text) { $('evpText').focus(); toast('先在框里写一段行程'); return; }
  const btn = $('evpRead'), old = btn.textContent;
  btn.disabled = true; btn.textContent = '正在读…';
  $('evpNote').textContent = '';
  try {
    const r = await api('/api/parse-event', { method: 'POST', body: JSON.stringify({ text }) });
    const e = (r && r.event) || {};
    const set = (id, v) => { if (v !== '' && v != null) $(id).value = v; };
    set('evpTitle', e.title); set('evpFrom', e.from); set('evpTo', e.to);
    set('evpDate', e.date); set('evpTime', e.time);
    set('evpEndDate', e.endDate); set('evpEndTime', e.endTime);
    set('evpFlight', e.flight);
    if (e.fee != null) $('evpFee').value = e.fee;
    if (e.delay != null) $('evpDelay').value = e.delay;
    if (Array.isArray(e.stops) && e.stops.length) evStopsRender(e.stops);
    $('evpNote').textContent = (r.source === 'llm' ? '模型读好了' : '模型没在线，规则读的')
      + ' · ' + ((r.ms || 0) / 1000).toFixed(1) + 's，核对一下再存';
  } catch (err) {
    $('evpNote').textContent = '读失败：' + (err && err.message ? err.message : err);
  } finally {
    btn.disabled = false; btn.textContent = old;
  }
}

$('evMore').addEventListener('click', () => {
  if (!$('evPanel').hidden) { evClose(); return; }
  evOpen(null);
});
$('evpClose').addEventListener('click', evClose);
$('evpCancel').addEventListener('click', evClose);
$('evpSave').addEventListener('click', evSave);
$('evScrim').addEventListener('click', evClose);     // 点弹窗外面＝收起
$('evpAddStop').addEventListener('click', () => {
  $('evpStops').insertAdjacentHTML('beforeend',
    '<span class="evp-stop"><input value="" placeholder="途经地" autocomplete="off">'
    + '<button type="button" data-i="0" aria-label="删掉这一站">×</button></span>');
  const ins = EV_STOPS();
  if (ins.length) ins[ins.length - 1].focus();
});
$('evpStops').addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('button[data-i]');
  if (!b) return;
  const w = b.closest('.evp-stop');
  if (w) w.remove();
});
$('evpRead').addEventListener('click', evReadAI);
// 面板里回车 = 保存（日期/时间选择器除外，那两个回车容易误触）
$('evPanel').addEventListener('keydown', e => {
  if (e.key === 'Enter' && e.target.tagName === 'INPUT' && e.target.type === 'text') {
    e.preventDefault(); evSave();
  }
});

$('evList').addEventListener('click', e => {
  const btn = e.target.closest('button[data-act]');
  const box = e.target.closest('[data-act="edit"]');
  const row = e.target.closest('.ev');
  if (!row) return;
  const ev = N.events.find(x => x.id === row.dataset.id);
  if (!ev) return;
  if (btn) {
    if (btn.dataset.act === 'toggle') ev.done = !ev.done;
    else N.events = N.events.filter(x => x.id !== ev.id);
    if (evEdit === ev.id) evClose();
    renderEvents(); renderUrgent(); scheduleSave();
    return;
  }
  if (box) evOpen(ev);          // 点中间那块 = 打开编辑，比再加个铅笔图标省地方
});


$('diary').addEventListener('input', e => {
  N.diary[diaryDay] = e.target.value;
  renderDiaryMeta();
  scheduleSave();
});
$('diaryPrev').addEventListener('click', () => {
  const d = new Date(diaryDay + 'T00:00:00');
  d.setDate(d.getDate() - 1);
  diaryDay = ymd(d);
  renderDiaryBody();
});
$('diaryNext').addEventListener('click', () => {
  const d = new Date(diaryDay + 'T00:00:00');
  d.setDate(d.getDate() + 1);
  diaryDay = ymd(d);
  renderDiaryBody();
});
$('diaryToday').addEventListener('click', () => {
  diaryDay = TODAY();
  renderDiaryBody();
});

$('btnExport').addEventListener('click', e => {
  e.preventDefault();
  const blob = new Blob([JSON.stringify({
    exported_at: new Date().toISOString(), ...N,
    // 自定义入口也算工作台配置，一起导出来才叫「备份」
    apps: APPS.custom
  }, null, 2)], { type: 'application/json' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = 'workbench-notes-' + TODAY() + '.json';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  toast('已导出行程/待办/备忘/日记 + 插件配置');
});

/* 页内锚点：告警里点「看详情」时展开对应折叠块 */
document.addEventListener('click', e => {
  const a = e.target.closest('a[href^="#"]');
  if (!a) return;
  const id = a.getAttribute('href').slice(1);
  if (!id) return;
  const box = $(id);
  if (!box) return;
  e.preventDefault();
  const d = box.closest('.card') || box;
  d.querySelectorAll('details').forEach(x => { x.open = true; });
  d.scrollIntoView({ behavior: 'smooth', block: 'center' });
});

