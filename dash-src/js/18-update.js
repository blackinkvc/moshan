/* ---- 版本更新：检查 / 下载 / 安装（2026-12-05） ---------------------------
   服务端四条接口（/api/update/check|download|state|apply）一直在，前端却从来
   没有入口 —— 想换版本只能去 GitHub Release 手动下。这里补上，目标是一下点完：
     「检查更新」→ 发现有新版 →「下载并更新」（下载完自动接着装）。
   macOS：zip → 解包验签 → helper 等进程退出后换 .app；
   Windows：setup.exe → PowerShell helper 等进程退出 → 静默覆盖安装
            （Tauri NSIS 用 /S；旧线 Inno 用 /VERYSILENT，服务端按包名挑）。
   两个平台都只覆盖程序目录：配置/账本在 state_dir，文件在 library_dir，
   所以「更新不丢数据」不是提醒用户备份，是安装方式本身不碰它们。 */
const UPD = { info: null, at: 0, timer: 0, phase: '', busy: '', back: 0 };

function upShow(id, on) { const e = $(id); if (e) e.hidden = !on; }
function upBtn(id, txt, off) {
  const b = $(id); if (!b) return;
  if (txt != null) b.textContent = txt;
  b.disabled = !!off;
  b.style.opacity = off ? .55 : '';
}

function upPaint() {
  const st = UPD.info || {};
  const cur = st.current || '';
  const now = $('upNow');
  if (now) {
    now.textContent = cur ? ('本体 v' + cur + (st.platform ? ' · ' + st.platform : '')) : '—';
    now.title = st.checked_at ? ('上次检查：' + new Date(st.checked_at * 1000).toLocaleString()) : '';
  }
  // 外壳版本：有就单独一行。落后于本体不是「坏了」，是「还没走完一次更新」——
  // 说清楚下一步怎么做，比红字警告有用。
  const sh = String(st.shell || '');
  const shRow = $('upShellRow');
  if (shRow) {
    shRow.hidden = !sh;
    if (sh) {
      const lag = cur && sh !== cur;
      const el = $('upShell');
      el.textContent = lag
        ? ('v' + sh + ' · 落后于本体，检查更新后点「下载并更新」就对齐')
        : ('v' + sh + ' · 与本版一致');
      el.style.color = lag ? '#b45309' : '';
      el.title = lag
        ? '外壳（.app / 安装器）与中台本体是两个文件，更新一次两个就都是 v' + cur
        : '';
    }
  }
  const has = !!st.has_update;
  const sb = $('btnSettings');
  if (sb) sb.classList.toggle('updot', has);
  upShow('upFound', has);
  if (has) {
    $('upLatest').textContent = '可更新到 v' + (st.latest || '?');
    const notes = String(st.notes || '').replace(/\s*\n\s*/g, ' ').trim();
    $('upNotes').textContent = notes.slice(0, 120) || '下载完会自动接上安装，约 20 秒。';
    $('upNotes').title = notes.slice(0, 600);
    if (st.page) { const a = $('upPage'); a.href = st.page; }
  }
  if (st.error) {
    upShow('upProg', true);
    $('upPhase').textContent = '检查失败';
    $('upPct').textContent = String(st.error).slice(0, 120);
    $('upBarWrap').hidden = true;
  }
}

function upProg(phase, pct, msg, bar) {
  upShow('upProg', true);
  $('upPhase').textContent = phase;
  $('upPct').textContent = msg || '';
  $('upBarWrap').hidden = !bar;
  if (bar) $('upBar').style.width = Math.max(0, Math.min(100, pct)) + '%';
}

async function upRefresh(force) {
  // 设置抽屉每次打开都刷一次；10 分钟内不重复打 GitHub（未认证 60 次/小时）。
  if (!force && UPD.info && Date.now() - UPD.at < 600000) { upPaint(); return; }
  let about = {};
  try { about = await api('/api/about', { timeout: 8000 }); } catch (e) { }
  try {
    const s = await api('/api/update/state', { timeout: 12000 });
    const info = s.info || {};
    UPD.info = {
      current: info.current || about.version || '',
      latest: info.latest || '', has_update: !!info.has_update,
      notes: info.notes || '', page: info.page || '',
      platform: info.platform || about.platform || '',
      // 外壳版本只从 /api/about 拿：更新状态接口里的 current 是**本体**的，
      // 混用就会让两个数看起来永远一样，正好把这次的问题藏起来。
      shell: about.shell_version || '',
      error: s.error || '', checked_at: s.checked_at || 0
    };
    if (s.frozen === false) { /* 源码模式没有安装目录，安装那步会被服务端挡住 */ }
    // 本地已经有下好的包（上次关了页面）→ 直接把进度条显示成「已就绪」
    if (s.phase === 'done' && s.path) {
      UPD.phase = 'done';
      upProg('安装包已就绪', 100, String(s.msg || s.path).slice(-60), true);
    } else if (s.phase === 'downloading') {
      UPD.phase = 'downloading';
      const total = s.total || 0, done = s.done || 0;
      upProg('正在下载', total ? Math.round(done * 100 / total) : 0,
             total ? (Math.round(done / 1048576 * 10) / 10 + ' / ' + Math.round(total / 1048576 * 10) / 10 + ' MB') : '', true);
      upWatch();
    }
    UPD.at = Date.now();
    upPaint();
  } catch (e) {
    upProg('读不到更新状态', 0, String(e.message || e).slice(0, 120), false);
    return;
  }
  // 「提醒」的前提是有人去问过。服务端把 checked_at 存在进程内存里，重启就是 0；
  // 超过 6 小时没问过就顺手静默查一次 —— 不然只能靠用户自己点「检查更新」才看得到，
  // 那就不叫提醒了。检查失败（限流/断网）只记在 error 里，不弹任何东西。
  if (!UPD.busy) {
    const ck = (UPD.info && UPD.info.checked_at) || 0;
    if (!ck || Date.now() / 1000 - ck > 21600) upCheck(true);
  }
}

