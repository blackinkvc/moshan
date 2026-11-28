/* ============================================================
   插件（2026-11-19 统一叫法）
   顶栏一排按钮：口袋/看图/阅读/影音/巡检 是内置的（知道端口和双击脚本，
   没开就先让服务端拉起），右边是粘贴进来的外部应用（App / 网址）。
   自定义入口存 <数据根>/_工作台/launchers.json，卡片开关也在那份里。
   ============================================================ */
const APPS = { builtin: [], custom: [] };

const GLYPH = {
  pocket: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h16v9a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/><path d="M4 8l2.2-3.4A1.5 1.5 0 0 1 7.4 4h9.2a1.5 1.5 0 0 1 1.2.6L20 8"/><path d="M9.5 12h5"/></svg>',
  gallery: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4.5" width="18" height="15" rx="2.2"/><circle cx="8.6" cy="9.6" r="1.5"/><path d="M20 16.5l-4.6-4.6L6.3 19.5"/></svg>',
  reader: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 5.5A2.5 2.5 0 0 1 6.5 3H20v16H6.5A2.5 2.5 0 0 0 4 21.5z"/><path d="M4 18.5A2.5 2.5 0 0 1 6.5 16H20"/></svg>',
  media: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 5v14M17 5v14M3 10h4M17 10h4M3 14h4M17 14h4"/></svg>',
  inspect: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l7 3v5.5c0 4.3-2.9 7.6-7 9.5-4.1-1.9-7-5.2-7-9.5V6z"/><path d="M9 12l2 2 4-4"/></svg>',
  follow: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 19a1 1 0 0 1 0-2 1 1 0 0 1 0 2z" fill="currentColor"/><path d="M5 11a8 8 0 0 1 8 8"/><path d="M5 5a14 14 0 0 1 14 14"/></svg>',
  /* 界面评审：放大镜里一枚勾 —— 「检查一遍、勾掉一条」。跟巡检的盾牌、关注的电波分开 */
  review: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="10.4" cy="10.4" r="6.4"/><path d="M15.2 15.2L21 21"/><path d="M7.8 10.5l1.9 1.9 3.3-3.7"/></svg>',
  /* 本机工作：一条心跳折线。跟巡检那个盾牌分开，一眼知道是「看资源」的 */
  hostwork: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 13h3.5l2.2-6.2 3.2 12 2.4-6h2.2"/><path d="M19.5 13H21"/></svg>',
  /* Token 价格追踪：一枚 ¥ 竖线。跟记账的小票分开，一眼知道是「看单价」的 */
  llmcost: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 4l4 6 4-6"/><path d="M12 10v10"/><path d="M8.2 13h7.6M8.2 16.6h7.6"/></svg>',
  /* 记账：小票。锯齿底边比钱袋更好认，也跟别的方框图标不撞脸 */
  ledger: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 3.5h14v17l-2.3-1.6-2.3 1.6-2.4-1.6-2.3 1.6L7.3 19 5 20.5z"/><path d="M9 8h6M9 12h4"/></svg>',
  /* 工作流水：三条流水线 + 一个结点 —— 跟「本机工作」的折线区分开 */
  flow: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h10M4 12h16M4 17h7"/><circle cx="17.5" cy="7" r="2"/><circle cx="14.5" cy="17" r="2"/></svg>',
  /* 智能设备：方框一枚电源键 —— 一眼知道是「开关东西」的，不跟屏幕/盾牌撞脸 */
  devices: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3.6" y="3.6" width="16.8" height="16.8" rx="4"/><path d="M12 7.3v4.2"/><path d="M9.2 10.3a3.9 3.9 0 1 0 5.6 0"/></svg>',
  /* 游戏记录：一只手柄（十字键 + 两粒按键） —— 跟「智能设备」的方框电源键区分开 */
  games: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M7.5 7.5h9a5 5 0 0 1 4.9 4 5 5 0 0 1-.4 3.3l-1 2a2.2 2.2 0 0 1-3.6.6l-1.7-1.9h-5.4l-1.7 1.9a2.2 2.2 0 0 1-3.6-.6l-1-2A5 5 0 0 1 2.6 11.5a5 5 0 0 1 4.9-4z"/><path d="M8.2 10.6v3.2M6.6 12.2h3.2"/><circle cx="15.6" cy="11.4" r=".9" fill="currentColor"/><circle cx="17.6" cy="13" r=".9" fill="currentColor"/></svg>',
  url: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.4 2.3 3.6 5.2 3.6 8.5S14.4 18.2 12 20.5c-2.4-2.3-3.6-5.2-3.6-8.5S9.6 5.8 12 3.5z"/></svg>',
  /* GitHub 仓库：一条分支（两个提交点 + 一个分叉） —— 比猫头小图标好认，
     也跟「插件」那块拼图区分开 */
  github: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="7" cy="5.5" r="2.2"/><circle cx="7" cy="18.5" r="2.2"/><circle cx="17" cy="7" r="2.2"/><path d="M7 7.7v8.6"/><path d="M17 9.2c0 3.6-2.6 5.4-5.4 6.6"/></svg>',
  /* 通用插件图标：一块拼图。用户自己加的插件没指定图标时用它，
     别落到口袋那个收纳盒上（会让人以为「这个插件是口袋的一部分」）。 */
  plugin: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4.5 4.5h5.6v2.9a2 2 0 1 0 3.4 0V4.5h5.6v5.6h-2.9a2 2 0 1 0 0 3.4h2.9v5.6h-5.6v-2.9a2 2 0 1 0-3.4 0v2.9H4.5z"/></svg>',
  /* 股权投资分析：三根 K 线（实体 + 上下影线）。占位插件先用它，
     做好了换成真图标也不影响别的。 */
  equity: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M7 4.5v3M7 17v2.5"/><rect x="5" y="7.5" width="4" height="9.5" rx="1"/><path d="M13 3.5v4M13 17.5v3"/><rect x="11" y="7.5" width="4" height="10" rx="1"/><path d="M19 6v3M19 16v2.5"/><rect x="17" y="9" width="4" height="7" rx="1"/></svg>',
  /* 每日简报：一叠纸 + 折角。跟「报告」那种表格分开 —— 这是「早上读的一页」 */
  brief: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M13.5 3.5H6.5A1.5 1.5 0 0 0 5 5v14a1.5 1.5 0 0 0 1.5 1.5h11A1.5 1.5 0 0 0 19 19V9z"/><path d="M13.5 3.5V9H19"/><path d="M8.5 13h7M8.5 16.5h4.5"/></svg>',
  /* 第三方插件：一个盒子 + 向下的箭头 —— 「从外面取进来一个东西」。
     不用 github 那个分支图标：它表示「代码仓库」，第三方插件里大半不是代码库 */
  ext: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v9"/><path d="M8.6 9.6L12 13l3.4-3.4"/><path d="M5 15v3a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-3"/></svg>',
  plus: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>'
};

