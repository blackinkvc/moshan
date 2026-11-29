/* ============ 记账（2026-11-18） ============
   数据在服务端：<数据根>/12-记账/账本.json；图和原截图在同目录下。
   卡片只负责「看 + 丢截图」，改字段全在右侧抽屉里做——卡片里塞表单的话
   一张卡就变成三个嵌套滚动区，手机上没法用。 */
const LG_PAGE = 4;
const LG_CATS = ['数码', '家电', '家居', '服饰', '书籍', '食品', '出行', '其他'];
const LG_PLATS = ['淘宝', '京东', '拼多多', '闲鱼', '得物', '抖音', '小红书',
  'Apple', '小米', '华为', '苏宁', '唯品会', '亚马逊', '实体店', '其他'];
const LG = { items: [], sum: {}, expanded: false, busy: 0, cur: null, raw: '', from: null };

function money(v, sign) {
  const n = Number(v || 0);
  const s = (Math.abs(n) >= 1000)
    ? Math.round(Math.abs(n)).toLocaleString('zh-CN')
    : (Math.abs(n) % 1 ? Math.abs(n).toFixed(2) : String(Math.round(Math.abs(n))));
  return (n < 0 ? '-' : (sign && n > 0 ? '+' : '')) + '¥' + s;
}
function lgSrc(id, w) {
  // 走 id 而不是文件路径：账本里存的是相对路径，服务端的 /api/raw 只认绝对路径
  return '/api/ledger/img?id=' + encodeURIComponent(id) + '&w=' + (w || 400)
    + '&k=' + encodeURIComponent(TOKEN);
}
function lgMMDD(d) {
  if (!d) return '';
  const p = String(d).split('-');
  return p.length >= 3 ? (+p[1]) + '月' + (+p[2]) + '日' : d;
}

function renderLedger() {
  const L = (S && S.ledger) || { summary: {}, items: [] };
  const items = Array.isArray(L.items) ? L.items : [];
  const su = L.summary || {};
  LG.items = items; LG.sum = su;

  const spent = Number(su.spent || 0), rec = Number(su.recovered || 0);
  const net = Number(su.net || 0), owned = Number(su.owned || 0), sold = Number(su.sold || 0);
  $('lgStats').innerHTML =
    '<div><b>' + money(spent) + '</b><span>一共花的</span></div>'
    + '<div><b' + (rec > 0 ? ' class="ok"' : '') + '>' + money(rec) + '</b><span>卖回来的</span></div>'
    + '<div><b>' + money(net) + '</b><span>净支出</span></div>';

  const show = LG.expanded ? items : items.slice(0, LG_PAGE);
  const wideLast = show.length % 2 === 1 && !LG.expanded;
  setHTML($('lgGrid'), show.map((it, i) => lgCard(it, wideLast && i === show.length - 1)).join(''));
  // 一条都没有时不摆三个 ¥0 和一个孤零零的「打开文件夹」，空白态自己就是入口
  $('lgStats').hidden = !items.length;
  $('lgAdd').hidden = !items.length;
  $('lgGrid').hidden = !items.length;
  $('lgEmpty').hidden = !!items.length;
  $('lgFoot').hidden = !items.length;
  $('lgFootTxt').textContent = items.length
    ? '共 ' + items.length + ' 件 · 在用 ' + owned + (sold ? ' · 已卖 ' + sold : '')
    : '';
  $('lgMore').hidden = items.length <= LG_PAGE;
  $('lgMore').textContent = LG.expanded ? '收起' : '展开全部';
  paintLgBusy();
}

function lgCard(it, wide) {
  const sold = it.status === '已卖';
  const hasPic = !!it.image;
  const pic = '<span class="lg-pic' + (hasPic ? '' : ' nf') + '">'
    + (hasPic
      ? '<img src="' + lgSrc(it.id, 400) + '" alt="" loading="lazy">'
      : '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M3 15l4.5-4 4 3.5L15 11l6 5"/></svg><span>没裁出图</span>')
    + (sold ? '<i class="lg-badge">已卖</i>' : '')
    + ((it.conf && it.conf.length) ? '<i class="lg-warn" title="有字段没认出来，点开确认一下"></i>' : '')
    + '</span>';
  const sub = [it.platform || '平台待填', sold ? ('卖给' + (it.sold_to || '匿名')) : lgMMDD(it.bought_at)]
    .filter(Boolean).join('<i></i>');
  let money2;
  if (sold) {
    const p = Number(it.pnl || 0);
    const cls = p > 0 ? 'up' : (p < 0 ? 'dn' : 'fl');
    const txt = p === 0 ? '不赔不赚' : (p > 0 ? '+' : '-') + '¥' + Math.abs(p).toLocaleString('zh-CN');
    money2 = '<span class="lg-pr">' + money(it.sold_price) + '<em class="' + cls + '">' + txt + '</em></span>';
  } else {
    money2 = '<span class="lg-pr">' + money(it.price) + '<em class="fl">用了 ' + (it.days || 0) + ' 天</em></span>';
  }
  return '<button type="button" class="lg-item' + (sold ? ' sold' : '') + (wide ? ' wide' : '')
    + '" data-lg="' + esc(it.id) + '"'
    + ' title="' + esc(it.name + ' · 点开补充或修改') + '">'
    + pic + '<span class="lg-info">'
    + '<span class="lg-nm">' + esc(it.name) + '</span>'
    + '<span class="lg-sub">' + sub + '</span>'
    + money2 + '</span></button>';
}

