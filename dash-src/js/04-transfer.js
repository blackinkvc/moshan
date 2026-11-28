/* ================= 文件传输助手 =================
   只做三件事：把历史画成一条时间线、把要发的送出去、能删。
   布局是群聊式的：本机发的靠右（绿气泡），别的设备发来的靠左（白气泡 + 设备头像）。
   哪边只由 src 决定 —— 见 TF_SELF，白名单之外一律算「外面来的」，
   所以以后接新设备（新 src）不用再动这里，它自己会落到左边。
   日期分隔居中。条目来自 /api/transfer；文件走 /api/transfer/file
   （img 标签带不了 header，所以带 k=）。 */
const TFR = { items: [], stats: null, push: null, busy: false, at: '' };

/* 哪些 src 算「本机」。不在这里的（wechat，以及以后任何新设备）都算外面来的。 */
const TF_SELF = { web:1, host:1, mac:1, macmini:1, local:1, desk:1, mine:1 };
/* 设备的名字 / 头像字 / 颜色。没登记的 src 用哈希从色板里挑一个，名字就直接显示 src。 */
const TF_DEV = {
  web:   {name:'本机', short:'本', color:'#4f46e5'},
  wechat:{name:'微信', short:'微', color:'#07c160'},
  xhs:   {name:'小红书', short:'书', color:'#ff2442'},
  tg:    {name:'Telegram', short:'T', color:'#2aabee'},
  file:  {name:'文件', short:'文', color:'#64748b'},
};
const TF_HUE = ['#4f46e5','#0d9f6e','#2563eb','#b45309','#e11d48','#0891b2','#db2777'];
function tfDevMeta(src) {
  const k = String(src || '').toLowerCase();
  if (TF_DEV[k]) return TF_DEV[k];
  let h = 0;
  for (let i = 0; i < k.length; i++) h = (h * 31 + k.charCodeAt(i)) >>> 0;
  return {name: k || '未知', short: (k || '?').slice(0, 1).toUpperCase(), color: TF_HUE[h % TF_HUE.length]};
}

function tfFileUrl(it, w, dl) {
  let u = '/api/transfer/file?id=' + encodeURIComponent(it.id)
    + '&k=' + encodeURIComponent(TOKEN);
  if (w) u += '&w=' + w;
  if (dl) u += '&dl=1';
  return u;
}
function tfHost(u) {
  try { return new URL(u).host.replace(/^www\./, ''); } catch (e) { return u; }
}
function tfHM(at) { return String(at || '').slice(11, 16); }
function tfDayLabel(key) {
  const d = new Date(key + 'T00:00:00');
  if (isNaN(d)) return key;
  const now = new Date();
  const today = now.getFullYear() + '-' + String(now.getMonth() + 1).padStart(2, '0') + '-' + String(now.getDate()).padStart(2, '0');
  const y = new Date(now.getTime() - 86400000);
  const yest = y.getFullYear() + '-' + String(y.getMonth() + 1).padStart(2, '0') + '-' + String(y.getDate()).padStart(2, '0');
  if (key === today) return '今天';
  if (key === yest) return '昨天';
  const sameYear = d.getFullYear() === now.getFullYear();
  return (sameYear ? '' : d.getFullYear() + '年') + (d.getMonth() + 1) + '月' + d.getDate() + '日';
}
function tfExt(name) {
  const m = String(name || '').match(/\.([A-Za-z0-9]{1,5})$/);
  return m ? m[1].toUpperCase() : '文件';
}
function tfAutoLink(text) {
  return esc(text).replace(/(https?:\/\/[^\s<]+)/g,
    u => '<a href="' + u + '" target="_blank" rel="noreferrer">' + u + '</a>');
}

async function loadTransfer(force) {
  try {
    const d = await api('/api/transfer?limit=60');
    TFR.items = d.items || [];
    TFR.stats = d.stats || null;
    TFR.push = d.push || null;
    TFR.at = d.at || '';
    tfPaint();
  } catch (e) {
    const inEl = $('tfIn');
    if (inEl && !TFR.items.length) {
      inEl.innerHTML = '<div class="tf-empty">读不到：' + esc(e.message) + '</div>';
    }
  }
}

/* 推送失败条：卡片说「发送成功」只代表记账成功；能不能到手机是另一条链
   （pocket → gateway → 微信 sendMessage）。这条链断的时候，端口、页面、发送
   按钮三处都是好的 —— 只能靠账本说话。数据来自 /api/transfer 的 push 段，
   和巡检的 transfer_push 读的是同一个账本，口径不会分叉。 */
