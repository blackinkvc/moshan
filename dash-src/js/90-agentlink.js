/* 连接 Agent：和 Agent 总线（/api/agent/*）是同一套东西，只是把「人在终端里敲」变成「点一下」。 */
(function () {
  const box = document.getElementById('alMask');
  const body = document.getElementById('alBody');
  const msg = document.getElementById('alMsg');
  if (!box || !body) return;
  let DATA = null;

  const esc = s => String(s == null ? '' : s).replace(/[&<>"]/g,
    c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const say = t => { if (msg) msg.innerHTML = t; };

  function rootLine(a) {
    const on = (a.roots || []).filter(r => r.exists);
    if (!on.length) return '';
    return on.map(r => `<b>${esc(r.mb)} MB</b> · ${r.files} 个文件${
      r.stopped ? '+' : ''}`).join(' / ') + ` <code>${esc(on[0].path)}</code>`;
  }

  function card(a) {
    const found = a.found;
    const sk = a.skill || {};
    const tags = [];
    tags.push(found ? '<span class="al-tag on">发现了</span>'
                    : '<span class="al-tag lock">这台没装</span>');
    tags.push(sk.installed
      ? `<span class="al-tag on" title="${esc(sk.path)}">说明书 已装 ${esc(sk.at)}</span>`
      : '<span class="al-tag warn">说明书 未装</span>');
    if (a.report && a.report.at) tags.push(`<span class="al-tag on">回报 ${esc(a.report.at)}</span>`);
    if (a.import && a.import.at) {
      const w = (a.import.last && a.import.last.written);
      tags.push(`<span class="al-tag">导入 ${esc(a.import.at)}${w != null ? ` +${w}` : ''}</span>`);
    }
    const evi = (a.evidence || []).map(e => `<div class="al-ev${e.locked ? ' lock' : ''}"
      title="${esc(e.what || '')}"><i class="dt"></i><span class="lb">${esc(e.label)}</span>
      ${e.locked ? '<span>加密，读不到正文</span>'
                 : `<span class="p">${esc(e.path)}</span>${e.n ? `<span>${e.n} 条</span>` : ''}`}
      </div>`).join('');
    const btns = [];
    btns.push(`<button type="button" data-al="install" data-a="${esc(a.id)}"${
      found ? '' : ' disabled'}>${sk.installed ? '重装说明' : '装说明'}</button>`);
    btns.push(`<button type="button" data-al="prompt" data-a="${esc(a.id)}"
      ${found ? '' : 'disabled'}>看内容</button>`);
    btns.push(`<button type="button" data-al="import" data-a="${esc(a.id)}"${
      found ? '' : ' disabled'}>导入</button>`);
    return `<div class="al-card${found ? '' : ' dim'}">
      <div class="al-top"><span class="al-nm">${esc(a.name)}</span>${tags.join('')}
        <span class="al-btns">${btns.join('')}</span></div>
      <div class="al-kv">${found ? rootLine(a) : '没有数据目录'}${a.note
        ? `　·　${esc(a.note)}` : ''}</div>
      ${evi ? `<div class="al-evi">${evi}</div>` : ''}
      ${a.report && a.report.note ? `<div class="al-kv">它说：${esc(a.report.note)}</div>` : ''}
    </div>`;
  }

  function render() {
    const ags = (DATA && DATA.agents) || [];
    if (!ags.length) { body.innerHTML = '<div class="al-kv">没探测到任何 agent。</div>'; return; }
    body.innerHTML = ags.map(card).join('');
  }

  async function load() {
    body.innerHTML = '<div class="al-kv">正在探测这台机器…</div>';
    try {
      DATA = await api('/api/agent/link/scan?t=' + Date.now());
      render();
    } catch (e) {
      body.innerHTML = `<div class="al-kv">探测失败：${esc(e.message || e)}</div>`;
    }
  }

  async function promptText(agent) {
    const r = await fetch('/api/agent/link/prompt?agent=' + encodeURIComponent(agent),
      { headers: { 'x-token': TOKEN }, cache: 'no-store' });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return await r.text();
  }

  box.addEventListener('click', async ev => {
    if (ev.target === box) { box.classList.remove('on'); return; }
    const b = ev.target.closest('[data-al]');
    if (!b) return;
    const agent = b.dataset.a, act = b.dataset.al;
    b.disabled = true;
    try {
      if (act === 'install') {
        const r = await api('/api/agent/link/install',
          { method: 'POST', body: JSON.stringify({ agent }) });
        if (!r.ok) throw new Error(r.error || '装不上');
        say(`说明书已写进 <code>${esc(r.path)}</code> —— 下次在 ${agent} 里说一句「把中台接上」就行`);
      } else if (act === 'prompt') {
        const txt = await promptText(agent);
        const card = b.closest('.al-card');
        const old = card.querySelector('.al-pre');
        if (old) old.remove();
        const pre = document.createElement('pre');
        pre.className = 'al-pre';
        pre.textContent = txt;
        card.appendChild(pre);
        say('这就是它下次会读到的东西：中台是谁、数据在哪、怎么回报');
        return;
      } else if (act === 'import') {
        say('正在读文件并写进中台…');
        const r = await api('/api/agent/link/import',
          { method: 'POST', body: JSON.stringify({ agent, days: 30 }), timeout: 60000 });
        if (!r.ok) throw new Error(r.error || '导入失败');
        say(`读了 <b>${r.scanned}</b> 条，新写 <b>${r.written}</b> 条，重复 ${r.dup} 条
          （${r.projects} 个项目）—— 关掉后刷新一下就能在本机工作里看到`);
      }
      await load();
    } catch (e) {
      say('没成功：' + esc(e.message || e));
    } finally {
      b.disabled = false;
    }
  });

  const open = document.getElementById('alOpen');
  if (open) open.addEventListener('click', () => {
    box.classList.add('on');
    if (!DATA) load(); else render();
  });
  document.getElementById('alX').addEventListener('click', () => box.classList.remove('on'));
  document.getElementById('alReload').addEventListener('click', load);
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && box.classList.contains('on')) box.classList.remove('on');
  });
})();
/* ---- 磁盘文件卡（2026-11-24）----
   三个模式共用一份卷列表：
     struct 只列一层（点目录进去），目录行那个「算」才递归 —— 全盘递归会卡死；
     apps   应用各自的体积（.app 是目录，必须单独递归，否则显示 0）；
     types  按扩展名归类，回答「这块盘里都是些什么」。
   一切走 /api/disk/*，服务端有 90 秒缓存，来回切 tab 不会重复扫盘。 */