function paintLgBusy() {
  const card = document.querySelector('.card.lg');
  if (!card) return;
  card.classList.toggle('busy', LG.busy > 0);
  $('lgBusy').hidden = LG.busy <= 0;
  if (LG.busy > 0) $('lgBusyTxt').textContent = LG.busy > 1 ? ('认字中… 共 ' + LG.busy + ' 张') : '认字、裁图…';
  $('lgAdd').disabled = LG.busy > 0;
}

/* —— 丢截图进来：选文件 / 拖进来 / ⌘V 粘贴，三条路都收 —— */
function lgPick() { const f = $('lgFile'); f.value = ''; f.click(); }

async function lgUpload(files) {
  const list = [].slice.call(files || []).filter(f => f && (!f.type || /^image\//.test(f.type)));
  if (!list.length) { toast('只认图片'); return; }
  LG.busy += list.length; paintLgBusy();
  const fd = new FormData();
  list.forEach((f, i) => fd.append('files', f, f.name || ('shot-' + i + '.png')));
  try {
    // 上传走 multipart，不能用 api()（它会强塞 JSON 的 Content-Type）
    const r = await fetch('/api/ledger/upload', { method: 'POST', headers: { 'x-token': TOKEN }, body: fd });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const d = await r.json();
    const added = d.added || [], bad = d.failed || [];
    if (added.length) {
      if (added.length === 1) {
        const it = added[0].item;
        toast('已记：' + it.name + ' ' + money(it.price));
        if ((added[0].conf || []).length) {
          setTimeout(() => toast('有字段没认出来，点开那张卡补一下'), 1600);
        }
      } else {
        toast('已记 ' + added.length + ' 件');
      }
    }
    if (bad.length) toast((added.length ? '另有 ' : '') + bad.length + ' 张没认成：' + (bad[0].error || ''));
    await loadAll();
  } catch (e) {
    toast('上传失败：' + e.message);
  } finally {
    LG.busy = Math.max(0, LG.busy - list.length);
    paintLgBusy();
  }
}

/* —— 详情抽屉 —— */
function lgFillSelect(sel, list, val) {
  const opts = list.slice();
  if (val && opts.indexOf(val) < 0) opts.unshift(val);
  sel.innerHTML = (list === LG_PLATS ? '<option value="">待填</option>' : '')
    + opts.map(o => '<option value="' + esc(o) + '">' + esc(o) + '</option>').join('');
  sel.value = val || (list === LG_PLATS ? '' : list[0]);
}

function paintLgPnl() {
  const box = $('lgPnl');
  if (!$('lgSold').checked) { box.hidden = true; return; }
  const price = parseFloat(String($('lgPrice').value).replace(/[^\d.]/g, '')) || 0;
  const sp = parseFloat(String($('lgSoldPrice').value).replace(/[^\d.]/g, ''));
  const it = LG.cur || {};
  const d1 = $('lgDate').value || it.bought_at;
  const d2 = $('lgSoldAt').value;
  let days = 0;
  if (d1 && d2) {
    const t = (Date.parse(d2) - Date.parse(d1)) / 86400000;
    if (isFinite(t) && t >= 0) days = Math.round(t);
  }
  box.hidden = false;
  if (sp === undefined || isNaN(sp)) {
    box.innerHTML = '<span>填上卖出价，这里算赚了多少</span>';
    return;
  }
  const p = sp - price;
  const cls = p > 0 ? 'up' : (p < 0 ? 'dn' : '');
  const pct = price > 0 ? Math.round(p / price * 100) : 0;
  box.innerHTML = '<span>持有 ' + days + ' 天 · 日均 ' + money(price / Math.max(1, days))
    + '</span><b class="' + cls + '">' + (p >= 0 ? '+' : '-') + money(Math.abs(p)).slice(1)
    + '</b><span>（' + (pct >= 0 ? '+' : '') + pct + '%）</span>';
}

function lgOpen(id) {
  LG.from = document.activeElement;
  api('/api/ledger/item?id=' + encodeURIComponent(id)).then(r => {
    if (!r.ok) { toast(r.error || '打不开这条'); return; }
    const it = r.item;
    LG.cur = it; LG.raw = it.raw || '';
    $('lgDrTitle').textContent = it.status === '已卖' ? '已卖出的东西' : '记账详情';
    const shot = $('lgShot');
    shot.innerHTML = (it.image
      ? '<img src="' + lgSrc(it.id, 800) + '" alt="">'
      : '<div class="ph">这张截图没裁出产品图<br>可以「换一张」放张实物图</div>')
      + '<div class="lg-shot-btns"><button type="button" id="lgRePic">换图</button>'
      + (it.raw ? '<button type="button" id="lgSeeRaw">看原截图</button>' : '') + '</div>';
    $('lgName').value = it.name || '';
    lgFillSelect($('lgCat'), LG_CATS, it.category || '其他');
    lgFillSelect($('lgPlat'), LG_PLATS, it.platform || '');
    $('lgDate').value = it.bought_at || '';
    $('lgPrice').value = it.price || '';
    $('lgShop').value = it.shop || '';
    $('lgNote').value = it.note || '';
    $('lgSold').checked = it.status === '已卖';
    $('lgSoldAt').value = it.sold_at || '';
    $('lgSoldPrice').value = (it.sold_price === null || it.sold_price === undefined) ? '' : it.sold_price;
    $('lgSoldTo').value = it.sold_to || '';
    $('lgSellFields').hidden = !$('lgSold').checked;
    $('lgDel').classList.remove('armed');
    $('lgDel').textContent = '删除';
    paintLgPnl();
    $('lgScrim').hidden = false;
    const d = $('lgDrawer');
    d.hidden = false;
    requestAnimationFrame(() => { d.classList.add('on'); $('lgScrim').classList.add('on'); });
    drawerOpen = true;           // 借用同一套「抽屉开着」的状态：⌘W/Esc 才拦得住
    setTimeout(() => $('lgName').focus(), 80);
  }).catch(e => toast('打不开：' + e.message));
}

function closeLgDrawer() {
  const d = $('lgDrawer'), s = $('lgScrim');
  if (!d || d.hidden) return;
  d.classList.remove('on'); s.classList.remove('on');
  drawerOpen = false; LG.cur = null;
  setTimeout(() => { if (d.hidden === false && !d.classList.contains('on')) { d.hidden = true; s.hidden = true; } }, 280);
  if (LG.from && LG.from.focus) { try { LG.from.focus(); } catch (e) { } }
  LG.from = null;
}

async function lgSave() {
  const it = LG.cur;
  if (!it) return;
  const sold = $('lgSold').checked;
  const patch = {
    name: $('lgName').value.trim() || '（待命名）',
    category: $('lgCat').value,
    platform: $('lgPlat').value,
    bought_at: $('lgDate').value,
    price: $('lgPrice').value.trim(),
    shop: $('lgShop').value.trim(),
    note: $('lgNote').value,
    status: sold ? '已卖' : '在用',
    sold_at: sold ? ($('lgSoldAt').value || '') : '',
    sold_price: sold ? ($('lgSoldPrice').value.trim() || '') : '',
    sold_to: $('lgSoldTo').value.trim()
  };
  const b = $('lgSave');
  b.disabled = true;
  try {
    const r = await api('/api/ledger/update', { method: 'POST', body: JSON.stringify({ id: it.id, patch: patch }) });
    if (!r.ok) { toast(r.error || '没存上'); return; }
    closeLgDrawer();
    toast(sold ? '已记卖出：' + (r.item.sold_price ? money(r.item.sold_price) : '价钱待补') : '已保存');
    await loadAll();
  } catch (e) {
    toast('保存失败：' + e.message);
  } finally {
    b.disabled = false;
  }
}

async function lgUpload1(file, iid) {
  if (!file) return;
  const fd = new FormData();
  fd.append('file', file, file.name || 'pic.png');
  try {
    const r = await fetch('/api/ledger/image?id=' + encodeURIComponent(iid)
      + '&k=' + encodeURIComponent(TOKEN), { method: 'POST', headers: { 'x-token': TOKEN }, body: fd });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const d = await r.json();
    if (!d.ok) { toast(d.error || '换图失败'); return; }
    toast('产品图换了');
    const again = await api('/api/ledger/item?id=' + encodeURIComponent(iid));
    if (again.ok) {
      const keep = LG.cur;
      LG.cur = keep;
      const newImg = again.item.image;
      if (newImg) {
        const img = $('lgShot').querySelector('img');
        if (img) img.src = lgSrc(iid, 800) + '&t=' + Date.now();
      }
    }
    await loadAll();
  } catch (e) {
    toast('换图失败：' + e.message);
  }
}

/* 事件：卡片上的一切 */
document.addEventListener('click', e => {
  const add = e.target.closest('#lgAdd, [data-lgadd]');
  if (add) { lgPick(); return; }
  const one = e.target.closest('[data-lg]');
  if (one && !editing) { lgOpen(one.dataset.lg); return; }
});
$('lgFile').addEventListener('change', e => { lgUpload(e.target.files); e.target.value = ''; });
$('lgMore').addEventListener('click', () => { LG.expanded = !LG.expanded; renderLedger(); });
$('lgOpenDir').addEventListener('click', async () => {
  try { await api('/api/ledger/open', { method: 'POST', body: '{}' }); toast('已打开 12-记账 文件夹'); }
  catch (e) { toast('打不开文件夹'); }
});
$('lgDrClose').addEventListener('click', closeLgDrawer);
$('lgCancel').addEventListener('click', closeLgDrawer);
$('lgScrim').addEventListener('click', closeLgDrawer);
$('lgSave').addEventListener('click', lgSave);
$('lgSold').addEventListener('change', () => {
  $('lgSellFields').hidden = !$('lgSold').checked;
  if ($('lgSold').checked && !$('lgSoldAt').value) {
    $('lgSoldAt').value = new Date().toISOString().slice(0, 10);
  }
  paintLgPnl();
});
['lgPrice', 'lgSoldPrice', 'lgSoldAt', 'lgDate'].forEach(id => {
  $(id).addEventListener('input', paintLgPnl);
  $(id).addEventListener('change', paintLgPnl);
});
$('lgDel').addEventListener('click', async () => {
  const it = LG.cur;
  if (!it) return;
  const b = $('lgDel');
  if (!b.classList.contains('armed')) {
    b.classList.add('armed'); b.textContent = '确认删除？';
    setTimeout(() => { if (b.classList.contains('armed')) { b.classList.remove('armed'); b.textContent = '删除'; } }, 4000);
    return;
  }
  try {
    const r = await api('/api/ledger/remove', { method: 'POST', body: JSON.stringify({ id: it.id }) });
    if (!r.ok) { toast(r.error || '删不掉'); return; }
    closeLgDrawer();
    toast('已删，图和原截图进了 _回收站');
    await loadAll();
  } catch (e) { toast('删除失败：' + e.message); }
});
/* 换图 / 看原截图：按钮是抽屉打开后现插的，用委托 */
$('lgShot').addEventListener('click', e => {
  if (e.target.closest('#lgRePic')) { $('lgFile1').value = ''; $('lgFile1').click(); return; }
  if (e.target.closest('#lgSeeRaw') && LG.cur) {
    window.open('/api/ledger/img?id=' + encodeURIComponent(LG.cur.id) + '&raw=1&k='
      + encodeURIComponent(TOKEN), '_blank');
  }
});
$('lgFile1').addEventListener('change', e => {
  const f = e.target.files && e.target.files[0];
  e.target.value = '';
  if (f && LG.cur) lgUpload1(f, LG.cur.id);
});

/* 拖进卡片 / ⌘V 粘贴：截图是「丢」进来的，别让人先去点按钮 */
(function () {
  const card = document.querySelector('.card.lg');
  if (!card) return;
  const hasFiles = e => !!(e.dataTransfer && [].indexOf.call(e.dataTransfer.types || [], 'Files') >= 0);
  ['dragenter', 'dragover'].forEach(t => card.addEventListener(t, e => {
    if (!hasFiles(e)) return;
    e.preventDefault(); card.classList.add('dragging');
  }));
  card.addEventListener('dragleave', e => {
    if (e.target === card || !card.contains(e.relatedTarget)) card.classList.remove('dragging');
  });
  card.addEventListener('drop', e => {
    if (!hasFiles(e)) return;
    e.preventDefault(); card.classList.remove('dragging');
    lgUpload(e.dataTransfer.files);
  });
  document.addEventListener('paste', e => {
    const t = e.target;
    if (t && (/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName) || t.isContentEditable)) return;
    const items = [].slice.call((e.clipboardData && e.clipboardData.items) || []);
    const files = items.filter(i => i.kind === 'file' && /^image\//.test(i.type))
      .map(i => i.getAsFile()).filter(Boolean);
    if (files.length) { e.preventDefault(); lgUpload(files); }
  });
})();