function tfPaintPush() {
  const box = $('tfPush');
  if (!box) return;
  const p = TFR.push || {};
  const n = p.failed || 0;
  if (!n) {
    box.hidden = true;
    const bd = $('tfPushB');
    if (bd) bd.hidden = true;
    $('tfPushBtn').setAttribute('aria-expanded', 'false');
    return;
  }
  box.hidden = false;
  $('tfpN').textContent = n + ' 条';
  const names = (p.names || []).filter(Boolean);
  $('tfpWhy').textContent = '· ' + (names[0] || '图片 / 文件')
    + (names.length > 1 ? ' 等' : '') + ' · 微信拒收本体';
  const hm = (v) => String(v || '').replace('T', ' ').slice(5, 16);
  $('tfPushB').innerHTML =
    '<div class="wrow"><span class="wk">原因</span><span class="wv">'
      + esc('这几条记账成功了，但「本体发到手机」那一步被微信拒了：'
        + (p.error || '（没留下错误原话）')
        + '。纯文本能到，只有图片/文件本体到不了 —— 手机上最多收到一句「［图片］xxx.png」。')
    + '</span></div>'
    + '<div class="wrow"><span class="wk">解决</span><span class="wv fx">'
      + esc('① 东西还在传输助手里：点条目的「下载」拿到文件，用手机微信自己发一遍\n'
        + '② 已加重试与账本：同一条按 0 / 20 / 90 秒各试一次，成败写 14-传输/推送失败.jsonl\n'
        + '③ 巡检每轮多查一项 transfer_push —— 再断会出现在巡检日志里，不用靠人发现')
    + '</span></div>'
    + '<div class="wrow"><span class="wk">时段</span><span class="wv">'
      + esc(hm(p.since) + ' → ' + hm(p.at) + '（近 ' + (p.hours || 6) + ' 小时，共推 '
        + (p.total || 0) + ' 条）')
    + '</span></div>'
    + '<div class="tfp-act"><button type="button" class="tfp-re" id="tfpRe">重推这几条</button>'
    + '<span class="tfp-tip">通道恢复后点一下补发；结果 1~2 分钟后回来看</span></div>';
}

/* 推送失败条点开/收起（只切这一块，不动整卡） */
document.addEventListener('click', e => {
  const h = e.target.closest('#tfPushBtn');
  if (!h) return;
  const b = $('tfPushB');
  if (!b) return;
  const open = h.getAttribute('aria-expanded') === 'true';
  h.setAttribute('aria-expanded', open ? 'false' : 'true');
  b.hidden = open;
});

/* 「重推这几条」：微信侧的媒体通道坏了会自己好，好了以后人要能一键补发，
   不用一条条下载再手动发。后台线程推，前端等 4 秒重拉一次看账本。 */
document.addEventListener('click', async e => {
  const btn = e.target.closest('#tfpRe');
  if (!btn || btn.disabled) return;
  const old = btn.textContent;
  btn.disabled = true; btn.textContent = '重推中…';
  try {
    const ids = (TFR.push && TFR.push.ids) || [];
    const r = await api('/api/transfer/repush', {
      method: 'POST', body: JSON.stringify({ ids: ids }),
    });
    toast(r.queued ? '已重推 ' + r.queued + ' 条' : '没有可重推的条目');
    setTimeout(() => loadTransfer(true), 4000);
  } catch (err) {
    toast('重推失败：' + err.message);
  } finally {
    btn.disabled = false; btn.textContent = old;
  }
});