async function upCheck(silent) {
  UPD.busy = 'check';
  if (!silent) { upBtn('btnUpCheck', '检查中…', true); upShow('upProg', false); }
  try {
    const r = await api('/api/update/check', { method: 'POST', timeout: 30000 });
    if (r.ok === false) throw new Error(r.error || '检查失败');
    UPD.info = Object.assign({}, UPD.info, r);
    UPD.at = Date.now();
    upPaint();
    if (r.mode === 'push') upProg('由主机推送更新', 0, '这台机器的更新走主机推送，不用在这儿点。', false);
    else if (!r.has_update) upProg('已是最新版本', 100, 'v' + (r.current || '') + '，没有更新的版本。', false);
    else upProg('发现新版本 v' + r.latest, 0, '点右边的「下载并更新」，装完会自己重开。', false);
  } catch (e) {
    // 静默检查失败不写面板：打开设置时突然冒一句「检查失败」比没有提示还糟。
    if (!silent) upProg('检查失败', 0, String(e.message || e).slice(0, 140), false);
    else if (UPD.info) UPD.info.error = String(e.message || e);
  } finally {
    UPD.busy = '';
    if (!silent) upBtn('btnUpCheck', '检查更新', false);
  }
}

function upWatch() {
  clearInterval(UPD.timer);
  UPD.timer = setInterval(async () => {
    try {
      const s = await api('/api/update/state', { timeout: 8000 });
      const total = s.total || 0, done = s.done || 0;
      const pct = total ? Math.round(done * 100 / total) : 0;
      if (s.phase === 'downloading') {
        upProg('正在下载', pct,
               total ? (Math.round(done / 1048576 * 10) / 10 + ' / ' + Math.round(total / 1048576 * 10) / 10 + ' MB') : '', true);
      } else if (s.phase === 'done') {
        clearInterval(UPD.timer);
        upProg('下载完成，准备安装', 100, s.msg || '', true);
        upApply();                    // 点一下就走到底：下载完自动接着装
      } else if (s.phase === 'error') {
        clearInterval(UPD.timer);
        upProg('下载失败', 0, String(s.msg || '看服务端日志').slice(0, 140), false);
        upBtn('btnUpGet', '重试下载', false);
      }
    } catch (e) { /* 服务端重启那一瞬会 502，别当失败 */ }
  }, 700);
}

async function upGet() {
  upBtn('btnUpGet', '下载中…', true);
  upProg('准备下载', 0, '正在取安装包地址…', true);
  try {
    const r = await api('/api/update/download', { method: 'POST', timeout: 30000 });
    if (r.ok === false) throw new Error(r.error || '下载没有开始');
    if (!r.started) upProg('已经在下载了', 0, String(r.note || ''), true);
    upWatch();
  } catch (e) {
    upProg('下载没有开始', 0, String(e.message || e).slice(0, 140), false);
    upBtn('btnUpGet', '下载并更新', false);
  }
}

async function upApply(force) {
  upProg('正在安装', 100, '程序会自己关掉再打开，别动它。', false);
  try {
    const r = await api('/api/update/apply' + (force ? '?force=1' : ''), { method: 'POST', timeout: 40000 });
    if (r.need_confirm) {
      if (confirm('这个安装包没有校验值，无法确认未被改动。仍然安装吗？')) return upApply(true);
      upProg('已取消安装', 0, '安装包还在，之后可以再点一次。', false);
      return;
    }
    if (r.ok === false) throw new Error(r.error || '安装没有开始');
    upProg('正在重启', 100, r.hint || '约 20 秒后自己回来。', false);
    upWaitBack();
  } catch (e) {
    upProg('安装没有开始', 0, String(e.message || e).slice(0, 140), false);
    upBtn('btnUpGet', '再试一次', false);
  }
}

/* 等它自己回来：先等 3 秒（响应还要发出去、进程才退），然后每 1.5 秒 ping 一次。
   连续失败过之后再成功 = 新版本起来了 → 刷新页面；一直不回来就提示手动开一次。 */
function upWaitBack() {
  clearTimeout(UPD.back);
  const t0 = Date.now();
  let down = false;
  const tick = async () => {
    try {
      const r = await fetch('/api/ping', { cache: 'no-store' });
      if (r.ok) {
        if (down && Date.now() - t0 > 4000) { location.reload(); return; }
      }
    } catch (e) { down = true; }
    if (Date.now() - t0 > 180000) {
      upProg('没有自己回来', 0, '可能装成了别的目录。手动打开一次墨山就行，数据都在。', false);
      return;
    }
    UPD.back = setTimeout(tick, 1500);
  };
  UPD.back = setTimeout(tick, 3000);
}

// 注意：直接写 addEventListener('click', upCheck) 会把 Event 当成 silent 传进去，
// 点了按钮却什么都不显示 —— 必须包一层显式传 false。
$('btnUpCheck') && $('btnUpCheck').addEventListener('click', () => upCheck(false));
$('btnUpGet') && $('btnUpGet').addEventListener('click', upGet);
// 设置按钮的 dot 只能提示「有新版本」，具体版本号要打开抽屉才看得到 ——
// 打开就顺手刷一次，别让用户点了「检查更新」才第一次知道。
$('btnSettings') && $('btnSettings').addEventListener('click', () => upRefresh(false));
setTimeout(() => upRefresh(false), 4000);