/* 一份代码挂多处（2026-11-25）：
   巡检页有独立卡，「这台机器」卡内的折叠栏里还有一份。以前是 IIFE + 写死 id，
   只能存在一个。现在改成 mount(容器)：元素靠 [data-dk="…"] 在容器里找，
   每个实例自带一份 DK 状态（各自选卷、各自路径，互不影响）。
   容器用 data-card="diskbrowse" 的那份还会被布局 / 可见性逻辑当卡片数，
   所以折叠栏那份挂的是 data-dkcard="1" —— 别给它加 data-card。 */
function mountDiskbrowse(card) {
  if (!card) return null;
  if (card._dk) return card._dk;               // 同一个容器只挂一次，反复调拿到同一个实例
  const q = s => card.querySelector('[data-dk="' + s + '"]');
  const body = q('body'), stat = q('stat'), volsBox = q('vols'), modeBox = q('mode');
  const ejectBtn = q('eject');
  if (!body || !volsBox || !modeBox) return null;
  card.dataset.dkOn = '1';
  const DK = { vol: '', mode: 'struct', path: '', vols: [], home: '', data: null, seq: 0 };

  const GB = 1024 * 1024 * 1024;
  function fmt(n) {
    n = Number(n) || 0;
    if (n >= GB) return (n / GB).toFixed(n >= 10 * GB ? 0 : 1) + 'G';
    if (n >= 1048576) return Math.round(n / 1048576) + 'M';
    if (n >= 1024) return Math.round(n / 1024) + 'K';
    return n ? n + 'B' : '—';
  }
  const icoDir = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7.5A1.5 1.5 0 014.5 6h4.2l1.6 2h8.2A1.5 1.5 0 0120 9.5v8A1.5 1.5 0 0118.5 19h-14A1.5 1.5 0 013 17.5z"/></svg>';
  const icoFile = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M7 3.5h6.5L19 9v11.5H7z"/><path d="M13.5 3.5V9H19"/></svg>';

  function paintVols() {
    const cur = DK.vols.find(v => v.mount === DK.vol);
    if (cur && stat) {
      stat.textContent = cur.name + ' ' + cur.pct + '% · 余 ' + fmt(cur.free);
      stat.title = '共 ' + fmt(cur.total) + '，已用 ' + fmt(cur.used) + '，可用 ' + fmt(cur.free)
        + (cur.dmg ? '\n这是挂着的安装盘（.dmg），装完就该推出' : '');
    }
    // 选中一块「安装盘」才出现推出键：一排 Moshan 0.3.4/0.3.5/0.3.8 不是版本记录，
    // 是三个装完没弹出的 dmg。有这个键，用户不用回访达一个个找。
    if (ejectBtn) {
      const isDmg = !!(cur && cur.dmg);
      ejectBtn.hidden = !isDmg;
      if (isDmg) ejectBtn.textContent = '推出 ' + cur.name;
    }
    volsBox.innerHTML = DK.vols.map(v =>
      `<button type="button" data-dkvol="${esc(v.mount)}" class="${v.mount === DK.vol ? 'on' : ''}${v.dmg ? ' dmg' : ''}"
        aria-pressed="${v.mount === DK.vol}"
        title="${v.dmg ? '挂着的安装盘（.dmg）· 装完可以推出 ' : ''}已用 ${fmt(v.used)} / 共 ${fmt(v.total)}">
        ${esc(v.name)} ${v.pct}%${v.dmg ? '<i class="dk-dmg">安装盘</i>' : ''}</button>`).join('');
  }

  function crumbs(d) {
    const cs = d.crumbs || [];
    if (!cs.length) return '';
    return cs.map((c, i) => {
      const last = i === cs.length - 1;
      return (i ? '<span class="sep">/</span>' : '') +
        (last ? `<b>${esc(c.name)}</b>` : `<button type="button" data-dkgo="${esc(c.path)}">${esc(c.name)}</button>`);
    }).join('');
  }

  function rowCommon(e, max, tail) {
    const w = max > 0 ? Math.max(1.5, e.size / max * 100) : 0;
    // 目录的 size 只有两种来源：点过「算」的真值，或者「直接文件」的浅层值。
    // 后者一定要标 ≥ 并说明 —— Applications 的浅层值只有 32K（里面全是 .app
    // 目录），不标注会被当成「这个目录是空的」。
    const approx = e.cut || e.shallow;
    const shown = (e.dir && e.shallow && !e.size) ? '—' : ((approx ? '≥' : '') + fmt(e.size));
    const tip = e.shallow ? '只算了这个目录里的直接文件，点「算」看总量' : '';
    return `<div class="dk-bar"><i style="width:${w.toFixed(1)}%"></i></div>
      <div class="dk-sz"${tip ? ` title="${tip}"` : ''}><b>${shown}</b></div>` + (tail || '');
  }

  function render() {
    const d = DK.data;
    if (!d) { body.innerHTML = '<div class="dk-empty">读取中…</div>'; return; }
    if (!d.ok) { body.innerHTML = `<div class="dk-empty">${esc(d.error || '读不到这块盘')}</div>`; return; }
    const rows = d.entries || [];
    if (!rows.length) { body.innerHTML = '<div class="dk-empty">这个位置是空的</div>'; return; }
    const max = Math.max.apply(null, rows.map(r => r.size || 0)) || 1;

    if (DK.mode === 'struct') {
      body.innerHTML = '<div class="dk-crumbs">' + crumbs(d) +
        '<button type="button" class="dk-go" data-dkscan="1" style="margin-left:auto" ' +
        'title="把这一层每个目录都递归算一遍（慢，但算完就知道谁最占地方）">全部算</button></div>' +
        rows.map(e => `
        <div class="dk-row" data-dkpath="${esc(e.dir ? e.path : '')}">
          <div class="dk-nm ${e.dir ? 'dir' : ''}" ${e.dir ? `data-dkenter="${esc(e.path)}"` : ''}>
            <i class="ic">${e.dir ? icoDir : icoFile}</i>
            <span title="${esc(e.path)}">${esc(e.name)}</span>
            ${e.dir ? `<span style="color:var(--tx3);font-size:10px">${e.n} 项</span>` : ''}
          </div>
          ${rowCommon(e, max, e.dir
            ? `<button type="button" class="dk-go" data-dkdeep="${esc(e.path)}" title="递归算这个目录到底多大">算</button>`
            : '<span></span>')}
        </div>`).join('') +
        (d.truncated ? '<div class="dk-note">条目太多，只列了前面这些。</div>' : '');
      return;
    }

    const total = d.total || rows.reduce((s, r) => s + (r.size || 0), 0) || 1;
    if (DK.mode === 'apps') {
      body.innerHTML = rows.map(e => `
        <div class="dk-row app">
          <div class="dk-nm"><i class="ic">${icoDir}</i>
            <span title="${esc(e.path)}">${esc(e.name)}</span>
            <span style="color:var(--tx3);font-size:10px">${(e.size / total * 100).toFixed(1)}%</span>
          </div>
          ${rowCommon(e, max)}
        </div>`).join('') +
        `<div class="dk-note">共 ${rows.length} 个应用，合计 ${fmt(total)}${DK.vol === '/' ? '' : '（这块盘上的）'}。</div>`;
      return;
    }
    body.innerHTML = '<div class="dk-crumbs">' + crumbs(d) + '</div>' + rows.map(e => `
      <div class="dk-row type">
        <div class="dk-nm"><i class="ic">${icoFile}</i>
          <span>${esc(e.kind)}</span>
          <span style="color:var(--tx3);font-size:10px">${e.n} 个</span>
        </div>
        ${rowCommon(e, max)}
      </div>`).join('') +
      `<div class="dk-note">合计 ${fmt(total)}${d.truncated ? '（还没扫完，只是已经算到的部分）' : ''}。
        想看某个子目录的分类，切到「结构」点进去再切回来。</div>`;
  }

  async function load() {
    const mine = ++DK.seq;
    if (!DK.data || DK.data.path !== DK.path || DK.data.__mode !== DK.mode) {
      DK.data = null; render();
    }
    stat && (stat.textContent = stat.textContent || '—');
    const q = '/api/disk/list?mode=' + encodeURIComponent(DK.mode) +
      '&path=' + encodeURIComponent(DK.path || DK.vol || '/') + '&k=' + encodeURIComponent(TOKEN);
    try {
      // apps / types 要递归，服务端上限 2.5~8 秒，这里给足
      const d = await api(q, { timeout: 60000 });
      if (mine !== DK.seq) return;                 // 用户已经切走了，这次结果作废
      d.__mode = DK.mode;
      DK.data = d;
      render();
    } catch (e) {
      if (mine !== DK.seq) return;
      DK.data = { ok: false, error: e.message || '读取失败' };
      render();
    }
  }

  async function deepSize(path, btn) {
    btn.disabled = true; btn.textContent = '…';
    try {
      const d = await api('/api/disk/list?mode=deep&path=' + encodeURIComponent(path) +
        '&k=' + encodeURIComponent(TOKEN), { timeout: 60000 });
      if (d && d.ok) {
        const row = btn.closest('.dk-row');
        const sz = row && row.querySelector('.dk-sz b');
        if (sz) sz.textContent = (d.cut ? '≥' : '') + fmt(d.size);
        // 算出来的比这一层别的都准，直接把条拉到最满
        const bar = row && row.querySelector('.dk-bar i');
        if (bar) bar.style.width = '100%';
        btn.textContent = d.cut ? '…' : '✓';
        if (d.cut) btn.title = '目录太大，8 秒内没算完，这是已算到的部分';
        return;
      }
      btn.textContent = '算';
    } catch (e) {
      btn.textContent = '算';
      toast('算不出来：' + (e.message || e));
    } finally {
      btn.disabled = false;
    }
  }

  async function scanAll(btn) {
    btn.disabled = true;
    const old = btn.textContent;
    btn.textContent = '算…';
    try {
      const d = await api('/api/disk/list?mode=scan&path=' + encodeURIComponent(DK.path || DK.vol) +
        '&k=' + encodeURIComponent(TOKEN), { timeout: 120000 });
      if (d && d.ok) { d.__mode = 'struct'; DK.data = d; render(); return; }
      btn.textContent = old;
      toast('算不出来：' + ((d && d.error) || '未知原因'));
    } catch (e) {
      btn.textContent = old;
      toast('算不出来：' + (e.message || e));
    } finally {
      btn.disabled = false;
    }
  }

  function pickMount(mount) {
    DK.vol = mount; DK.path = mount; DK.mode = DK.mode; DK.data = null;
    paintVols(); load();
  }

  volsBox.addEventListener('click', e => {
    const b = e.target.closest('[data-dkvol]');
    if (b) pickMount(b.dataset.dkvol);
  });
  if (ejectBtn) ejectBtn.addEventListener('click', async () => {
    const cur = DK.vols.find(v => v.mount === DK.vol);
    if (!cur || !cur.dmg) return;
    if (!confirm('推出「' + cur.name + '」？\n\n这是挂着的安装盘（.dmg），不是你的数据盘 —— '
      + '推出后它就不再占 /Volumes 里一格，装好的 App 不受影响。')) return;
    const old = ejectBtn.textContent;
    ejectBtn.disabled = true; ejectBtn.textContent = '推出中…';
    try {
      const d = await api('/api/disk/eject?k=' + encodeURIComponent(TOKEN),
        { method: 'POST', body: JSON.stringify({ mount: cur.mount }), timeout: 30000 });
      if (d && d.ok) { toast('已推出 ' + cur.name); boot(); }
      else toast((d && d.error) || '推出失败');
    } catch (err) {
      toast('推出失败：' + (err.message || err));
    } finally {
      ejectBtn.disabled = false; ejectBtn.textContent = old;
    }
  });
  modeBox.addEventListener('click', e => {
    const b = e.target.closest('[data-dkmode]');
    if (!b) return;
    DK.mode = b.dataset.dkmode;
    [].forEach.call(modeBox.querySelectorAll('[data-dkmode]'), x => {
      const on = x === b;
      x.classList.toggle('on', on);
      x.setAttribute('aria-pressed', on ? 'true' : 'false');
    });
    // 切模式时把路径收回「该看的地方」：结构/应用看磁盘根（.app 只装在
    // /Applications、/System/Applications、~/Applications 三处，跟着目录跑就只剩三个），
    // 类型看家目录 —— 整块盘上 /usr、/System 那些系统文件会把「其他」顶到十几 G。
    if (DK.mode === 'types' && DK.vol === '/' && DK.home) DK.path = DK.home;
    else DK.path = DK.vol;
    DK.data = null;
    load();
  });
  body.addEventListener('click', e => {
    const go = e.target.closest('[data-dkgo]');
    if (go) { DK.path = go.dataset.dkgo; load(); return; }
    const scanBtn = e.target.closest('[data-dkscan]');
    if (scanBtn) { scanAll(scanBtn); return; }
    const deepBtn = e.target.closest('[data-dkdeep]');
    if (deepBtn) { deepSize(deepBtn.dataset.dkdeep, deepBtn); return; }
    const enter = e.target.closest('[data-dkenter]');
    if (enter) { DK.path = enter.dataset.dkenter; load(); }
  });

  async function boot() {
    try {
      const d = await api('/api/disk/volumes?k=' + encodeURIComponent(TOKEN), { timeout: 15000 });
      DK.vols = (d && d.vols) || [];
      DK.home = (d && d.home) || '';
    } catch (e) {
      DK.vols = [];
    }
    if (!DK.vols.length) {
      body.innerHTML = '<div class="dk-empty">没有可读的磁盘</div>';
      return;
    }
    pickMount(DK.vols[0].mount);
  }

  // 这不自动扫盘：是否现在开机由调用方决定 —— 独立卡在巡检页进来就 boot，
  // 折叠栏里那份等用户展开再 boot（收起不花这一次请求）。
  const inst = { boot: boot, DK: DK, card: card };
  card._dk = inst;
  return inst;
}