function tfPaint() {
  const box = $('tfBody'), inn = $('tfIn');
  if (!box || !inn) return;
  const st = TFR.stats || { total: 0, today: 0 };
  const card = box.closest('.card');
  if (card) card.classList.toggle('tf-none', !TFR.items.length);
  $('tfStat').textContent = (st.total || 0) + ' 条'
    + (st.today ? ' · 今天 ' + st.today : '');
  tfPaintPush();
  // 第一次画就贴到底（聊天窗口的默认位置是新消息在下）；之后只在「本来就在底部」时才自动跟。
  // 图片是后到的：它一撑高，原本贴底的就不再贴底了，所以记住「该不该贴」，
  // 等 img 的 load 事件到了再补一次 —— 否则每次刷新最新那张图都被输入框切掉一半。
  TFR.stick = TFR.painted === undefined
    || box.scrollHeight - box.scrollTop - box.clientHeight < 70;
  const keepTop = box.scrollTop;      // 往上翻历史时，60 秒一刷不能把人弹回页首
  TFR.painted = true;
  if (!TFR.items.length) {
    setHTML(inn, '<div class="tf-empty"><b>手机发来的在左，自己发的在右</b>'
      + '手机微信发一句话、链接、图片或文件过来，落在左边；<br>'
      + '在下面输入框发的落在右边 —— 以后换别的设备，也一样。</div>');
    return;
  }
  // 时间线从旧到新，最新的在最下面（跟聊天窗口一致）
  const list = TFR.items.slice().reverse();
  let html = '', lastDay = '';
  list.forEach(it => {
    const day = String(it.at || '').slice(0, 10);
    if (day !== lastDay) {
      html += '<div class="tf-day">' + esc(tfDayLabel(day)) + '</div>';
      lastDay = day;
    }
    html += tfRow(it);
  });
  setHTML(inn, html);
  if (TFR.justSent) { TFR.stick = true; TFR.justSent = false; }
  if (TFR.stick) box.scrollTop = box.scrollHeight;
  else box.scrollTop = keepTop;        // innerHTML 换掉后滚动位置会归零，得自己放回去
  // 布局/图片是这一帧之后才定下来的，所以下一帧、再稍等一下各补一次；
  // 只在「该贴着底」的时候补，不打断正在往上翻的人。
  const stick = () => { if (TFR.stick) box.scrollTop = box.scrollHeight; };
  requestAnimationFrame(stick);
  setTimeout(stick, 140);
  [].forEach.call(inn.querySelectorAll('img'), im => {
    im.addEventListener('load', stick);
  });
  // 图解码完、换行重排、字号变化……内容高度变了就再贴一次。比猜延迟靠谱。
  if (!TFR.ro && window.ResizeObserver) {
    TFR.ro = new ResizeObserver(stick);
  }
  if (TFR.ro) { TFR.ro.disconnect(); TFR.ro.observe(inn); }
}

function tfRow(it) {
  const isSelf = !!TF_SELF[String(it.src || '').toLowerCase()];
  const dev = tfDevMeta(it.src);
  let body = '';
  if (it.kind === 'image') {
    body = '<img class="tf-img" data-tfimg="' + esc(it.id) + '" alt="' + esc(it.name || '图片')
      + '" src="' + tfFileUrl(it, 640) + '" loading="lazy">';
  } else if (it.kind === 'video') {
    body = '<div class="tf-media"><video controls preload="metadata" src="'
      + tfFileUrl(it) + '"></video></div>';
  } else if (it.kind === 'voice') {
    body = '<div class="tf-media"><audio controls preload="none" src="'
      + tfFileUrl(it) + '"></audio></div>';
  } else if (it.kind === 'link') {
    const links = it.links || [];
    body = links.map(u => '<a class="tf-link" href="' + esc(u) + '" target="_blank" rel="noreferrer">'
      + '<div class="tf-lhost">' + esc(tfHost(u)) + '</div>'
      + '<div class="tf-lurl">' + esc(u) + '</div></a>').join('');
  } else if (it.kind === 'file') {
    body = '<a class="tf-file" href="' + tfFileUrl(it, 0, 1) + '" download>'
      + '<span class="tf-ico">' + esc(tfExt(it.name)) + '</span>'
      + '<span class="tf-fmain"><span class="tf-fname">' + esc(it.name || '文件') + '</span>'
      + '<span class="tf-fmeta">' + esc(it.size_h || '') + '</span></span>'
      + '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11M7.5 10.5 12 15l4.5-4.5"/><path d="M5 19h14"/></svg>'
      + '</a>';
  } else {
    body = '<div class="tf-bub">' + tfAutoLink(it.text || '') + '</div>';
  }
  const copy = it.text ? '<button type="button" data-tfcopy="' + esc(it.id) + '">复制</button>' : '';
  const dl = it.kind && it.kind !== 'text' && it.kind !== 'link'
    ? '<button type="button" data-tfdl="' + esc(it.id) + '">下载</button>' : '';
  // 群聊式：别的设备发来的在左、带设备头像和名字；本机发的在右、只有时间。
  const av = isSelf ? ''
    : '<span class="tf-av" style="background:color-mix(in srgb,' + dev.color + ' 18%,transparent);color:'
      + dev.color + '" title="' + esc(dev.name) + '">' + esc(dev.short) + '</span>';
  const stamp = isSelf ? tfHM(it.at) : dev.name + ' · ' + tfHM(it.at);
  return '<div class="tf-row ' + (isSelf ? 'out' : 'in') + '" data-tfid="' + esc(it.id) + '">'
    + av
    + '<div class="tf-stack">'
    + '<span class="tf-time">' + esc(stamp) + '</span>'
    + body
    + '<span class="tf-acts">' + copy + dl
    + '<button type="button" class="del" data-tfdel="' + esc(it.id) + '">删除</button></span>'
    + '</div></div>';
}

