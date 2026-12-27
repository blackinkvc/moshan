/* ===== 软件 / 大模型：一套标识，一套配色 =====
   以前四张卡各画各的：进程卡按色板顺序「发牌」、谁在干活按名字散列、口袋卡
   「AI = 主色、客户端 = 绿」、任务清单一个灰点。同一个 WorkBuddy 在两张卡里
   是两个颜色，同一支 Claude 换张卡就换色 —— 因为那些颜色不是「身份」，只是
   「这一屏排第几个」。
   2026-11-21 再往前一步：颜色不再由我「调一个好看的色相」决定，而是抄各产品
   官方 VI 里的那个 hex（下面表里第一列就是官方色，第二行注释写来源）。
   渲染时只做两件事，不动色相与饱和度：
     1) 按主题夹明度 —— 浅色主题压到 ≤46%，深色主题提到 ≥66%，保证小字能读；
     2) 官方标志本身就是黑白的产品（Cursor、Kimi、Grok…）走中性灰，
        不硬编一个假品牌色。
   表里没有的名字也一律中性灰：宁可灰，也不按名字哈希发一个假色。 */
const ID_SW = {
  // 标了「icon」的是把 /Applications/<x>.app/Contents/Resources/*.icns 转成 png、
  // 剔掉白/黑/低饱和像素后统计出来的主色 —— 这才叫「跟 logo 走」。
  workbuddy: ['#26C249', 'WorkBuddy', 'WB'],       // icon：青绿→绿渐变，取绿那半
  'workbuddy cli': ['#26C249', 'WorkBuddy', 'WB'],
  trae: ['#000000', 'TRAE', 'TR'],                 // icon：黑白标，没有品牌色
  'claude code': ['#D97757', 'Claude Code', 'CC'], // Anthropic 陶土橙
  'claude-code': ['#D97757', 'Claude Code', 'CC'],
  claude: ['#D97757', 'Claude', 'CL'],
  'cherry studio': ['#FC6464', 'Cherry Studio', 'CH'],  // icon
  cherry: ['#FC6464', 'Cherry Studio', 'CH'],
  cursor: ['#000000', 'Cursor', 'CU'],             // 官方黑白
  'vs code': ['#007ACC', 'VS Code', 'VS'],
  vscode: ['#007ACC', 'VS Code', 'VS'],
  'visual studio code': ['#007ACC', 'VS Code', 'VS'],
  zed: ['#000000', 'Zed', 'ZD'],                   // 官方黑白
  iterm: ['#000000', 'iTerm', '>_'],
  iterm2: ['#000000', 'iTerm', '>_'],
  terminal: ['#000000', '终端', '>_'],
  'google chrome': ['#4285F4', 'Chrome', 'GC'],
  chrome: ['#4285F4', 'Chrome', 'GC'],
  safari: ['#1B88F4', 'Safari', 'SF'],
  finder: ['#3B99FC', '访达', 'FD'],
  pocket: ['#17B08D', '口袋', 'PK'],
  'pocket-intake': ['#17B08D', '口袋收件', 'PI'],
  node: ['#339933', 'Node', 'ND'],                 // nodejs.org 绿
  python: ['#3776AB', 'Python', 'PY'],             // python.org 蓝
  python3: ['#3776AB', 'Python', 'PY'],
  ruby: ['#CC342D', 'Ruby', 'RB'],
  // 下面这批都是本机 .icns 采出来的（注释写 icon），没采到的不硬编
  emacs: ['#7F5AB6', 'Emacs', 'EM'],               // GNU Emacs 紫
  'github desktop': ['#24292F', 'GitHub', 'GH'],
  lark: ['#2B63DB', '飞书', 'LK'], feishu: ['#2B63DB', '飞书', 'LK'],   // icon
  wechat: ['#07C160', '微信', 'WX'], qq: ['#12B7F5', 'QQ', 'QQ'],
  obsidian: ['#8F69D8', 'Obsidian', 'OB'],         // icon
  typora: ['#000000', 'Typora', 'TY'],             // icon：黑白
  r: ['#276DC3', 'R', 'R'],                        // 只在精确匹配时生效
  steam: ['#0C1E45', 'Steam', 'ST'],               // icon：深海军蓝
  'draw.io': ['#E97E07', 'draw.io', 'DR'],         // icon
  qbittorrent: ['#508DD5', 'qBittorrent', 'QB'],   // icon
  neteasemusic: ['#F51326', '网易云音乐', 'NE'],   // icon
  radarr: ['#FFC330', 'Radarr', 'RA'], sonarr: ['#06BDEC', 'Sonarr', 'SO'],
  prowlarr: ['#ECB93A', 'Prowlarr', 'PR'],
  'db browser': ['#003B57', 'SQLite', 'DB'],
  wpsoffice: ['#FF4211', 'WPS', 'WP'], wps: ['#FF4211', 'WPS', 'WP'],   // icon
  clashx: ['#3494F1', 'ClashX', 'CX'],             // icon
  uuremote: ['#0C6EFF', 'UU远程', 'UU'],           // icon
  quark: ['#206CFF', '夸克', 'QU'],                // icon
  iina: ['#01ACEB', 'IINA', 'IN'],                 // icon
  'sequel pro': ['#E0B643', 'Sequel Pro', 'SQ'],   // icon
  'the unarchiver': ['#E3A147', '解压', 'UA'],      // icon
  spyder: ['#A02F2F', 'Spyder', 'SP'],             // icon
  stats: ['#D7584A', 'Stats', 'SA'],               // icon
  simplenote: ['#4E88EC', 'Simplenote', 'SN'],     // icon
  'logi options': ['#00DAC9', '罗技', 'LG'],        // icon
  nutstore: ['#F0C66E', '坚果云', 'NS'],            // icon
  keka: ['#65483F', 'Keka', 'KK'],                 // icon：棕
  '元宝': ['#0ED36D', '元宝', 'YB'],                // icon
  '同花顺': ['#DA1914', '同花顺', 'TH'],            // icon
  docker: ['#2496ED', 'Docker', 'DK'], figma: ['#F24E1E', 'Figma', 'FG'],
  sublime: ['#FF9800', 'Sublime', 'SB'], postman: ['#FF6C37', 'Postman', 'PM'],
  firefox: ['#FF7139', 'Firefox', 'FF'],
};
const ID_SW_ORDER = ['workbuddy', 'trae', 'claude code', 'claude-code', 'claude',
  'cherry', 'cursor', 'visual studio code', 'vs code', 'vscode', 'zed',
  'iterm', 'terminal', 'google chrome', 'chrome', 'safari', 'finder',
  'pocket', 'python', 'node', 'ruby', 'github desktop', 'db browser',
  'lark', 'feishu', 'wechat', 'qq', 'obsidian', 'typora', 'emacs', 'steam',
  'draw.io', 'qbittorrent', 'neteasemusic', 'radarr', 'sonarr', 'prowlarr',
  'wpsoffice', 'wps', 'clashx', 'uuremote', 'quark', 'iina', 'sequel pro',
  'the unarchiver', 'spyder', 'stats', 'simplenote', 'logi options',
  'nutstore', 'keka', '元宝', '同花顺', 'docker', 'figma', 'sublime',
  'postman', 'firefox'];
const ID_AI = {
  claude: ['#D97757', 'Claude', 'CL'], anthropic: ['#D97757', 'Claude', 'CL'],
  gpt: ['#10A37F', 'GPT', 'GP'], openai: ['#10A37F', 'GPT', 'GP'], chatgpt: ['#10A37F', 'GPT', 'GP'],
  gemini: ['#4285F4', 'Gemini', 'GE'], gemma: ['#2E96FF', 'Gemma', 'GM'],
  deepseek: ['#4D6BFE', 'DeepSeek', 'DS'],
  glm: ['#3859FF', 'GLM', 'GL'], chatglm: ['#4268FA', 'GLM', 'GL'],
  hunyuan: ['#0052D9', '混元', 'HY'],                  // 腾讯蓝
  '混元': ['#0052D9', '混元', 'HY'], '腾讯混元': ['#0052D9', '混元', 'HY'],
  qwen: ['#615CED', 'Qwen', 'QW'], tongyi: ['#615CED', 'Qwen', 'QW'],
  '通义': ['#615CED', 'Qwen', 'QW'], '千问': ['#615CED', 'Qwen', 'QW'],
  kimi: ['#000000', 'Kimi', 'KM'], moonshot: ['#000000', 'Kimi', 'KM'],
  doubao: ['#7B5BFF', '豆包', 'DB'],                   // 字节紫
  '豆包': ['#7B5BFF', '豆包', 'DB'],
  ernie: ['#2932E1', '文心', 'WX'],                    // 百度蓝
  '文心': ['#2932E1', '文心', 'WX'], '文心一言': ['#2932E1', '文心', 'WX'],
  llama: ['#1D65C1', 'Llama', 'LL'],                   // Meta 蓝
  mistral: ['#FA520F', 'Mistral', 'MI'],
  grok: ['#000000', 'Grok', 'GK'],                     // xAI 单色
};
const ID_AI_ORDER = ['deepseek', 'claude', 'anthropic', 'gemini', 'gemma', 'glm',
  'chatglm', 'hunyuan', 'qwen', 'tongyi', 'kimi', 'moonshot', 'doubao', 'ernie',
  'llama', 'mistral', 'grok', 'gpt', 'openai', 'chatgpt'];
/* 没进表的名字不再「按名字哈希发一个色」—— 哈希出来的色和品牌毫无关系，
   看着就像随机。认不出来就老实灰掉，用首字母认人。 */
function _idHit(tbl, order, k) {
  if (Object.prototype.hasOwnProperty.call(tbl, k)) return tbl[k];
  for (let i = 0; i < order.length; i++) if (k.indexOf(order[i]) >= 0) return tbl[order[i]];
  return null;
}
/* kind：'ai' 模型 / 'code' 脚本 / 'sw' 客户端 / 进程原样（sys、kernel、script…） */
/* 短名别名：别的卡里模型常以「DS-4.1 / HY4 Flash / QW3」出现（whShortModel 的写法），
   这里认回来，否则同一个模型在短名那一行会掉回「首字母 + 哈希色」 */
const ID_AI_ALIAS = [[/^hy[\d\-.]/, 'hunyuan'], [/^ds[\d\-.]/, 'deepseek'],
  [/^qw[\d\-.]/, 'qwen'], [/^km[\d\-.]/, 'kimi'], [/^db[\d\-.]/, 'doubao'],
  [/^cl[\d\-.]/, 'claude'], [/^gp[\d\-.]/, 'gpt']];
function idMeta(name, kind) {
  const raw = String(name || '').trim();
  const k = raw.toLowerCase();
  // 脚本不是「品牌」：pocket-intake、cuntu.py 这类统一中性灰 + 脚本图形，
  // 免得每个 .py 都像一支有自己 VI 的软件
  if (kind === 'code') return { c: '', h: -1, label: raw, g: '' };
  let hit = null;
  if (kind === 'ai') {
    const a = ID_AI_ALIAS.find(x => x[0].test(k));
    hit = a ? ID_AI[a[1]] : _idHit(ID_AI, ID_AI_ORDER, k);
  } else {
    const a = ID_AI_ALIAS.find(x => x[0].test(k));
    hit = _idHit(ID_SW, ID_SW_ORDER, k) || (a ? ID_AI[a[1]] : _idHit(ID_AI, ID_AI_ORDER, k));
  }
  if (hit) return { c: hit[0], h: idHue(hit[0]), label: hit[1], g: hit[2] };
  return { c: '', h: -1, label: raw, g: '' };
}
/* hex → HSL：色相照抄官方色；明度按主题夹进能读的区间（浅色 38–54 要压暗，
   深色 58–80 基本原样），饱和度浅色封顶 70（官方色多是 100% 饱和，压到 46%
   明度会变成霓虹电光色）。Claude 永远是 #D97757 那一档橙，不会因为换了张卡
   变成别的橙。 */