/* 插件图标名（弹窗里的下拉用这个顺序）。带中文备注，加插件时好挑。 */
const GLYPH_LABEL = {
  plugin: '插件（通用）', pocket: '收纳盒', gallery: '图片', reader: '书本', media: '胶片',
  inspect: '盾牌', hostwork: '折线', llmcost: '价格', ledger: '小票', devices: '开关',
  follow: '信号', url: '地球', github: '仓库（分支）', equity: 'K 线', games: '手柄',
  brief: '简报', ext: '外部程序'
};

function appTile(a) {
  if (a.icon) {
    return '<span class="ai"><img src="/api/apps/icon?id=' + encodeURIComponent(a.id)
      + '&k=' + encodeURIComponent(TOKEN) + '" alt="" loading="lazy"></span>';
  }
  if (a.kind === 'builtin' || a.kind === 'page') return '<span class="ai">' + (GLYPH[a.glyph] || GLYPH.plugin) + '</span>';
  if (a.kind === 'url') return '<span class="ai">' + GLYPH.url + '</span>';
  return '<span class="ai">' + esc((a.name || '?').slice(0, 1).toUpperCase()) + '</span>';
}

/* 插件条的顺序 / 收起状态：跟卡片一样存在这台浏览器（dash_layout），不进服务端 ——
   手机和电脑想要的顺序未必一样，这是浏览器的偏好。 */