async function tfSend() {
  const el = $('tfInput');
  const text = (el.value || '').trim();
  if (!text || TFR.busy) return;
  TFR.busy = true; $('tfSend').disabled = true;
  try {
    const r = await api('/api/transfer/add', {
      method: 'POST', body: JSON.stringify({ text: text, src: 'web' }),
    });
    if (!r.ok) throw new Error(r.error || '没发出去');
    el.value = ''; el.style.height = 'auto';
    TFR.justSent = true;
    await loadTransfer();
  } catch (e) {
    toast('没发出去：' + e.message);
  } finally {
    TFR.busy = false; $('tfSend').disabled = false;
  }
}

async function tfUpload(files) {
  const list = [].slice.call(files || []);
  if (!list.length) return;
  const fd = new FormData();
  list.forEach(f => fd.append('files', f, f.name || '未命名'));
  $('tfSend').disabled = true;
  TFR.busy = true;
  try {
    const r = await fetch('/api/transfer/upload', {
      method: 'POST', headers: { 'x-token': TOKEN }, body: fd, cache: 'no-store',
    });
    const d = await r.json();
    if (!d.ok) throw new Error((d.failed && d.failed[0] && d.failed[0].error) || '没传上去');
    TFR.justSent = true;
    await loadTransfer();
    if (d.failed && d.failed.length) toast(d.failed.length + ' 个没传上去');
  } catch (e) {
    toast('没传上去：' + e.message);
  } finally {
    TFR.busy = false; $('tfSend').disabled = false;
    $('tfFile').value = '';
  }
}

function tfView(it) {
  let v = document.querySelector('.tf-view');
  if (!v) {
    v = document.createElement('div');
    v.className = 'tf-view';
    v.addEventListener('click', () => v.classList.remove('on'));
    document.body.appendChild(v);
  }
  v.innerHTML = '<img src="' + tfFileUrl(it) + '" alt="">';
  v.classList.add('on');
}

/* 图片/文件地址要跟着 token 走；下载统一走 a[download]，不再开新窗口 */
document.addEventListener('click', e => {
  const img = e.target.closest('[data-tfimg]');
  if (img) {
    const it = TFR.items.find(x => x.id === img.dataset.tfimg);
    if (it) tfView(it);
    return;
  }
  const dl = e.target.closest('[data-tfdl]');
  if (dl) {
    const it = TFR.items.find(x => x.id === dl.dataset.tfdl);
    if (it) {
      const a = document.createElement('a');
      a.href = tfFileUrl(it, 0, 1);
      a.download = it.name || '';
      document.body.appendChild(a); a.click(); a.remove();
    }
    return;
  }
  const cp = e.target.closest('[data-tfcopy]');
  if (cp) {
    const it = TFR.items.find(x => x.id === cp.dataset.tfcopy);
    if (!it) return;
    const t = it.text || it.name || '';
    (navigator.clipboard ? navigator.clipboard.writeText(t) : Promise.reject())
      .then(() => toast('复制了'))
      .catch(() => toast('复制不了，手动选一下吧'));
    return;
  }
  const del = e.target.closest('[data-tfdel]');
  if (del) {
    const it = TFR.items.find(x => x.id === del.dataset.tfdel);
    if (!it) return;
    tfDel(it);
  }
});

async function tfDel(it) {
  if (!confirm('删掉这条？\n' + String(it.text || it.name || '').slice(0, 40)
    + '\n（文件会挪到 14-传输/_回收站，不是真删）')) return;
  try {
    const r = await api('/api/transfer/del', { method: 'POST', body: JSON.stringify({ id: it.id }) });
    if (!r.ok) throw new Error(r.error || '没删掉');
    toast('删了');
    await loadTransfer();
  } catch (e) { toast('没删掉：' + e.message); }
}