function idHue(hex) {
  const q = idHsl(hex);
  return q.s < 12 ? -1 : q.h;
}
function idHsl(hex) {
  let s = String(hex || '').replace('#', '');
  if (s.length === 3) s = s[0] + s[0] + s[1] + s[1] + s[2] + s[2];
  const n = parseInt(s, 16);
  if (s.length !== 6 || !isFinite(n)) return { h: 0, s: 0, l: 50 };
  const r = (n >> 16 & 255) / 255, g = (n >> 8 & 255) / 255, b = (n & 255) / 255;
  const mx = Math.max(r, g, b), mn = Math.min(r, g, b), d = mx - mn;
  let h = 0;
  if (d) {
    if (mx === r) h = ((g - b) / d) % 6;
    else if (mx === g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
    h *= 60;
    if (h < 0) h += 360;
  }
  const l = (mx + mn) / 2;
  return { h: h, s: d ? d / (1 - Math.abs(2 * l - 1)) * 100 : 0, l: l * 100 };
}
/* 中性灰说的是「没有品牌色可抄」：黑白 VI 的产品（Cursor / Kimi / Grok）和
   表里没认出来的名字。delta 是撞色时的位移量（hwMultiLine 每次 +26）——
   只推明度，绝不挪色相：挪色相就等于给这个牌子现编一个颜色。
   浅色主题越撞越深、深色越撞越淡，怎么撞都还是不带色相的灰。 */
function _idPaint(meta, delta, dark) {
  const step = Math.max(0, Math.round((delta || 0) / 26));
  const grey = 'hsl(216 9% ' + (dark ? Math.max(46, 82 - step * 12)
    : Math.min(80, 32 + step * 12)) + '%)';
  const c = meta && meta.c;
  if (!c) {
    if (meta && meta.h != null && meta.h >= 0) {  // 兼容：只给了色相的老写法
      const hh = ((meta.h + (delta || 0)) % 360 + 360) % 360;
      return 'hsl(' + hh + ' 62% ' + (dark ? 68 : 46) + '%)';
    }
    return step ? grey : 'var(--tx3)';
  }
  const q = idHsl(c);
  if (q.s < 12) return grey;
  // 深色主题把官方色几乎原样搬过来（只补亮到够看的那一档），浅色主题才需要压暗
  const base = dark ? Math.min(80, Math.max(q.l, 58)) : Math.min(54, Math.max(q.l, 38));
  const l = dark ? Math.min(88, base + step * 7) : Math.max(30, base - step * 7);
  const s = dark ? Math.min(q.s, 92) : Math.min(q.s, 70);
  return 'hsl(' + Math.round(q.h) + ' ' + Math.round(s) + '% ' + Math.round(l) + '%)';
}
function idColor(x, delta) {
  // x 可以是 idMeta 的结果，也可以直接是色相数字（老调用点）
  const meta = (x && typeof x === 'object') ? x : { h: x, c: '' };
  return _idPaint(meta, delta, document.documentElement.dataset.theme === 'dark');
}
/* 给 CSS 用的一对变量：--mc 白天、--mcd 深色。跟 idColor 同一套规则 */
function idVars(name, kind) {
  const m = idMeta(name, kind);
  return ' style="--mc:' + _idPaint(m, 0, false) + ';--mcd:' + _idPaint(m, 0, true) + '"';
}
function hwSeedColors(d) { /* 品牌色不再需要预热，留着给老调用点 */ }
function hwNameColor(name, delta) {
  return idColor(idMeta(name, 'proc'), delta);
}
/* 系统软件、解释器没有 .app 可摘，按类别给一个意思对得上的图形 */
const HW_KIND_ICON = {
  sys: '<circle cx="12" cy="12" r="3.1"/><path d="M19.3 14.9a1.6 1.6 0 0 0 .3 1.8l.1.1a1.9 1.9 0 1 1-2.7 2.7l-.1-.1a1.6 1.6 0 0 0-1.8-.3 1.6 1.6 0 0 0-1 1.5v.2a1.9 1.9 0 1 1-3.8 0v-.1a1.6 1.6 0 0 0-1-1.5 1.6 1.6 0 0 0-1.8.3l-.1.1a1.9 1.9 0 1 1-2.7-2.7l.1-.1a1.6 1.6 0 0 0 .3-1.8 1.6 1.6 0 0 0-1.5-1h-.2a1.9 1.9 0 1 1 0-3.8h.1a1.6 1.6 0 0 0 1.5-1 1.6 1.6 0 0 0-.3-1.8l-.1-.1a1.9 1.9 0 1 1 2.7-2.7l.1.1a1.6 1.6 0 0 0 1.8.3h.1a1.6 1.6 0 0 0 1-1.5v-.2a1.9 1.9 0 1 1 3.8 0v.1a1.6 1.6 0 0 0 1 1.5 1.6 1.6 0 0 0 1.8-.3l.1-.1a1.9 1.9 0 1 1 2.7 2.7l-.1.1a1.6 1.6 0 0 0-.3 1.8v.1a1.6 1.6 0 0 0 1.5 1h.2a1.9 1.9 0 1 1 0 3.8h-.1a1.6 1.6 0 0 0-1.5 1Z"/>',
  kernel: '<rect x="7.6" y="7.6" width="8.8" height="8.8" rx="2"/><path d="M10 3v3M14 3v3M10 18v3M14 18v3M3 10h3M3 14h3M18 10h3M18 14h3"/>',
  script: '<path d="M8.4 8.6 5 12l3.4 3.4"/><path d="M15.6 8.6 19 12l-3.4 3.4"/><path d="M13.4 5.4l-2.8 13.2"/>',
  bin: '<rect x="4.2" y="5.2" width="15.6" height="13.6" rx="2.6"/><path d="M4.2 9.6h15.6"/>',
};
/* 这两颗原来住在 renderHostRes 旁边，资源视图砍掉时跟着那段一起没了 —— 但
   「花费与用量」「这台机器」都还在用：hwWait 是统一的「正在读 / 没读到」占位，
   hwTbl 是 token 按模型的明细表。补回来。 */
function hwWait() {
  if (!HR.data) {
    /* 三种「空」要说清是哪一种：正在读 / 刚重启在补一轮 / 真读不到。
       以前只有后两种，冷启动那 20 秒被当成「读不到」，看着像坏了。 */
    const t = HR.cold ? '首次扫描中，这台机器刚起来，要把会话流水过一遍…'
      : HR.err ? '没读到这台机器（' + esc(HR.err) + '）'
        : '正在读这台机器的状态…';
    return '<div class="hr-empty"><span>' + t + '</span></div>';
  }
  return '';
}
/* 用量 tab 的按天明细：柱子只给形状，「哪天烧得多、缓存命中多少」要能查数。
   CPU 折线 2026-11-21 搬去「进程消耗」后，这一 tab 只剩一张柱图，下半张卡空着 ——
   补这张表正好把「用量」说完整，而不是留白。 */
function hwDayTbl(rows) {
  return '<table class="hw-tbl"><thead><tr><th>日期</th><th>调用</th><th>输入</th>'
    + '<th>输出</th><th>命中</th></tr></thead><tbody>'
    + rows.slice().reverse().map(r => {
      const hit = r.in ? Math.round((r.cached || 0) / r.in * 100) + '%' : '—';
      return '<tr><td class="hw-mono">' + esc(String(r.d || '').slice(5)) + '</td>'
        + '<td>' + (r.calls || 0) + '</td>'
        + '<td>' + hrN(r.in || 0) + '</td>'
        + '<td>' + hrN(r.out || 0) + '</td>'
        + '<td' + (hit === '—' ? ' class="dash"' : '') + '>' + hit + '</td></tr>';
    }).join('') + '</tbody></table>';
}
function hwTbl(rows) {
  // 卡里只放五列。缓存命中塞进「输入」的 title，不占一格。
  // 最后一列跟着计费口径走：有积分的显示积分（平台就是这么扣的），只有钱的才显示钱。
  // 以前不管三七二十一写「金额」，纯积分口径下会满列「—」，看着像没数据。
  const byPts = rows.some(r => r.points != null) && !rows.some(r => r.cost != null);
  return '<table class="hw-tbl"><thead><tr><th>模型</th><th>调用</th><th>输入</th>'
    + '<th>输出</th><th>' + (byPts ? '积分' : '金额') + '</th></tr></thead><tbody>'
    + rows.map(r => '<tr><td class="hw-mono" title="' + esc(r.model) + '">'
      + '<span class="hw-mdl"' + idVars(r.model, 'ai') + '>'
      + idBadge({ name: r.model, kind: 'ai' }, 'xs') + '<em>' + esc(r.model) + '</em></span></td>'
      + '<td>' + r.n + '</td>'
      + '<td title="其中缓存命中 ' + hrN(r.cached || 0) + '">' + hrN(r.in || 0) + '</td>'
      + '<td>' + hrN(r.out || 0) + '</td>'
      + (byPts
        ? '<td' + (r.points == null ? ' class="dash"' : '') + '>'
          + (r.points == null ? '—' : hrN(Math.round(r.points * 10) / 10)) + '</td>'
        : '<td' + (r.cost == null ? ' class="dash"' : '') + '>'
          + (r.cost == null ? '—' : (r.cur || '¥') + r.cost.toFixed(2)) + '</td>')
      + '</tr>').join('')
    + '</tbody></table>';
}

/* Cherry Studio 的实付账（阿里百炼 / 硅基流动）。
   跟上面那张表不是一套货币：WorkBuddy 花积分换 token，Cherry 直接按 token 扣
   账户余额，所以单独一块、单独写口径，加总只加它自己的。

   钱按**官方人民币价**重算的原因写在 cherry_usage.py 里：Cherry 自己存的 cost
   是美元单价（deepseek-v4-flash 记 $0.14/百万输入），跟百炼现在的价（忙时 ¥3、
   闲时 ¥1.5）差一倍以上，直接采信会少算八成。cny_cherry 留着当对照，不参与合计。 */
/* 本地模型那段（LM Studio / Ollama / Local Gateway）：钱恒为 0，但 token 是真烧的。
   2026-12-09 之前后端把 provider 在 LOCAL 名单里的一律 `continue` 掉，页面上只剩
   一句「本地不计费」——用户在 EVO 上连跑几天 LM Studio，账上一片空白。
   现在后端单出一份 `local`，这里只负责把它摆出来，不参与上面的金额合计。 */
function hwCherryLocal(lo) {
  if (!lo || !(lo.calls || (lo.all || {}).calls)) return '';
  const cur = '¥';
  const t = lo.tokens || {};
  const all = lo.all || {};
  const ms = (lo.models || []).filter(m => m && m.model);
  const names = ms.slice(0, 3).map(m => esc(String(m.model).split('/').pop())).join('、');
  const more = ms.length > 3 ? ' 等 ' + ms.length + ' 个模型' : '';
  const noTok = !(t.in || 0) && !(t.out || 0);
  const win = lo.calls ? ('<b>本地 ' + lo.calls + ' 次</b>'
    + (noTok
      ? '，Cherry 只记了调用没记 token'
      : ' · ' + hrN(t.in || 0) + ' 输入 / ' + hrN(t.out || 0) + ' 输出'
        + '（缓存 ' + Math.round(((t.cache || 0) / Math.max(t.in || 1, 1)) * 100) + '%）')
    + '，<b>' + cur + '0</b>') : '';
  const allLine = all.calls > (lo.calls || 0)
    ? '全期 ' + all.calls + ' 次 · ' + hrN(all.in || 0) + ' 输入 / ' + hrN(all.out || 0) + ' 输出。'
    : '';
  return '<div class="hw-ext-n">' + win + (win && allLine ? '；' : '') + allLine
    + (names ? '<br>模型：' + names + more + '。' : '')
    + '本地推理不花钱，所以只计 token、不计金额。</div>';
}

function hwCherryBlock(ch) {
  if (!ch) return '';
  const cur = '¥';
  if (!ch.found) {
    return '<div class="hw-ext"><div class="hw-ext-h"><b>Cherry Studio</b>'
      + '<i>没找到用量库</i></div>'
      + '<div class="hw-ext-n">这台机器上没有 <code>cherrystudio.sqlite</code>（或没装 Cherry Studio），'
      + '所以没有可统计的实付金额。</div></div>';
  }
  const ms = ch.models || [];
  const loBlock = hwCherryLocal(ch.local);
  if (!ms.length) {
    const al = ch.all || {};
    return '<div class="hw-ext"><div class="hw-ext-h"><b>Cherry Studio</b>'
      + '<i>阿里百炼 / 硅基流动</i><span>' + cur + '0.00</span></div>'
      + '<div class="hw-ext-n">这段范围里没有<b>花钱的</b>外部 API 调用。'
      + (al.cny ? '全期 <b>' + cur + Number(al.cny).toFixed(2) + '</b>（' + al.calls + ' 次'
        + (al.since ? ' · ' + esc(al.since) + ' 起' : '') + '）。' : '')
      + '</div>' + loBlock + '</div>';
  }
  // 两条口径的差额：只在本机价表算出来比 Cherry 自算高时提示，免得反向时误导。
  const diff = (ch.cny_cherry > 0 && ch.cny > ch.cny_cherry * 1.2)
    ? '<span class="warn">Cherry 自己记的是 ' + cur + ch.cny_cherry.toFixed(2)
      + '（美元单价），比官方人民币价低 ' + Math.round((1 - ch.cny_cherry / ch.cny) * 100) + '%</span>'
    : '';
  const vendors = [];
  ms.forEach(m => { if (vendors.indexOf(m.provider) < 0) vendors.push(m.provider); });
  const hasSF = ms.some(m => m.provider === '硅基流动');
  const al = ch.all || {};
  // 范围金额 ≈ 全期金额时不重复报（例如就停在「全部」）
  const alShow = (al.cny != null && Math.abs(Number(al.cny) - Number(ch.cny || 0)) > 0.02) ? al : null;
  return '<div class="hw-ext">'
    + '<div class="hw-ext-h"><b>Cherry Studio</b><i>' + esc(vendors.join(' / '))
    + ' · 实付口径</i><span>' + cur + Number(ch.cny || 0).toFixed(2) + '</span></div>'
    + '<table class="hw-tbl"><thead><tr><th>模型</th><th>调用</th><th>输入</th>'
    + '<th>输出</th><th>金额</th></tr></thead><tbody>'
    + ms.map(m => '<tr><td class="hw-mono" title="' + esc(m.model) + '">'
      + '<span class="hw-mdl"' + idVars(m.model, 'ai') + '>'
      + idBadge({ name: m.model, kind: 'ai' }, 'xs') + '<em>' + esc(m.model) + '</em></span></td>'
      + '<td>' + m.n + '</td>'
      + '<td title="其中缓存命中 ' + hrN(m.cache || 0) + '（' + (m.hit == null ? '—' : Math.round(m.hit * 100) + '%') + '）">'
      + hrN(m.in || 0) + '</td>'
      + '<td>' + hrN(m.out || 0) + '</td>'
      + '<td>' + (m.priced ? '' : '<i class="dash" title="价表里没这档，退回 Cherry 自算">≈</i>')
      + cur + Number(m.cny || 0).toFixed(2) + '</td></tr>').join('')
    + '</tbody></table>'
    + '<div class="hw-ext-n">'
    + '<b>' + (ch.calls || 0) + ' 次调用 · ' + hrN((ch.tokens || {}).in || 0) + ' 输入 / '
    + hrN((ch.tokens || {}).out || 0) + ' 输出</b>，按百炼原价重算（忙时 '
    + (ch.busy_from || 8) + '–' + (ch.busy_to || 22) + ' 点，闲时半价）。'
    + (alShow ? '全期 <b>' + cur + Number(alShow.cny).toFixed(2) + '</b> · ' + alShow.calls
      + ' 次' + (alShow.since ? '（' + esc(alShow.since) + ' 起）' : '') + '。' : '')
    + (diff ? ' ' + diff + '。' : '')
    + (hasSF ? '' : '<br>硅基流动在这个库里 <b>0 条</b>调用记录（provider 里有配置，但没走过量）。')
    + '数据源：<code>' + esc(String(ch.db || '').replace(/^.*\/CherryStudio\//, '~/…/CherryStudio/')) + '</code>'
    + '</div>' + loBlock + '</div>';
}

/* LM Studio（本地）的 token 账。
   跟 Cherry 那块是两套：Cherry 数的是它自己库里的调用（provider=lmstudio 的那部分
   我们记在 local），这里数的是 LM Studio 收到的每一次 /v1/chat/completions ——
   客户端直连 127.0.0.1:1234 时只有它的 server-log 知道。本地模型没有账单，
   所以只有 token、没有钱；找不到日志就整块不显示，免得每台机器都挂一句「没装」。 */
function hwLmStudioBlock(lm) {
  if (!lm || !lm.found) return '';
  const t = lm.tokens || {}, all = lm.all || {}, td = lm.today || {};
  if (!(lm.calls || all.calls)) {
    return '<div class="hw-ext"><div class="hw-ext-h"><b>LM Studio</b><i>本地推理 · ¥0</i>'
      + '<span>0</span></div>'
      + '<div class="hw-ext-n">日志目录在，但这段时间没有请求记录。</div></div>';
  }
  const rows = (lm.by_day || []).slice(-7);
  const max = Math.max.apply(null, rows.map(r => (r.in || 0) + (r.out || 0)).concat([1]));
  return '<div class="hw-ext">'
    + '<div class="hw-ext-h"><b>LM Studio</b><i>本地推理 · ¥0</i>'
    + '<span>' + hrN(lm.calls || 0) + ' 次</span></div>'
    + '<div class="hw-ext-n">'
    + '<b>' + hrN(t.in || 0) + ' 输入 / ' + hrN(t.out || 0) + ' 输出</b>'
    + (td.calls ? '，今天 ' + td.calls + ' 次（' + hrN((td.in || 0) + (td.out || 0)) + ' token）' : '')
    + (all.calls > (lm.calls || 0) ? '；全期 ' + all.calls + ' 次 · ' + hrN(all.in || 0)
      + ' 输入 / ' + hrN(all.out || 0) + ' 输出（' + esc(all.since || '') + ' 起）' : '')
    + (lm.stream_calls ? '。流式 ' + lm.stream_calls + ' 次没打 usage，输出按 llama.cpp 的 n_gen 记，输入记 0' : '')
    + '</div>'
    + (rows.length ? '<div class="hw-ext-n" style="display:flex;gap:6px;align-items:flex-end;height:34px">'
      + rows.map(r => {
        const v = (r.in || 0) + (r.out || 0);
        return '<span title="' + esc(r.d) + '：' + hrN(r.in || 0) + ' 输入 / ' + hrN(r.out || 0) + ' 输出"'
          + ' style="flex:1;background:var(--line,#8884);border-radius:2px;height:'
          + Math.max(2, Math.round((v / max) * 32)) + 'px"></span>';
      }).join('')
      + '</div>' : '')
    + '<div class="hw-ext-n">数据源：<code>' + esc(String(lm.root || '').replace(/^.*\//, '~/…/'))
    + '</code>（' + (lm.files || 0) + ' 份日志）</div></div>';
}

/* ---- 计费账号（2026-11-21）----
   为什么要有这块：百炼 / 硅基流动的账单里有充值折扣、代金券、赠送额度、限时调价，
   「价表 × token」算出来的钱永远对不上。所以把账号录一次，余额和月度账单直接
   问官方要（billing.py），本地估算只当参照并排摆出来 —— 差额大就说明有折扣或赠送，
   别拿估算当准数。

   页面上永远只显示上次拉到的结果，刷新页面不会偷偷出网：
   真去要账是「拉取」这个显式动作（外加进这一页时的一次自动拉取，6 小时内只拉一次）。 */
const BILL = { form: null, prov: null, busy: 0, auto: true, tried: 0, err: '' };
try { if (localStorage.getItem('dash_billauto') === '0') BILL.auto = false; } catch (e) { }

function hwBillAgo(at) {
  if (!at) return '还没拉过';
  const t = Date.parse(String(at).replace(' ', 'T'));
  if (!t) return at;
  const s = Math.max(0, (Date.now() - t) / 1000);
  if (s < 90) return '刚刚';
  if (s < 3600) return Math.round(s / 60) + ' 分钟前';
  if (s < 86400) return Math.round(s / 3600) + ' 小时前';
  return Math.round(s / 86400) + ' 天前';
}
function hwBillStale(at) {
  const t = at ? Date.parse(String(at).replace(' ', 'T')) : 0;
  return !t || (Date.now() - t) > 6 * 3600 * 1000;
}
function hwBillNum(v, cur) {
  if (v == null || v === '') return '—';
  const n = Number(v);
  if (!isFinite(n)) return '—';
  return (cur || '¥') + n.toFixed(2);
}
/* 金额带正负号：差额只有「高 / 低」两件事，符号比颜色更可靠（红绿在暗色下会看错） */
function hwBillSigned(v, cur) {
  const n = Number(v) || 0;
  const s = Math.abs(n) < 0.005 ? '0.00' : Math.abs(n).toFixed(2);
  return (n > 0.005 ? '+' : (n < -0.005 ? '−' : '')) + (cur || '¥') + s;
}

function hwBillCell(label, val, sub, cls) {
  return '<div class="hwb-cell' + (cls ? ' ' + cls : '') + '"><span>' + esc(label) + '</span>'
    + '<b>' + val + '</b>' + (sub ? '<small>' + sub + '</small>' : '') + '</div>';
}

/* 一个账号一行块：余额 / 账单 / 估算 / 差额 + 三个动作按钮。
   账单和估算并排是这张卡的全部意义 —— 只报任何一个都会让人误以为那就是准数。 */
function hwBillAcc(a) {
  const L = a.last || {}, cur = a.usd ? '$' : '¥';
  const ok = !!L.ok;
  const acts = '<div class="hwb-acts">'
    + '<button type="button" class="hwb-btn" data-hwbill="pull" data-id="' + esc(a.id) + '"'
      + (BILL.busy ? ' disabled' : '') + '>' + (BILL.busy === a.id ? '拉取中…' : '拉取') + '</button>'
    + '<button type="button" class="hwb-btn" data-hwbill="edit" data-id="' + esc(a.id) + '">改</button>'
    + '<button type="button" class="hwb-btn dang" data-hwbill="del" data-id="' + esc(a.id) + '">删</button>'
    + '</div>';

  let cells = '';
  // 余额（充值 / 赠送拆开写：这两档才是「折扣和赠送」的落点）
  let sub = '';
  const bits = [];
  if (L.cash != null) bits.push('充值 ' + hwBillNum(L.cash, cur));
  if (L.gift != null) bits.push('赠送 ' + hwBillNum(L.gift, cur));
  if (L.credit != null && L.credit > 0) bits.push('信用 ' + hwBillNum(L.credit, cur));
  if (bits.length) sub = bits.join(' · ');
  cells += hwBillCell('余额', hwBillNum(L.balance, cur), sub);

  // 账单：本月 + 最近一个真出账的月份（月初进来本月还是 0，只看本月等于没信息）
  const mts = L.months || [];
  if (mts.length) {
    const curM = mts[0] || {};
    const paid = L.paid || mts.find(m => (m.net || 0) > 0);
    let s2 = '';
    if (paid && paid.ym !== curM.ym) {
      s2 = esc(String(paid.ym).slice(5)) + ' 月 ' + hwBillNum(paid.net, cur);
      if (paid.disc) s2 += ' · 优惠 ' + hwBillNum(paid.disc, cur);
    }
    if (curM.disc) s2 = (s2 ? s2 + ' · ' : '') + '已优惠 ' + hwBillNum(curM.disc, cur);
    cells += hwBillCell('本月账单', hwBillNum(curM.net, cur), s2);
  } else if (L.month != null) {
    cells += hwBillCell('本月账单', hwBillNum(L.month, cur),
      L.month_ym ? esc(String(L.month_ym).slice(5)) + ' 月' : '');
  } else if (a.delta && a.delta.d_month != null && a.delta.n > 1) {
    // 只给余额的供应商（硅基流动 / DeepSeek）：用余额变化当「花了多少」，
    // 但要写清这是余额变化，不是账单 —— 中间充值会让它变小。
    cells += hwBillCell('余额变化', hwBillSigned(a.delta.d_month, cur),
      a.delta.n > 1 ? '本月起 ' + a.delta.n + ' 次拉取' : '');
  }

  if (a.est) {
    cells += hwBillCell('本地估算', hwBillNum(a.est.cny, cur),
      esc(String(a.est.ym || '').slice(5)) + ' 月 · ' + (a.est.calls || 0) + ' 次调用', 'est');
    if (a.gap != null) {
      const eq = Math.abs(a.gap) < 0.05;
      cells += hwBillCell('差额', hwBillSigned(a.gap, cur),
        eq ? '账单与估算对得上' : (a.gap < 0 ? '账单更低：折扣 / 赠送 / 调价' : '账单更高：价表少了费用'),
        'gap ' + (eq ? 'eq' : 'low'));
    }
  }

  // 底部一行：备注 / 失败原因 / 账单读不到的原因
  const foot = [];
  if (a.note) foot.push('<span>' + esc(a.note) + '</span>');
  if (!ok && L.err) foot.push('<span class="bad">' + esc(L.err) + '</span>');
  if (ok && L.bill_err) foot.push('<span class="warn">账单没读到：' + esc(L.bill_err) + '</span>');
  if (ok && L.scoped === '全账号') foot.push('<span class="warn">没认出百炼那一行，报的是整个阿里云账号</span>');

  return '<div class="hwb-acc' + (ok || !L.at ? '' : ' bad') + '">'
    + '<div class="hwb-h">' + idBadge({ name: a.provider_short || a.provider_name, kind: 'sw' }, 'sm')
    + '<b>' + esc(a.name || a.provider_name) + '</b>'
    + '<i>' + esc(a.provider_name) + '</i>'
    + '<span class="hwb-ts' + (ok || !L.at ? '' : ' bad') + '" title="' + esc(L.at || '') + '">'
    + (L.at ? (ok ? '上次 ' : '失败 ') + hwBillAgo(L.at) : '还没拉过') + '</span>'
    + acts + '</div>'
    + '<div class="hwb-kv">' + cells + '</div>'
    + (foot.length ? '<div class="hwb-foot">' + foot.join('') + '</div>' : '')
    + '</div>';
}

function hwBillForm() {
  const f = BILL.form, list = (BILL.prov || {}).items || [];
  const prov = list.find(p => p.id === f.provider) || list[0];
  if (!prov) {
    return '<div class="hwb-empty"><b>读不到供应商清单</b>'
      + '<span>Agent 监控模块没接上，或 <code>billing.py</code> 抛错了。关掉再点一次「+ 录入账号」。</span>'
      + '<button type="button" class="hwb-btn" data-hwbill="cancel">返回</button></div>';
  }
  const chips = list.map(p =>
    '<button type="button" class="hw-chip' + (p.id === prov.id ? ' on' : '')
    + '" data-hwbillp="' + esc(p.id) + '">' + esc(p.name) + '</button>').join('');
  const rows = prov.fields.map(sp => {
    const v = (f.fields || {})[sp.k] || '';
    return '<div class="hwb-f"><label>' + esc(sp.label) + '</label>'
      + '<input data-hwf="' + esc(sp.k) + '" type="' + (sp.num ? 'text' : 'text') + '"'
      + ' value="' + esc(v) + '" placeholder="' + esc(sp.ph || '') + '"'
      + ' autocomplete="off" spellcheck="false" inputmode="' + (sp.num ? 'decimal' : 'text') + '"></div>'
      + (sp.hint ? '<div class="hwb-tip">' + esc(sp.hint) + '</div>' : '');
  }).join('');
  return '<div class="hwb-form">'
    + '<div class="hwb-pv">' + chips + '</div>'
    + '<div class="hwb-f"><label>名字</label>'
    + '<input id="hwbName" type="text" value="' + esc(f.name || '') + '" placeholder="'
    + esc(prov.name + ' 主账号') + '" autocomplete="off" spellcheck="false"></div>'
    + rows
    + '<div class="hwb-f"><label>备注</label>'
    + '<input id="hwbNote" type="text" value="' + esc(f.note || '')
    + '" placeholder="八折 / 有代金券 / 学生认证 —— 对账时能想起来" autocomplete="off" spellcheck="false"></div>'
    + '<div class="hwb-tip">' + esc(prov.note || '') + '</div>'
    + (BILL.err ? '<div class="hwb-tip bad">' + esc(BILL.err) + '</div>' : '')
    + '<div class="hwb-f"><label></label>'
    + '<button type="button" class="hwb-btn pri" data-hwbill="save"'
    + (BILL.busy ? ' disabled' : '') + '>保存并拉取</button>'
    + '<button type="button" class="hwb-btn" data-hwbill="cancel">取消</button>'
    + (f.id ? '<button type="button" class="hwb-btn dang" data-hwbill="del" data-id="'
      + esc(f.id) + '">删除</button>' : '')
    + '</div></div>';
}

function renderHWBil() {
  const box = $('hwbBody'), stat = $('hwbStat');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; if (stat) stat.textContent = '—'; return; }
  const b = (HR.data || {}).billing || {};
  const accs = b.accounts || [];

  if (BILL.form) {
    box.innerHTML = hwBillForm();
    if (stat) stat.textContent = BILL.form.id ? '改账号' : '新账号';
    return;
  }
  if (!accs.length) {
    if (stat) stat.textContent = '未录入';
    // 空状态不是一句「还没数据」：这时候用户最需要知道「我要准备什么」，
    // 所以直接把这五家能读到什么、要哪把钥匙列出来。
    const need = [
      ['阿里百炼', '✓', '✓', 'AccessKey（AK + SK）'],
      ['硅基流动', '✓', '—', 'API Key'],
      ['DeepSeek', '✓', '—', 'API Key'],
      ['月之暗面 Kimi', '✓', '—', 'API Key'],
      ['OpenRouter', '✓', '—', 'API Key（美元）']
    ];
    box.innerHTML = '<div class="hwb-empty">'
      + '<b>还没录账号 —— 现在这些钱都是按价表估的</b>'
      + '<span>百炼、硅基流动都有充值折扣、代金券和赠送额度，价表乘 token 算出来的钱对不上账单。'
      + '把账号录一次，余额和月度账单直接问官方要，本地估算留在旁边对账。</span>'
      + '<div class="hwb-need"><div class="h">供应商</div><div class="h">余额</div>'
      + '<div class="h">月度账单</div><div class="h">要哪把钥匙</div>'
      + need.map(r => '<div class="c1">' + esc(r[0]) + '</div>'
        + '<div class="' + (r[1] === '✓' ? 'yes' : 'no') + '">' + r[1] + '</div>'
        + '<div class="' + (r[2] === '✓' ? 'yes' : 'no') + '">' + r[2] + '</div>'
        + '<div class="c2">' + esc(r[3]) + '</div>').join('')
      + '</div>'
      + '<span>百炼 API Key <b>读不了账</b>（阿里云的权限划分，那把钥匙只能调模型）；'
      + '账单走 BSS OpenAPI，AK 要带 <code>AliyunBSSReadOnlyAccess</code>。'
      + '密钥只写本机 <code>_本机工作/计费账号.json</code>（权限 600），页面上只露末四位。'
      + '没有接口的供应商用「手动录入」抄两个数进来。</span>'
      + '<button type="button" class="hwb-btn pri" data-hwbill="add" style="align-self:flex-start">'
      + '+ 录入第一个账号</button></div>';
    return;
  }
  const okN = accs.filter(a => (a.last || {}).ok).length;
  if (stat) {
    stat.textContent = accs.length + ' 个账号 · 余额 ' + (b.total_balance ? '¥' + Number(b.total_balance).toFixed(2) : '—')
      + ' · 本月 ¥' + Number(b.total_month || 0).toFixed(2)
      + (okN < accs.length ? ' · ' + (accs.length - okN) + ' 个没拉到' : '');
  }
  box.innerHTML = '<div class="hwb-list">' + accs.map(hwBillAcc).join('') + '</div>'
    + '<div class="hwb-bar">'
    + '<button type="button" class="hw-chip' + (BILL.auto ? ' on' : '')
    + '" data-hwbill-auto="1" aria-pressed="' + (BILL.auto ? 'true' : 'false') + '">自动拉取</button>'
    + '<button type="button" class="hwb-btn" data-hwbill="pull" data-id="">全部拉取</button>'
    + '<span>密钥只存本机（权限 600），接口只回末四位</span>'
    + '</div>';
  hwBillAuto();
}

/* 进这一页时自动拉一次：6 小时内拉过的不重复打扰。失败也照常显示上次的数，
   页面上那个红字就是「为什么没更新」，不弹窗。 */
function hwBillAuto() {
  if (!BILL.auto || BILL.tried || BILL.busy || BILL.form) return;
  if (VIEW_PAGE !== 'host') return;   // 计费账号卡现在在 Agent 监控页
  const accs = (((HR.data || {}).billing || {}).accounts) || [];
  const need = accs.filter(a => a.can_pull && hwBillStale((a.last || {}).at));
  if (!need.length) return;
  BILL.tried = 1;
  // 只拉过期的那几个：每个账号都是一次真实出网请求，有的还带配额
  hwBillPull('', true, need.map(a => a.id));
}

async function hwBillOpen(id) {
  if (!BILL.prov) {
    try { BILL.prov = await api('/api/billing/providers'); } catch (e) { BILL.prov = { items: [] }; }
  }
  const accs = (((HR.data || {}).billing || {}).accounts) || [];
  const a = id ? accs.find(x => x.id === id) : null;
  BILL.form = a
    ? { id: a.id, provider: a.provider, name: a.name, note: a.note,
        fields: Object.assign({}, a.fields) }
    : { id: '', provider: 'bailian', name: '', note: '', fields: {} };
  BILL.err = '';
  renderHWBil();
}

async function hwBillSave() {
  const f = BILL.form;
  if (!f) return;
  const fields = {};
  document.querySelectorAll('#hwbBody input[data-hwf]').forEach(el => {
    fields[el.dataset.hwf] = (el.value || '').trim();
  });
  const nm = $('hwbName'), nt = $('hwbNote');
  BILL.busy = 1;
  BILL.err = '';
  renderHWBil();
  try {
    const r = await api('/api/billing/save', {
      method: 'POST',
      body: JSON.stringify({ id: f.id, provider: f.provider, name: nm ? nm.value : '',
                             note: nt ? nt.value : '', fields: fields })
    });
    if (!r.ok) throw new Error(r.error || '保存失败');
    BILL.form = null;
    BILL.busy = 0;
    await hwBillReload();
    toast('已保存，正在拉官方账单…');
    if (r.account && r.account.can_pull) hwBillPull(r.account.id, false);
  } catch (e) {
    BILL.busy = 0;
    BILL.err = e.message || String(e);
    renderHWBil();
    toast('保存失败：' + BILL.err);
  }
}

async function hwBillPull(id, quiet, ids) {
  BILL.busy = id || 2;
  renderHWBil();
  try {
    const r = await api('/api/billing/pull', {
      method: 'POST', body: JSON.stringify({ id: id || '', ids: ids || [] }), timeout: 60000
    });
    if (!r.ok) throw new Error(r.error || '拉取失败');
    const bad = (r.items || []).filter(x => !x.ok);
    if (!quiet) {
      toast(bad.length
        ? (bad.length + ' 个没拉到：' + (bad[0].err || '接口没回应'))
        : '已经问过官方了，余额与账单都是最新的');
    }
  } catch (e) {
    if (!quiet) toast('拉取失败：' + (e.message || e));
  } finally {
    BILL.busy = 0;
    await hwBillReload();
  }
}

async function hwBillDel(id) {
  const accs = (((HR.data || {}).billing || {}).accounts) || [];
  const a = accs.find(x => x.id === id);
  if (!a) return;
  if (!confirm('删掉「' + (a.name || a.provider_name) + '」这个计费账号？\n\n'
    + '只删本机这条记录和它的密钥，不会影响供应商那边的任何东西。')) return;
  try {
    const r = await api('/api/billing/del', { method: 'POST', body: JSON.stringify({ id: id }) });
    if (!r.ok) throw new Error(r.error || '删除失败');
    BILL.form = null;
    await hwBillReload();
    toast('已删除');
  } catch (e) {
    toast('删除失败：' + (e.message || e));
  }
}

async function hwBillReload() {
  try {
    const b = await api('/api/billing');
    if (b && b.ok !== false) {
      if (!HR.data) HR.data = {};
      HR.data.billing = b;
    }
  } catch (e) { /* 拉不到就保留上一份，页面不空 */ }
  renderHWBil();
}

/* 这张卡上的点：供应商 chip / 增删改拉。单独挂一个监听（不塞进那个大 switch），
   属性都带 hwbill 前缀，不会跟别处的 data-* 抢。 */
document.addEventListener('click', e => {
  const au = e.target.closest('[data-hwbill-auto]');
  if (au) {
    BILL.auto = !BILL.auto;
    if (BILL.auto) BILL.tried = 0;        // 刚打开就按当前数据判一次过期，不用等下次刷新
    try { localStorage.setItem('dash_billauto', BILL.auto ? '1' : '0'); } catch (err) { }
    renderHWBil();
    return;
  }
  const pv = e.target.closest('[data-hwbillp]');
  if (pv) {
    if (BILL.form) {
      // 换供应商时把已经填了的名字 / 备注带走；字段清空 ——
      // AK 填进 API Key 那一栏只会让人以为保存了，其实两边都读不到账。
      const nm = $('hwbName'), nt = $('hwbNote');
      if (nm) BILL.form.name = nm.value;
      if (nt) BILL.form.note = nt.value;
      BILL.form.provider = pv.dataset.hwbillp;
      BILL.form.fields = {};
      BILL.err = '';
      renderHWBil();
    }
    return;
  }
  const b = e.target.closest('[data-hwbill]');
  if (!b) return;
  const act = b.dataset.hwbill, id = b.dataset.id || '';
  if (act === 'add') hwBillOpen('');
  else if (act === 'edit') hwBillOpen(id);
  else if (act === 'del') hwBillDel(id);
  else if (act === 'pull') hwBillPull(id, false);
  else if (act === 'save') hwBillSave();
  else if (act === 'cancel') { BILL.form = null; renderHWBil(); }
});

/* 「谁在干活」那张卡的交互状态（客户端筛选 / 展开的类别 / 收起的分组），
   外加「花费与用量」停在哪个 tab —— 都是前端的阅读状态，不跟数据一起刷。
   （这一段原来住在 renderHostRes 旁边，资源视图砍掉时被一刀带走了，这里补回来。） */
const HW = { client: 'all', open: new Set(), closed: new Set(),
  // 「花费与用量」停在哪个 tab（cost = 花费 / use = 用量 / hour = 24 小时）
  tab: 'cost',
  // 24 小时图的拆分口径：
  //   agent = 哪个客户端在跑（WorkBuddy / Trae …）
  //   model = 哪个模型烧的（deepseek / glm …）
  //   type  = token 类型（缓存 / 输入 / 输出）
  hmode: 'model',
  // 看哪天（'' = 今天）。翻别的日子单独拉 /api/hourly，不重拉整页
  hday: '', hhours: null, hdays: [] };
/* 口袋卡的两个 tab：任务（worklog 折成一天一条）/ 脚本（pocket.jsonl 按脚本归类）。
   跟「花费与用量」一个套路 —— 两个 body 都在，切 tab 只切 hidden，不重渲染。 */
const PK = { tab: 'task' };
try {
  const _pk = localStorage.getItem('dash_pktab');
  if (_pk === 'task' || _pk === 'script') PK.tab = _pk;
} catch (e) { }
const HW_KINDS = [['model', '模型'], ['mode', '模式'], ['expert', '专家'], ['tool', '工具'],
  ['mcp', '连接器'], ['skill', '技能'], ['agent', '子代理'], ['script', '脚本']];
HW.kinds = new Set(HW_KINDS.map(g => g[0]));
try {
  const _k = JSON.parse(localStorage.getItem('dash_hwkinds') || 'null');
  if (Array.isArray(_k) && _k.length) {
    const on = _k.filter(k => HW_KINDS.some(g => g[0] === k));
    if (on.length) HW.kinds = new Set(on);
  }
  const _hwTab = localStorage.getItem('dash_hwtab');
  // 五个档都在白名单里：漏一个，刷新后 tab 会悄悄跳回「花费」
  if (['cost', 'use', 'hour', 'quota', 'gloss'].indexOf(_hwTab) >= 0) HW.tab = _hwTab;
  // 24 小时那张图按什么拆柱子：客户端 / 模型 / token 类型
  const _hm = localStorage.getItem('dash_hwmode');
  if (_hm === 'type' || _hm === 'model' || _hm === 'agent') HW.hmode = _hm;
} catch (e) { }
function hwKindSave() {
  try { localStorage.setItem('dash_hwkinds', JSON.stringify([...HW.kinds])); } catch (e) { }
}

/* 统一的身份徽标：18px 方块，浅底 + 同色描边，色相跟 idMeta 走。
   进程有真图标就贴真图标；软件 / 模型没有图，用品牌首字；系统进程按类别给图形。
   三档尺寸：18px（列表）/ 15px（sm，图例与执行者）/ 13px（xs，chip 里）。 */
/* 客户端徽标要贴真图标 —— 跟「进程消耗」用同一份 /api/icon（后端扫 .app 时转的
   png）。以前客户端这行只画一颗字符（WB / TR / ◈），跟进程榜里那个真 logo 并排，
   看着像两个不相干的东西。 */
const POCKET_MARK = '<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor"'
  + ' stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'
  + '<rect x="3" y="3" width="7" height="9" rx="1.8"/><rect x="14" y="3" width="7" height="5" rx="1.8"/>'
  + '<rect x="14" y="12" width="7" height="9" rx="1.8"/><rect x="3" y="16" width="7" height="5" rx="1.8"/></svg>';
function hwClientByName(name) {
  const k = String(name || '').trim().toLowerCase();
  if (!k) return null;
  return ((HR.data || {}).clients || []).find(c => String(c.id || '').toLowerCase() === k
    || String(c.name || '').toLowerCase() === k) || null;
}
/* 口袋不是 .app：它跑在 python 进程里，proc.icon 是 python 的标 —— 贴上去等于认错人
   （进程榜里那个 python 图标本来就指它，客户端这边再用一次只会让人以为「口袋=python」）。
   所以它用工作台自己那枚四格标，颜色照旧走品牌绿。 */
function clientArt(name) {
  const c = hwClientByName(name);
  if (c) {
    if (c.id === 'pocket') return { icon: '', mark: POCKET_MARK };
    return { icon: (c.proc && c.proc.icon) || '', mark: '' };
  }
  // 不一定是「客户端」：合表图例里会出现 Chrome、Node 这种本机应用，
  // 它们同样有 .app 图标，别让它们退回两个字母。
  const k = String(name || '').trim().toLowerCase();
  if (k) {
    const a = ((HR.data || {}).apps || []).find(x => String(x.name || '').toLowerCase() === k);
    if (a && a.icon) return { icon: a.icon, mark: '' };
  }
  return { icon: '', mark: '' };
}
function idBadge(o, cls, delta) {
  const name = (o && o.name) || '';
  const kind = (o && o.kind) || '';
  let m = idMeta(name, kind);
  let icon = (o && o.icon) || '', mark = (o && o.mark) || '';
  // 客户端（kind=sw）没显式给图时，按名字回查真实 app 图标；查不到才退回字符
  if (!icon && !mark && kind === 'sw') {
    const art = clientArt(name);
    icon = art.icon; mark = art.mark;
    // 品牌表按英文 id 建（pocket），而客户端名是中文「口袋」，idMeta 认不出颜色。
    // 回查到了客户端，就再拿它的 id 查一次色，别让它掉成中性灰。
    if (!m.c) { const c = hwClientByName(name); if (c && c.id) m = idMeta(c.id, kind); }
  }
  // delta：同屏撞色时图例要把徽标也挪到线的那个色相上，否则同一行两个黄
  const head = '<span class="idb' + (cls ? ' ' + cls : '') + (icon ? ' has-img' : '')
    + '" style="--c:' + idColor(m, delta)
    + '" title="' + esc((m.label || name) + (m.c ? ' · ' + m.c : '')) + '">';
  if (mark) return head + mark + '</span>';
  if (icon) {
    return head + '<img src="/api/icon?f=' + encodeURIComponent(icon) + '" alt="" loading="lazy"></span>';
  }
  if (m.g) return head + '<b>' + esc(m.g) + '</b></span>';
  const g = HW_KIND_ICON[kind] || (kind === 'code' ? HW_KIND_ICON.script : '');
  if (g) return head + '<svg viewBox="0 0 24 24" aria-hidden="true">' + g + '</svg></span>';
  return head + '<b>' + esc((String(name).trim().charAt(0) || '?').toUpperCase()) + '</b></span>';
}
function hwProcLogo(a, cls) {
  return idBadge({ name: (a && a.name) || '', kind: (a && a.kind) || '', icon: a && a.icon }, cls);
}
/* 走势图里的名字只有 name/points，图标和类别要去 apps 里认人 */
function hwAppInfo(name) {
  const k = String(name || '').toLowerCase();
  const hit = ((HR.data || {}).apps || []).find(a => String(a.name || '').toLowerCase() === k);
  return { name: name, icon: hit ? hit.icon : '', kind: hit ? hit.kind : '' };
}
/* 多折线 + 时间轴：一屏 6 条 + 图例（色点对线条，图标认人）
   2026-11-21 加了 opt：进程消耗卡要拿同一张图去画内存 / 磁盘写 / 网络 / 耗电，
   那几个维度的量级差着好几个数量级（B/s 上万、瓦只有个位数），不能还按 % 标刻度。
     opt.fmt     刻度怎么写成字（默认「42%」）
     opt.liveMin 全程低于它的线不画（默认 0.1，按各自的单位给）
     opt.h       画多高（默认 150）
   y 轴上限：给了 fmt 就按数据峰值取一个「整」数，不再硬凑 5 的倍数。 */
function hwNiceMax(v) {
  const n = Number(v) || 0;
  if (!(n > 0)) return 1;
  const p = Math.pow(10, Math.floor(Math.log(n) / Math.LN10));
  const r = n / p;
  return (r <= 1 ? 1 : r <= 2 ? 2 : r <= 5 ? 5 : 10) * p;
}
function hwMultiLine(chart, opt) {
  opt = opt || {};
  const at = (chart && chart.at) || [], apps = (chart && chart.apps) || [];
  const tip = t => '<div class="hr-empty" style="padding:8px 0"><span>' + t + '</span></div>';
  if (!at.length || !apps.length) return tip('近两小时还没攒到采样（每 10 秒一笔）');
  if (at.length < 5) return tip('正在攒数据：已采 ' + at.length + ' 笔，满 5 笔开始画');
  const W = opt.w || 640, H = opt.h || 150, padR = 16, padT = 8, padB = 18;
  let peak = 0;
  apps.forEach(a => (a.points || []).forEach(v => { if (v > peak) peak = Number(v) || 0; }));
  const max = opt.fmt ? hwNiceMax(peak) : Math.max(5, Math.ceil(peak / 5) * 5);
  const lab = v => (opt.fmt ? opt.fmt(v) : Math.round(v * 10) / 10 + '%');
  // 左边留多少看刻度字有多长：「9 MB/s」比「10%」宽一倍，写死 30px 会把字挤到
  // 画布外面去（右对齐在 padL-6，超出去的部分直接被 svg 边界切掉）。
  const padL = Math.round(Math.max(30, 10 + String(lab(max)).length * 5.6));
  const x = i => padL + i * (W - padL - padR) / Math.max(1, at.length - 1);
  const y = v => padT + (H - padT - padB) * (1 - Math.min(max, Number(v) || 0) / max);
  let grid = '';
  for (let k = 0; k <= 4; k++) {
    const vy = padT + (H - padT - padB) * k / 4;
    grid += '<line x1="' + padL + '" y1="' + vy.toFixed(1) + '" x2="' + (W - padR) + '" y2="' + vy.toFixed(1)
      + '" stroke="currentColor" stroke-opacity=".1"/>'
      + '<text x="' + (padL - 6) + '" y="' + (vy + 3.5).toFixed(1) + '" text-anchor="end" font-size="9" '
      + 'fill="currentColor" fill-opacity=".45">' + esc(lab(max * (1 - k / 4))) + '</text>';
  }
  let xl = '';
  // 首尾两个时间戳按边缘对齐，否则 6px 宽的字往外溢会被卡边切掉
  const xi = [0, Math.floor(at.length / 2), at.length - 1];
  xi.forEach((i, n) => {
    if (at[i] == null) return;
    const anchor = n === 0 ? 'start' : (n === xi.length - 1 ? 'end' : 'middle');
    xl += '<text x="' + x(i).toFixed(1) + '" y="' + (H - 5) + '" text-anchor="' + anchor
      + '" font-size="9" fill="currentColor" fill-opacity=".45">' + esc(String(at[i])) + '</text>';
  });
  // 同一张图里两条线撞成一个颜色就白画了：撞了把后一条的明度推开一档
  // （不挪色相 —— 挪了就等于给这个牌子编颜色）。
  // 全程贴着 0 的那几条（刚息屏/闲置的 app）不画：六条里三条压在轴上是废线
  const liveMin = opt.liveMin == null ? 0.1 : opt.liveMin;
  const live = apps.filter(a => Math.max.apply(null, (a.points || []).concat([0])) >= liveMin);
  const use = (live.length ? live : apps.slice(0, 1)).slice(0, 6);
  const seen = {};
  const lines = use.map(a => {
    let c = hwNameColor(a.name), d = 0;
    while (seen[c] && d < 300) { d += 26; c = hwNameColor(a.name, d); }
    seen[c] = 1;
    let p = '';
    (a.points || []).forEach((v, i) => {
      if (v == null) return;
      p += (p ? ' L' : 'M') + x(i).toFixed(1) + ' ' + y(v).toFixed(1);
    });
    return { c: c, p: p, a: a, d: d };
  });
  // 宽度按容器实际像素给：640 的 viewBox 塞进 1200 宽的卡里，默认的 meet 会把图
  // 缩到中间一小块（左右各留一大片白），none 又会把字横向拉扁。量一下最省事，
  // 差值只剩取整那几像素。窗口改大小后下一轮刷新（25 秒）自己纠回来。
  return '<div class="hw-ml"><svg viewBox="0 0 ' + W + ' ' + H + '" style="height:' + H
    + 'px" preserveAspectRatio="none" role="img">'
    + '<g>' + grid + xl + '</g>'
    + lines.map(l => '<path d="' + l.p + '" fill="none" stroke="' + l.c + '" stroke-width="1.7" '
      + 'stroke-linejoin="round" opacity=".92" vector-effect="non-scaling-stroke"/>').join('')
    + '</svg><div class="lg">'
    + lines.map(l => '<span><i style="background:' + l.c + '"></i>'
      + idBadge(hwAppInfo(l.a.name), 'sm', l.d) + esc(l.a.name) + '</span>').join('')
    + '</div></div>';
}

/* ---- 机器指标：四格 + 外置盘 + 网络/功耗/显存一句话 ---- */
function renderHWKpi() {
  const box = $('hwkBody');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; $('hwkStat').textContent = '—'; return; }
  const d = HR.data, m = d.machine || {}, disk = m.disk || {}, mem = m.mem || {};
  const se = d.series || {};
  const pick = arr => (arr || []).map(x => (Array.isArray(x) ? x[1] : x));
  const lvl = v => (v >= 90 ? 'bad' : (v >= 80 ? 'warn' : ''));
  const cpuV = m.cpu_ready === false ? null : m.cpu_pct;
  const cpuSp = pick((d.app_series || {}).cpu);
  const loadSp = pick(se.load);
  const cells = [
    { k: '磁盘', v: disk.disk_pct, u: '%', mb: disk.disk_pct,
      meta: '剩 ' + disk.free_gb + ' / ' + disk.total_gb + ' GB', cls: lvl(disk.disk_pct),
      sp: pick(se.disk), sc: 'var(--pri)' },
    { k: '内存', v: mem.mem_pct, u: '%', mb: mem.mem_pct,
      meta: (mem.mem_gb || '—') + ' / ' + (mem.mem_total_gb || '—') + ' GB · 进程占 '
        + (m.rss_total_gb != null ? m.rss_total_gb + ' GB' : '—'),
      cls: mem.mem_pct >= 90 ? 'bad' : (mem.mem_pct >= 75 ? 'warn' : ''),
      sp: pick(se.mem), sc: 'var(--ok)' },
    { k: 'CPU', v: cpuV, u: '%', mb: cpuV || 0,
      meta: (m.cpus || '—') + ' 核 · 负载 ' + ((m.load || [])[0] != null ? m.load[0] : '—')
        + (m.cpu_ready === false ? ' · 刚启动，等第二个样本' : ''),
      cls: (cpuV || 0) >= 85 ? 'warn' : '',
      sp: cpuSp.length > 1 ? cpuSp : loadSp, sc: 'var(--warn)' },
    { k: '已经开了', v: m.uptime_h, u: '小时', mb: null,
      meta: (m.load || []).map(x => Number(x).toFixed(2)).join(' / ') + '（1/5/15 分负载）',
      cls: '', sp: loadSp, sc: 'var(--pri)' },
  ];
  let html = '<div class="hw-kpi">' + cells.map(c => {
    const val = c.v == null ? '—' : Math.round(c.v * 10) / 10;
    const sp = hwSpark(c.sp, c.sc || 'var(--pri)');
    return '<div class="hw-k' + (c.cls ? ' ' + c.cls : '') + '"><div class="k">' + c.k + '</div>'
      + '<div class="v">' + val + '<small>' + c.u + '</small></div>'
      + '<div class="meta">' + esc(c.meta) + '</div>'
      + (c.mb == null ? '' : '<div class="mb"><u style="width:'
          + Math.max(1, Math.min(100, c.mb || 0)).toFixed(1) + '%"></u></div>')
      + (sp ? '<div class="spk">' + sp + '</div>' : '') + '</div>';
  }).join('') + '</div>';
  const ex = (m.extra_disks || [])[0];
  if (ex) {
    const p = Number(ex.disk_pct) || 0;
    html += '<div class="hr-ext' + (p >= 90 ? ' bad' : (p >= 80 ? ' warn' : '')) + '">'
      + '<span class="t">外置盘 ' + esc(ex.name) + '</span>'
      + '<span class="n">' + (Math.round(p * 10) / 10) + '<small>%</small></span>'
      + '<span class="mb"><u style="width:' + Math.max(1, Math.min(100, p)).toFixed(1) + '%"></u></span>'
      + '<span class="free">剩 ' + esc(ex.free_gb) + ' / ' + esc(ex.total_gb) + ' GB</span></div>';
  }
  // 网络 / 功耗 / 显存：这三项不是每台机器都有，有才写，没有就不占位
  const rate = v => {
    v = Number(v || 0);
    return v >= 1048576 ? (v / 1048576).toFixed(1) + 'M/s'
      : v >= 1024 ? (v / 1024).toFixed(1) + 'K/s' : Math.round(v) + 'B/s';
  };
  const bits = [];
  const net = m.net || {};
  if (net.in_bps != null) bits.push('网络 <b>↓' + rate(net.in_bps) + ' ↑' + rate(net.out_bps) + '</b>');
  const tp = m.temp || null;
  if (tp && tp.c != null) bits.push('温度 <b>' + Number(tp.c).toFixed(1) + '°C</b>');
  const pw = m.power || {};
  if (pw.watts != null) bits.push('功耗 <b>' + Number(pw.watts).toFixed(1) + 'W</b>');
  const gp = m.gpu || {};
  if (gp.used_gb != null) bits.push('显存 <b>' + gp.used_gb + 'G</b>');
  const sv = ((m.services || {}).items || []);
  if (sv.length) bits.push('服务 <b>' + sv.filter(x => x.running).length + '/' + sv.length + '</b>');
  bits.push('进程 <b>' + (d.apps || []).length + '</b> 个');
  html += '<div class="hw-note">' + bits.join(' ') + '</div>';
  const ip = (m.ips || []).filter(x => x.primary)[0] || (m.ips || [])[0];
  const wf = m.wifi || null;
  const nb = [];
  if (ip && ip.ip) nb.push('IP <b>' + esc(ip.ip) + '</b>' + (ip.if ? ' · ' + esc(ip.if) : ''));
  if (wf && wf.ssid) {
    const sq = wf.signal_dbm != null ? ' ' + wf.signal_dbm + ' dBm'
      : (wf.signal_pct != null ? ' ' + wf.signal_pct + '%' : '');
    nb.push('WiFi <b>' + esc(wf.ssid) + '</b>' + sq
      + (wf.band ? ' · ' + esc(wf.band) : '') + (wf.channel ? ' · 信道 ' + wf.channel : ''));
  }
  if (nb.length) html += '<div class="hw-note">' + nb.join(' ') + '</div>';
  const cfg = m.netcfg || null;
  const ts = m.tailscale || null;
  const cb = [];
  if (cfg && cfg.gw) cb.push('网关 <b>' + esc(cfg.gw) + '</b>');
  if (cfg && (cfg.dns || []).length) cb.push('DNS <b>' + esc(cfg.dns.join(', ')) + '</b>');
  if (ts) {
    const tsTxt = ts.up ? ('在线' + (ts.ip ? ' ' + esc(ts.ip) : ''))
      : ({ NeedsLogin: '未登录', Stopped: '已停', NoState: '未启动' }[ts.state] || esc(ts.state || '离线'));
    cb.push('Tailscale <b>' + tsTxt + '</b>');
  }
  if (cb.length) html += '<div class="hw-note">' + cb.join(' ') + '</div>';
  const sw = m.swap || null, pg = m.ping || null, tc = m.tcp || null, dio = m.diskio || null;
  const nt = m.ntp || null, up = m.updates || null, co = m.cores || null;
  const sb = [];
  if (sw && sw.total_gb) sb.push('交换 <b>' + Number(sw.used_gb || 0).toFixed(1) + '/' + Number(sw.total_gb).toFixed(1) + 'G</b>');
  if (pg) sb.push(pg.ok ? ('延迟 <b>' + (pg.ms != null ? pg.ms + 'ms' : '通') + '</b>') : '外网 <b>不通</b>');
  if (tc && tc.established != null) sb.push('连接 <b>' + tc.established + '</b>');
  if (dio) {
    sb.push('磁盘 <b>读 ' + rate(dio.read_bps) + ' 写 ' + rate(dio.write_bps) + '</b>'
      + (dio.inode_pct != null ? ' · inode ' + dio.inode_pct + '%' : ''));
  }
  if (co && co.items && co.items.length) sb.push('每核 均 <b>' + co.avg + '%</b> 峰 <b>' + co.max + '%</b>');
  if (nt) sb.push('NTP <b>' + (nt.synced ? '已同步' : '未同步') + '</b>');
  if (up && up.count != null) sb.push('更新 <b>' + up.count + ' 项</b>');
  if (sb.length) html += '<div class="hw-note">' + sb.join(' ') + '</div>';
  // 机器走势（磁盘 / 内存）：原来长在「用量走势」卡第三段。那张卡是 token 的账本，
  // 机器曲线挂在那儿名不正，搬回机器这张卡上。
  // 注意 hwLineSvg 吃的是 [时间, 值] 成对的数据，别先 map 成数字 —— 老那段就是这么
  // 把自己画空的（传进去一串裸数字，clean() 全滤掉，框里只剩一条 0px 的线）。
  const diskSp = se.disk || [], memSp = se.mem || [];
  const lastOf = arr => { const x = arr[arr.length - 1]; return Array.isArray(x) ? x[1] : x; };
  if (diskSp.length > 2 || memSp.length > 2) {
    // 卡头那排 chip 换了范围，这条曲线常常看着没变 —— 磁盘水位本来就平。
    // 把首尾时间写在右上角，换档时至少这个标签会动，人也才知道真的重拉过。
    const dd = x => String((Array.isArray(x) ? x[0] : x) || '');
    const spanTxt = diskSp.length > 1
      ? dd(diskSp[0]).slice(0, 5) + ' → ' + dd(diskSp[diskSp.length - 1]).slice(0, 5) + ' · '
      : '';
    html += '<div class="hw-chart"><div class="cap"><span>机器走势（磁盘 / 内存）</span>'
      + '<span>' + spanTxt + diskSp.length + ' 点</span></div>'
      + '<div class="hw-legend"><span style="color:var(--pri)"><i></i>磁盘 '
      + Math.round((lastOf(diskSp) || 0) * 10) / 10 + '%</span>'
      + '<span style="color:var(--ok)"><i></i>内存 '
      + Math.round((lastOf(memSp) || 0) * 10) / 10 + '%</span></div>'
      + '<div class="box">' + hwLineSvg(diskSp, { h: 46, color: 'var(--pri)', fixedMax: 100,
        extra: [{ vals: memSp, color: 'var(--ok)' }] }) + '</div></div>';
  }
  box.innerHTML = html;
  $('hwkStat').textContent = (m.cpus || '—') + ' 核 · 读于 ' + String(d.now || '').slice(11, 16);
}

/* ---- 「这台机器」卡内那两个折叠栏（2026-11-25）----
   用户要的是：这张卡下面那块空白别浪费，机器规格和磁盘文件能收起来看一眼。
   做法是把巡检页那两张卡的内容搬进来，但不是复制一份代码 ——
   规格传个容器给 renderMSHw（同一份 HR.data，零额外请求），
   磁盘把 mountDiskbrowse 挂在折叠栏的容器上（展开才 boot，收起不扫盘）。
   独立卡照旧存在，两边各自持有状态，互不干扰。
   显示哪几个由卡头的齿轮决定，存 dash_hwksub；默认两个都开。 */
const HWS = { mspec: 1, diskbrowse: 1 };
(function loadHwkSubs() {
  try {
    const o = JSON.parse(localStorage.getItem('dash_hwksub') || '{}');
    ['mspec', 'diskbrowse'].forEach(k => {
      if (o[k] === 0 || o[k] === false) HWS[k] = 0;
    });
  } catch (e) { /* 读不出来就按「都显示」 */ }
})();

function saveHwkSubs() {
  try {
    localStorage.setItem('dash_hwksub', JSON.stringify(
      { mspec: HWS.mspec, diskbrowse: HWS.diskbrowse }));
  } catch (e) { /* 隐私模式 */ }
}

function applyHwkSubs() {
  const box = $('hwkSubs');
  if (!box) return;
  [].forEach.call(box.querySelectorAll('[data-hwksub]'), el => {
    el.hidden = !HWS[el.dataset.hwksub];
  });
  [].forEach.call(document.querySelectorAll('#hwkSet [data-hwkshow]'), el => {
    el.checked = !!HWS[el.dataset.hwkshow];
  });
  // 两个都关掉就整块收掉，不然还占着 padding
  box.hidden = !HWS.mspec && !HWS.diskbrowse;
}

/* 收起那一行右边的摘要：不展开也知道这台是什么、盘还剩多少 */
function paintHwkSum() {
  const d = HR.data || {};
  const s1 = document.querySelector('[data-hwksum="mspec"]');
  if (s1) {
    const sp = d.spec || {}, ch = sp.chip || {}, me = sp.mem || {};
    s1.textContent = [ch.name, me.total_gb ? me.total_gb + ' GB' : '']
      .filter(Boolean).join(' · ') || (HR.at ? '—' : '读取中…');
  }
  const s2 = document.querySelector('[data-hwksum="diskbrowse"]');
  if (s2) {
    const m = d.machine || {}, dk = m.disk || {};
    s2.textContent = dk.disk_pct != null
      ? '主盘剩 ' + dk.free_gb + ' / ' + dk.total_gb + ' GB'
      : (HR.at ? '—' : '读取中…');
  }
}

/* 展开那一刻才真正去取数：收起状态下画了也没人看 */
function onHwkSubToggle(k, open) {
  if (!open) { fitHwkSubs(); return; }
  if (k === 'mspec') {
    const box = document.querySelector('#hwkSubs [data-hwkbox="mspec"]');
    if (box && HR.data) renderMSHw(HR.data, box);
  } else if (k === 'diskbrowse') {
    const card = document.querySelector('#hwkSubs [data-dkcard="1"]');
    if (!card) return;
    const m = mountDiskbrowse(card);
    if (m && card.dataset.dkBoot !== '1') { card.dataset.dkBoot = '1'; m.boot(); }
  }
  fitHwkSubs();
}

/* 「向下展开卷轴」：展开时卡片跟着长高，而不是在 150px 的小窗口里滚。
   高度按内容实算 —— 两个都展开也不设小上限（实测 19 行左右），顶到页面就整页滚，
   这才像「拉开的卷轴」。40 行是防异常内容的兜底（跟 data-h 上限一致）。

   2026-11-25 二改（用户报「展开被挡住」）—— 原来只写 --hcell，有两个漏：
   ① 位置存档会在卡身上留 inline `grid-row: 起 / span 几`，它的优先级高于 --hcell。
      卡被这么钉住之后，--hcell 加多少都不生效，内容全裁在卡边界外。
      所以展开期间也把 span 直接写在卡上（收起时原样还回去）。
   ② 行高按常量 72 估。行高 / 行距其实是 CSS 里的 --row 和 gap，换皮肤或
      改字号都会变，估错一行就正好裁掉一行。
   现在改成：行距实测 + 落一次再量一遍，没装下就按差的像素补行（最多三轮）。
   磁盘那份是异步扫出来的，字体也可能晚到 —— 一次算准是不现实的，量准才行。 */
const HWK_MAX_ROWS = 40;
function hwkPitch() {
  const cs = getComputedStyle(document.documentElement);
  const row = parseFloat(cs.getPropertyValue('--row')) || 56;
  const grid = document.querySelector('main');
  const gap = grid ? parseFloat(getComputedStyle(grid).rowGap) : 0;
  return row + (gap || 16);
}
function hwkSetRows(card, rows) {
  card.style.setProperty('--hcell', String(rows));
  // 只在展开时接管 span：首页位置存档写的是「起点 / 跨几格」，收起要还原
  if (card.dataset.hwkGrid == null) card.dataset.hwkGrid = card.style.gridRow || '';
  card.style.gridRow = 'span ' + rows;
}
function hwkRestoreRows(card, base) {
  card.style.setProperty('--hcell', String(base));
  if (card.dataset.hwkGrid != null) {
    card.style.gridRow = card.dataset.hwkGrid;
    delete card.dataset.hwkGrid;
  }
}
function fitHwkSubs() {
  const card = document.querySelector('[data-card="hwkpi"]');
  if (!card) return;
  const base = Number(card.dataset.h || 6) || 6;
  const subs = card.querySelector('#hwkSubs');
  // 内容高度按「两个折叠栏各自的自然高度」相加，不用 scrollHeight —— 后者在卡偏高时
  // 会等于 clientHeight，越量越大，卡片会一轮一轮往上长（真踩过）。
  // .hwk-sub 是 flex:0 0 auto，撑不下时溢出而不缩，所以量到的就是它要多少。
  let subsNeed = 0;
  if (subs) {
    const csS = getComputedStyle(subs);
    let vis = 0;
    [].forEach.call(subs.children, el => {
      if (el.hidden) return;
      subsNeed += el.getBoundingClientRect().height; vis++;
    });
    if (vis > 1) subsNeed += (parseFloat(csS.rowGap) || 0) * (vis - 1);
    subsNeed += (parseFloat(csS.paddingTop) || 0) + (parseFloat(csS.paddingBottom) || 0);
  }
  const pitch = hwkPitch();
  // N 行卡片的实际高度是 N*56+(N-1)*16 = 72N-16（最后一行后面没有间距），
  // 所以换算成一共有几行时要把那个 16 补回来，不然恒定少算 16px 内的零头
  const gap = pitch - (parseFloat(getComputedStyle(document.documentElement)
    .getPropertyValue('--row')) || 56);
  const rowsFor = px => Math.min(HWK_MAX_ROWS, Math.max(1, Math.ceil((px + gap) / pitch)));
  const headEl = card.querySelector('.card-h'), bodyEl = card.querySelector('#hwkBody');
  const head = headEl ? headEl.getBoundingClientRect().height : 44;
  const body = bodyEl ? bodyEl.getBoundingClientRect().height : 0;
  const need = head + body + subsNeed + 12;   // 12 = 卡片容器自己的上下留白
  if (!card.querySelector('[data-hwksub][open]')) {
    // 收起也有底线：那两行被顶到卡外面，就一行都点不着（窄屏、指标块换行时尤其）。
    // 只在「真被裁掉一大截」时补高，3~5px 的零头不动卡 —— 不跟用户拖好的高度打架。
    const lack = subs ? subs.scrollHeight - subs.clientHeight : 0;
    hwkRestoreRows(card, lack > 24 ? Math.max(base, rowsFor(need)) : base);
    return;
  }
  let rows = Math.min(HWK_MAX_ROWS, Math.max(base, rowsFor(need)));
  hwkSetRows(card, rows);
  // 校正：落下去之后看「实际还差几像素」，差就补行 —— 不靠估，靠量
  for (let i = 0; i < 3 && subs && rows < HWK_MAX_ROWS; i++) {
    void card.offsetHeight;                       // 强制排版，下一句才量得到新尺寸
    const lack = subs.scrollHeight - subs.clientHeight;
    if (lack <= 2) break;                         // 装下了
    rows = Math.min(HWK_MAX_ROWS, rows + Math.max(1, Math.ceil(lack / pitch)));
    hwkSetRows(card, rows);
  }
}

/* renderHW 每轮都会走到这里：摘要跟着数走，展开着的那份规格也跟着刷新 */
function renderHwkSubs() {
  paintHwkSum();
  if (!HR.data) return;
  const box = document.querySelector('#hwkSubs [data-hwkbox="mspec"]');
  const det = box && box.closest('details');
  if (det && det.open) renderMSHw(HR.data, box);
}

/* 齿轮 + 设置面板。面板贴在卡头下沿，点外面或按 Esc 收起。 */
(function hwkSetInit() {
  const gear = $('hwkGear'), panel = $('hwkSet'), box = $('hwkSubs');
  if (!gear || !panel || !box) return;
  const close = () => { panel.hidden = true; gear.setAttribute('aria-pressed', 'false'); };
  applyHwkSubs();
  gear.addEventListener('click', e => {
    e.stopPropagation();
    const open = panel.hidden;
    panel.hidden = !open;
    gear.setAttribute('aria-pressed', open ? 'true' : 'false');
  });
  panel.addEventListener('click', e => e.stopPropagation());
  [].forEach.call(panel.querySelectorAll('[data-hwkshow]'), el => {
    el.addEventListener('change', () => {
      const k = el.dataset.hwkshow;
      HWS[k] = el.checked ? 1 : 0;
      saveHwkSubs();
      applyHwkSubs();
      // 刚打开的如果是磁盘那份，顺手把它扫出来（不用再点一次）
      if (el.checked) onHwkSubToggle(k, true);
    });
  });
  document.addEventListener('click', () => { if (!panel.hidden) close(); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && !panel.hidden) close(); });
  [].forEach.call(box.querySelectorAll('[data-hwksub]'), el => {
    el.addEventListener('toggle', () => onHwkSubToggle(el.dataset.hwksub, el.open));
  });
  // 窗口一变窄，一格里装得下的内容就变了 —— 展开着的话重算一次
  window.addEventListener('resize', () => {
    if (box.querySelector('[data-hwksub][open]')) fitHwkSubs();
  });
  // 磁盘那份内容是异步来的（要等 /api/disk/*），渲染完高度会变 —— 跟着重算一次，
  // 不然卡片停在「估算时内容还空着」的高度上，展开就只剩半截。
  if (window.ResizeObserver) {
    const ro = new ResizeObserver(() => fitHwkSubs());
    [].forEach.call(box.querySelectorAll('.hwk-sbody'), el => ro.observe(el));
    // 指标块（4 个盒子 + 那条外置盘）在数据到了、窗口变窄时会换行变高，
    // 把收起的那两行顶出卡外 —— 一变就重算一次。
    const bodyEl = $('hwkBody');
    if (bodyEl) ro.observe(bodyEl);
  }
  fitHwkSubs();
})();

/* ---- 谁在干活：客户端 → 类别（模型/工具/专家/技能/脚本）→ 明细 ---- */
function renderHWWho() {
  if (whView !== 'who') return;    // renderHW 每轮都会调到这里，别的视图不该被它改
  const box = $('whList'), stat = $('whStat'), tabs = $('whTabs'), more = $('whMore');
  if (!box) return;
  if (more) more.hidden = true;    // 这一档没有「展开全部」，分页在客户端卡片自己身上
  if (!HR.at || Date.now() - HR.at > 25000) loadHostRes();
  const wait = hwWait();
  if (wait) {
    box.innerHTML = wait;
    if (stat) stat.textContent = '—';
    if (tabs) tabs.innerHTML = '';
    return;
  }
  const d = HR.data, all = d.clients || [], mo = d.money || {};
  if (HW.client !== 'all' && !all.some(c => c.id === HW.client)) HW.client = 'all';
  const list = HW.client === 'all' ? all : all.filter(c => c.id === HW.client);
  let calls = 0, tok = 0, sess = 0;
  list.forEach(c => {
    calls += c.calls || 0; sess += c.sessions || 0;
    const t = c.tokens || {}; tok += (t.in || 0) + (t.out || 0);
  });
  if (stat) {
    stat.textContent = calls + ' 次调用 · ' + hrN(tok) + ' token'
      + (mo.cost != null ? ' · ' + (mo.currency || '¥') + mo.cost.toFixed(2) : '');
  }
  // 筛选条搬进卡头下面那条 wl-tabs：两排 chip（客户端 / 类别），各占一整行
  if (tabs) {
    tabs.innerHTML = '<div class="hw-chips">'
      + '<button type="button" class="hw-chip' + (HW.client === 'all' ? ' on' : '') + '" data-hwcl="all">'
      + '全部<b>' + all.length + '</b></button>'
      + all.map(c => '<button type="button" class="hw-chip' + (c.id === HW.client ? ' on' : '')
        + '" data-hwcl="' + esc(c.id) + '">' + idBadge({ name: c.name, kind: 'sw' }, 'xs')
        + esc(c.name) + '<b>' + hrN(c.calls || 0) + '</b></button>').join('')
      + '</div>'
      // 第二排：类别。点一下只留你关心的几类，全关不掉（至少留一类，否则整块空白）
      + '<div class="hw-chips hw-kinds">' + HW_KINDS.map(g => {
        const on = HW.kinds.has(g[0]);
        return '<button type="button" class="hw-chip' + (on ? ' on' : ' off') + '" data-hwkind="'
          + g[0] + '" aria-pressed="' + (on ? 'true' : 'false') + '">' + g[1] + '</button>';
      }).join('') + '</div>';
  }
  if (!list.length) {
    box.innerHTML = '<div class="hr-empty"><span>这段时间没有记录</span></div>';
    return;
  }
  box.innerHTML = list.map(c => {
    // 默认收着：一行头 + 一行类别小结已经够读；点开才摊明细，
    // 34 个工具全部铺开会把卡片拉到一千多像素，同排的另一张跟着变空。
    const open = HW.open.has(c.id) || HW.client !== 'all';
    // 只留勾上的那几类；八类全勾＝跟没筛一样
    const kids = (c.kids || []).filter(k => HW.kinds.has(k.kind));
    const t = c.tokens || {}, tokSum = (t.in || 0) + (t.out || 0);
    // 按类别分组：三十多行平铺、每行挂个「工具/模型」小标签，读起来像流水账。
    const byKind = {};
    kids.forEach(k => { (byKind[k.kind] = byKind[k.kind] || []).push(k); });
    const kmax = Math.max.apply(null, kids.map(k => k.n || 1).concat([1]));
    let body = '<div class="hw-clb">';
    if (!kids.length) {
      body += '<div class="hr-empty" style="padding:10px 0"><span>'
        + ((c.kids || []).length ? '按当前类别筛选没有子项' : '只有调用次数，没有可拆的子项')
        + '</span></div>';
    }
    HW_KINDS.forEach(g => {
      const arr = byKind[g[0]] || [];
      if (!arr.length) return;
      const gid = c.id + '|' + g[0];
      const gopen = !HW.closed.has(gid);
      body += '<div class="hw-kg' + (gopen ? ' open' : '') + '">'
        + '<div class="hw-kgh" data-hwkg="' + esc(gid) + '">'
        + '<i class="' + g[0] + '">' + g[1] + '</i><b>' + arr.length + '</b>'
        + '<span class="ln"></span><em>▾</em></div><div class="hw-kgb">'
        + arr.map(k => {
          const share = Math.max(1.5, (k.n || 1) / kmax * 100);
          const kt = k.tokens || {};
          const right = kt.in != null
            ? hrN((kt.in || 0) + (kt.out || 0)) + ' token'
              + (k.cost != null ? ' · ' + (mo.currency || '¥') + k.cost.toFixed(2) : '')
            : (k.ms ? Math.round(k.ms / 1000) + 's' : '');
          return '<div class="hw-krow"><i class="kbg" style="width:' + share.toFixed(1) + '%"></i>'
            + '<div class="kn" title="' + esc(k.name) + '">'
            // 模型那一组才挂徽标：工具 / 技能 / 连接器不是一个「软件品牌」，别硬套
            + (g[0] === 'model' ? idBadge({ name: k.name, kind: 'ai' }, 'xs') : '')
            + '<em class="knm">' + esc(k.name) + '</em>'
            + (k.fail ? '<span class="kfail">' + k.fail + ' 次失败</span>' : '') + '</div>'
            + '<div class="kc">' + hrN(k.n || 0) + ' 次</div>'
            + '<div class="kc" title="' + esc(right) + '">' + esc(right) + '</div></div>';
        }).join('') + '</div></div>';
    });
    // 收着的时候也得看得出「这人都在用啥」：类别 + 次数缩成一行
    const sum = HW_KINDS.map(g => {
      const arr = byKind[g[0]] || [];
      return arr.length ? g[1] + ' ' + arr.length : '';
    }).filter(Boolean).join(' · ');
    body += '</div>';
    return '<div class="hw-cl' + (open ? ' open' : '') + '" data-hwclient="' + esc(c.id) + '">'
      + '<div class="hw-clh" data-hwclopen="' + esc(c.id) + '">'
      + idBadge({ name: c.name, kind: 'sw' })
      + '<span class="nm">' + esc(c.name)
      + (c.sessions ? '<small>' + c.sessions + ' 个会话</small>' : '') + '</span>'
      + '<span class="v"><b>' + hrN(c.calls || 0) + '</b> 次</span>'
      + '<span class="v">' + (tokSum ? '<b>' + hrN(tokSum) + '</b> token'
          : (c.last ? '最近 ' + esc(c.last) : '')) + '</span>'
      + '<span class="arw">▶</span></div>'
      + '<div class="hw-clsum">' + esc(sum || '只有调用次数') + '</div>' + body + '</div>';
  }).join('');
}

/* ---- Token 与折算：一个大数 + 按模型的明细 ---- */
function renderHWTol() {
  const box = $('hwtBody');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; $('hwtStat').textContent = '—'; return; }
  const d = HR.data, t = d.tokens || {}, mo = d.money || {};
  const tot = t.totals || {}, cur = mo.currency || '¥';
  const rows = (mo.rows || []).map(r => Object.assign({ cur: cur }, r));
  $('hwtStat').textContent = (tot.calls || 0) + ' 次模型调用';
  let html = '<div class="hw-big">'
    + '<span class="n">' + (mo.points != null ? hrN(mo.points) + ' 点'
      : (mo.cost == null ? '—' : cur + mo.cost.toFixed(2))) + '</span>'
    + '<span class="l">' + (mo.points != null
      ? (mo.cost == null ? '积分 · 平台实测单价' : '点数 · 金额 ' + cur + mo.cost.toFixed(2))
      : '金额（估算）') + '</span>'
    + (mo.points == null ? '<span class="why">这套计费没有点数，token 直接折成钱</span>' : '')
    + '</div>';
  html += '<div class="hw-note">'
    + '<span>输入 <b>' + hrN(tot.in || 0) + '</b></span>'
    + '<span>输出 <b>' + hrN(tot.out || 0) + '</b></span>'
    + (t.cache_hit != null ? '<span>缓存命中 <b>' + (t.cache_hit * 100).toFixed(0) + '%</b></span>' : '')
    + '</div>';
  html += rows.length ? hwTbl(rows)
    : '<div class="hr-empty" style="padding:14px 0"><span>这段时间没记到 token —— 这台机器最近没有 AI 会话，'
      + '点「30 天」或「全部」看更早的账</span></div>';
  // Cherry 的实付账：另一套货币（人民币原价），单独一块，不并进上面的积分表
  html += hwCherryBlock(d.cherry);
  // 本机 LM Studio：本地推理，¥0，但 token 是真的（server-log 里抠出来的）
  html += hwLmStudioBlock(d.lmstudio);
  html += '<div class="hw-price">'
    + '<span>单价：' + esc(mo.formula || '未配置') + '</span>'
    + (mo.priced_ratio != null && mo.priced_ratio < 1
      ? '<span class="flag">按已定价的 ' + (mo.priced_ratio * 100).toFixed(0) + '% token 折算'
        + (mo.unpriced && mo.unpriced.length ? '（' + esc(mo.unpriced.join('、')) + ' 没填价格，不假装算成 0 元）' : '')
        + '</span>'
      : (mo.priced_ratio === 1 ? '<span class="flag ok">全部模型都有单价</span>' : ''))
    + (mo.config ? '<span>改价：<code>' + esc(String(mo.config).replace(/^.*\/Documents\//, '~/Documents/'))
      + '</code></span>' : '')
    + '</div>';
  box.innerHTML = html;
}

/* ---- 进程消耗：一条时间轴折线 + 一份排行，维度可切 ----
   2026-11-21：原来只有一屏「此刻谁在吃」的静态榜单 —— 看得见谁最大，看不见
   它是刚窜上来的还是已经啃了一小时。现在六个维度共用同一条时间轴：
     CPU / 内存 / 磁盘写 / 网络 / 耗电（能耗影响）
   数据来自 /api/overview 的 app_series（采样线程 10 秒一笔，服务端降采样到 30 秒
   一点返回）。磁盘读也有（idx 3），但没给按钮：备份/编译/下载时真正要看的是写，
   读写挤一个按钮反而分不清谁在动。
   磁盘写、耗电来自 proc_pid_rusage（活动监视器那套口径），网络来自 nettop；
   取不到的两处会明说「没采到」，不画一条 0 线假装它不耗资源。 */
const HWP_M = [
  { k: 'cpu', label: 'CPU', idx: 0, field: 'cpu',
    f: v => v.toFixed(1) + '%', ax: v => Math.round(v) + '%', liveMin: 0.1, empty: '这一小时 CPU 一直是 0' },
  { k: 'mem', label: '内存', idx: 1, field: 'mem',
    f: hwMem, ax: hwMem, liveMin: 0.5, empty: '没有内存采样' },
  { k: 'dw', label: '磁盘写', idx: 2, field: 'dwrite',
    f: hwBps, ax: v => hwBps(v, 0), liveMin: 256, empty: '这一小时没人往盘上写东西' },
  { k: 'net', label: '网络', idx: 4, field: 'net',
    f: hwBps, ax: v => hwBps(v, 0), liveMin: 256, empty: '这一小时没有网络流量（nettop 每 60 秒采一次）' },
  { k: 'pwr', label: '耗电', idx: 5, field: 'pwr',
    f: v => (v < 10 ? v.toFixed(2) : v.toFixed(1)) + ' W', ax: v => (v < 0.05 ? '0 W' : v.toFixed(1) + ' W'), liveMin: 0.01,
    empty: '这一小时没有可读的能耗采样（别人的进程读不到）' },
  // token 不是硬件指标：没有 10 秒采样，也归不到单个进程（会话日志只记到「哪天
  // 用哪个模型花了多少」）。所以这一档不画折线，换成「每天柱 + 按模型排行」，
  // 回答的是同一句话的另一半：这些电里有多少真的换成了 token。
  { k: 'tok', label: 'Token', idx: -1, field: '', liveMin: 0, tok: true,
    empty: '这段时间没有 token 记录' },
];
const HWP = { metric: 'cpu' };
try {
  const mv = localStorage.getItem('dash_hwpmetric');
  if (mv && HWP_M.some(m => m.k === mv)) HWP.metric = mv;
} catch (e) { }
function hwpDef() { return HWP_M.filter(m => m.k === HWP.metric)[0] || HWP_M[0]; }
function setHwpMetric(k) {
  if (!HWP_M.some(m => m.k === k)) return;
  HWP.metric = k;
  try { localStorage.setItem('dash_hwpmetric', k); } catch (e) { }
  renderHWProc();
}
function hwMaxOf(arr) { return Math.max.apply(null, (arr || []).concat([0])); }
function hwMem(v) {
  const n = Number(v) || 0;
  if (n < 1) return '0';
  if (n >= 1024) return (n / 1024).toFixed(n >= 10240 ? 0 : 1) + ' GB';
  if (n >= 10) return Math.round(n) + ' MB';
  return n.toFixed(1) + ' MB';
}
function hwBps(v, dec) {
  const n = Number(v) || 0;
  const d = dec == null ? 1 : dec;
  if (n >= 1048576) return (n / 1048576).toFixed(d) + ' MB/s';
  if (n >= 1024) return (n / 1024).toFixed(n >= 10240 ? 0 : d) + ' KB/s';
  if (n < 1) return '0';                     // 轴上的 0 别写成「0 B/s」，跟旁边的 KB/s 打架
  return Math.round(n) + ' B/s';
}

/* ---- 机器规格：这张答「它是什么、上面装了什么」---------------------------------
   「这台机器」画的是「现在还撑得住吗」（磁盘 / 内存 / 负载的实时盘面），
   这张画的是静态的身份证：型号、芯片、架构、缓存、性能参数，
   以及 78 个应用 / 27 个命令 / 58 个常驻服务分别是什么。
   三段数据后端各带缓存（规格 15 分钟、软件 5 分钟、服务 1 分钟），
   所以这里不节流，切 tab 直接重画。 */
const MS = { tab: 'hw', src: 'app', q: '', sq: '' };
(function msInit() {
  try {
    const t = localStorage.getItem('dash_mstab');
    if (t === 'hw' || t === 'sw' || t === 'svc') MS.tab = t;
    const s = localStorage.getItem('dash_mssrc');
    if (s === 'app' || s === 'cmd' || s === 'cask') MS.src = s;
  } catch (e) { /* 隐私模式下 localStorage 会抛，退回默认 */ }
})();
const MS_BODY = { hw: 'mspecBody', sw: 'mspecSw', svc: 'mspecSvc' };
function applyMSTab() {
  Object.keys(MS_BODY).forEach(k => {
    const el = $(MS_BODY[k]);
    if (el) el.hidden = k !== MS.tab;
  });
  [].forEach.call(document.querySelectorAll('#mspecTab [data-mstab]'), b => {
    const on = b.dataset.mstab === MS.tab;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}
function setMSTab(k) {
  if (!MS_BODY[k]) return;
  MS.tab = k;
  try { localStorage.setItem('dash_mstab', k); } catch (e) {}
  applyMSTab();
}

function renderMSpec() {
  const box = $('mspecBody');
  if (!box) return;
  const wait = hwWait();
  if (wait) {
    box.innerHTML = wait;
    if ($('mspecSw')) $('mspecSw').innerHTML = '';
    if ($('mspecSvc')) $('mspecSvc').innerHTML = '';
    $('mspecStat').textContent = '—';
    return;
  }
  const d = HR.data || {};
  renderMSHw(d);
  renderMSSw(d);
  renderMSSvc(d);
  applyMSTab();
  const sp = d.spec || {}, ch = sp.chip || {}, me = sp.mem || {};
  $('mspecStat').textContent = [ch.name, me.total_gb ? me.total_gb + ' GB' : '']
    .filter(Boolean).join(' · ') || '—';
}

/* box 可以传：巡检页独立卡用 #mspecBody，「这台机器」折叠栏里传它自己的容器。
   换个容器只是换落点，取数还是 HR.data（同一份 /api/overview，不额外请求）。 */
function renderMSHw(d, box) {
  box = box || $('mspecBody');
  if (!box) return;
  const sp = d.spec || {}, mo = sp.model || {}, ch = sp.chip || {}, cp = sp.cpu || {},
        gp = sp.gpu || {}, me = sp.mem || {}, os = sp.os || {}, dk = sp.disk || {};
  const nm = mo.name || mo.id || '未知机型';
  const chipFull = ch.name || '—';
  // 方块里只放得下「M4」这种；M4 Pro 缩成 M4P，不然 36px 里挤成两行
  const ab = chipFull.replace(/^Apple\s+/i, '')
    .replace(/\s*(Pro|Max|Ultra)\b/gi, (m, x) => x.charAt(0).toUpperCase()) || '—';
  const rows = [];
  const add = (k, v) => {
    if (v != null && v !== '') rows.push('<dt>' + k + '</dt><dd>' + v + '</dd>');
  };
  const i = t => (t ? ' <i>' + esc(t) + '</i>' : '');
  add('芯片', '<b>' + esc(chipFull) + '</b>' + i(mo.soc ? 'SoC ' + mo.soc : '')
    + i(ch.nm ? ch.nm + ' nm' : ''));
  add('架构', esc(ch.arch || '—') + (ch.arch === 'arm64' ? ' <i>Apple Silicon</i>' : ''));
  if (cp.cores) {
    const split = (cp.perf || cp.eff)
      ? '（' + (cp.perf || 0) + ' 性能 + ' + (cp.eff || 0) + ' 能效）' : '';
    add('CPU', cp.cores + ' 核' + esc(split));
  }
  if (gp.cores) add('GPU', gp.cores + ' 核' + i(gp.metal));
  // NPU 核数 sysctl 拿不到，是芯片规格表里的官方标称值，标出来才不算瞎写
  if (ch.npu_cores) add('NPU', ch.npu_cores + ' 核' + i('官方标称'));
  if (me.total_gb) {
    add('内存', '<b>' + me.total_gb + ' GB</b>' + i((me.type || '')
      + (ch.bw_gbs ? ' · ' + ch.bw_gbs + ' GB/s' : '')));
  }
  const cache = [];
  if (cp.l1_kb) cache.push('L1 ' + cp.l1_kb + ' KB');
  if (cp.l2_mb) cache.push('L2 ' + cp.l2_mb + ' MB');
  if (cp.cacheline) cache.push('缓存行 ' + cp.cacheline + ' B');
  if (cp.page_kb) cache.push('页 ' + cp.page_kb + ' KB');
  add('缓存', esc(cache.join(' · ')));
  add('机型', esc(mo.id || '') + i(mo.number) + i(mo.board ? '板 ' + mo.board : ''));
  add('系统', esc((os.name || 'macOS') + ' ' + (os.ver || '')) + i(os.build));
  add('内核', esc('Darwin ' + (os.kernel || '')) + i(mo.fw ? '固件 ' + mo.fw : ''));
  if (dk.total_gb) {
    const left = dk.free_gb != null
      ? '剩 ' + dk.free_gb + ' GB（' + Math.round(dk.free_gb / dk.total_gb * 100) + '%）' : '';
    // 容量走 df（GiB，跟磁盘胶囊同一口径）；SSD 型号走 system_profiler，
    // 它报的 251 GB 是十进制，跟 228 GB 并列会像自相矛盾，所以型号后面不跟容量
    add('磁盘', '<b>' + Math.round(dk.total_gb) + ' GB</b>' + i(left));
    add('SSD', esc(dk.ssd || ''));
  }
  (sp.displays || []).forEach((x, n) => {
    const ui = String(x.ui || '').replace(/\.\d+Hz/, 'Hz')
      .replace(/\s+x\s+/g, '×').replace(/\s+@\s+/, ' @ ');
    add('显示器' + (n ? ' ' + (n + 1) : ''),
      esc(x.name || '') + ' <b>' + esc(String(x.res || '').replace(/\s+x\s+/, '×')) + '</b>'
      + i(ui) + i(x.main ? '主屏' : ''));
  });
  // 一眼知道「装了多少」：三个数都是这一页另外两个 tab 的入口
  const sw = d.installed || {}, un = d.units || {};
  const nApp = (sw.apps || []).length, nCmd = (sw.leaves || []).length;
  const uAll = (un.user || []).length + (un.global || []).length + (un.daemon || []).length;
  const uOn = (un.user || []).filter(x => x.running).length;
  const ov = '<div class="msov">'
    + '<button type="button" data-msjump="app"><b>' + nApp + '</b><span>个应用</span>'
    + '<em>看清单 ›</em></button>'
    + '<button type="button" data-msjump="cmd"><b>' + nCmd + '</b><span>个命令</span>'
    + '<em>brew ›</em></button>'
    + '<button type="button" data-msjump="svc"><b>' + uAll + '</b><span>个常驻服务</span>'
    + '<em>' + uOn + ' 在跑 ›</em></button>'
    + '</div>';
  box.innerHTML = '<div class="mshero"><span class="bx"' + (ab.length > 4 ? ' style="font-size:9px"' : '')
    + '>' + esc(ab) + '</span><div><div class="nm">' + esc(nm) + '</div>'
    + '<div class="sb">' + esc(chipFull + (ch.arch ? ' · ' + ch.arch : '')) + '</div></div></div>'
    + '<dl class="mskv">' + rows.join('') + '</dl>' + ov;
}

function msPacks(sw) {
  return {
    app: (sw.apps || []).map(a => ({ n: a.name, v: a.ver || '', tag: a.user ? '~' : '' })),
    cmd: (sw.leaves || []).map(n => ({ n: n, v: '', tag: '' })),
    cask: (sw.cask || []).map(n => ({ n: n, v: '', tag: '' })),
    all: sw.formula || [],
  };
}

/* 列表单独画：搜索框每敲一个字都只换这一块，输入框本身不重建 ——
   整卡重画会把光标和输入法组字一起打断。 */
function msPaintList() {
  const box = $('msList');
  if (!box) return;
  const packs = msPacks(((HR.data || {}).installed) || {});
  const src = packs[MS.src] ? MS.src : 'app';
  const list = packs[src];
  const q = MS.q.trim().toLowerCase();
  const hit = q ? list.filter(x => x.n.toLowerCase().indexOf(q) >= 0) : list;
  box.innerHTML = hit.length
    ? hit.map(x => '<div class="msrow"><span class="n" title="' + esc(x.n) + '">' + esc(x.n) + '</span>'
        + (x.tag ? '<span class="tag">' + esc(x.tag) + '</span>' : '')
        + (x.v ? '<span class="v">' + esc(x.v) + '</span>' : '') + '</div>').join('')
    : '<div class="msempty">没有匹配「' + esc(MS.q) + '」的</div>';
  const note = $('msNote');
  if (note) {
    const txt = src === 'cmd'
      ? '共 ' + packs.all.length + ' 个 formula，' + packs.cmd.length + ' 个是直接装的，其余 '
        + Math.max(0, packs.all.length - packs.cmd.length) + ' 个是依赖'
      : (src === 'app' ? packs.app.length + ' 个应用 · 标 ~ 的是 ~/Applications 里的用户级'
        : packs.cask.length + ' 个 Homebrew cask 装的图形应用');
    note.innerHTML = '<span>' + esc(txt) + '</span>'
      + (q ? '<span>筛出 ' + hit.length + ' 个</span>' : '');
  }
}

function renderMSSw(d) {
  const box = $('mspecSw');
  if (!box) return;
  const packs = msPacks((d && d.installed) || {});
  const src = packs[MS.src] ? MS.src : 'app';
  const tabs = [['app', '应用', packs.app.length], ['cmd', '命令', packs.cmd.length],
                ['cask', '图形', packs.cask.length]];
  box.innerHTML = '<div class="msq">'
    + tabs.map(t => '<button type="button" class="hw-chip' + (t[0] === src ? ' on' : '')
        + '" data-mssrc="' + t[0] + '" aria-pressed="' + (t[0] === src) + '">'
        + t[1] + '<b>' + t[2] + '</b></button>').join('')
    + '<input type="search" id="msQ" placeholder="搜名字" autocomplete="off" spellcheck="false"'
    + ' value="' + esc(MS.q) + '" aria-label="搜软件名">'
    + '</div><div class="mslist" id="msList"></div>'
    + '<div class="hw-note" id="msNote"></div>';
  msPaintList();
}

function msSvcData() {
  const u = (HR.data || {}).units || {};
  let user = (u.user || []).slice().sort((a, b) =>
    (b.running - a.running) || a.label.localeCompare(b.label));
  let fallback = false;
  if (!user.length) {
    // 非 macOS 没有 launchd 清单：用 machine.services（systemd / Windows 计划任务）
    const sv = (((HR.data || {}).machine || {}).services || {}).items || [];
    if (sv.length) {
      fallback = true;
      user = sv.map(x => ({ label: x.name, short: x.name, running: !!x.running,
        pid: x.pid || 0, prog: x.state || '' }))
        .sort((a, b) => (b.running - a.running) || a.label.localeCompare(b.label));
    }
  }
  return { user: user, glob: u.global || [], daem: u.daemon || [], fallback: fallback,
           on: user.filter(x => x.running).length };
}

function msPaintSvc() {
  const box = $('msSvcList');
  if (!box) return;
  const d = msSvcData();
  const q = MS.sq.trim().toLowerCase();
  const f = list => (q
    ? list.filter(x => String(x.short || x.label).toLowerCase().indexOf(q) >= 0) : list);
  const row = x => '<div class="msrow"><span class="dot' + (x.running ? ' on' : '') + '"></span>'
    + '<span class="n" title="' + esc(x.label) + '">' + esc(x.short || x.label) + '</span>'
    + (x.brew ? '<span class="tag brew">brew</span>' : '')
    + '<span class="v">' + (x.running ? 'pid ' + x.pid : esc(x.prog || '—')) + '</span></div>';
  const grp = (t, list, sub) => '<div class="msgrp"><b>' + t + '</b>'
    + (sub ? ' <span>' + esc(sub) + '</span>' : '') + '<u></u><span>' + list.length + '</span></div>'
    + (list.length ? list.map(row).join('') : '<div class="msempty">空</div>');
  box.innerHTML = d.fallback
    ? grp('常驻服务', f(d.user), d.on + ' 在跑')
    : (grp('用户级 LaunchAgents', f(d.user), d.on + ' 在跑')
      + grp('全局 LaunchAgents', f(d.glob))
      + grp('系统级 LaunchDaemons', f(d.daem), '仅列清单'));
  const note = $('msSvcNote');
  if (note) {
    const n = f(d.user).length + f(d.glob).length + f(d.daem).length;
    note.innerHTML = '<span>' + (q ? '筛出 ' + n + ' 个 · ' : '')
      + (d.fallback ? '绿点＝正在跑' : '系统级要 root 才能问状态 · 绿点＝正在跑') + '</span>';
  }
}

function renderMSSvc(d) {
  const box = $('mspecSvc');
  if (!box) return;
  // 分组和行必须包在一个滚动区里：.hwb 自己是 flex + gap:9px，
  // 直接把 33 行摊进去会每行多出 9px 的空当，一屏只能看十来行
  box.innerHTML = '<div class="msq"><input type="search" id="msSvcQ" placeholder="搜服务名"'
    + ' autocomplete="off" spellcheck="false" value="' + esc(MS.sq) + '" aria-label="搜服务名"></div>'
    + '<div class="mslist" id="msSvcList"></div>'
    + '<div class="hw-note" id="msSvcNote"></div>';
  msPaintSvc();
}

function renderHWProc() {
  const box = $('hwpBody'), chart = $('hwpChart'), tabs = $('hwpTabs'), stat = $('hwpStat');
  if (!box) return;
  const M = hwpDef();
  if (tabs) {
    [].forEach.call(tabs.querySelectorAll('[data-hwpm]'), b => {
      const on = b.getAttribute('data-hwpm') === M.k;
      b.classList.toggle('on', on);
      b.setAttribute('aria-pressed', on ? 'true' : 'false');
    });
  }
  const wait = hwWait();
  if (wait) {
    box.innerHTML = wait;
    if (chart) chart.innerHTML = '';
    if (stat) stat.textContent = '—';
    return;
  }
  const d = HR.data || {}, m = d.machine || {};
  const pool = d.apps || [];
  // 这张图挂在页面视图里是 1200 宽，挂首页半宽只有 590；窄的时候行更高（那是移动端
  // 那套样式），十行会把卡片撑出滚动条，所以窄了少列几行、图也矮一点。
  const cw = (chart && chart.clientWidth ? chart.clientWidth : 0) - 26;
  const narrow = cw <= 700;
  const maxRows = narrow ? 7 : 10;
  if (M.tok) { renderHWProcTok(d, box, chart, stat, narrow); return; }
  if (stat) {
    const tt = (d.tokens || {}).totals || {};
    const tok = (tt.total || 0);
    const mm = m.mem || {};
    // 这里不能再用「按进程相加」：footprint 的共享页会在每个进程里各记一遍，
    // 这台 16GB 的机器能加出 22.9GB。改报整机已用（active + wired + 压缩器）。
    stat.textContent = pool.length + ' 个进程在册 · 已用 '
      + (mm.mem_gb != null ? mm.mem_gb : '—') + ' / '
      + (mm.mem_total_gb != null ? mm.mem_total_gb : '—') + ' GB'
      + (tok ? ' · ' + hwTokN(tok) + ' tok' : '');
  }

  // ---- 时间轴折线：选中维度里最闹的 5 个进程各一条 ----
  const ap = d.app_series || {};
  const at = ap.at || [];
  const series = (ap.apps || []).map(a => ({
    name: a.name, points: (a.v && a.v[M.idx]) || [],
  })).filter(s => s.points.length);
  const live = series.filter(s => hwMaxOf(s.points) >= M.liveMin)
    .sort((a, b) => hwMaxOf(b.points) - hwMaxOf(a.points)).slice(0, 5);
  if (chart) {
    let h = '';
    if (at.length < 5) {
      h = '<div class="hw-chart"><div class="cap"><span>' + M.label + '走势</span></div>'
        + '<div class="hr-empty" style="padding:10px 0"><span>正在攒数据：已采 '
        + at.length + ' 点，满 5 点开始画（每 30 秒一个点）</span></div></div>';
    } else if (!live.length) {
      // 网络是 nettop 采的，服务刚重启时它还没跑够两轮，这时候「没流量」是假的
      const np = d.netproc || {};
      const why = (M.k === 'net' && !np.ok)
        ? '网络采集刚起来，等它跑满两轮（约 1 分钟）才有第一个点'
        : M.empty;
      h = '<div class="hw-chart"><div class="cap"><span>' + M.label + '走势</span></div>'
        + '<div class="hr-empty" style="padding:10px 0"><span>' + why + '</span></div></div>';
    } else {
      const peak = hwMaxOf(live.map(s => hwMaxOf(s.points)));
      // 容器宽减去 .hwb 自己的左右内边距（13+13），卡片被折叠/隐藏时量不出来就退回 640
      h = '<div class="hw-chart"><div class="cap"><span>近一小时的' + M.label + '（前 '
        + live.length + ' 名）</span><span>峰值 ' + M.f(peak) + '</span></div>'
        + hwMultiLine({ at: at, apps: live },
          { fmt: M.ax, liveMin: M.liveMin, h: narrow ? 108 : 132, w: cw > 320 ? cw : 640 })
        + '</div>';
    }
    chart.innerHTML = h;
  }

  // ---- 排行：只列选了维度上有数的，宽卡 10 行、窄卡 7 行（再多就压过上面那张图）----
  const rows = pool.slice()
    .filter(a => (a[M.field] || 0) >= (M.k === 'mem' ? 1 : 0.01))
    .sort((a, b) => (b[M.field] || 0) - (a[M.field] || 0))
    .slice(0, maxRows);
  if (!rows.length) {
    box.innerHTML = '<div class="hr-empty"><span>这会儿没有进程在吃' + M.label + '</span></div>';
    return;
  }
  const base = Math.max.apply(null, rows.map(a => a[M.field] || 0).concat([1]));
  const OWN = { workbuddy: 'WorkBuddy', trae: 'TRAE', pocket: '口袋' };
  // 会话日志里只有「哪个客户端烧了多少 token」，没有 pid —— 所以只把这一笔挂到
  // 客户端自己的主进程行上（WorkBuddy.app → WorkBuddy），helper 行不重复标同一数。
  const TOKM = {};
  (d.clients || []).forEach(c => {
    const n = ((c.tokens || {}).in || 0) + ((c.tokens || {}).out || 0);
    const pn = c.proc && c.proc.name;
    if (n > 0 && pn) TOKM[pn] = (TOKM[pn] || 0) + n;
  });
  box.innerHTML = '<div class="hr-p hwp">' + rows.map(a => {
    const w = Math.max(2, (a[M.field] || 0) / base * 100);
    // 同一个应用开一堆 helper 已经被后端按名字合并了，这里只补「这是谁家的」
    const own = (a.owners || []).map(o => OWN[o]).filter(Boolean)[0];
    return '<div class="row">' + hwProcLogo(a)
      + '<em title="' + esc(a.path || a.name) + '">' + esc(a.name)
      + (own && own.toLowerCase() !== String(a.name).toLowerCase()
        ? '<span class="hw-own">' + esc(own) + '</span>' : '')
      // 合并了几个进程也标出来：活动监视器是一行一个进程，这里一行一个应用，
      // 不写清楚的话「6.5GB」会比活动监视器里最大的那行大，又像错了
      + ((a.pids || 0) > 1 ? '<span class="hw-own">' + a.pids + ' 个进程</span>' : '')
      + (TOKM[a.name] ? '<span class="hw-own tok" title="' + esc(rlTok(d)) + '里这个客户端烧的 token">'
        + hwTokN(TOKM[a.name]) + ' tok</span>' : '') + '</em>'
      + '<span class="bar"><u style="width:' + w.toFixed(1) + '%"></u></span>'
      + '<span class="v">' + M.f(a[M.field] || 0) + '</span></div>';
  }).join('') + '</div>'
    + '<div class="hw-note"><span>按' + M.label + '排 · 按进程名合并 · 条形相对第一名</span>'
    + (M.k === 'mem'
      ? '<span>内存取 phys_footprint（含压缩页）· 单行读数与活动监视器相同</span>'
      : '') + '</div>';
}

/* ---- token 这一档：谁把这些电换成了 token -------------------------------------
   硬件那五档都是「现在」（10 秒一笔），token 是「记账」（按天、按模型），
   两者量纲不同，所以这里不套折线：上面画近几天的柱，下面按模型排行。
   口径写清楚 —— 会话日志里没有 pid，token 归不到单个进程，只能说「哪个模型」。 */
/* ---- 今天内存曲线（2026-11-29）-----------------------------------------
   数据来自巡检插件 /px/inspect/api/proc/day：一天 24 个桶，每小时取**峰值**
   —— 这张卡问的是「有没有冲到 500」，均值会把尖峰抹平。
   三条线量级差二十倍：moshan 与看板是几百 MB，整机是十几 GB，所以整机走右轴，
   否则它一条就把另两条压在轴底下了。 */
const MD = { date: '', data: null, at: 0, loading: false, err: '' };

function mdDate() { return MD.date || TODAY(); }
function mdDays() {
  const days = ((MD.data && MD.data.days) || []).slice();
  const t = TODAY();
  if (days.indexOf(t) < 0) days.unshift(t);
  return days;
}

async function loadMemDay(force) {
  if (MD.loading) return;
  if (!force && MD.at && Date.now() - MD.at < 60000) return;
  MD.loading = true;
  try {
    // 走 /px 反代到 8774：这条线由巡检记，中台挂过也照记，不该被中台的接口挡住
    const d = await api('/px/inspect/api/proc/day?date=' + encodeURIComponent(mdDate()),
      { timeout: 12000 });
    if (d && d.ok === false) throw new Error(d.error || '接口报错');
    MD.data = d; MD.err = '';
  } catch (e) {
    MD.data = null;
    MD.err = '巡检插件（8774）没响应';
  }
  MD.at = Date.now(); MD.loading = false;
  renderMemDay();
}

function mdShift(step) {
  // days 是倒序的（最近在前）：‹ 前一天 = 往后挪一格，› 后一天 = 往前挪一格
  const days = mdDays();
  let i = days.indexOf(mdDate());
  if (i < 0) i = 0;
  const j = i - step;
  if (j < 0 || j >= days.length) return;
  MD.date = days[j] === TODAY() ? '' : days[j];
  loadMemDay(true);
}

function mdSvg(d, W) {
  const H = 178, padL = 34, padR = 44, padT = 10, padB = 18;
  const rows = d.hours || [];
  const cell = i => rows[i] || [];
  const svc = i => {
    const a = cell(i)[1], b = cell(i)[2];
    return (a == null && b == null) ? null : (Number(a) || 0) + (Number(b) || 0);
  };
  const app = i => (cell(i)[3] == null ? null : Number(cell(i)[3]));
  const all = i => (cell(i)[4] == null ? null : Number(cell(i)[4]));
  let any = 0, mbMax = 500, gbMax = 0, hasAll = false;
  for (let i = 0; i < 24; i++) {
    [svc(i), app(i)].forEach(v => {
      if (v == null) return;
      any++;
      if (v > mbMax) mbMax = v;
    });
    const u = all(i);
    if (u != null) {
      hasAll = true;
      if (u / 1024 > gbMax) gbMax = u / 1024;
    }
  }
  if (!any) return '';
  // 顶到 500 以上时给基准线留出上方空间，别让 500 那条贴在画布最顶上
  mbMax = Math.ceil(mbMax * 1.1 / 100) * 100;
  gbMax = Math.max(2, Math.ceil(gbMax * 1.08 * 2) / 2);
  const x = i => padL + i * (W - padL - padR) / 23;
  const y = v => padT + (H - padT - padB) * (1 - Math.min(mbMax, v) / mbMax);
  const yg = v => padT + (H - padT - padB) * (1 - Math.min(gbMax, v) / gbMax);
  let grid = '';
  for (let k = 0; k <= 3; k++) {
    const vy = padT + (H - padT - padB) * k / 3;
    grid += '<line x1="' + padL + '" y1="' + vy.toFixed(1) + '" x2="' + (W - padR) + '" y2="'
      + vy.toFixed(1) + '" stroke="currentColor" stroke-opacity=".09"/>'
      + '<text x="' + (padL - 5) + '" y="' + (vy + 3.4).toFixed(1)
      + '" text-anchor="end" font-size="9" fill="currentColor" fill-opacity=".42">'
      + esc(String(Math.round(mbMax * (1 - k / 3)))) + '</text>'
      // 右轴只在真有整机数据时才写刻度：旧账补不了这一项，硬画一根 0~2 GB 的轴
      // 会让人以为「这天整机只用了 2 GB」
      + (hasAll ? '<text x="' + (W - padR + 5) + '" y="' + (vy + 3.4).toFixed(1)
        + '" font-size="9" fill="currentColor" fill-opacity=".3">'
        + (gbMax * (1 - k / 3)).toFixed(gbMax < 10 ? 1 : 0) + '</text>' : '');
  }
  let xl = '';
  [0, 6, 12, 18, 23].forEach((i, n) => {
    const ax = n === 0 ? 'start' : (n === 4 ? 'end' : 'middle');
    xl += '<text x="' + x(i).toFixed(1) + '" y="' + (H - 4) + '" text-anchor="' + ax
      + '" font-size="9" fill="currentColor" fill-opacity=".42">'
      + (i === 23 ? '23 时' : String(i)) + '</text>';
  });
  // 500 MB 基准线：这张卡存在的理由就是看有没有越过去
  // 注意：SVG 的 stroke/fill 是 presentation attribute，里面写 var() 不解析
  // （会算成 none，线直接消失、圆点变黑）—— 颜色一律走 style。
  const y500 = y(500);
  const base = '<line x1="' + padL + '" y1="' + y500.toFixed(1) + '" x2="' + (W - padR)
    + '" y2="' + y500.toFixed(1) + '" style="stroke:var(--warn)" stroke-opacity=".62"'
    + ' stroke-dasharray="4 3" stroke-width="1"/>'
    + '<text x="' + (padL + 3) + '" y="' + (y500 - 4).toFixed(1)
    + '" font-size="9" style="fill:var(--warn)">500 MB</text>';
  const seg = (get, yOf) => {
    let out = '', pen = false;
    for (let i = 0; i < 24; i++) {
      const v = get(i);
      if (v == null) { pen = false; continue; }
      out += (pen ? 'L' : 'M') + x(i).toFixed(1) + ' ' + yOf(v).toFixed(1);
      pen = true;
    }
    return out;
  };
  const dot = (get, yOf, c) => {
    for (let i = 23; i >= 0; i--) {
      const v = get(i);
      if (v != null) {
        return '<circle cx="' + x(i).toFixed(1) + '" cy="' + yOf(v).toFixed(1)
          + '" r="2.7" style="fill:' + c + ';stroke:var(--card)" stroke-width="1.2"/>';
      }
    }
    return '';
  };
  const line = (get, yOf, c, dash) => {
    const p = seg(get, yOf);
    if (!p) return '';
    return '<path d="' + p + '" fill="none" style="stroke:' + c + '" stroke-width="1.8"'
      + ' stroke-linejoin="round" stroke-linecap="round" opacity=".95"'
      + (dash ? ' stroke-dasharray="4 3"' : '') + '/>'
      + dot(get, yOf, c);
  };
  return '<div class="md-day"><svg viewBox="0 0 ' + W + ' ' + H + '" style="height:' + H
    + 'px" preserveAspectRatio="none" role="img" aria-label="今天每小时内存峰值">'
    + grid + base + xl
    + line(all, yg, 'var(--md-all)', true)
    + line(app, y, 'var(--md-app)')
    + line(svc, y, 'var(--md-svc)')
    + '</svg></div>';
}

function renderMemDay() {
  const chart = $('mdChart'), foot = $('mdFoot'), stat = $('mdStat'), dateBtn = $('mdDate');
  if (!chart) return;
  const d = MD.data;
  const days = mdDays();
  const cur = mdDate();
  const i = days.indexOf(cur);
  if (dateBtn) {
    dateBtn.textContent = cur === TODAY() ? '今天' : cur.slice(5);
    dateBtn.title = cur;
  }
  const nav = $('mdNav');
  if (nav) {
    [].forEach.call(nav.querySelectorAll('[data-mdd]'), b => {
      const st = Number(b.getAttribute('data-mdd'));
      b.disabled = st < 0 ? i >= days.length - 1 : i <= 0;
    });
  }
  if (MD.err) {
    chart.innerHTML = '<div class="hr-empty" style="padding:12px 0"><span>' + esc(MD.err)
      + '</span></div>';
    if (foot) foot.innerHTML = '';
    if (stat) stat.textContent = '—';
    return;
  }
  if (!d) {
    chart.innerHTML = '<div class="hr-empty" style="padding:12px 0"><span>读取中…</span></div>';
    return;
  }
  const rows = d.hours || [];
  const val = (i2, k) => {
    const r = rows[i2] || [];
    const map = { svc: (Number(r[1]) || 0) + (Number(r[2]) || 0), app: r[3], all: r[4] };
    const v = map[k];
    if (k !== 'svc' && (v == null || r.length === 0)) return null;
    if (k === 'svc' && r[1] == null && r[2] == null) return null;
    return Number(v);
  };
  let pSvc = null, pApp = null, pAll = null, lastSvc = null, lastApp = null;
  for (let h = 0; h < 24; h++) {
    const s = val(h, 'svc'), a = val(h, 'app'), u = val(h, 'all');
    if (s != null) { lastSvc = s; if (pSvc == null || s > pSvc) pSvc = s; }
    if (a != null) { lastApp = a; if (pApp == null || a > pApp) pApp = a; }
    if (u != null && (pAll == null || u > pAll)) pAll = u;
  }
  // .hwb 自己有 13px 左右内边距，viewBox 按内容宽给，否则整张图被横向压掉 3%
  const W = Math.max(320, (chart.clientWidth || 930) - 26);
  const svg = mdSvg(d, W);
  const mb = v => (v == null ? '—' : Math.round(v) + ' MB');
  const lg = [
    { c: 'var(--md-svc)', n: 'moshan 服务+外壳', v: mb(pSvc) },
    { c: 'var(--md-app)', n: '看板 WebContent', v: mb(pApp) },
    { c: 'var(--md-all)', n: '整机已用', v: pAll == null ? '—' : (pAll / 1024).toFixed(1) + ' GB' },
  ];
  chart.innerHTML = svg
    ? '<div class="hw-chart">' + svg + '<div class="md-lg">'
      + lg.map(g => '<span><i style="background:' + g.c + '"></i>' + esc(g.n)
        + ' <em>' + esc(g.v) + '</em></span>').join('')
      + '</div></div>'
    : '<div class="hr-empty" style="padding:12px 0"><span>这一天还没有采样。'
      + '曲线由巡检每 5 分钟记一笔，今天 03:00 之后才有</span></div>';
  if (stat) {
    stat.textContent = '峰值 ' + mb(pSvc) + ' / ' + mb(pApp)
      + (lastSvc != null ? ' · 现在 ' + mb(lastSvc) : '');
  }
  if (foot) {
    const legacy = d.src === 'legacy' || d.src === 'mixed';
    const bits = [
      '<span>' + (d.live_n ? '每 5 分钟一笔 · 今天 ' + d.live_n + ' 笔' : '这一天只有旧账') + '</span>',
      '<span>moshan = 服务 + Tauri 外壳的驻留内存（RSS）</span>',
      '<span>看板 = 墨山自己的 WebContent，按 cn.moshan.hub 的缓存目录认亲</span>',
      '<span>整机 = active + wired + 压缩，走右轴</span>',
    ];
    if (legacy) bits.push('<span>旧账（进程.jsonl）只记了 moshan，另外两条从 11-29 03:00 起才有</span>');
    foot.innerHTML = '<div class="hw-note">' + bits.join('') + '</div>';
  }
}

function hwTokN(v) {  const n = Number(v) || 0;
  if (n >= 1e9) return (n / 1e9).toFixed(2) + 'B';
  if (n >= 1e6) return (n / 1e6).toFixed(n >= 1e8 ? 0 : 1) + 'M';
  if (n >= 1e3) return Math.round(n / 1e3) + 'K';
  return String(Math.round(n));
}
/* 进程行上那枚 token 标注的口径说明（跟卡头的范围 chip 同一个词） */
function rlTok(d) { return ((d && d.range && d.range.label) || '近 7 天') + '累计'; }
function renderHWProcTok(d, box, chart, stat, narrow) {
  const t = d.tokens || {}, tot = t.totals || {};
  const total = (tot.in || 0) + (tot.out || 0);
  const lim = { today: 1, '7d': 7, '30d': 30 }[HR.range] || 0;
  const days = t.by_day || [];
  const dd = lim ? days.slice(-lim) : days;
  const rl = (d.range && d.range.label) || '近 7 天';
  if (stat) {
    stat.textContent = hwTokN(total) + ' tok · 缓存命中 '
      + (t.cache_hit != null ? (t.cache_hit * 100).toFixed(1).replace(/\.0$/, '') + '%' : '—')
      + ' · ' + (tot.calls || 0) + ' 轮';
  }
  if (chart) {
    chart.innerHTML = dd.length >= 2
      ? '<div class="hw-chart"><div class="cap"><span>每天烧了多少 token（实心=输出，浅色=输入）</span>'
        + '<span>' + esc(String(dd[0].d || '').slice(5)) + ' 起</span></div>'
        + '<div class="box">' + hwBarSvg(dd, { h: narrow ? 108 : 152 }) + '</div></div>'
      : '<div class="hw-chart"><div class="cap"><span>Token 走势</span></div>'
        + '<div class="hr-empty" style="padding:10px 0"><span>还没有两天的 token 记录，攒够两天才有柱</span></div></div>';
  }
  const rows = (t.by_model || []).slice()
    .filter(r => (r.total || 0) > 0)
    .sort((a, b) => (b.total || 0) - (a.total || 0))
    .slice(0, narrow ? 7 : 9);
  if (!rows.length) {
    box.innerHTML = '<div class="hr-empty"><span>' + esc(rl) + '没有 token 记录</span></div>';
    return;
  }
  const base = Math.max.apply(null, rows.map(r => r.total || 0).concat([1]));
  box.innerHTML = '<div class="hr-p hwp">' + rows.map(r => {
    const w = Math.max(2, (r.total || 0) / base * 100);
    const tip = r.model + ' · 输入 ' + hwTokN(r.in) + ' / 输出 ' + hwTokN(r.out)
      + ' / 缓存命中 ' + hwTokN(r.cached) + ' / ' + (r.n || 0) + ' 轮';
    return '<div class="row">' + idBadge({ name: r.model, kind: 'ai' }, 'xs')
      + '<em title="' + esc(tip) + '">' + esc(r.model)
      + '<span class="hw-own">' + (r.n || 0) + ' 轮</span></em>'
      + '<span class="bar"><u style="width:' + w.toFixed(1) + '%"></u></span>'
      + '<span class="v">' + hwTokN(r.total) + '</span></div>';
  }).join('') + '</div>'
    + '<div class="hw-toksum">'
    + '<div><b>' + hwTokN(tot.in) + '</b><span>输入</span></div>'
    + '<div><b>' + hwTokN(tot.out) + '</b><span>输出</span></div>'
    + '<div><b>' + hwTokN(tot.cached) + '</b><span>缓存命中</span></div>'
    + '<div><b>' + (t.cache_hit != null
      ? (t.cache_hit * 100).toFixed(1).replace(/\.0$/, '') + '%' : '—')
    + '</b><span>命中率</span></div>'
    + '</div>'
    + '<div class="hw-note"><span>按模型排 · 条形相对第一名 · ' + esc(rl) + '</span>'
    + '<span>会话日志只记到模型，归不到单个进程</span></div>';
}

/* ---- 用量走势：每天 token 柱 / 近两小时 CPU / 机器走势，三块各自画 ---- */
function hwLineSvg(series, opt) {
  // series: [[label, value], ...]。一条折线 + 淡淡的地基，只表达形状不标刻度。
  // opt.extra = [{ vals:[...], color }] 时几条线共用同一个坐标系（磁盘 / 内存对比）：
  // 分两张小图各归一化的话，两条线的形状会各自拉伸，看着像同一条。
  opt = opt || {};
  const clean = arr => (arr || []).filter(x => x && x[1] != null).map(x => Number(x[1]));
  const main = clean(series);
  const extras = (opt.extra || []).map(e => ({ vals: clean(e.vals), color: e.color || 'var(--ok)' }));
  const all = main.concat(...extras.map(e => e.vals));
  if (main.length < 3 && !extras.some(e => e.vals.length >= 3)) return '';
  const w = opt.w || 640, h = opt.h || 60;
  // 磁盘 / 内存都是百分比，锚在上限 100 上才有可比性；按峰值归一化的话
  // 两条线都贴着卡顶，看着像两条直线。
  const max = opt.fixedMax || Math.max.apply(null, all.concat([opt.min || 1]));
  const path = vals => {
    const step = w / Math.max(1, vals.length - 1);
    let d = '';
    vals.forEach((v, i) => {
      d += (i ? ' L' : 'M') + (i * step).toFixed(1) + ' ' + (h - 2 - (v / max) * (h - 6)).toFixed(1);
    });
    return d;
  };
  const c0 = opt.color || 'var(--pri)';
  let body = '';
  if (main.length >= 3) {
    const d = path(main);
    body += '<path d="' + d + ' L' + w + ' ' + h + ' L0 ' + h + ' Z" fill="' + c0 + '" opacity=".1"/>'
      + '<path d="' + d + '" fill="none" stroke="' + c0 + '" stroke-width="1.6" '
      + 'stroke-linejoin="round" vector-effect="non-scaling-stroke"/>';
  }
  extras.forEach(e => {
    if (e.vals.length < 3) return;
    body += '<path d="' + path(e.vals) + '" fill="none" stroke="' + e.color + '" stroke-width="1.5" '
      + 'stroke-linejoin="round" vector-effect="non-scaling-stroke" opacity=".9"/>';
  });
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none" style="height:' + h
    + 'px" aria-hidden="true">' + body + '</svg>';
}
function hwBarSvg(rows, opt) {
  const w = 640, h = (opt && opt.h) || 96, padB = 15, padT = 8;
  const max = Math.max.apply(null, rows.map(r => (r.in || 0) + (r.out || 0)).concat([1]));
  const step = w / Math.max(1, rows.length);
  const bw = Math.min(46, step * 0.5);
  let bars = '';
  rows.forEach((r, i) => {
    const x = step * i + (step - bw) / 2, tot = (r.in || 0) + (r.out || 0);
    const hIn = (h - padT - padB) * ((r.in || 0) / max), hOut = (h - padT - padB) * ((r.out || 0) / max);
    const yIn = h - padB - hIn;
    bars += '<rect x="' + x.toFixed(1) + '" y="' + (yIn - hOut).toFixed(1) + '" width="' + bw.toFixed(1)
      + '" height="' + Math.max(0, hOut).toFixed(1) + '" rx="2" fill="var(--pri)"/>'
      + '<rect x="' + x.toFixed(1) + '" y="' + yIn.toFixed(1) + '" width="' + bw.toFixed(1)
      + '" height="' + Math.max(0, hIn).toFixed(1) + '" rx="2" fill="var(--pri)" fill-opacity=".32"/>';
    if (rows.length <= 10) {
      bars += '<text x="' + (x + bw / 2).toFixed(1) + '" y="' + (Math.max(6, yIn - hOut - 4)).toFixed(1)
        + '" text-anchor="middle" font-size="8" fill="currentColor" fill-opacity=".55">' + hrN(tot) + '</text>';
    }
    bars += '<text x="' + (x + bw / 2).toFixed(1) + '" y="' + (h - 4) + '" text-anchor="middle" '
      + 'font-size="8" fill="currentColor" fill-opacity=".45">' + esc(String(r.d || '').slice(5)) + '</text>';
  });
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" style="height:' + h + 'px" role="img">' + bars + '</svg>';
}
function renderHWChart() {
  const box = $('hwcBody');
  if (!box) return;
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; $('hwcStat').textContent = '—'; return; }
  const d = HR.data, t = d.tokens || {};
  // 天数跟着卡头那排 chip 走，别写死 7 —— 否则点了「30 天」图上还是 7 根柱子
  const lim = { today: 1, '7d': 7, '30d': 30 }[HR.range] || 0;
  const allDays = t.by_day || [];
  const rows = lim ? allDays.slice(-lim) : allDays;
  // 磁盘 / 内存那两条曲线 2026-11-21 搬去「这台机器」（巡检页），CPU 多折线搬去
  // 「进程消耗」—— 这张卡只算 token 的账，不再画别人的图。
  $('hwcStat').textContent = rows.length + ' 天有 token 记录';
  let html = '';
  if (rows.length) {
    html += '<div class="hw-chart"><div class="cap"><span>每天烧了多少 token（实心=输出，浅色=输入）</span>'
      + '<span>' + esc(rows[0].d) + ' 起</span></div><div class="box">' + hwBarSvg(rows) + '</div></div>';
    html += '<div class="hw-chart"><div class="cap"><span>按天明细</span><span>最近的在最上面</span></div>'
      + hwDayTbl(rows) + '</div>';
  }
  // 近两小时 CPU 多折线 2026-11-21 搬去「进程消耗」了：那张卡本来就是答
  // 「谁在吃」的，这张卡只管 token 的账。同一份折线画两处，看的人得同时信两个地方。
  box.innerHTML = html || '<div class="hr-empty"><span>还没有采样数据</span></div>';
}

/* ---- 提示词（2026-11-25）：说了多少字 / 平均每条多长 / 多少天在说话 ----
   数据是 /api/overview 的 prompts 段，服务端由 workstat.view() 派生 ——
   跟 /hostwork「提示词」那一页同一份聚合，不在这儿另算。
   用户要求「输入的字单独一张卡」，所以不并进「花费与用量」。

   两个口径（2026-11-25 18:0x 用户问「数的是汉字还是 token」）：
     · 字   = 原文的**字符数**：一个汉字 / 一个字母 / 一个标点各算 1（不是字节）
     · token = 同一段原文按 DeepSeek 官方换算率折的**估数**（中文 0.6 / 其他 0.3），
       逐字数中文字符再折，服务端在扫描时算好（workstat._ptok），这儿只负责切换。
       注意它跟「每条 token」那张卡不是一回事 —— 那张是 usage 里的实测 inputTokens，
       一条几百万（含缓存重发与几十轮工具调用），答的是「一问烧多少」，不是「这句话多长」。 */
const PRM = { unit: '字' };
try { if (localStorage.getItem('dash_prmunit') === 'tok') PRM.unit = 'tok'; } catch (e) { }
function paintPrmUnit() {
  const box = $('prmUnit');
  if (!box) return;
  [].forEach.call(box.querySelectorAll('[data-prmu]'), x => {
    const on = x.getAttribute('data-prmu') === PRM.unit;
    x.classList.toggle('on', on);
    x.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}
function setPrmUnit(u) {
  PRM.unit = u === 'tok' ? 'tok' : '字';
  try { localStorage.setItem('dash_prmunit', PRM.unit); } catch (e) { }
  paintPrmUnit();
  renderHWPrm();          // 数据同一份，只重画这张卡，不重新拉接口
}
/* 挂 document 上：卡片会被页面视图搬来搬去，绑在卡里的监听会丢 */
document.addEventListener('click', e => {
  const b = e.target && e.target.closest ? e.target.closest('[data-prmu]') : null;
  if (!b) return;
  setPrmUnit(b.getAttribute('data-prmu'));
});
/* 一条提示词摊到多少「单位」：字口径取 c，token 口径取 t（服务端折好的） */
function prmVals(rows, tokMode) {
  return rows.map(r => (r.n ? (tokMode ? (r.t || 0) : (r.c || 0)) / r.n : 0));
}
function hwPrmSvg(vals) {
  const w = 600, h = 132, padB = 8;
  const max = Math.max.apply(null, vals.concat([1]));
  const bw = w / Math.max(1, vals.length);
  const iw = Math.max(1.4, bw - 2);
  let out = '';
  vals.forEach((v, i) => {
    const bh = (h - padB) * Math.min(1, v / max);
    const x = i * bw + (bw - iw) / 2;
    out += '<rect x="' + x.toFixed(1) + '" y="' + (h - padB - bh).toFixed(1)
      + '" width="' + iw.toFixed(1) + '" height="' + Math.max(0.8, bh).toFixed(1)
      + '" rx="1.2" style="fill:var(--pri);fill-opacity:' + (v ? '.7' : '.13') + '"/>';
  });
  // 字不放 SVG 里：这张图横向拉伸，字会被拉扁（横轴标签用 HTML 摆）
  return '<svg viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none" '
    + 'style="height:' + h + 'px;width:100%" role="img" aria-label="每天平均每条多少">'
    + out + '</svg>';
}
function renderHWPrm() {
  const box = $('hwprmBody');
  if (!box) return;
  paintPrmUnit();
  const wait = hwWait();
  if (wait) { box.innerHTML = wait; $('hwprmStat').textContent = '—'; return; }
  const pr = (HR.data || {}).prompts;
  if (!pr || !pr.ok) {
    const why = (pr && pr.why) || '统计层没接上（workstat 模块）';
    $('hwprmStat').textContent = '—';
    box.innerHTML = '<div class="hr-empty"><span>' + esc(why) + '</span></div>';
    return;
  }
  $('hwprmStat').textContent = hrN(pr.n) + ' 条 · '
    + pr.active_days + '/' + pr.days + ' 天';
  const rows = (pr.by_day || []).slice();
  const tokMode = PRM.unit === 'tok';
  const unit = tokMode ? 'token' : '字';
  const per = tokMode ? (Number(pr.per_tok) || 0) : (Number(pr.per) || 0);
  const big = tokMode ? (Number(pr.ptok) || 0) : (Number(pr.chars) || 0);
  const num = v => tokMode ? hwTokN(Math.round(v)) : hrN(Math.round(v));
  // token 那边常常是几十上百，留一位小数反而好读（96.4）；上千就走 K/M
  const perTxt = tokMode ? (per >= 1000 ? hwTokN(per) : String(per)) : String(per);
  // 汉字后面不加空格（「15.1万字」），token 是拉丁字得留一格（「63K token」）
  const gap = tokMode ? ' ' : '';
  let html = '<div class="hw-prm">'
    + '<div><b>' + esc(perTxt) + '<em>' + unit + '/条</em></b>'
    + '<i>' + (tokMode ? '按原文折算 · 中文 0.6/字' : '平均每条提示词') + '</i></div>'
    + '<div><b>' + hrN(pr.n) + '<em>条</em></b>'
    + '<i>' + esc(pr.days + ' 天共 ' + num(big) + gap + unit) + '</i></div>'
    + '<div><b>' + pr.active_days + '<em>/' + pr.days + ' 天</em></b>'
    + '<i>活跃 · 那天平均 ' + esc(String(pr.per_active || 0)) + ' 条</i></div>'
    + '</div>';
  if (rows.length) {
    const vals = prmVals(rows, tokMode);
    const peak = vals.reduce((a, v) => Math.max(a, v), 0);
    html += '<div class="hw-chart"><div class="cap">'
      + '<span>每天平均每条多少' + gap + unit + '</span>'
      + '<span>峰值 ' + esc(num(peak)) + ' ' + unit + '</span></div>'
      + '<div class="box">' + hwPrmSvg(vals) + '</div>'
      + '<div class="hw-prm-x"><span>' + esc(String((rows[0] || {}).d || '').slice(5)) + '</span>'
      + '<span>' + (tokMode ? '折算值 · 非实测' : '原文长度')
      + '</span>'
      + '<span>' + esc(String((rows[rows.length - 1] || {}).d || '').slice(5)) + '</span></div>'
      + '</div>';
  }
  box.innerHTML = html;
}