/* 页面上现在有几份磁盘卡就挂几份（独立卡 + 折叠栏）。已经挂过的跳过，
   所以这个函数可以反复调 —— 页面视图切换、折叠栏展开都走它。 */
function mountDisks() {
  [].forEach.call(document.querySelectorAll('[data-card="diskbrowse"], [data-dkcard="1"]'),
    c => {
      const m = mountDiskbrowse(c);
      if (!m) return;
      // 独立卡：进了巡检页就扫一次；折叠栏那份由展开动作自己 boot，这里不碰
      if (c.dataset.card === 'diskbrowse' && VIEW_PAGE === 'ops' && c.dataset.dkBoot !== '1') {
        c.dataset.dkBoot = '1';
        m.boot();
      }
    });
}

/* 这一块的函数定义在页面最后一个 script 里，比上面那段初始化晚执行，
   所以挂载放在这儿自己做 —— 页面视图那时已经把卡搬好位置了。 */
if (MORE || VIEW_PAGE) mountDisks();

/* ---- 编辑态：左栏条目上下拖（2026-11-29）----
   用户原话：「左边的功能，这些入口可以上下自由移动，在编辑模式下，但这些不能换大小」。
   所以这里只做「序」：按住一行上下拖，落点用一条浅色槽表示，松手就落在槽里。
   没有缩放手柄 —— 一行就是 31px 的定宽条，能改大小就不是「一列列表」了。
   序写进 APP_LAYOUT.order（顶栏那份同一个字段），拖完生效到下一次开页面。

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
  // 只认「功能」那几行：工作台那组是板子（data-board），它有自己的顺序，
  // 我不能拿 APP_LAYOUT.order 去记它 —— 那是入口的顺序。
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
  // 行本体拔出来跟着指针：fixed + 原宽度（宽度不跟着变，只跟 Y）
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
  // 拖到上下边缘时替用户滚：一列二十行，不滚挪不到头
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
  if (d.ph.parentElement) d.ph.parentElement.insertBefore(d.row, d.ph);
  if (d.ph.parentElement) d.ph.remove();
  if (!cancel) sideSaveOrder();
}

/* 按屏幕上的实际顺序记下来（两个分组各扫一遍，合起来就是全局序）。
   APP_LAYOUT.order 只装「看见过的 id」，服务端后来才加的入口由 appSeq() 补在后面。 */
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