$('tfSend').addEventListener('click', tfSend);
/* 往上翻历史时别再自动贴底（否则 60 秒一刷就把你弹回最新） */
$('tfBody').addEventListener('scroll', () => {
  const b = $('tfBody');
  TFR.stick = b.scrollHeight - b.scrollTop - b.clientHeight < 70;
});
$('tfInput').addEventListener('keydown', e => {
  // 回车发，Shift+回车换行 —— 微信那个输入框就是这个手感
  if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); tfSend(); }
});
$('tfInput').addEventListener('input', e => {
  const el = e.target;
  el.style.height = 'auto';
  el.style.height = Math.min(88, el.scrollHeight) + 'px';
});
$('tfInput').addEventListener('paste', e => {
  const items = (e.clipboardData && e.clipboardData.items) || [];
  for (const it of items) {
    if (it.kind !== 'file' || !/^image\//.test(it.type)) continue;
    const f = it.getAsFile();
    if (!f) continue;
    e.preventDefault();
    const ext = (it.type.split('/')[1] || 'png').replace('jpeg', 'jpg');
    const name = '粘贴的图片-' + new Date().toTimeString().slice(0, 8).replace(/:/g, '') + '.' + ext;
    tfUpload([new File([f], name, { type: it.type })]);
    return;
  }
});
$('tfClip').addEventListener('click', () => $('tfFile').click());
$('tfFile').addEventListener('change', e => tfUpload(e.target.files));
/* 拖进来就发 —— 桌面上最省事的一条路 */
['tfBody', 'tfClip'].forEach(id => {
  const el = $(id);
  if (!el) return;
  const box = $('tfBody');
  ['dragenter', 'dragover'].forEach(ev => el.addEventListener(ev, e => {
    if (!e.dataTransfer) return;
    e.preventDefault();
    box.classList.add('tf-drop');
  }));
  ['dragleave', 'dragend'].forEach(ev => el.addEventListener(ev, () => box.classList.remove('tf-drop')));
  el.addEventListener('drop', e => {
    if (!e.dataTransfer) return;
    e.preventDefault();
    box.classList.remove('tf-drop');
    tfUpload(e.dataTransfer.files);
  });
});
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape') return;
  const v = document.querySelector('.tf-view');
  if (v && v.classList.contains('on')) v.classList.remove('on');
});

/* 48px 高的迷你折线：只表达形状，不标刻度 */
function hrSpark(vals) {
  const pts = (vals || []).filter(v => v != null).map(Number);
  if (pts.length < 3) return '';
  const w = 320, h = 44, max = Math.max.apply(null, pts.concat([1]));
  const step = w / (pts.length - 1);
  let d = '';
  pts.forEach((v, i) => {
    d += (i ? ' L' : 'M') + (i * step).toFixed(1) + ' ' + (h - 1.5 - (v / max) * (h - 5)).toFixed(1);
  });
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none" aria-hidden="true">'
    + '<path d="' + d + ' L' + w + ' ' + h + ' L0 ' + h + ' Z" fill="var(--pri)" opacity=".13"/>'
    + '<path d="' + d + '" fill="none" stroke="var(--pri)" stroke-width="1.6" stroke-linejoin="round"/></svg>';
}
/* ============ 几个小零件（旧 8775 那页有，并进工作台时被简化掉了） ============
   2026-11-20 复刻回来：指标格的迷你折线、进程行前的应用图标、类别筛选条、
   近两小时 CPU 多折线。数据本来就在 /api/overview 里，缺的只是「画」。 */

/* 指标格底缘的迷你折线：只表达形状，不标刻度（旧 8775 那页的 spark()）
   几何照旧页原样：viewBox 112×40（被 preserveAspectRatio="none" 拉到格子宽）、
   渐变 .28 → 0、线 1.6；整块的透明度交给 CSS（.34）—— 所以看着是「一点点透明」
   的一层，压在卡底，不跟上面的大数字抢。复刻时一度用了 120×20 + 渐变 .3 + 线 1.4、
   容器 .55，比旧页「实」了一档，这里调回来。 */
function hwSpark(vals, color) {
  const pts = (vals || []).filter(v => v != null).map(Number);
  if (pts.length < 3) return '';
  const min = Math.min.apply(null, pts), max = Math.max.apply(null, pts);
  const span = (max - min) || 1;
  const w = 112, h = 40, step = w / Math.max(1, pts.length - 1);
  let d = '';
  pts.forEach((v, i) => {
    d += (i ? ' L' : 'M') + (i * step).toFixed(1) + ' '
      + (h - 3 - (v - min) / span * (h - 8)).toFixed(1);
  });
  const gid = 'sg' + (hwSpark._n = (hwSpark._n || 0) + 1);
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none" aria-hidden="true">'
    + '<defs><linearGradient id="' + gid + '" x1="0" y1="0" x2="0" y2="1">'
    + '<stop offset="0" stop-color="' + color + '" stop-opacity=".28"/>'
    + '<stop offset="1" stop-color="' + color + '" stop-opacity="0"/></linearGradient></defs>'
    + '<path d="' + d + ' L' + w + ' ' + h + ' L0 ' + h + ' Z" fill="url(#' + gid + ')"/>'
    + '<path d="' + d + '" fill="none" stroke="' + color + '" stroke-width="1.6" '
    + 'stroke-linejoin="round" stroke-linecap="round"/></svg>';
}

