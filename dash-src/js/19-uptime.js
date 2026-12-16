/* ---- 中台使用（2026-12-17）----
   数据：/api/uptime（服务端把 16-虫巢思维/history 永久归档 + fleet.db 近 7 天快照并起来，
   相邻快照间隔 > 2 分钟记一次断开；扫完缓存 5 分钟）。
   卡面：四格 KPI（开始 / 用了 / 在线 / 断开，后两格按中台宿主机算）+ 每台设备一行。
   口径里的「开始」= 该设备第一条实测快照（win798 这种只登记过、没上报过快照的给 —）。
   刷新：loadAll 每 60 秒叫一次，这里自己压 2 分钟（这份账本来就按小时才算得动）。 */
const UPTIME = { data: null, at: 0, loading: false, queued: false, err: '' };

async function loadUptime() {
  if (UPTIME.loading) { UPTIME.queued = true; return; }
  if (UPTIME.data && Date.now() - UPTIME.at < 120000) { renderUptime(); return; }
  UPTIME.loading = true;
  try {
    const d = await api('/api/uptime', { timeout: 30000 });
    if (!d || d.ok === false) throw new Error((d && d.error) || '接口报错');
    UPTIME.data = d;
    UPTIME.err = '';
  } catch (e) {
    UPTIME.err = (e && e.message) || '读取失败';
  }
  UPTIME.loading = false;
  UPTIME.at = Date.now();
  renderUptime();
  if (UPTIME.queued) { UPTIME.queued = false; loadUptime(); }
}

function renderUptime() {
  const box = $('usBody'), stat = $('usStat');
  if (!box) return;
  const D = UPTIME.data;
  if (!D) {
    if (stat) stat.textContent = '—';
    setHTML(box, '<div class="us-empty">' + esc(UPTIME.err ? '读取失败：' + UPTIME.err : '读取中…') + '</div>');
    return;
  }
  const host = D.host || null;
  const devs = Array.isArray(D.devices) ? D.devices : [];
  if (!devs.length) {
    if (stat) stat.textContent = '—';
    setHTML(box, '<div class="us-empty">还没有任何设备上报过快照（虫巢 agent 报一次才会有账）</div>');
    return;
  }
  const dur = (s) => (s == null ? '—' : lcDur(s));
  const hhmm = (t) => String(t || '').slice(5, 16);     // "YYYY-MM-DD HH:MM:SS" → "MM-DD HH:MM"

  // 开始使用：第一台设备的第一条快照
  const start = String(D.start || '');                  // "YYYY-MM-DD HH:MM:SS"
  const sDay = start.slice(0, 10) || '—';
  const sTime = start.slice(11, 16);
  const firstDev = devs.find(x => x.first === start) || devs[0];

  if (stat) stat.textContent = host
    ? (host.online ? '本机在线' : '本机离线 ' + lcDur(host.off_secs))
    : '—';

  const kpi = [];
  kpi.push('<div class="us-k"><b class="date">' + esc(sDay) + '</b>'
    + '<span title="' + esc(start + ' · 第一台：' + ((firstDev && firstDev.name) || '')) + '">'
    + esc((sTime ? sTime + ' 起' : '开始使用') + ' · ' + ((firstDev && firstDev.name) || '') + ' 最早')
    + '</span></div>');
  kpi.push('<div class="us-k"><b>' + esc(dur(D.elapsed_secs)) + '</b>'
    + '<span>已用 · 从第一台接入到现在</span></div>');
  if (host && host.online_secs != null) {
    kpi.push('<div class="us-k on"><b>' + esc(dur(host.online_secs)) + '</b>'
      + '<span title="中台装在 ' + esc(host.name || '') + ' 上 · 累计在线">'
      + '在线 · ' + esc(host.name || '本机') + ' 累计</span></div>');
    kpi.push('<div class="us-k off"><b>' + esc(dur(host.offline_secs)) + '</b>'
      + '<span title="断开 ' + esc(host.outages) + ' 次 · 最长 ' + esc(dur(host.longest_secs)) + '">'
      + '断开 · ' + esc(host.outages || 0) + ' 次，最长 ' + esc(dur(host.longest_secs)) + '</span></div>');
  } else {
    kpi.push('<div class="us-k"><b>—</b><span>在线 · 宿主还没快照</span></div>');
    kpi.push('<div class="us-k"><b>—</b><span>断开 · 宿主还没快照</span></div>');
  }

  const rows = devs.map(d => {
    const has = d.samples > 0 && d.online_secs != null;
    const dot = has ? (d.online ? 'on' : 'off') : 'off';
    const tip = has
      ? '开始 ' + d.first + ' · 最后在线 ' + d.last + ' · 采样 ' + d.samples + ' 条'
        + ' · 断开 ' + (d.outages || 0) + ' 次（最长 ' + dur(d.longest_secs) + '）'
        + (d.online ? ' · 现在在线' : ' · 已离线 ' + lcDur(d.off_secs))
      : '登记过、从未上报过快照（' + (d.first || '未知时间') + ' 接入）';
    return '<div class="us-row" title="' + esc(tip) + '">'
      + '<span class="us-nm"><i class="us-dot ' + dot + '"></i><b>' + esc(d.name || d.id) + '</b>'
      + (d.self ? '<em>本机</em>' : '') + '</span>'
      + '<span class="us-t">' + esc(hhmm(d.first) || '—') + '</span>'
      + '<span class="us-on">' + esc(has ? dur(d.online_secs) : '—') + '</span>'
      + '<span class="us-off">' + esc(has ? dur(d.offline_secs) : '—') + '</span>'
      + '</div>';
  }).join('');

  setHTML(box,
    '<div class="us-kpi">' + kpi.join('') + '</div>'
    + '<div class="us-head"><span>设备</span><span>开始</span><span>用了</span><span>断了</span></div>'
    + rows
    + '<div class="us-foot">口径：相邻快照间隔 &gt; ' + Math.round((D.gap_secs || 120) / 60)
    + ' 分钟记一次断开 · 源 16-虫巢思维/history 与 fleet.db · 每 2 分钟刷新</div>');
}