let APP_LAYOUT = { order: [], hidden: [] };
let APP_LAYOUT_READY = false;
function appLayoutState() {
  const L = readJSON(LS_LAYOUT, null) || {};
  const a = (L && L.appbar) || {};
  return {
    order: Array.isArray(a.order) ? a.order.map(String) : [],
    hidden: Array.isArray(a.hidden) ? a.hidden.map(String) : []
  };
}
function appEntry(id) {
  const bi = APPS.builtin.find(x => x.id === id);
  if (bi) return { a: bi, bi: true };
  const cu = APPS.custom.find(x => x.id === id);
  return cu ? { a: cu, bi: false } : null;
}
/* 现有插件的显示顺序：存过的在前，服务端后来才加的（新内置 / 新插件）按原生次序补后面 */
function appSeq() {
  const all = APPS.builtin.map(a => a.id).concat(APPS.custom.map(a => a.id));
  const out = [];
  APP_LAYOUT.order.forEach(id => { if (all.indexOf(id) >= 0 && out.indexOf(id) < 0) out.push(id); });
  all.forEach(id => { if (out.indexOf(id) < 0) out.push(id); });
  return out;
}

function renderAppBar() {
  const bar = $('appBar');
  if (!bar) return;
  const st = appLayoutState();
  APP_LAYOUT = st;
  APP_LAYOUT.order = appSeq();          // 顺带把已消失的 id（删掉的自定义入口）冲掉
  APP_LAYOUT_READY = true;
  const cell = (a, bi) => '<button type="button" class="app-b" data-app="' + esc(a.id)
    + '" data-page="' + esc(a.kind === 'page' ? (a.page || '') : (PAGE_OF[a.id] || '')) + '"'
    + ' data-bi="' + (bi ? 1 : 0) + '" data-up="' + ((bi ? a.up : a.alive) ? 1 : 0) + '"'
    + (a.soon ? ' data-soon="1"' : '')
    + ' title="' + esc(a.soon ? (a.name + ' · 占位，还没做')
      : (bi ? (a.name + ' · ' + (a.up ? '在线' : '没在线，点一下先启动')) : (a.hint || a.name))) + '">'
    + appTile(a) + esc(a.name) + '<i class="st"></i></button>';
  const wrap = (id) => {
    const e = appEntry(id);
    if (!e) return '';
    return '<span class="app-wrap" data-id="' + esc(id) + '" draggable="true">'
      + cell(e.a, e.bi)
      + '<span class="app-tools">'
      + '<button type="button" data-amv="-1" title="往左挪" aria-label="往左挪">‹</button>'
      + '<button type="button" data-amv="1" title="往右挪" aria-label="往右挪">›</button>'
      + '<button type="button" data-amv="h" title="从这条里收起来" aria-label="收起来">×</button>'
      + '</span></span>';
  };
  // 顶上那排留几颗（2026-11-27）：左侧列表开着就只留前 APP_BAR_KEEP 颗，其余全在左边。
  // 收起列表、或在编辑态时恢复整排 —— 编辑态必须看见全部，‹ › 才能把某个挪进前三；
  // 挪进前三再退出编辑，它就留在条上了。
  const vis = appSeq().filter(id => APP_LAYOUT.hidden.indexOf(id) < 0);
  setHTML(bar, vis.slice(0, sideDocked() ? APP_BAR_KEEP : vis.length).map(wrap).join('')
    + '<button type="button" class="app-b add" id="btnAddApp" title="加一个插件：填名字和端口，或粘一个应用/网址">'
    + GLYPH.plus + '插件</button>');
  paintHiddenN();
  renderSide();                                   // 竖列跟这条同源，一起重绘
  // 只剩三颗时不会有溢出，就别再挂那个「更多」——挂上去也永远是 0，白占一颗位置
  if (!sideDocked()) appFit();
  sideDockLast = sideDocked();                    // 记下当前形态，resize 里只在跨过断点时才重排
  if ($('appModal') && !$('appModal').hidden) {   // 弹窗开着就跟着一起重排
    renderAppPick();
    renderPluginList();
  }
}

