/* ================= 系统地图（巡检的子卡，2026-11-20 十四改） =================
   设计稿在 _图/流程总图.html —— 那里留着当参照（同样的 token、同样的画法）。
   搬进来之后**这里才是真身**，改图改这一份。

   口径：骨架写死，实况只进两格。
   · 骨架 —— 八条业务线「谁进来 → 在哪落盘 → 用哪个端口」是语义，后端扫不出来，
     所以照旧写在 SMAP.lines 里，跟设计稿一致。
   · 实况 —— S.services 的在线数 / 探活个数、APPS.custom 的插件个数与在跑数。
     加一个插件、掉一个服务，这张图当轮就变；不用改代码，也不用重启。
     这一条是当初提「图要随插件代码实时更新」时真正要落地的那部分。
   · 只在 ?v=ops 出现（data-hostonly="ops"），首页不占位置、不进存档。 */
const SMAP = {
  cols: [230, 405, 580, 755, 930, 1105], row0: 104, dy: 78,
  phases: ['入口', '接入', '内核', '落盘', '工具', '状态'],
  legendNote: '骨架写死（业务语义），实况实时：插件多一个，「插件扩展」终点就变；服务掉一个，「系统自愈」跟着变。',
  lines: [
    {id:'pic', name:'图文收藏', color:'var(--c-pic)', card:'看图', cardSub:'04-存图 · 8771', tag:'GALLERY',
     stops:[['微信 · 公众号链接','粘贴即入库'],['pocket-intake','入站 0 次模型调用'],
            ['抓取器 gallery','图集 / 视频 / GIF'],['04-存图','_索引 · _收藏'],
            ['8771 看图','关页 6s 自退'],['书签 · 作者','状态文件在库根']]},
    {id:'file', name:'文件传输', color:'var(--c-file)', card:'传输', cardSub:'14-传输 · 双向', tag:'TRANSFER',
     stops:[['手机 · 相册/文件','发起一次发送'],['gateway 18789','OpenClaw 插件收口'],
            ['/api/transfer','15s 长轮询'],['14-传输 · 消息','jsonl 只追加'],
            ['落盘 <id>_原名','删是墓碑'],['回执 · 已读','气泡状态']]},
    {id:'read', name:'长文与影音', color:'var(--c-read)', card:'阅读 · 媒体', cardSub:'08-阅读 · 02-媒体', tag:'READ / MEDIA',
     stops:[['链接 · 文档 · 文件','拖进来或存进来'],['文本抽取','textfmt · OCR'],
            ['08-阅读 · 02-媒体','长文 / 影视'],['8772 阅读 · 8773','双工具 · 关页退'],
            ['标注 · 观看进度','1–10 分制'],['_已读 · 我的观看','整份覆盖写']]},
    /* 「关注情报」这条已退役（2026-12-02）：抓取不再跑、服务不再常驻，地图上
       还画着「常驻，一直开 / 巡检兜底 / 每日更新」，跟现状正好相反，索性撤掉。
       数据仍在 11-关注追踪/，要接回来把下面这段加回去：
       {id:'follow', name:'关注情报', color:'var(--c-follow)', card:'关注 · 新闻',
        cardSub:'11-关注追踪 · 8780', tag:'FOLLOW',
        stops:[['微博 · B站','小红书 · 抖音'],['8780 关注追踪','常驻，一直开'],
               ['follow_scrape','只走公开主页'],['11-关注追踪','_书签 · 摘要'],
               ['4B 摘要','只陈述，不评价'],['每日更新','巡检兜底']]}, */
    {id:'dev', name:'智能设备', color:'var(--c-dev)', card:'设备', cardSub:'13-设备 · 8778', tag:'DEVICES',
     stops:[['顶栏插件','自己的 8778 进程'],['台账 · 开关','manual / pocket / miio / http'],
            ['扫码接米家','micloud 换 token'],['13-设备 · 设备','设备.json'],
            ['在线 · 离线','无 token 只读'],['关页即退','页面关掉就退']]},
    {id:'ops', name:'系统自愈', color:'var(--c-ops)', card:'巡检', cardSub:'_巡检 · ?v=ops', tag:'OPS',
     stops:[['60s 心跳','heartbeat 一轮'],['syscheck','探活全部服务'],
            ['拉起 · 重启','没开不算掉线'],['_巡检 · 修复记录','jsonl 追加'],
            ['报告','最近留 30 份'],['判定唯一处','importlib 复用']]},
    {id:'host', name:'Agent 监控', color:'var(--c-host)', card:'Agent 监控', cardSub:'?v=host · 无端口', tag:'HOST',
     stops:[['会话流水','workbuddy/*.jsonl'],['hostwork 采样','三线程，并进口袋'],
            ['libproc','免 ps 取进程'],['/api/overview','25s 缓存'],
            ['六卡','机器 · 人 · Token'],['任务甘特','span 跨天']]},
    {id:'plug', name:'插件扩展', color:'var(--c-plug)', card:'外部插件', cardSub:'plugins.json', tag:'PLUGINS',
     stops:[['plugins.json','写一条就够'],['_all_specs','唯一合并点'],
            ['顶栏药丸','自动出现'],['可关端口','8771–8777'],
            ['外部插件卡','?v=more#apps'],['这张图','终点跟着变']]},
  ],
};

/* 打开即直达 —— 三条内容道 + 一条「面板型」灰道（2026-11-20 补齐）。
   原来只有看图 / 阅读两条，且标着「设计稿 · 未落地」；现在三条都真接了：
   看图 gallery.py（游标文件）、阅读 reader.py（借 _已读）、影音 media.py（?id= + 游标）。
   面板型那几家打开就是全貌，没有「最新一条」这回事，所以不给它们画游标。 */
const SMAP_OPEN = {
  sub:'没带参数时只判一次：最新那条 / 上次那部没变，就停在列表',
  pill:'3 条已落地', ports:'8771 · 8772 · 8773',
  lanes:[
    {color:'var(--c-pic)', name:'看图', svcPort:8771,
     port:'8771 · ?dir=', file:'gallery.py', tag:'游标 · _看图游标.json',
     noteA:'最新那篇没变就停在列表', noteB:'?list=1 关掉这一次',
     bypass:'带了 ?dir=：不判，直接进',
     fact:'// archived_at 是入库时间，比目录 mtime 可靠；老篇目没写就退回 mtime',
     steps:[['打开看图','URL 没带 dir'],['比一下游标','最新那篇 ≠ 游标'],['open(dir)','同时写下游标']],
     tail:['直接摊开','最新那一篇']},
    {color:'var(--c-read)', name:'阅读', svcPort:8772,
     port:'8772 · ?a=', file:'reader.py', tag:'不另立游标 · 借 _已读',
     noteA:'只挑近 3 天入库的', noteB:'陈年未读不拦在门口',
     bypass:'带了 ?a=：不判，直接进',
     fact:'// 一篇只挑一次：openArt 进去就自动已读，下一篇不会再挑它',
     steps:[['打开阅读','URL 没带 a'],['挑最新未读','不在 _已读 · 近 3 天'],['openArt(rel)','进去即自动已读']],
     tail:['直接摊开','最新的未读']},
    {color:'var(--c-media)', name:'影音', svcPort:8773,
     port:'8773 · ?id=', file:'media.py · media_ui.html', tag:'游标 · _墙/_上次打开.json',
     noteA:'条目没了就安静停在墙上', noteB:'?list=1 关掉这一次',
     bypass:'带了 ?id=<库>:<条目>：直接进',
     fact:'// 看片是「接着上次那部」，不是「追最新入库」—— 所以认游标不认日期',
     steps:[['打开媒体墙','URL 没带 id'],['读上次那部','条目还在 · 硬盘没拔'],['openSheet(id)','摊开详情 · 记游标']],
     tail:['直接摊开','上次那一部']},
  ],
  panel:{
    name:'面板型',
    items:'关注 8780 · 设备 8778 · 巡检 8774 · 传输 / Agent 监控',
    note:'打开即全貌 —— 没有「最新一条」这回事',
  },
  cards:[
    {title:'三条边界', color:'var(--c-ops)', lines:[
      '显式深链优先 —— 带 ?dir= / ?a= / ?id= 就不判，按参数走',
      '判定只在打开那一刻 —— 服务关着不影响，照旧',
      '手机端走相对路径 —— 入口别拼 127.0.0.1，写死就换不了']},
    {title:'游标放哪儿', color:'var(--c-follow)', lines:[
      '看图：04-存图/_看图游标.json（跨设备一致）',
      '阅读：不另立 —— _已读.json 本身就是集合',
      '影音：02-媒体/_墙/_上次打开.json',
      '三个都落在库根：拷走库，游标跟着走']},
    {title:'已经落地', color:'var(--c-dev)', lines:[
      'gallery.py · GET/POST /__gallery/cursor',
      'reader.py · boot 里挑「最新未读」（近 3 天）',
      'media.py · /api/cursor + ?id= 深链',
      '三处都只动 boot 里一小段：数据流 / 进程 / 轮询不改']},
  ],
  foot:'↳ 直达只判一次：最新那篇没变就停在列表；想先看列表，地址后加 ?list=1。',
};

const SMAP_NS = 'http://www.w3.org/2000/svg';
let smapView = 'chain', smapSig = '';

/* fill / stroke 写成 var(--x) 时进不了 presentation attribute，得落到 style 上 */
function smapMK(t, a) {
  a = a || {};
  const e = document.createElementNS(SMAP_NS, t), sty = [];
  for (const k in a) {
    const v = a[k];
    if (v === null || v === undefined) continue;
    if ((k === 'fill' || k === 'stroke') && typeof v === 'string' && v.indexOf('var(') === 0) {
      sty.push(k + ':' + v); continue;
    }
    e.setAttribute(k, v);
  }
  if (sty.length) e.setAttribute('style', sty.join(';'));
  return e;
}
function smapTX(x, y, str, a) {
  const e = smapMK('text', Object.assign({x: x, y: y}, a || {}));
  e.textContent = str; return e;
}

/* 数据：骨架 + 两格实况 */
function smapLines() {
  const svcs = svcShown();          // 跟巡检卡同一口径：没装的不算进「探活 N 个」
  const custom = (APPS && APPS.custom) || [];
  const nUp = svcs.filter(s => s.up).length;
  const nPlug = custom.length;
  const nPlugUp = custom.filter(a => a.up).length;
  return SMAP.lines.map(L => {
    if (L.id === 'ops') {                       // 探活个数 / 在线数：每轮刷新都会变
      // 在线数照样只算常驻（按需的关着不扣分，见 renderSvcGrid 同一口径）
      const res = svcs.filter(s => !s.lazy);
      const resUp = res.filter(s => s.up).length;
      const stops = L.stops.map((s, i) => i === 1 ? [s[0], '探活 ' + svcs.length + ' 个服务'] : s);
      return Object.assign({}, L, {stops: stops,
        cardSub: svcs.length ? (resUp + '/' + res.length + ' 在线') : '等服务探活'});
    }
    if (L.id === 'plug') {                      // 加插件 → 这里立刻变
      return Object.assign({}, L, {cardSub: nPlug
        ? (nPlug + ' 个 · ' + nPlugUp + ' 在跑') : 'plugins.json 里还没有'});
    }
    return L;
  });
}

/* ---------- 视图一：全链路 ---------- */
function smapDrawChain(svg) {
  const W = 1520, H = 768, TOP = 46, BOT = 692;
  const lines = smapLines();
  svg.setAttribute('viewBox', '0 0 ' + W + ' ' + H);
  const root = smapMK('g', {class:'pin'}); svg.appendChild(root);
  const gPhase = smapMK('g'), gWb = smapMK('g'), gLines = smapMK('g'), gLegend = smapMK('g');
  [gPhase, gWb, gLines, gLegend].forEach(g => root.appendChild(g));

  gPhase.appendChild(smapTX(152, 26, '业务线', {class:'smap-ph', 'text-anchor':'middle'}));
  SMAP.phases.forEach((name, i) => {
    const x = SMAP.cols[i];
    gPhase.appendChild(smapTX(x, 26, name, {class:'smap-ph', 'text-anchor':'middle'}));
    if (i > 0) {
      const mid = (SMAP.cols[i - 1] + x) / 2;
      gPhase.appendChild(smapMK('line', {x1:mid, y1:TOP, x2:mid, y2:BOT,
        stroke:'var(--line)', 'stroke-dasharray':'2 7'}));
    }
  });

  /* 工作台汇总区：八条线的终点都落在这块里 */
  gWb.appendChild(smapMK('rect', {x:1206, y:6, width:254, height:686, rx:18,
    fill:'var(--card2)', stroke:'var(--line)'}));
  gWb.appendChild(smapTX(1224, 34, '工作台 dash.html', {'font-size':13, 'font-weight':700, fill:'var(--tx)'}));
  gWb.appendChild(smapTX(1224, 52, '6 列网格 · 标题即入口', {class:'smap-mono'}));

  lines.forEach((L, i) => {
    const y = SMAP.row0 + i * SMAP.dy;
    const d = 'M 80 ' + y + ' H 1206';
    const g = smapMK('g', {class:'ln', style:'--lc:' + L.color});
    gLines.appendChild(g);                    // 先进 DOM，getTotalLength 才有值

    g.appendChild(smapMK('path', {d:d, class:'halo'}));
    g.appendChild(smapMK('path', {d:d, class:'main'}));

    // 光带：整条线跑一遍 = 「这一趟正在搬的东西」
    const beam = smapMK('path', {d:d, class:'beam'});
    g.appendChild(beam);
    const len = beam.getTotalLength() || 1126;
    beam.setAttribute('stroke-dasharray', '34 ' + Math.max(len - 34, 1));
    beam.appendChild(smapMK('animate', {attributeName:'stroke-dashoffset', from:'0',
      to:String(-len), dur:(4.4 + i * 0.32).toFixed(2) + 's',
      repeatCount:'indefinite', begin:(-(0.4 + i * 0.55)).toFixed(2) + 's', calcMode:'linear'}));

    // 线路名 + 英文标签（宽度量出来，别按字数估）
    const nm = smapTX(80, y - 15, L.name, {class:'smap-lname', fill:L.color});
    g.appendChild(nm);
    let nw = 0; try { nw = nm.getComputedTextLength(); } catch(e){}
    g.appendChild(smapTX(80 + (nw || L.name.length * 13) + 9, y - 15, L.tag,
      {'font-size':8.2, fill:L.color, 'fill-opacity':'.62', 'letter-spacing':'1.5',
       'font-family':'"SF Mono",ui-monospace,Menlo,monospace'}));

    // 站点：落盘列（第 4 站）画方块 —— 那是磁盘上的真身，不是服务
    L.stops.forEach((s, j) => {
      const cx = SMAP.cols[j], last = j === L.stops.length - 1, disk = j === 3;
      g.appendChild(smapMK('circle', {cx:cx, cy:y, r:13, fill:L.color, 'fill-opacity':'.1'}));
      if (disk) {
        g.appendChild(smapMK('rect', {x:cx-7, y:y-7, width:14, height:14, rx:3.4,
          fill:'var(--card)', stroke:L.color, 'stroke-width':2.8}));
        g.appendChild(smapMK('rect', {x:cx-2.4, y:y-2.4, width:4.8, height:4.8, rx:1, fill:L.color}));
      } else {
        g.appendChild(smapMK('circle', {cx:cx, cy:y, r:last ? 7.4 : 6.4,
          fill:'var(--card)', stroke:L.color, 'stroke-width':last ? 3.2 : 2.6}));
        g.appendChild(smapMK('circle', {cx:cx, cy:y, r:last ? 2.6 : 1.9, fill:L.color, class:'dot'}));
      }
      g.appendChild(smapTX(cx, y + 24, s[0], {class:'smap-stname', 'text-anchor':'middle'}));
      g.appendChild(smapTX(cx, y + 38, s[1], {class:'smap-mono', 'text-anchor':'middle'}));
    });

    // 终点：工作台里那张卡
    const cw = 220, ch = 34, cx = 1222, cy = y - ch / 2;
    g.appendChild(smapMK('rect', {x:cx, y:cy, width:cw, height:ch, rx:9,
      fill:'var(--card)', stroke:'var(--line)'}));
    g.appendChild(smapMK('rect', {x:cx, y:cy+7, width:3, height:ch-14, rx:1.5, fill:L.color}));
    g.appendChild(smapTX(cx+15, cy+15, L.card, {'font-size':11.5, fill:'var(--tx)'}));
    g.appendChild(smapTX(cx+15, cy+27, L.cardSub, {class:'smap-mono', 'font-size':8.4}));
    // 标题即入口：右上角一个小小的 ↗，跟工作台卡片一致
    g.appendChild(smapTX(cx+cw-13, cy+21, '↗', {'font-size':11, fill:'var(--tx3)',
      'text-anchor':'end', 'fill-opacity':'.7'}));
  });

  gLegend.appendChild(smapMK('line', {x1:80, y1:716, x2:1440, y2:716, stroke:'var(--line)'}));
  lines.forEach((L, i) => {
    const x = 80 + i * 170;
    gLegend.appendChild(smapMK('circle', {cx:x+4, cy:738, r:3.6, fill:L.color}));
    gLegend.appendChild(smapTX(x+14, 742, L.name, {'font-size':11, fill:'var(--tx2)'}));
  });
}

/* ---------- 视图二：打开即直达 ----------
   三条内容道 + 一条「面板型」灰道。实况吃 S.services：这三家都是按需服务，
   平时没起是常态 —— 空心点 + 「按需」，不跟真掉线混成一个红点。 */
function smapOpenSvc(port) {
  return ((S && S.services) || []).find(s => String(s.port) === String(port)) || null;
}
/* 车道名可点：跳到那家服务。host 取当前页的 —— 写死 127.0.0.1 的话，
   手机 / Tailscale 上打开工作台的人点过去是「自己那台手机」，不是这台机器。 */
function smapOpenHref(port) {
  const h = location.hostname || '127.0.0.1';
  return 'http://' + h + ':' + port + '/';
}

function smapDrawOpen(svg) {
  const W = 1520, H = 934, LANE_H = 176, LANE_Y = [118, 302, 486];
  const BX = [300, 610, 920], BW = 250, BH = 82;
  svg.setAttribute('viewBox', '0 0 ' + W + ' ' + H);
  const root = smapMK('g', {class:'pin'}); svg.appendChild(root);

  /* 两框之间那段箭头（带一颗正在跑的粒子） */
  function arrow(x1, x2, y, color) {
    const g = smapMK('g');
    g.appendChild(smapMK('path', {d:'M ' + x1 + ' ' + y + ' H ' + (x2 - 9), fill:'none',
      stroke:'var(--line)', 'stroke-width':1.6, 'stroke-linecap':'round'}));
    g.appendChild(smapMK('path', {d:'M ' + (x2-10) + ' ' + (y-4.4) + ' L ' + (x2-2) + ' ' + y
      + ' L ' + (x2-10) + ' ' + (y+4.4),
      fill:'none', stroke:color, 'stroke-width':1.6, 'stroke-linecap':'round', 'stroke-linejoin':'round'}));
    const mover = smapMK('g');
    mover.appendChild(smapMK('circle', {cx:0, cy:0, r:6, fill:color, 'fill-opacity':'.18'}));
    mover.appendChild(smapMK('circle', {cx:0, cy:0, r:2.4, fill:color}));
    mover.appendChild(smapMK('animateMotion', {dur:'2.6s', repeatCount:'indefinite', begin:'-.2s',
      path:'M ' + x1 + ' ' + y + ' L ' + (x2-6) + ' ' + y, calcMode:'linear'}));
    g.appendChild(mover);
    return g;
  }

  SMAP_OPEN.lanes.forEach((L, li) => {
    const y = LANE_Y[li], top = y - LANE_H / 2, h = LANE_H;
    const svc = smapOpenSvc(L.svcPort), up = !!(svc && svc.up);
    const g = smapMK('g', {class:'lane', style:'--lc:' + L.color});
    root.appendChild(g);

    /* 车道底板 */
    g.appendChild(smapMK('rect', {x:64, y:top, width:1392, height:h, rx:16,
      fill:'var(--card2)', stroke:'var(--line)'}));
    g.appendChild(smapMK('rect', {x:64, y:top+26, width:3, height:h-52, rx:1.5, fill:L.color}));

    /* 左栏身份：名字即入口（跟工作台卡片一个规矩） */
    const link = smapMK('a', {href:smapOpenHref(L.svcPort), target:'_blank',
      rel:'noreferrer', title:'打开 ' + L.name + '（新标签）'});
    g.appendChild(link);
    const nm = smapTX(92, top+42, L.name, {'font-size':17, 'font-weight':700, fill:L.color});
    link.appendChild(nm);
    let nw = 0; try { nw = nm.getComputedTextLength(); } catch(e){}
    link.appendChild(smapTX(92 + (nw || L.name.length * 17) + 7, top+41, '↗',
      {'font-size':11, fill:L.color, 'fill-opacity':'.5'}));

    /* 端口 + 在线状态：按需服务没起是常态，空心点 + 「按需」 */
    g.appendChild(smapMK('circle', {cx:95, cy:top+60, r:3.4,
      fill: up ? 'var(--ok)' : 'transparent',
      stroke: up ? 'none' : 'var(--tx3)', 'stroke-width':1.4}));
    g.appendChild(smapTX(105, top+64, L.port + (up ? '' : ' · 未开'), {class:'smap-mono', 'font-size':9.6}));
    g.appendChild(smapTX(92, top+82, L.file, {class:'smap-mono', 'font-size':9.2, 'fill-opacity':'.85'}));

    /* 左栏小标签：这条道的游标长什么样 */
    const tagTxt = smapTX(101, top+110.5, L.tag, {'font-size':9.6, fill:L.color});
    g.appendChild(tagTxt);
    let tw = 0; try { tw = tagTxt.getComputedTextLength(); } catch(e){}
    g.insertBefore(smapMK('rect', {x:92, y:top+96, width:(tw || L.tag.length * 11) + 18,
      height:21, rx:10.5, fill:L.color, 'fill-opacity':'.1',
      stroke:L.color, 'stroke-opacity':'.3'}), tagTxt);

    /* 右栏说明 */
    g.appendChild(smapTX(1436, top+42, L.noteA, {'font-size':11, fill:'var(--tx2)', 'text-anchor':'end'}));
    g.appendChild(smapTX(1436, top+60, L.noteB, {class:'smap-mono', 'font-size':9.2, 'text-anchor':'end'}));

    /* 旁路：带参数直接进（跳过中间那步判定） */
    const bx1 = BX[0] + BW/2, bx3 = BX[2] + BW/2;
    const sy = y - 47, ty = y - 68;
    g.appendChild(smapMK('path', {d:'M ' + bx1 + ' ' + sy + ' L ' + bx1 + ' ' + (ty-8)
      + ' Q ' + bx1 + ' ' + ty + ' ' + (bx1+9) + ' ' + ty
      + ' L ' + (bx3-9) + ' ' + ty + ' Q ' + bx3 + ' ' + ty + ' ' + bx3 + ' ' + (ty+8)
      + ' L ' + bx3 + ' ' + (sy-2),
      fill:'none', stroke:L.color, 'stroke-opacity':'.38', 'stroke-width':1.3, 'stroke-dasharray':'4 6'}));
    g.appendChild(smapMK('path', {d:'M ' + (bx3-4.2) + ' ' + (sy-9) + ' L ' + bx3 + ' ' + (sy-2)
      + ' L ' + (bx3+4.2) + ' ' + (sy-9) + ' Z', fill:L.color, 'fill-opacity':'.55'}));
    g.appendChild(smapTX(bx1 + 14, ty - 7, L.bypass, {'font-size':9.6, fill:'var(--tx3)'}));

    /* 三个动作框 */
    L.steps.forEach((s, i) => {
      const x = BX[i], by = y - BH/2;
      g.appendChild(smapMK('rect', {class:'bt', x:x, y:by, width:BW, height:BH, rx:12,
        fill:'var(--lift)', stroke:'var(--line)'}));
      g.appendChild(smapMK('rect', {x:x, y:by+18, width:3, height:BH-36, rx:1.5,
        fill:L.color, 'fill-opacity':'.75'}));
      g.appendChild(smapTX(x+16, by+25, '0' + (i+1), {'font-size':8.6, fill:L.color,
        'letter-spacing':'1', 'font-family':'"SF Mono",ui-monospace,Menlo,monospace'}));
      g.appendChild(smapTX(x+16, by+50, s[0], {'font-size':14, 'font-weight':600, fill:'var(--tx)'}));
      g.appendChild(smapTX(x+16, by+69, s[1], {class:'smap-mono', 'font-size':9.4}));
    });

    g.appendChild(arrow(BX[0]+BW+3, BX[1]-2, y, L.color));
    g.appendChild(arrow(BX[1]+BW+3, BX[2]-2, y, L.color));

    /* 终点：摊开 */
    g.appendChild(smapMK('path', {d:'M ' + (BX[2]+BW+4) + ' ' + y + ' H ' + (BX[2]+BW+34), fill:'none',
      stroke:L.color, 'stroke-opacity':'.4', 'stroke-width':1.4, 'stroke-dasharray':'3 4'}));
    g.appendChild(smapTX(BX[2]+BW+46, y - 1, L.tail[0], {'font-size':12, fill:L.color}));
    g.appendChild(smapTX(BX[2]+BW+46, y + 16, L.tail[1], {class:'smap-mono', 'font-size':8.8}));

    /* 判定依据：一行注释压在车道底部 */
    g.appendChild(smapTX(300, top+h-12, L.fact, {class:'smap-mono', 'font-size':9.4}));
  });

  /* 第四条：面板型（灰）—— 说明这几家为什么不需要直达 */
  const P = SMAP_OPEN.panel, py = 640;
  const pg = smapMK('g', {class:'lane panel'});
  root.appendChild(pg);
  pg.appendChild(smapMK('rect', {x:64, y:py-34, width:1392, height:68, rx:14,
    fill:'var(--card2)', stroke:'var(--line)', 'stroke-dasharray':'5 5'}));
  pg.appendChild(smapTX(92, py+2, P.name, {'font-size':13, 'font-weight':700, fill:'var(--tx2)'}));
  pg.appendChild(smapTX(92+58, py+2, P.items, {class:'smap-mono', 'font-size':9.8}));
  pg.appendChild(smapTX(1436, py+2, P.note, {'font-size':11.5, fill:'var(--tx3)', 'text-anchor':'end'}));

  /* 底部三张卡 */
  const cy0 = 730, chh = 176, cw = 440, cxs = [72, 540, 1008];
  SMAP_OPEN.cards.forEach((c, i) => {
    const x = cxs[i];
    root.appendChild(smapMK('rect', {x:x, y:cy0, width:cw, height:chh, rx:16,
      fill:'var(--card2)', stroke:'var(--line)'}));
    root.appendChild(smapMK('circle', {cx:x+22, cy:cy0+28, r:3.6, fill:c.color}));
    root.appendChild(smapTX(x+34, cy0+32, c.title, {'font-size':12.5, 'font-weight':700, fill:'var(--tx)'}));
    c.lines.forEach((ln, j) => {
      root.appendChild(smapTX(x+22, cy0+62+j*26, ln, {'font-size':11, fill:'var(--tx2)'}));
    });
  });
}

/* 卡片比图窄时右侧渐隐，滑到头自动收 */
function smapFade() {
  const sc = $('smapScroll'), wr = $('smapWrap');
  if (!sc || !wr) return;
  wr.classList.toggle('can-x', sc.scrollWidth - sc.clientWidth - sc.scrollLeft > 6);
}

/* 重画。force 只在切视图 / 换主题时给 —— 平时按签名跳过，
   不然每 60s 一次 refresh 都会把光带从头放一遍，看着像卡了。 */
function smapPaint(force) {
  const svg = $('smapSvg');
  if (!svg) return;
  // svg 上取不到 offsetParent（SVGElement 没这个属性），必须量它所在的卡：
  // 不在巡检页时卡是 display:none，宽度就是 0，这时不算也不画。
  const card = svg.closest('.card');
  if (!card || !card.getBoundingClientRect().width) return;
  const svcs = (S && S.services) || [], custom = (APPS && APPS.custom) || [];
  const sig = smapView + '|' + svcs.map(s => s.id + (s.up ? 1 : 0)).join(',')
    + '|' + custom.map(a => a.id + (a.up ? 1 : 0)).join(',');
  if (!force && sig === smapSig && svg.childElementCount) return;
  smapSig = sig;

  [...svg.children].forEach(c => c.remove());
  (smapView === 'open') ? smapDrawOpen(svg) : smapDrawChain(svg);

  const box = $('smapAt');
  if (box) {
    box.innerHTML = smapView === 'open'
      ? '<i class="dot ok"></i><span>' + SMAP_OPEN.pill + '</span>'
      : '<span>8 条业务线</span>';
  }
  const meta = $('smapMeta');
  if (meta) meta.textContent = smapView === 'open' ? SMAP_OPEN.ports
    : (svcs.length ? svcs.length + ' 个服务 · ' + custom.length + ' 个外部插件' : '等 /api/dash');

  const foot = $('smapFoot');
  if (foot) foot.textContent = smapView === 'open' ? SMAP_OPEN.foot : '↳ ' + SMAP.legendNote;

  [...$('smapSeg').querySelectorAll('button')].forEach(b => {
    const on = b.dataset.mv === smapView;
    b.classList.toggle('on', on);
    b.setAttribute('aria-selected', on ? 'true' : 'false');
  });
  smapFade();
}

function smapGo(view) {
  smapView = (view === 'open') ? 'open' : 'chain';
  try { localStorage.setItem('dash_mapview', smapView); } catch(e){}
  smapPaint(true);
}

function renderSysMap() { smapPaint(false); }

/* 事件只挂一次（这张卡在页面视图里会被搬进 more-wrap，但节点不变） */
(function smapWire() {
  const seg = $('smapSeg'), sc = $('smapScroll');
  if (seg) seg.addEventListener('click', e => {
    const b = e.target.closest('button[data-mv]');
    if (b) smapGo(b.dataset.mv);
  });
  if (sc) sc.addEventListener('scroll', smapFade, {passive:true});
  addEventListener('resize', smapFade);
  try {
    const v = localStorage.getItem('dash_mapview');
    if (v === 'open' || v === 'chain') smapView = v;
  } catch(e){}
  /* 主题切了要重画：光带那条 stroke 是 color-mix(#fff, --lc)，SVG 里算不出来，
     换主题时必须重新落一遍属性。 */
  new MutationObserver(() => smapPaint(true))
    .observe(document.documentElement, {attributes:true, attributeFilter:['data-theme']});
})();

function renderOps() {
  const svcs = svcShown(), nHid = svcHidden();
  const box = $('svcBox');
  const insp = ((S && S.services) || []).find(s => s.id === 'inspect');
  /* 卡头右侧：心跳时间 + 「还有 N 项本机没装」的开关。
     开关放**卡头**不放正文：正文是 flex:1 + overflow:auto，17 颗胶囊已经要滚，
     塞在最后一行的按钮会被裁掉（2026-11-25 头一版就是这么翻车的）。
     卡头永远可见，而且「这台机器装了什么」本来就属于卡片级的元信息。 */
  $('opsAt').innerHTML = ((S.heartbeat && S.heartbeat.at)
      ? '心跳 ' + String(S.heartbeat.at).slice(11, 16) : '')
    + ((nHid || SVC_ALL) ? `<button class="svc-more" type="button" data-svcall="${SVC_ALL ? '0' : '1'}"
        title="${SVC_ALL ? '只显示这台机器装了的服务' : '这台机器上没装的收起来了，点开看是哪些'}">
        ${SVC_ALL ? '只看装了的' : '还有 ' + nHid + ' 项没装'}</button>` : '');
  setHTML(box, `<div class="svc">${svcs.map(s => `
    <div class="svc-i ${s.up ? '' : (s.why ? 'gone' : (s.lazy ? 'lazy' : 'down'))}"
         title="${esc(s.up ? (s.lazy ? '正在跑，点开页面' : '')
           : (s.why || (s.lazy ? '没开（正常）：打开它的页面才起，页面关掉就自己退'
                               : '常驻服务没在跑，点一下重试')))}">
      <i class="dot ${s.up ? 'ok' : (s.why ? 'gone' : (s.lazy ? 'idle' : 'bad'))}"></i>
      <span class="n">${esc(s.name)}</span>
      <span class="p">:${s.port}</span>
    </div>`).join('')}</div>
    ${(insp && !insp.up && insp.installed !== false) ? `<div class="svc-note">
      巡检服务 <b>8774</b> 没在跑 —— 这张卡里的心跳、磁盘、内存是<b>口袋自己采的</b>，
      所以照常有数；但「跑一轮 / 自愈」得由 8774 接，现在点了没反应就是这个原因。
      想看它为什么没起：下方「巡检日志」里点一次「跑一轮」，失败原因会写在
      ${'<code>'}10-系统记录/巡检/${'</code>'}；或者直接双击
      ${'<code>'}${esc((insp.why || '_巡检/_系统巡检.command').slice(0, 60))}${'</code>'}。</div>` : ''}`);
  // 「还有 N 项没装」：挂在卡头上（在 svcBox 之外），所以监听取最近的 .card。
  // 选择记在 localStorage：刷页面、切视图回来都还是用户选的那个。
  const cardEl = box.closest('.card') || box;
  if (!cardEl.dataset.svcWired) {
    cardEl.dataset.svcWired = '1';
    cardEl.addEventListener('click', e => {
      const b = e.target.closest('[data-svcall]');
      if (!b) return;
      SVC_ALL = b.dataset.svcall === '1';
      try { localStorage.setItem('moshan.svcAll', SVC_ALL ? '1' : '0'); } catch (err) {}
      renderOps(); renderSvcGrid();
    });
  }

  const hb = S.heartbeat || {}, hl = S.health || {}, dd = S.dedupe || {}, oc = S.ocr || {};
  const checks = (hb.checks || []).map(c => `<div class="chk ${c.ok ? '' : (c.level === 'critical' ? 'bad' : 'warn')}">
      <span class="b"></span>
      <span class="d"><span class="n">${esc(c.name)}</span> — ${esc(c.detail)}</span>
    </div>`).join('');

  const an = (hl.anomalies || []).map(a => `<div class="chk warn"><span class="b"></span>
      <span class="d"><span class="n">${esc(a.category || '')}</span> — ${esc(a.summary || '')}
      ${a.suggestion ? `<br><span style="color:var(--tx3)">${esc(a.suggestion)}</span>` : ''}</span></div>`).join('');

  const srcBad = (hl.sources && hl.sources.failed) ? hl.sources.failed : 0;
  // 服务停掉之后 latest.json 就不动了（中台按文件 mtime 判，36 小时没更新
  // 就标 paused）。这时候「上次运行」「抓取源」都是历史快照，不能当现状说。
  const hlPaused = hl.status === 'paused';

  setHTML($('opsList'), `
    <details>
      <summary><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>
        心跳自检（${(hb.checks || []).filter(c => c.ok).length}/${(hb.checks || []).length} 通过）</summary>
      ${checks || '<div class="empty">还没有跑过</div>'}
    </details>
    <details ${hl.anomaly_count && !hlPaused ? 'open' : ''}>
      <summary><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>
        采集体检 · <span style="color:${hlPaused ? 'var(--tx3)' : (hl.anomaly_count ? 'var(--warn)' : 'var(--ok)')}">${esc(hlPaused ? '已停用' : (hl.status || '未知'))}</span>
        ${hlPaused ? ` · ${hl.stopped_days || ''} 天前停的` : (hl.anomaly_count ? ' · ' + hl.anomaly_count + ' 条异常' : '')}</summary>
      <div class="kv" style="padding:10px 15px 6px">
        ${hlPaused ? `<div class="row"><span class="k">说明</span><span class="v" style="color:var(--tx3)">采集服务已停，最后一份体检是 ${esc(hl.stopped_at || '')} 的；下面的数字都是那一次的</span></div>` : ''}
        <div class="row"><span class="k">上次运行</span><span class="v">${esc((hl.last_run_at || '').replace('T', ' ').slice(0, 16))}
          ${!hlPaused && hl.age_minutes != null ? `（${Math.round(hl.age_minutes)} 分钟前）` : ''}</span></div>
        <div class="row"><span class="k">本轮新增</span><span class="v">${hl.new_items == null ? '—' : hl.new_items} 条（上轮 ${hl.prev_new_items == null ? '—' : hl.prev_new_items}）</span></div>
        <div class="row"><span class="k">知识库</span><span class="v">${hl.qdrant_ok ? '在线' : '离线'} · ${hl.qdrant_points == null ? '—' : hl.qdrant_points} 个向量点</span></div>
        <div class="row"><span class="k">抓取源</span><span class="v">${hlPaused ? '—' : (srcBad ? srcBad + ' 个失败' : '全部正常')}${hl.sources && hl.sources.duplicate != null ? ' · 去重 ' + hl.sources.duplicate : ''}</span></div>
      </div>
      ${an}
    </details>
    <details>
      <summary><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>去重 / OCR / 磁盘</summary>
      <div class="kv" style="padding:10px 15px 12px">
        <div class="row"><span class="k">去重</span><span class="v">${esc(dd.at || '未跑')} · ${dd.groups || 0} 组重复 · 释放 ${esc(dd.freed_h || '0')}${dd.images ? ' · 扫 ' + dd.images + ' 张' : ''}</span></div>
        <div class="row"><span class="k">OCR</span><span class="v">${esc((oc.at || '').slice(5, 16) || '未跑')} · 转 ${oc.done || 0} 篇${oc.failed ? ' · 失败 ' + oc.failed : ''}${oc.chars ? ' · ' + oc.chars + ' 字' : ''}</span></div>
        <div class="row"><span class="k">磁盘</span><span class="v">已用 ${S.disk.used_pct}% · 剩 ${esc(S.disk.free_h)} / ${esc(S.disk.total_h)}</span></div>
      </div>
    </details>
    </details>
    <div class="media-go"><a href="?v=ops#card=inspLog">巡检日志 · 跑一轮 / 自愈 →</a></div>`);
  renderReport();
}

/* ---- 使用报告入口 ----
   报告是 md 文件，工作台只显示最新日报的头一句（去掉 markdown 的 **），
   点「打开」走 /api/report/open 交给系统默认程序——那里看得见表格和日历图。 */
function renderReport() {
  const r = S.report || {}, L = r.latest, row = $('repRow');
  if (!L || !L.key) { row.hidden = true; return; }
  const head = String(L.head || '').replace(/\*\*/g, '').replace(/\s+/g, ' ').trim();
  row.hidden = false;
  $('repTxt').textContent = L.key.slice(5) + ' · ' + head;
  $('repTxt').title = head;
}
document.addEventListener('click', async (e) => {
  if (!e.target.closest('#repGo')) return;
  try {
    await api('/api/report/open', { method: 'POST', body: JSON.stringify({ kind: 'day' }) });
    toast('已打开今日报告');
  } catch (err) { toast('打不开：' + err.message); }
});

/* 巡检日志的三处点击：摊开一行报告、跑一轮、巡检并自愈。
   点报告正文里时直接 return —— 不然在里面选字也会把整块收起来。 */
document.addEventListener('click', (e) => {
  if (e.target.closest('.ilg-body')) return;
  // 中断条：一行 → 摊开原因。它是 button，回车/空格浏览器已经当 click 派发。
  const down = e.target.closest('#inspDowns .ilg-down');
  if (down) {
    const why = down.nextElementSibling;
    const open = down.getAttribute('aria-expanded') === 'true';
    down.setAttribute('aria-expanded', open ? 'false' : 'true');
    if (why && why.classList.contains('ilg-why')) why.hidden = open;
    return;
  }
  const row = e.target.closest('#inspRows .ilg-i');
  if (row) { toggleInspRow(row); return; }
  if (e.target.closest('#inspRun')) { runInspect(false, $('inspRun')); return; }
  if (e.target.closest('#inspHeal')) { runInspect(true, $('inspHeal')); }
});

/* ---- 巡检日志 ----
   8774 自己的页面收敛掉了（2026-11-21「工作台 ?v=ops 才是巡检唯一的脸」），
   之前那行「打开巡检（服务矩阵 / 一键自愈）→」是唯一的出口，现在出口就是这张卡。

   数据在 /api/dash 的 inspect 段（pocket 现读三份 jsonl + 报告目录）；报告正文
   按需拉 /api/inspect/report，拉过一次就缓存 —— 报告文件落盘后不会再改。 */
const INSP_REP = {};            // 文件名 → 已渲染的 html

/* 报告是 md：标题 / 列表 / 表格 / 粗体 / 行内代码，够用了。
   不引第三方库 —— 工作台是单文件零外链，为了几份报告挂个 marked 不值。 */
function inspMiniMd(md) {
  const inline = (s) => esc(s)
    .replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>')
    .replace(/`([^`]+)`/g, '<code>$1</code>');
  const html = [];
  let ul = null, tbl = null;
  const closeUl = () => { if (ul) { html.push('<ul>' + ul.join('') + '</ul>'); ul = null; } };
  const closeTbl = () => {
    if (!tbl) return;
    html.push('<table>'
      + (tbl.head.length ? '<thead><tr>' + tbl.head.map(c => '<th>' + inline(c) + '</th>').join('') + '</tr></thead>' : '')
      + '<tbody>' + tbl.rows.map(r => '<tr>' + r.map(c => '<td>' + inline(c) + '</td>').join('') + '</tr>').join('') + '</tbody>'
      + '</table>');
    tbl = null;
  };
  const closeAll = () => { closeUl(); closeTbl(); };

  String(md || '').split(/\r?\n/).forEach(raw => {
    const ln = raw.trim();
    if (!ln) { closeAll(); return; }
    if (ln.charAt(0) === '|') {                     // 表格
      closeUl();
      const cells = ln.replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim());
      if (cells.every(c => /^:?-{2,}:?$/.test(c))) return;   // |---|---| 分隔行
      if (!tbl) tbl = { head: [], rows: [] };
      if (!tbl.head.length && !tbl.rows.length) tbl.head = cells;
      else tbl.rows.push(cells);
      return;
    }
    closeTbl();
    const h = ln.match(/^(#{1,4})\s+(.*)$/);
    if (h) { closeUl(); html.push('<h4>' + inline(h[2]) + '</h4>'); return; }
    const li = ln.match(/^[-*]\s+(.*)$/);
    if (li) { (ul = ul || []).push('<li>' + inline(li[1]) + '</li>'); return; }
    closeUl();
    html.push('<div>' + inline(ln) + '</div>');
  });
  closeAll();
  return html.join('');
}

function inspRowHtml(r, i) {
  /* 摘要分两段：前半是「检查了什么」（brief，后端拼好的 7/7 检查 · 常驻 6/6），
     后半用淡色跟上来源等旁注。来源（只检查 / 巡检 + 自愈）排第一 ——
     看历史时最想知道的就是「这轮自己动手了没」。 */
  const tail = [];
  if (r.src) tail.push(r.src);
  if (r.down_svc && r.down_svc.length) tail.push('离线 ' + r.down_svc.join('/'));
  if (r.disk != null) tail.push('磁盘 ' + r.disk + '%');
  if (r.unresolved && r.unresolved.length) tail.push('待人工 ' + r.unresolved.join('/'));
  return `<div class="ilg-i${r.report ? '' : ' norep'}" data-i="${i}" data-at="${esc(r.at || '')}"
      title="${r.report ? '点开看这一轮的报告' : '这一轮没留下报告文件'}">
      <span class="ilg-t">${esc(String(r.at || '').slice(5, 16))}</span>
      <span class="ilg-v ${esc(r.level || '')}">${esc(r.verdict || '—')}</span>
      <span class="ilg-m">${esc(r.brief || '')}${tail.length ? '<em>' + esc(tail.join(' · ')) + '</em>' : ''}</span>
      <span class="ilg-x${r.report ? ' on' : ''}">${r.report ? '报告 ›' : ''}</span>
    </div>`;
}

/* 没有 title 的老记录：从原因里截一句短的（跟 syscheck.down_title 同一口径）。
   只截到第一个句读，再按字数硬切 —— 绝不把整段话丢进那一行。 */
function inspDownTitle(reason) {
  const s = String(reason || '').replace(/\s+/g, ' ').trim();
  if (!s) return '巡查中断';
  for (const sep of ['。', '；', '：', '（', '(', '，', ';', ',']) {
    const i = s.indexOf(sep);
    if (i > 0 && i <= 12) return s.slice(0, i);
  }
  const head = s.split('。')[0];
  return head.length > 12 ? head.slice(0, 12) + '…' : head;
}

/* ---- 风暴看门狗（2026-11-25）----
   一张卡只说两件事：此刻终端占多少（跟基线比），以及过去记下的几场风暴。
   平时它是一只趴着睡的狗，峰值一过门槛就抬头变色 —— 不用读数字也知道出事了。 */
function swMB(v) {
  const n = Number(v) || 0;
  if (!n) return '—';
  return n >= 1024 ? (n / 1024).toFixed(n >= 10240 ? 0 : 1) + ' GB'
                   : Math.round(n) + ' MB';
}

function renderStorm() {
  if (!$('swList')) return;
  const K = S.storm || {};
  const items = (K.items || []).slice();
  const now = Number(K.now_mb) || 0;
  const thr = Number(K.threshold_mb) || 1200;
  const live = now >= thr;

  const card = document.querySelector('[data-card="storm"]');
  if (card) card.classList.toggle('hot', live);
  $('swAt').textContent = K.at ? String(K.at).slice(5, 16) : '';

  const nb = $('swNow');
  const sampled = K.sampled !== undefined ? !!K.sampled : !!K.at;
  if (nb) {
    nb.textContent = !sampled ? '—' : (now ? swMB(now) : '0 MB');
    nb.classList.toggle('hi', live);
  }
  const bi = $('swBase');
  if (bi) {
    bi.textContent = !sampled ? '还没有进程采样'
      : live ? `超过门槛 ${swMB(thr)}，桌面上应该正冒窗口`
      : now ? `基线 ${swMB(K.base_mb)} · 门槛 ${swMB(thr)}`
      : '这台机器上没有终端窗口在跑';
  }

  if (!items.length) {
    setHTML($('swList'), sampled
      ? '<div class="sw-empty"><b>没发现终端风暴</b>'
        + '<span>终端一直在门槛以下</span></div>'
      : '<div class="sw-empty"><span>采样刚接上，很快就会有数</span></div>');
    return;
  }
  const max = Math.max.apply(null, items.map(x => Number(x.peak_mb) || 0).concat([1]));
  setHTML($('swList'), items.map(x => {
    const ps = (x.procs || []).map(p => `${p[0]} ${swMB(p[1])}`).join(' · ');
    const a = String(x.start || ''), b = String(x.end || '');
    const t0 = a.slice(5, 16);
    // 同一分钟就只写一次；跨小时补上收尾的时:分，跨天很少见，退化成整串
    const span = (!b || a.slice(0, 16) === b.slice(0, 16)) ? t0
      : (a.slice(0, 10) === b.slice(0, 10) ? t0 + '–' + b.slice(11, 16)
                                          : t0 + '–' + b.slice(5, 16));
    const w = Math.max(6, Math.round((Number(x.peak_mb) || 0) / max * 100));
    return `<div class="sw-i" title="峰值出现在 ${esc(x.peak_at)}">`
      + `<span class="t">${esc(span)}</span>`
      + `<span class="m">${swMB(x.peak_mb)}</span>`
      + `<span class="k">${esc(ps || '终端类进程')}</span>`
      + `<span class="sw-bar"><i style="width:${w}%"></i></span>`
      + '</div>';
  }).join(''));
}

function renderInspLog() {
  if (!$('inspRows')) return;
  const I = S.inspect || {}, rows = I.rows || [], al = I.alive || {};
  $('inspAt').textContent = rows.length ? String(rows[0].at).slice(5, 16) : '';

  /* 常驻状态看 在线.json（60 秒刷一次）。超 180 秒没刷就当它没在跑 ——
     文件是「上次心跳」，进程死了文件还躺着，只看文件会一直绿。
     真正拉起它的是 heartbeat 的 inspect_alive，这里只负责说实话。 */
  $('inspLive').innerHTML = al.fresh
    ? `<i class="dot ok live"></i><span>常驻${al.always ? '' : '（按需）'} · 已连续 <b>${esc(al.up || '—')}</b>${al.pid ? ' · pid ' + al.pid : ''}</span>`
    : `<i class="dot bad"></i><span>常驻进程没在跑${al.at ? '（最后心跳 ' + esc(String(al.at).slice(11, 16)) + '）' : ''}</span>`;

  // 宕机条只放最近一次：历史都在下面的流水里，堆三块红条没人看。
  // 收起的行只留「多久 + 哪种断法」（title，十来个字），整段原因和处理办法点开才摊 ——
  // 一行里塞 reason 全文的话，390 上那一句话就占三行，把流水全推下去了。
  const dn = (I.downs || [])[(I.downs || []).length - 1];
  const hm = (v) => esc(String(v || '').slice(5, 16));      // 2026-11-20 04:10:00 → 11-20 04:10
  const dnTitle = dn && (dn.title || inspDownTitle(dn.reason));
  $('inspDowns').innerHTML = dn ? '<button type="button" class="ilg-down" aria-expanded="false"'
      + ' title="点开看这次为什么断、后来怎么处理的">'
      + '<span class="ilg-t">' + hm(dn.from) + '</span>'
      + '<span class="ilg-v bad">中断</span>'
      + '<span class="ilg-m"><b>' + esc(dn.duration || '') + '</b>'
      + (dnTitle ? ' · ' + esc(dnTitle) : '') + '</span>'
      + '<span class="ilg-x">已恢复<i>›</i></span>'
      + '</button>'
      + '<div class="ilg-why" hidden>'
      + (dn.reason ? '<div class="wrow"><span class="wk">原因</span><span class="wv">' + esc(dn.reason) + '</span></div>' : '')
      + (dn.fix ? '<div class="wrow"><span class="wk">解决</span><span class="wv fx">' + esc(dn.fix) + '</span></div>' : '')
      + (dn.to ? '<div class="wfoot">恢复于 ' + hm(dn.to) + (dn.source === 'manual' ? ' · 事后补记' : '') + '</div>' : '')
      + '</div>'
    : '';

  setHTML($('inspRows'), rows.map(inspRowHtml).join('')
    || '<div class="empty">还没跑过</div>');
}

async function toggleInspRow(el) {
  const at = el.dataset.at || '';
  const old = el.querySelector('.ilg-body');
  if (old) { old.remove(); el.classList.remove('open'); return; }
  const r = (S.inspect && S.inspect.rows || []).find(x => x.at === at);
  if (!r || !r.report) { toast('这一轮没留下报告文件'); return; }
  el.classList.add('open');
  const box = document.createElement('div');
  box.className = 'ilg-body';
  box.textContent = '读报告中…';
  el.appendChild(box);
  if (INSP_REP[r.report]) { box.innerHTML = INSP_REP[r.report]; return; }
  try {
    const d = await api('/api/inspect/report?name=' + encodeURIComponent(r.report));
    INSP_REP[r.report] = inspMiniMd(d.text || '') || '<div class="err">报告是空的</div>';
    box.innerHTML = INSP_REP[r.report];
  } catch (e) {
    box.innerHTML = '<div class="err">读不到：' + esc(e.message) + '</div>';
  }
}

/* 跑一轮 / 巡检并自愈：走 pocket 中转（/api/inspect/run → 8774 /api/repair），
   所以手机上也能点 —— 页面里写 127.0.0.1 会打到手机自己。

   **那一轮是后台线程跑的**：POST 只回 started，结果得轮 /api/inspect/state。
   按钮上一直显示「跑着 12s」，人知道它在动；也顺手把两个按钮都禁掉，
   免得连点出两轮（8774 那边也会拒「上一轮还在跑」，但让用户点了白等更差）。 */
async function waitInspect(startedAt, btn) {
  const t0 = Date.now();
  while (Date.now() - t0 < 180000) {
    await new Promise(r => setTimeout(r, 1500));
    let st = null;
    try { st = (await api('/api/inspect/state', { timeout: 10000 })).repair || {}; }
    catch (e) { continue; }                    // 8774 忙的时候会慢一拍，下一轮再问
    btn.textContent = (st.running ? '跑着 ' : '收尾 ') + Math.round((Date.now() - t0) / 1000) + 's';
    if (st.running) continue;
    // 不 running 了还不算完：result 可能是上一轮的（8774 拿 last_round() 兜底），
    // 得是「本轮开始之后才结束」的那一份才算数
    const r = st.result || {};
    if (r.at && (!startedAt || r.at >= startedAt)) return r;
    if (st.error) throw new Error(st.error);
  }
  throw new Error('等了 3 分钟还没跑完');
}

async function runInspect(heal, btn) {
  const bs = [$('inspRun'), $('inspHeal')].filter(Boolean);
  if (bs.some(b => b.disabled)) return;
  bs.forEach(b => { b.disabled = true; });
  const oldTxt = btn.textContent;
  btn.textContent = heal ? '自愈中…' : '跑着…';
  try {
    const t = await api('/api/inspect/run', {
      method: 'POST', body: JSON.stringify({ heal: heal }), timeout: 30000,
    });
    if (t && t.ok === false) throw new Error(t.error || '巡检没接住');
    const r = await waitInspect(t && t.started, btn);
    const bad = (r.failed || 0) + (r.manual || 0);
    toast(heal
      ? '巡检完成：修好 ' + (r.fixed || 0) + ' 项' + (bad ? '，' + bad + ' 项还要处理' : '')
      : '巡检完成：' + (r.checks_passed == null ? '?' : r.checks_passed) + '/'
        + (r.checks_total == null ? '?' : r.checks_total) + ' 通过');
    await loadAll();               // 重拉一遍，新的一轮立刻出现在流水最上面
  } catch (e) {
    toast('没跑成：' + e.message);
  } finally {
    bs.forEach(b => { b.disabled = false; });
    btn.textContent = oldTxt;
  }
}

/* 「巡检日志 · 跑一轮 / 自愈 →」在 ops 卡底部。已经在这一页时别重载整页
   （那会丢滚动位置、重新拉一遍 /api/dash），直接滚过去就行。 */
document.addEventListener('click', e => {
  const a = e.target.closest('.media-go a[href*="v=ops"]');
  if (!a) return;
  if (document.body.dataset.page === 'ops') {
    e.preventDefault();
    focusCard('inspLog');
  }
});

/* ---- 新闻与磁盘 ---- */
function renderTrends() {
  const t = S.trends || {}, st = t.stats || {};
  $('trendsAt').textContent = t.next_at ? '下次 ' + String(t.next_at).slice(5, 16) : '';
  const chips = (t.sources || []).map(s => `<span class="tag ${s.ok ? 'ok' : 'bad'}">${esc(s.source)} ${s.ok ? s.items : '失败'}</span>`).join('');
  const pct = S.disk.used_pct || 0;
  setHTML($('trendsBox'), `
    <div class="kv">
      <div class="row"><span class="k">今日简报</span><span class="v">${esc(t.date || '—')} · ${esc(t.status || '未跑')}
        ${st.new ? '· 新增 ' + st.new + ' 条' : ''}${t.llm_ok === false ? ' · 总览降级为按热度排序' : ''}</span></div>
      <div class="row"><span class="k">构成</span><span class="v">GitHub ${st.github || 0} · HF ${st.hf || 0} · 众筹 ${st.crowd || 0} · 新闻 ${st.news || 0}</span></div>
    </div>
    <div class="tags" style="margin-top:11px">${chips || '<span class="tag">还没有跑过</span>'}</div>
    <div style="margin-top:15px">
      <div class="bar-h"><span>磁盘</span><span>${pct}% · 剩 ${esc(S.disk.free_h)}</span></div>
      <div class="bar"><i class="fill ${pct >= 90 ? 'bad' : pct >= 80 ? 'warn' : ''}" style="width:${pct}%"></i></div>
    </div>`);
}

/* ---- 中台在做的事（左卡） ----
   数据只有一路：worklog.items —— 中台里各插件现算的账（口袋的 pocket.jsonl，
   虫巢的 fleet.db::oplog，设备的 使用记录.jsonl，游戏的 记录.jsonl），一条带一个
   plugin 字段。补记不在这里（那是本机那格的事）。
   三个状态只活在这台浏览器里 —— 看哪个筛选、搜了什么、展开了哪几条「×N」明细，
   都不进 notes.json：换台设备不该继承你刚才翻到哪儿。 */
let wlFilter = 'all', wlOpen = false, wlQuery = '';
/* 插件筛选（全部 / 口袋 / 虫巢 / 设备 / 游戏 …）：跟「进行中/失败/AI」叠加生效，
   两把筛子互不吃掉。也记在本机 —— 谁常看虫巢，下次打开还是虫巢。 */
let wlPlugin = 'all';
try {
  const p = localStorage.getItem('dash_plplug');
  if (p) wlPlugin = p;
} catch (e) { /* 忽略 */ }
// 视图（表格 / 流水）记在这台浏览器里：它是稳定的阅读偏好，不像「筛选了什么、
// 展开了哪几条」那样是一次性的临时状态，所以这个可以进 localStorage。
let wlView = 'table';
try {
  const v = localStorage.getItem('dash_wlview');
  if (v === 'flow' || v === 'table') wlView = v;
} catch (e) { /* 隐私模式下 localStorage 会抛，退回默认 */ }
const wlExpanded = new Set();
const WL_ST = { ok: '成功', fail: '失败', skip: '跳过', run: '进行中', warn: '注意' };
const WL_PAGE = 5;          // 收起时露几行（再多就顶掉下面的三列了）

function wlDur(secs) {
  if (secs == null || secs <= 0) return '';
  if (secs < 60) return secs + 's';
  const m = Math.floor(secs / 60), s = secs % 60;
  if (m < 60) return m + 'm' + (s ? ' ' + s + 's' : '');
  const h = Math.floor(m / 60), mm = m % 60;
  return h + 'h' + (mm ? ' ' + mm + 'm' : '');
}
/* 今天的记录只留时分秒，跨天的补月日 —— 满屏 2026- 前缀纯属浪费 */
function wlTime(s) {
  if (!s || s.length < 16) return '—';
  if (s.slice(0, 10) === TODAY()) return s.slice(11, 19);
  return s.slice(5, 10) + ' ' + s.slice(11, 16);
}
/* 分在同一组里的记录，时间不用再写一遍日期（昨天那组满屏「11-17 22:16」很啰嗦） */
function wlTimeIn(s, day) {
  return (s && day && String(s).slice(0, 10) === day) ? String(s).slice(11, 19) : wlTime(s);
}
function wlDayKey(it) { return String(it.start || it.end || '').slice(0, 10); }
/* 分组标题：今天 / 昨天 / 11月17日 周二（跨年才带年份） */
function wlDayLabel(k) {
  if (!k) return '未记日期';
  const t = TODAY();
  if (k === t) return '今天';
  const d = new Date(k + 'T00:00:00');
  const y = new Date(t + 'T00:00:00'); y.setDate(y.getDate() - 1);
  const ym = y.getFullYear() + '-' + String(y.getMonth() + 1).padStart(2, '0') + '-' + String(y.getDate()).padStart(2, '0');
  if (k === ym) return '昨天';
  const yr = k.slice(0, 4) === t.slice(0, 4) ? '' : k.slice(0, 4) + '年';
  return yr + (+k.slice(5, 7)) + '月' + (+k.slice(8, 10)) + '日 周' + '日一二三四五六'[d.getDay()];
}
/* 执行者：统一徽标 + 名字。代码用脚本图形、模型用 ✦ 同族，客户端用品牌首字 ——
   以前这里三个符号（✦ / ◆ / </>）+ 三种固定色，跟「谁在干活」对不上。 */
function wlWho(list) {
  if (!list || !list.length) return '<span class="wl-nil">—</span>';
  return list.map(s => {
    const ai = s.kind === 'ai', tool = s.kind === 'tool';
    const kind = ai ? 'ai' : tool ? 'sw' : 'code';
    const m = idMeta(s.name, kind);
    return `<span class="wl-who" title="${esc((ai ? 'AI · ' : tool ? '' : '代码 · ') + s.name)}">`
      + idBadge({ name: s.name, kind }, 'xs')
      + `<b style="color:${idColor(m)}">${esc(s.name)}</b></span>`;
  }).join('');
}
/* 一条记录要跳到哪儿：data-go 挂在行上，点行就开；带 ×N 按钮的行，按钮优先。
   同页锚点（#card=trends）只滚不动标签。链接由服务端算好（看 dash.py::_go）——
   端口不在前端抄第二份。 */
function wlGoAttr(link) {
  if (!link || !link.url) return '';
  return ` data-go="${esc(link.url)}"` + (link.app ? ` data-goapp="${esc(link.app)}"` : '')
    + (link.same ? ' data-gosame="1"' : '') + (link.ext ? ' data-goext="1"' : '');
}
/* 一条记录能不能「展开看详情」：有子任务，或者标题/说明长到一行放不下。52 / 34 这两个数是按卡片实际宽度估的 —— 短于它的展开反而像「点了没反应」。
   模式 / 专家不单算：它们后端已经写进 detail 那行了。只有「技能 / 连接器」
   这种 expand 才看得到的东西，才值得为它多出一个可点的箭头。 */
function wlCanXp(it) {
  const f = it.facets || {};
  return !!((it.children && it.children.length)
    || (f.skills && f.skills.length) || (f.connectors && f.connectors.length)
    || (it.detail && it.detail.length > 52)
    || (it.task && it.task.length > 34));
}
/* 行尾的「打开成果」。以前这个 ↗ 只是个装饰、点击靠整行承载，结果把
   「点行看详情」整个顶掉了。现在它自己是按钮：点它才跳，点行只展开。
   地址仍由服务端算（dash.py::_go），前端不抄第二份。 */
function wlGoBtn(link) {
  if (!link || !link.url) return '';
  return `<button type="button" class="wl-go" data-wlgo="1" data-go="${esc(link.url)}"`
    + (link.app ? ` data-goapp="${esc(link.app)}"` : '')
    + (link.same ? ' data-gosame="1"' : '')
    + ` title="${link.pg ? '打开这个插件（新标签页）'
      : link.ext ? '打开原链接（这条没存成，点开自己再试一次）' : '打开这次的成果（图集 / 文章）'}"`
    + ` aria-label="打开成果">↗</button>`;
}
/* 展开/收起详情的小三角。挂在标题后面：不占一行的宽度，也不会跟 ↗ 打架 */
function wlXpBtn(id, open) {
  return `<button type="button" class="wl-xp" data-wlkid="${esc(id)}"`
    + ` aria-expanded="${open ? 'true' : 'false'}"`
    + ` title="${open ? '收起详情' : '展开详情（子任务 + 完整说明）'}">${open ? '▴' : '▾'}</button>`;
}
/* 任务前面那颗插件名（中台卡专用）：item 带 plugin 才画。名字从
   worklog.plugins 里查 —— 后端 plugins.json 改了名，这里跟着变，不写死。 */
let PK_NAMES = {};
function wlPgTag(it) {
  const pid = it && it.plugin;
  if (!pid) return '';
  const name = PK_NAMES[pid];
  if (!name) return '';
  return `<span class="wl-pg${pid === 'pocket' ? ' self' : ''}" title="${esc(name)}">`
    + `${esc(name)}</span>`;
}
/* ---- 进行中那条进度 ---- 
   数据里没有「一共几步」这种东西（模型自己也不知道还剩几步），所以这根条
   不假装知道百分比，它量的是**这一轮真走了多久**：后端 `t0` 是这轮的第一条
   日志时间，`secs` / 步数是它到此刻的真值；尺子取同客户端 + 同模型已经收尾
   的那些轮次的中位时长。于是「同一个人做同一类活，通常 6 分钟」这件事成了
   分母，条走到头就是「比平时久了」，而不是跳到 100% 假装干完了。
   颜色同理不写死：左端 client、右端模型，取的是 idMeta 里那两家官方色。 */
function wlStepN(it) {
  return (it.children || []).length + Number(it.more_steps || 0);
}
function wlPct(a, p) {
  if (!a.length) return 0;
  const s = a.slice().sort((x, y) => x - y);
  return s[Math.min(s.length - 1, Math.floor(s.length * p))];
}
function wlAiOf(it) {
  return (it.sources || []).find(s => s.kind === 'ai') || null;
}
/* 已经收尾的那些轮次：本机工作用 worklog.host，口袋那张卡用 worklog.items，
   两边都收进来当样本（它们本来就是同一本账的两半）。 */
function wlBasePool() {
  const w = (S && S.worklog) || {};
  return ((w.host || []).concat(w.items || []))
    .filter(it => it && it.status !== 'run' && Number(it.secs) > 0);
}
function wlRunBase(it) {
  const pool = wlBasePool();
  const cl = whClientName(it);
  const mdl = (wlAiOf(it) || {}).name || '';
  const sameMdl = x => String((wlAiOf(x) || {}).name || '') === String(mdl);
  // 模型那一层优先：同一个 agent 换个模型，时长能差两三倍，混在一起算尺子没有意义。
  // 尺子取 75 分位而不是中位数：中位数一半的轮次都会被判「超时」，那条「跑久了」
  // 的状态就永远亮着，等于没有信息。四分之三的活都在这个时长内收尾 —— 越过它
  // 才算真拖长了。
  const modelPool = pool.filter(x => whClientName(x) === cl && sameMdl(x));
  let g = modelPool;
  if (g.length < 3) g = pool.filter(x => whClientName(x) === cl);
  if (g.length < 3) return null;
  return {
    secs: Math.max(45, wlPct(g.map(x => Number(x.secs)), 0.75)),
    n: g.length,
    byModel: g === modelPool,
  };
}
/* 一行「执行者 × 模型」的品牌色（白天/深色各一份）。进度条和「进行中」那一行
   共用它 —— 两处各算一遍迟早走岔。 */
function wlRunTint(it) {
  const cl = whClientName(it);
  const ai = wlAiOf(it);
  const paint = (n, kind, dk) => _idPaint(idMeta(n, kind), 0, dk);
  const a1 = paint(cl, 'sw', false), a2 = paint(cl, 'sw', true);
  const b1 = ai ? paint(ai.name, 'ai', false) : a1;
  const b2 = ai ? paint(ai.name, 'ai', true) : a2;
  return `--al:${a1};--ad:${a2};--bl:${b1};--bd:${b2}`;
}
function wlRunBar(it) {
  const cl = whClientName(it);
  const ai = wlAiOf(it);
  // 一对品牌色（白天 / 深色），跟执行者那两枚徽标同一个 idMeta 规则
  const paint = (n, kind, dk) => _idPaint(idMeta(n, kind), 0, dk);
  const a1 = paint(cl, 'sw', false), a2 = paint(cl, 'sw', true);
  const b1 = ai ? paint(ai.name, 'ai', false) : a1;
  const b2 = ai ? paint(ai.name, 'ai', true) : a2;
  const style = wlRunTint(it);
  const steps = wlStepN(it);
  const base = wlRunBase(it);
  const t0 = Number(it.t0 || 0);
  const el = t0 > 0 ? Math.max(0, (Date.now() - t0) / 1000) : Number(it.secs || 0);
  if (!base || !el) {
    return `<div class="wl-runbar u" style="${style}" role="progressbar" aria-label="进行中`
      + (steps ? `，第 ${steps} 步` : '') + `，" title="正在跑`
      + (steps ? ` · 第 ${steps} 步` : '') + ' · 还没有同类记录可比，先按不定长显示"><i></i></div>';
  }
  const p = el / base.secs;
  const pct = Math.min(0.97, Math.max(0.06, p));
  const ruler = (base.byModel ? '同模型' : '同客户端') + '近 ' + base.n + ' 轮的 3/4 在 '
    + wlDur(Math.round(base.secs)) + ' 内收尾';
  const tip = (steps ? `第 ${steps} 步 · ` : '') + '已跑 ' + wlDur(Math.round(el))
    + ' · ' + ruler + '（' + Math.round(p * 100) + '%）'
    + (p >= 1 ? ' · 已经比平时久了' : '');
  // aria-label 不带秒数：它每秒都在变，读屏软件会把整句重念一遍；进度由
  // aria-valuenow 承载，秒数留给鼠标悬停的 title
  const label = '进行中' + (steps ? '，第 ' + steps + ' 步' : '') + '，' + ruler;
  return `<div class="wl-runbar${p >= 1 ? ' late' : ''}" data-rbb="${Math.round(base.secs)}"`
    + ` data-rt0="${t0}" style="${style};--p:${(pct * 100).toFixed(1)}%"`
    + ` role="progressbar" aria-valuemin="0" aria-valuemax="100"`
    + ` aria-valuenow="${Math.round(pct * 100)}" aria-label="${esc(label)}"`
    + ` title="${esc(tip)}"><i></i></div>`;
}
function wlRowHTML(it, day) {
  const id = it.id || ('k' + it.start + it.task);
  const n = it.count || 0;
  const st = it.status || 'ok';
  const lk = (it.link && it.link.url) ? it.link : null;
  const hasKids = !!(it.children && it.children.length);
  const canXp = wlCanXp(it);
  const open = canXp && wlExpanded.has(id);
  const kids = (open && hasKids) ? `<div class="wl-kids">${it.children.map(k => {
      const kl = (k.link && k.link.url) ? k.link : null;
      return `
      <div class="wl-kid${kl ? ' go' : ''}"${wlGoAttr(kl)}><span>${esc(wlTimeIn(k.start, day))}</span>
        <span class="kd">${esc(k.detail || '—')}</span></div>`;
    }).join('')}</div>` : '';
  const dur = n > 1 ? '' : wlDur(it.secs);
  let t = `<b>${esc(wlTimeIn(it.start || it.end, day))}</b>`;
  if (it.start && it.end && it.end !== it.start) t += `<span>→ ${esc(wlTimeIn(it.end, day))}</span>`;
  if (dur) t += `<em class="wl-dur-m">· ${esc(dur)}</em>`;
  // 合并条（×N）不显示时长：区间里可能空了几小时，算出来的「跨度」不是工时
  return `<div class="wl-row${st === 'run' ? ' run' : ''}${canXp ? ' xp' : ''}${lk ? ' go' : ''}${open ? ' exp' : ''}"`
    + (st === 'run' ? ` style="${wlRunTint(it)}"` : '')
    + (canXp ? ` data-wlx="${esc(id)}"` : '') + wlGoAttr(lk) + (lk && lk.ext ? ` title="${esc(lk.url)}"` : '') + `>
    <div class="wl-cst"><span class="wl-st ${esc(st)}"><i></i>${WL_ST[st] || ''}</span></div>
    <div class="wl-ctask">
      <div class="wl-t1">
        ${wlPgTag(it)}
        <span class="wl-task" title="${esc(it.task)}">${esc(it.task)}</span>
        ${n > 1 ? `<button type="button" class="wl-cnt" data-wlkid="${esc(id)}"
           title="${open ? '收起' : '展开'}这 ${n} 次${it.first ? '（今天最早 ' + esc(wlTime(it.first)) + '）' : ''}">×${n}${open ? ' ▾' : ' ▸'}</button>`
          : (canXp ? wlXpBtn(id, open) : '')}
        ${wlGoBtn(lk)}
      </div>
      ${it.detail ? `<div class="wl-t2${open ? ' full' : ''}" title="${esc(it.detail)}">${esc(it.detail)}</div>` : ''}
      ${st === 'run' ? wlRunBar(it) : ''}
    </div>
    <div class="wl-cwho">${wlWho(it.sources)}</div>
    <div class="wl-ctime">${t}</div>
    <div class="wl-cdur">${dur || '—'}</div>
    ${kids}
  </div>`;
}
/* 流水视图的一行：时间 / 竖轨圆点 / 任务。跟表格视图共用同一份 it，
   所以 ×N 展开、筛选、搜索两边行为完全一致，只是长相加排法不同。 */
function wlFlowRowHTML(it) {
  const id = it.id || ('k' + it.start + it.task);
  const n = it.count || 0, st = it.status || 'ok';
  const lk = (it.link && it.link.url) ? it.link : null;
  const open = wlExpanded.has(id) && it.children && it.children.length;
  const dur = n > 1 ? '' : wlDur(it.secs);
  const range = (it.start && it.end && it.end !== it.start)
    ? '起 ' + wlTime(it.start) + ' · 止 ' + wlTime(it.end) : '';
  const hasKids = !!(it.children && it.children.length);
  const canXp = wlCanXp(it);
  const xp = canXp && wlExpanded.has(id);
  const kids = (xp && hasKids) ? `<div class="wl-fkids">${it.children.map(k => {
      const kl = (k.link && k.link.url) ? k.link : null;
      return `
      <div class="wl-kid${kl ? ' go' : ''}"${wlGoAttr(kl)}><span>${esc(wlTime(k.start))}</span>
        <span class="kd">${esc(k.detail || '—')}</span></div>`;
    }).join('')}</div>` : '';
  return `<div class="wl-fr${st === 'run' ? ' run' : ''}${canXp ? ' xp' : ''}${lk ? ' go' : ''}${xp ? ' exp' : ''}"`
    + (canXp ? ` data-wlx="${esc(id)}"` : '') + wlGoAttr(lk) + (lk && lk.ext ? ` title="${esc(lk.url)}"` : '') + `>
    <div class="wl-ft"${range ? ` title="${esc(range)}"` : ''}>${esc(wlTime(it.start || it.end))}</div>
    <div class="wl-frail"><i class="${esc(st)}"></i></div>
    <div class="wl-fbody">
      <div class="wl-line1">
        <span class="wl-st ${esc(st)}"><i></i>${WL_ST[st] || ''}</span>
        ${wlPgTag(it)}
        <span class="wl-task" title="${esc(it.task)}">${esc(it.task)}</span>
        ${n > 1 ? `<button type="button" class="wl-cnt" data-wlkid="${esc(id)}"
           title="${xp ? '收起' : '展开'}这 ${n} 次${it.first ? '（今天最早 ' + esc(wlTime(it.first)) + '）' : ''}">×${n}${xp ? ' ▾' : ' ▸'}</button>`
          : (canXp ? wlXpBtn(id, xp) : '')}
        ${wlGoBtn(lk)}
        <span class="wl-fmeta">
          ${(it.sources || []).length ? `<span class="wl-fwho">${wlWho(it.sources)}</span>` : ''}
          ${dur ? `<span class="wl-fdur">${esc(dur)}</span>` : ''}
        </span>
      </div>
      ${it.detail ? `<div class="wl-t2${xp ? ' full' : ''}" title="${esc(it.detail)}">${esc(it.detail)}</div>` : ''}
      ${st === 'run' ? wlRunBar(it) : ''}
      ${kids}
    </div>
  </div>`;
}
function applyWlView() {
  const card = document.querySelector('.wlog');
  if (card) card.dataset.view = wlView;
  document.querySelectorAll('#wlView button').forEach(b => {
    b.classList.toggle('on', b.dataset.wlv === wlView);
    b.setAttribute('aria-pressed', b.dataset.wlv === wlView ? 'true' : 'false');
  });
}
function setWlView(v) {
  wlView = (v === 'flow') ? 'flow' : 'table';
  applyWlView();
  try { localStorage.setItem('dash_wlview', wlView); } catch (e) { /* 忽略 */ }
  renderWorklog();
}
/* 插件筛选条：名单和条数全来自 worklog.plugins（后端按 _工作台/plugins.json 现读，
   加一个插件这里自动多一颗）。还没出过活的插件也留一颗、条数空着 —— 点进去会说
   「XX 还没有工作记录」，总比「插件明明装了，卡片里却找不到入口」清楚。 */
function renderPKPlug(w) {
  const box = $('pkPlug');
  if (!box) return;
  const list = (w && w.plugins) || [];
  if (wlPlugin !== 'all' && !list.some(p => p.id === wlPlugin)) wlPlugin = 'all';
  const allN = ((w && w.items) || []).length;
  const chips = [{ id: 'all', name: '全部', n: allN }]
    .concat(list.map(p => ({ id: p.id, name: p.name, n: p.n })));
  setHTML(box, chips.map(c =>
    `<button type="button" class="wl-tab${c.id === wlPlugin ? ' on' : ''}"`
    + ` data-pkpg="${esc(c.id)}" aria-pressed="${c.id === wlPlugin}">`
    + `<span class="d"></span>${esc(c.name)}<span class="n">${c.n || ''}</span></button>`).join(''));
}
function renderWorklog() {
  const w = (S && S.worklog) || { items: [], total: 0 };
  const all = w.items || [];
  // 插件名表：任务前那颗标签和筛选条都靠它 —— 一个 id → 名字的映射，
  // 后端从 plugins.json 读出来，页面不写死任何插件名。
  PK_NAMES = {};
  (w.plugins || []).forEach(p => { PK_NAMES[p.id] = p.name; });
  renderPKPlug(w);
  const isAi = (it) => (it.sources || []).some(s => s.kind === 'ai');
  // 两把筛子：插件先筛一道，状态/搜索在筛出来的这堆里数 —— 选了「虫巢」，
  // 上面那个「失败 3」就该是虫巢的失败数，不是全中台的。
  const pgOf = (it) => it.plugin || 'pocket';
  const scope = wlPlugin === 'all' ? all : all.filter(it => pgOf(it) === wlPlugin);
  $('wlNAll').textContent = scope.length || '';
  $('wlNRun').textContent = scope.filter(it => it.status === 'run').length || '';
  $('wlNFail').textContent = scope.filter(it => it.status === 'fail').length || '';
  $('wlNAi').textContent = scope.filter(isAi).length || '';
  $('wlStat').textContent = w.at ? w.at.slice(11, 16) + ' 更新' : '—';

  const match = wlFilter === 'run' ? (it => it.status === 'run')
    : wlFilter === 'fail' ? (it => it.status === 'fail')
      : wlFilter === 'ai' ? isAi : (() => true);
  const q = wlQuery.trim().toLowerCase();
  const hit = (it) => !q || [it.task, it.detail].concat((it.sources || []).map(s => s.name))
    .join(' ').toLowerCase().indexOf(q) >= 0;
  const list = scope.filter(it => match(it) && hit(it));

  const pgName = wlPlugin === 'all' ? '' : (PK_NAMES[wlPlugin] || wlPlugin);
  const empty = `<div class="wl-empty">${
    q ? '没搜到「' + esc(wlQuery.trim()) + '」'
      : wlFilter === 'all' ? (pgName ? pgName + ' 还没有工作记录' : '还没有工作记录')
        : wlFilter === 'run' ? (pgName ? pgName + ' 现在没有在跑的任务' : '现在没有在跑的任务')
          : wlFilter === 'fail' ? (pgName ? pgName + ' 没有失败的记录' : '没有失败的记录')
            : (pgName ? pgName + ' 还没有 AI 参与的记录' : '还没有 AI 参与的记录')}</div>`;
  let html = '';
  if (wlView === 'flow') {
    // 流水不分组：本来就是一串按时序排的事，再加日期条反而把它切碎
    const vis = wlOpen ? list : list.slice(0, WL_PAGE);
    html = vis.length ? `<div class="wl-flow">${vis.map(wlFlowRowHTML).join('')}</div>` : empty;
  } else {
    // 先分组再按行数截断：组头只出现在「确实还有行要显示」的位置，
    // 否则收起时会留下一个光秃秃的日期条
    const order = [], byDay = new Map();
    list.forEach(it => {
      const k = wlDayKey(it);
      if (!byDay.has(k)) { byDay.set(k, []); order.push(k); }
      byDay.get(k).push(it);
    });
    let left = wlOpen ? Infinity : WL_PAGE;
    order.forEach(k => {
      if (left <= 0) return;
      const rows = byDay.get(k), vis = rows.slice(0, left);
      if (!vis.length) return;
      left -= vis.length;
      html += `<div class="wl-day"><span>${esc(wlDayLabel(k))}</span><span class="ln"></span>`
        + `<span class="ct">${rows.length} 条</span></div>` + vis.map(it => wlRowHTML(it, k)).join('');
    });
    html = html || empty;
  }
  setHTML($('wlList'), html);

  const more = $('wlMore');
  more.hidden = list.length <= WL_PAGE;
  more.textContent = wlOpen ? '收起列表' : `展开全部 ${list.length} 条`;
  document.querySelectorAll('#wlTabs .wl-tab').forEach(b => {
    b.classList.toggle('on', b.dataset.wl === wlFilter);
  });
}

/* ---- 工作流水（半年档案） ----
   数据分两段：/api/dash 的 flow 只给摘要（月份 + 总数 + 最近两天），
   点开某个月才拉 /api/flow?month= 拿整月 —— 近千条不该跟着每分钟的刷新走。
   勾选只发「哪一条 + 变成什么」，服务端只改那一条并重铺当月 md。 */
let FW = { month: '', days: [], undated: [], cat: 'all', q: '', open: false,
           loaded: '', mtime: 0, loading: false, loadingAt: 0 };
const FW_PAGE = 3;                 // 默认铺最近 3 天，再多点「展开整月」
const FW_ORDER = ['墨禽', '墨一', '墨襄', '炽奔', '行程', '装修', '墨鱼', '墨跖', '其他'];

function fwMonthMeta(m) {
  const list = (S && S.flow && S.flow.months) || [];
  return list.find(x => x.month === m) || { month: m, items: 0, open: 0 };
}

function fwRenderMonths() {
  const list = (S && S.flow && S.flow.months) || [];
  if (!list.length) {
    setHTML($('fwMonths'), '<span class="fw-hint">还没导入流水</span>');
    return;
  }
  const all = (S && S.flow && S.flow.items) || 0;
  const head = `<button type="button" class="wl-tab${FW.month === 'all' ? ' on' : ''}"`
    + ` data-fwm="all" title="全部 ${all} 条：跨月看未完成 / 搜关键词">全部<span class="n">${all}</span></button>`;
  setHTML($('fwMonths'), head + list.map(m => {
    const lab = m.month ? (+m.month.slice(5)) + '月' : '—';
    return `<button type="button" class="wl-tab${m.month === FW.month ? ' on' : ''}"`
      + ` data-fwm="${esc(m.month)}" title="${esc(m.month)}：${m.items || 0} 条，未完成 ${m.open || 0}">`
      + `${lab}<span class="n">${m.items || 0}</span></button>`;
  }).join(''));
}

/* 一条记录是什么：服务端已标 kind，旧数据按文字兜底 */
function fwKind(it) {
  if (it.kind) return it.kind;
  const t = String(it.text || '').trim();
  if ((it.cat || '') === '行程' || t.indexOf('行程') === 0) return 'trip';
  return 'task';
}

function fwRenderCats() {
  const cnt = Object.create(null);
  let open = 0, all = 0;
  FW.days.forEach(d => (d.items || []).forEach(it => {
    // 板块/子板块只是分类，不是待办；行程是日程，单独成筛选项但不进「未完成」
    if (fwKind(it) === 'group') return;
    all++;
    if (fwKind(it) === 'task' && it.done === false) open++;
    const c = it.cat || '其他';
    cnt[c] = (cnt[c] || 0) + 1;
  }));
  const keys = FW_ORDER.filter(k => cnt[k])
    .concat(Object.keys(cnt).filter(k => FW_ORDER.indexOf(k) < 0));
  const chips = [
    `<button type="button" class="wl-tab${FW.cat === 'all' ? ' on' : ''}" data-fwc="all"><span class="d"></span>全部<span class="n">${all}</span></button>`,
    `<button type="button" class="wl-tab${FW.cat === 'open' ? ' on' : ''}" data-fwc="open"><span class="d"></span>未完成<span class="n">${open}</span></button>`,
  ];
  keys.forEach(k => chips.push(
    `<button type="button" class="wl-tab${FW.cat === k ? ' on' : ''}" data-fwc="${esc(k)}">${esc(k)}<span class="n">${cnt[k]}</span></button>`));
  setHTML($('fwCats'), chips.join(''));
}

function fwText(t) {
  let s = esc(t).replace(/==([^=]+)==/g, '<mark>$1</mark>');
  // 手写底稿里一半的 == 没写收尾，从 == 一直高亮到行尾总比露出两个等号好
  s = s.replace(/==([^=]+)$/, '<mark>$1</mark>');
  return s;
}

/* 行程那条原文就写着「行程：xxx」，后面还挂个「行程」徽章会读成两遍 */
function txText(it, kd) {
  const t = String(it.text || '');
  return kd === 'trip' ? t.replace(/^行程\s*[:：]\s*/, '') : t;
}

/* 一天的标题行 + 条目。抽成函数是因为「AI项目 / 重要待办事项」这种没日期的
   小节要共用同一套渲染，只是标题位显示小节名而不是日期。 */
function fwDayBlock(d, flat, undTitle) {
  const dt = new Date(d.date + 'T00:00:00');
  const wd = isNaN(dt.getTime()) ? '' : '日一二三四五六'[dt.getDay()];
  const items = d.items || [];
  const tasks = items.filter(it => fwKind(it) === 'task');
  const left = tasks.filter(it => it.done === false).length;
  const trips = items.filter(it => fwKind(it) === 'trip').length;
  const name = undTitle || `${esc(d.date.slice(5).replace('-', '/'))} 周${wd}`;
  const head = `<div class="fw-day${undTitle ? ' fw-und' : ''}"><span>${name}</span>`
    + '<span class="ln"></span>'
    + `<span class="ct">${tasks.length} 条${trips ? ' · ' + trips + ' 行程' : ''}`
    + `${left ? ' · <b>未完成 ' + left + '</b>' : ''}</span></div>`;
  const rows = items.map((it, i) => {
    const lv = flat ? 0 : (it.level || 0);
    const nx = items[i + 1];
    const kd = fwKind(it);
    // 分组标题：服务端标了 group（板块/子板块），或后面紧跟着更深一层
    const grp = kd === 'group' || (!flat && lv === 0 && nx && (nx.level || 0) > 0);
    const done = it.done === true;
    // 三态：1 已完成 / 0 明确未完成 / 空 = 只是记录，当初没打勾。
    const st = done ? 1 : (it.done === false ? 0 : '');
    const pad = `padding-left:calc(15px + ${lv * 14}px)`;
    // 无日期小节里全是「其他」，徽章没信息量，不画
    const tag = (!undTitle && !flat && lv === 0 && it.cat && it.cat !== String(it.text || '').trim())
      ? `<span class="fw-cat">${esc(it.cat)}</span>` : '';
    // 板块名 → 横杠；行程 → 小钟（日程不是待办，不给勾）；其余才是任务勾选框
    const mark = grp ? '<i class="fw-gdot" aria-hidden="true"></i>'
      : (kd === 'trip' ? '<i class="fw-tdot" aria-hidden="true" title="行程：日程，不是待办"></i>'
        : `<button type="button" class="fw-bx" data-fwid="${esc(it.id)}" data-fwdone="${st}"`
          + ` aria-pressed="${done}" aria-label="标记完成"`
          + ` title="${done ? '已完成' : (it.done === false ? '未完成' : '只是记录：原文没打勾')}"`
          + `>${IC.check}</button>`);
    return `<div class="fw-it${done ? ' done' : ''}${grp ? ' fw-grp' : ''}`
      + `${kd === 'trip' ? ' trip' : ''}" style="${pad}">`
      + mark
      + `<div class="fw-tx">${fwText(txText(it, kd))}${tag}</div></div>`;
  }).join('');
  return head + rows;
}

/* 没日期的小节（AI项目 / 重要待办事项）跟着筛选走，但排在日历之后 */
function fwUndatedBlocks(flat, q) {
  return (FW.undated || []).map(u => {
    const items = (u.items || []).filter(it => {
      if (FW.cat === 'open' && it.done !== false) return false;
      if (FW.cat !== 'all' && FW.cat !== 'open' && (it.cat || '其他') !== FW.cat) return false;
      if (q && (it.text || '').indexOf(q) < 0) return false;
      return true;
    });
    if (!items.length) return '';
    return fwDayBlock({ date: '', items }, flat, esc(u.title || '未归类'));
  }).join('');
}

function fwRenderBody() {
  const body = $('fwBody');
  if (!FW.days.length && !(FW.undated || []).length) {
    setHTML(body, '<div class="wl-empty">这个月没有记录</div>');
    $('fwHint').textContent = '';
    $('fwMore').hidden = true;
    return;
  }
  const q = FW.q.trim();
  // 按板块筛 / 搜索时子树是断的，缩进没有意义，一律平铺
  const flat = FW.cat !== 'all' || !!q;
  const days = FW.days.map(d => ({
    date: d.date,
    items: (d.items || []).filter(it => {
      if (FW.cat === 'open' && it.done !== false) return false;
      if (FW.cat !== 'all' && FW.cat !== 'open' && (it.cat || '其他') !== FW.cat) return false;
      if (q && (it.text || '').indexOf(q) < 0) return false;
      return true;
    }),
  })).filter(d => d.items.length).reverse();

  // 判空看「有没有东西」，报数只报任务 —— 只有行程的一天不该被说成「有 1 条」
  const total = days.reduce((n, d) => n + d.items.length, 0);
  const nTask = days.reduce((n, d) => n + d.items.filter(it => fwKind(it) === 'task').length, 0);
  const nTrip = days.reduce((n, d) => n + d.items.filter(it => fwKind(it) === 'trip').length, 0);
  const vis = FW.open ? days : days.slice(0, FW.month === 'all' ? 2 : FW_PAGE)   // 全部视图一天动辄十来条，只铺两天;
  const undHtml = fwUndatedBlocks(flat, q);
  if (!total && !undHtml) {
    setHTML(body, `<div class="wl-empty">${q ? '没搜到「' + esc(q) + '」' : '这个筛选项下没有记录'}</div>`);
    $('fwHint').textContent = '';
    $('fwMore').hidden = true;
    return;
  }

  setHTML(body, vis.map(d => fwDayBlock(d, flat)).join('') + undHtml);

  const undN = (FW.undated || []).reduce((n, u) => n + (u.items || []).length, 0);
  $('fwHint').textContent = `${vis.length} / ${days.length} 天 · ${nTask} 条`
    + (nTrip ? ` · ${nTrip} 行程` : '')
    + (undN ? ` · 另有 ${FW.undated.length} 个长期清单` : '');
  const more = $('fwMore');
  more.hidden = days.length <= FW_PAGE;
  more.textContent = FW.open ? '收起' : `展开整月 ${days.length} 天`;
}

async function loadFlow(month) {
  if (!month) return;
  if (FW.loading) {
    if (Date.now() - (FW.loadingAt || 0) < 30000) return;   // 同上：锁要看门狗
    FW.loading = false;
  }
  FW.loading = true; FW.loadingAt = Date.now();
  FW.loaded = month;                    // 先占位，防止每分钟的刷新手贱重拉
  try {
    const d = await api('/api/flow?month=' + encodeURIComponent(month));
    FW.month = d.month || month;
    FW.days = d.days || [];
    FW.undated = d.undated || [];
    FW.open = false;
    FW.loaded = FW.month;
    fwRenderMonths(); fwRenderCats(); fwRenderBody();
  } catch (e) {
    FW.loaded = '';
    setHTML($('fwBody'), `<div class="wl-empty">读不到流水：${esc(e.message)}</div>`);
  } finally {
    FW.loading = false;                 // 无论成败都要放开，否则之后再也不会重拉
  }
}

function renderFlow() {
  const f = (S && S.flow) || {};
  $('fwStat').textContent = f.missing || !f.items
    ? '还没导入流水'
    : `${f.items} 条 · 未完成 ${f.open || 0}`;
  if (!FW.month && f.months && f.months[0]) FW.month = f.months[0].month;
  fwRenderMonths();
  // 底稿 md 的 mtime 一变就重拉一次 —— 文件存盘后卡片自己跟上，不用手动刷新
  const mt = Number(f.src_mtime || 0);
  const stale = !!mt && mt !== FW.mtime;
  if (stale) FW.mtime = mt;
  if (FW.month && !FW.loading && (FW.loaded !== FW.month || stale)) loadFlow(FW.month);
  else if (!FW.loading) { fwRenderCats(); fwRenderBody(); }
}

async function fwToggle(btn) {
  const id = btn.dataset.fwid;
  const next = btn.dataset.fwdone !== '1';
  const apply = (v) => {
    // 「未完成」只认明确标了未完成的（done === false）：null ↔ true 一进一出，
    // 数字不该动。之前一律 v ? -1 : +1，把「只是记录」的条目也当成了欠账。
    const was = btn.dataset.fwdone;
    const delta = (v ? 0 : 1) - (was === '0' ? 1 : 0);
    btn.dataset.fwdone = v ? 1 : 0;
    btn.setAttribute('aria-pressed', String(v));
    btn.closest('.fw-it').classList.toggle('done', v);
    FW.days.forEach(d => (d.items || []).forEach(it => { if (it.id === id) it.done = v; }));
    const meta = fwMonthMeta(FW.month);
    if (S && S.flow) {
      S.flow.open = Math.max(0, (S.flow.open || 0) + delta);
      meta.open = Math.max(0, (meta.open || 0) + delta);
      $('fwStat').textContent = `${S.flow.items} 条 · 未完成 ${S.flow.open}`;
    }
  };
  apply(next);
  try {
    await api('/api/flow', { method: 'POST', body: JSON.stringify({ id, done: next }) });
  } catch (e) {
    apply(!next);                       // 没写进去就退回去，别让人以为勾上了
    toast('勾选没保存上：' + e.message);
  }
}

/* ---- 本机工作（右卡） ----
   数据是 worklog.host：各 AI 客户端每轮一条、pocket 一天一条、补记的几条。
   执行者一律写「客户端 + 模型」两行 —— 只写模型说明不了是哪个软件在跑，
   以后换成 Trae / Cherry，光看 DeepSeek-v3 也认不出换过工具。
   两种视图（表格 / 流水）与左卡同一套思路：同一份数据、同一套筛选，只换排法。 */
let whFilter = 'all', whOpen = false;
const WH_PAGE = 5;      // 右卡表格行比左卡高一点（执行者占两行），5 行正好等高
// 视图记在这台浏览器里（同左卡：稳定的阅读偏好，跟着人走不合适）
/* 2026-11-21：第三档「资源」视图已砍（它和巡检「这台机器」整块重复，
   机器数据现在只在本机工作卡头的两枚胶囊 + 巡检页两处）。
   老浏览器里存过 'res' 的，这里直接落回表格，不至于进来是一张空卡。 */
/* 四档：table 表格 / flow 流水 / who 谁在干活 / tasks 任务清单。
   2026-11-21 两次归并：原来的「资源」视图砍掉，位置先给「谁在干活」，
   再把独立的「任务清单」卡也并进来当第四档 —— 它们讲的都是「这台机器在干什么」，
   分成两张卡只是历史原因（一张吃 worklog、一张吃 /api/tasks）。 */
let whView = 'table';
const WH_VIEWS = ['table', 'flow', 'who', 'tasks', 'smart'];
try {
  const v = localStorage.getItem('dash_whview');
  if (WH_VIEWS.includes(v)) whView = v;
} catch (e) { /* 隐私模式下 localStorage 会抛 */ }

/* 客户端 ＝ 谁在跑（WorkBuddy / Cherry Studio / pocket / 手记）。
   服务端保证这一栏永远有值：机器读的填客户端名，人自己记的填「手记」，
   所以这里不需要再兜底成「未标来源」。 */
function whKind(it) { return it.client || '手记'; }
function whClientName(it) { return it.client || '手记'; }
/* 模型名：有 AI 就是模型；纯脚本的补记退回脚本名；pocket 那种压根没有 */
function whModel(it) {
  const s = it.sources || [];
  const ai = s.find(x => x.kind === 'ai');
  if (ai) return ai.name;
  const code = s.find(x => x.kind === 'code');
  return code ? code.name : '';
}
/* 模型名只认得全名才叫信息，半宽卡里 126px 装不下「DeepSeek-V4.1-Flash」。
   显示用短名，完整名留在 title / 搜索里 —— 既不丢信息，也不把任务列挤没。 */
function whShortModel(name) {
  const n = String(name || '').trim();
  if (!n) return '';
  const low = n.toLowerCase();
  if (low.includes('deepseek')) {
    const m = n.match(/v?(\d+(?:\.\d+)?)/);
    return 'DS' + (m ? '-' + m[1] : '');
  }
  if (low.includes('hunyuan') || /^hy[\d-]/i.test(n)) {
    return 'HY' + ((n.match(/\d+/) || [''])[0])
      + (/free/i.test(n) ? ' Free' : /flash/i.test(n) ? ' Flash' : '');
  }
  if (/^glm/i.test(n)) {
    const m = n.match(/(\d+(?:\.\d+)?)/);
    return 'GLM' + (m ? ' ' + m[1] : '') + (/flash/i.test(n) ? ' Flash' : '');
  }
  if (/^claude/i.test(n)) {
    const m = n.match(/([\d.]+)/);
    return 'Claude' + (m ? ' ' + m[1] : '');
  }
  return n.length > 12 ? n.slice(0, 11) + '…' : n;
}
/* 模型配色：跟进程卡、口袋卡共用 idMeta 那张品牌表 —— Claude 在哪儿都是同一个橙，
   DeepSeek 在哪儿都是同一个靛蓝。表里没有的模型按名字哈希落到同一色环上。 */
function whModelHue(name) { return idMeta(name, 'ai').h; }
function whModelStyle(name) { return name ? idVars(name, 'ai') : ''; }
function whTok(n) {
  n = Number(n || 0);
  if (!n) return '—';
  if (n >= 1e8) return (n / 1e8).toFixed(1) + '亿';
  if (n >= 1e4) return (n / 1e4).toFixed(n >= 1e6 ? 0 : 1) + '万';
  return String(n);
}
function whProject(it) {
  return String(it.project || '').trim() || '—';
}
/* project 有时就是一串目录时间戳（WorkBuddy 的 space 目录 2026_11_20_01-49-36），
   而行首时间列已经把日期写过了，再印一遍就是同一句话说两遍。这里把名字里的
   日期层剥掉，剥完不剩东西就整格不写。
   根子在解析层 dash.py 的 _proj_of()，这段是兜底：那边改了、服务还没重启的时候
   页面也不该冒出来两个日期。 */
const WH_DATE_STAMP = /\d{4}[-_]\d{1,2}[-_]\d{1,2}(?:[-_ T]\d{1,2}[-:]\d{2}(?:[-:]\d{2})?)?/;
function whProjName(it) {
  const p = whProject(it);
  if (!p || p === '—' || p === whClientName(it)) return '';
  const q = p.replace(WH_DATE_STAMP, '').replace(/^[-_\s]+|[-_\s]+$/g, '');
  return q.length > 1 ? q : '';
}
/* 执行者那一格：客户端在上、模型在下，各带一枚 13px 徽标。短名显示、全名在 title。 */
function whWhoRows(it) {
  const src = it.sources || [];
  const ai = src.find(x => x.kind === 'ai');
  const code = src.find(x => x.kind === 'code');
  const use = ai || code;
  const cname = whClientName(it);
  return `<span class="wh-s tool"${idVars(cname, 'sw')} title="客户端：${esc(cname)}">`
    + idBadge({ name: cname, kind: 'sw' }, 'xs') + `<em>${esc(cname)}</em></span>`
    + (use ? `<span class="wh-s ai"${idVars(use.name, ai ? 'ai' : 'code')}`
      + ` title="${ai ? '模型' : '脚本'}：${esc(use.name)}">`
      + idBadge({ name: use.name, kind: ai ? 'ai' : 'code' }, 'xs')
      + `<em>${esc(whShortModel(use.name))}</em></span>` : '');
}

/* 这轮是在什么上下文里跑的。维度名不写死：每个 agent 有自己的一套
   —— WorkBuddy 讲「模式/专家」，TRAE 讲「代理」，Claude Code 讲「权限模式」。
   服务端在 ctx_labels 里声明 key→名字，facets 里给值；没带的老数据退回默认名。 */
function whCtx(it) {
  const f = it.facets || {};
  const L = it.ctx_labels || {};
  const chips = [];
  const put = (key, dflt, val) => {
    if (!val) return;
    if (Array.isArray(val) && !val.length) return;
    const v = Array.isArray(val) ? val.join('、') : val;
    chips.push([key, L[key] || dflt, v]);
  };
  put('mode', '模式', f.mode);
  put('expert', '专家', f.expert);
  put('agent', '代理', f.agent);
  put('skills', '技能', f.skills);
  if (f.connectors && f.connectors.length)
    put('connectors', '连接器', f.connectors.map(c => c.n > 1 ? `${c.name}×${c.n}` : c.name));
  if (!chips.length) return '';
  return `<div class="wl-ctx">${chips.map(([k, label, val]) =>
    `<span class="wl-facet${k ? ' k-' + k : ''}" title="${esc(label)}：${esc(val)}">`
    + `<i>${esc(label)}</i>${esc(val)}</span>`).join('')}</div>`;
}

/* 展开后那截「具体工作记录」：一条一步 —— 时间 + 工具 + 对象（Edit dash.html、
   $ node shot.mjs）。这张卡以前点开只把标题松成三行，明细一个字都没有，
   于是看起来像「点开了反而没了」。步数太多时顶上一句交代清楚列的是哪几步。 */
function whKids(it, open, day, cls) {
  if (!open) return '';
  const kids = it.children || [];
  const more = it.more_steps || 0;
  const ctx = whCtx(it);
  if (!kids.length && !more && !ctx) return '';
  const rows = kids.map(k => `<div class="wl-kid"><span>${esc(wlTimeIn(k.start, day))}</span>`
    + `<span class="kd" title="${esc(k.detail || '')}">${esc(k.detail || '—')}</span></div>`).join('');
  // 「共几步 / 只列了几步」放最上面：明细一长就要滚，写在尾巴上永远看不到
  const tail = more
    ? `<div class="wl-kid more"><span></span><span class="kd">共 ${kids.length + more} 步，这里列最近 ${kids.length} 步</span></div>`
    : '';
  return `<div class="${cls}">${ctx}${tail}${rows}</div>`;
}

/* 详情行显示哪一句：收起时是完整那句（模式 · 专家 · MCP · 文件 · 步数），
   展开时换成 rest（只有文件 + 步数）—— 上下文那半截已经由上面的 chips 交代，
   两处都写就成了同一句话说两遍。 */
function whDet(it, open) {
  return (open && it.rest != null) ? it.rest : (it.detail || '');
}

/* 表格视图的一行：时间（耗时挂下面）／任务／执行者三列。
   半宽放不下左卡那五列，砍到三列 —— 但「谁干的」不能再省。 */
/* ---- 表格档的列宽 / 列序（2026-11-21，跟合表同一套手感）----
   四列：时间 / 任务 / 执行者 / 项目 token。任务列 grow 吃剩余宽度，不给拖拉
   （拖它等于抢别人的余量，没意义）；其余三列拖右缘改宽，任意列拖头换位置。 */
const WHT_COLS = [
  { k: 'time', l: '时间',       cls: 'wh-c1', w: 52,  min: 46 },   // 行里时间左对齐，表头别右对齐
  { k: 'task', l: '任务',       cls: 'wh-c2', grow: 1, min: 160 },
  { k: 'who',  l: '执行者',     cls: 'wh-c3', w: 108, min: 70, num: 1 },
  { k: 'proj', l: '项目 token', cls: 'wh-c4', w: 74,  min: 56, num: 1 }
];
const WHT_DEF = WHT_COLS.map(c => c.k);
const WHT_VER = '2026-11-21a';
/* 这一坨在合表模块之前执行，不能借 stLS（那时还没初始化），自己包一层 */
const whtLS = {
  get(k, d) { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) : d; } catch (e) { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { /* 无痕模式 */ } }
};
if (whtLS.get('wht.ver', '') !== WHT_VER) {
  ['wht.order', 'wht.w'].forEach(k => { try { localStorage.removeItem(k); } catch (e) { } });
  whtLS.set('wht.ver', WHT_VER);
}
let whtOrder = (function () {
  const s = whtLS.get('wht.order', null);
  const a = Array.isArray(s) ? s.filter(k => WHT_COLS.some(c => c.k === k)) : [];
  WHT_DEF.forEach(k => { if (!a.includes(k)) a.push(k); });
  return a;
})();
let whtW = whtLS.get('wht.w', {});
if (!whtW || typeof whtW !== 'object') whtW = {};
const whtCols = () => whtOrder.map(k => WHT_COLS.find(c => c.k === k));
function whtGrid() {
  const card = document.querySelector('.card.whost');
  if (!card) return;
  card.style.setProperty('--wht', whtCols().map(c =>
    c.grow ? 'minmax(0,1fr)' : Math.max(c.min, Number(whtW[c.k]) || c.w) + 'px').join(' '));
}
/* 行里那四块位置靠 CSS order 换 —— 不动 DOM，展开的子行还在原位 */
function whtRows() {
  const cols = whtCols();
  document.querySelectorAll('#whList .wh-row').forEach(r => {
    cols.forEach((c, i) => { const el = r.querySelector('.' + c.cls); if (el) el.style.order = i; });
  });
}
function whtApply() {
  whtGrid();
  const head = $('whHead');
  if (head) {
    head.innerHTML = whtCols().map(c =>
      '<span class="wht-h" data-col="' + c.k + '"' + (c.num ? ' data-num="1"' : '')
      + ' title="' + esc(c.l) + '（拖动换位置' + (c.grow ? '' : '，拖右缘改宽，双击列缝回默认') + '）">'
      + esc(c.l) + (c.grow ? '' : '<i class="wht-rz" data-rz="' + c.k + '"></i>') + '</span>').join('');
  }
  whtRows();
}
/* 手势只绑一次：表头元素本身不换，换的只是里面的 span */
function whtBind() {
  const head = $('whHead');
  if (!head || head.dataset.bound) return;
  head.dataset.bound = '1';
  let act = null;
  head.addEventListener('mousedown', e => {
    const cell = e.target.closest('[data-col]');
    if (!cell) return;
    const k = cell.dataset.col;
    const c = WHT_COLS.find(x => x.k === k) || {};
    if (e.target.closest('.wht-rz') && !c.grow) {
      // 拖宽：起点记屏幕上的真实宽度（grow 列不算）
      act = { type: 'resize', k, x0: e.clientX, w0: cell.getBoundingClientRect().width, min: c.min || 40 };
      document.body.classList.add('wht-drag');
      e.preventDefault();
    } else {
      act = { type: 'move', k, x0: e.clientX, moved: false, target: null, side: '' };
    }
  });
  document.addEventListener('mousemove', e => {
    if (!act) return;
    if (act.type === 'resize') {
      whtW[act.k] = Math.max(act.min, Math.round(act.w0 + e.clientX - act.x0));
      whtGrid();                       // 只改 CSS 变量：一重建表头，手里的元素就没了
      return;
    }
    if (!act.moved) {
      if (Math.abs(e.clientX - act.x0) < 4) return;
      act.moved = true;
      document.body.classList.add('wht-move');
      const me = head.querySelector('[data-col="' + act.k + '"]');
      if (me) me.classList.add('moving');
    }
    const cells = [].slice.call(head.querySelectorAll('[data-col]'));
    let hit = null, side = '';
    cells.forEach(el => {
      if (el.dataset.col === act.k) return;
      const r = el.getBoundingClientRect();
      if (e.clientX >= r.left && e.clientX <= r.right) {
        hit = el;
        side = e.clientX < r.left + r.width / 2 ? 'l' : 'r';
      }
    });
    cells.forEach(el => el.classList.remove('ins-l', 'ins-r'));
    if (hit) hit.classList.add(side === 'l' ? 'ins-l' : 'ins-r');
    act.target = hit ? hit.dataset.col : null;
    act.side = side;
  });
  // 双击列缝＝这一列回默认宽（拖坏了不用记原值，也不用清整个存储）
  head.addEventListener('dblclick', e => {
    const rz = e.target.closest('.wht-rz');
    if (!rz) return;
    const cell = rz.closest('[data-col]');
    if (!cell) return;
    delete whtW[cell.dataset.col];
    whtLS.set('wht.w', whtW);
    whtApply();
  });
  document.addEventListener('mouseup', () => {
    if (!act) return;
    if (act.type === 'resize') {
      whtLS.set('wht.w', whtW);
      document.body.classList.remove('wht-drag');
    } else if (act.moved) {
      const me = head.querySelector('[data-col="' + act.k + '"]');
      if (me) me.classList.remove('moving');
      head.querySelectorAll('.ins-l,.ins-r').forEach(el => el.classList.remove('ins-l', 'ins-r'));
      document.body.classList.remove('wht-move');
      if (act.target) {
        const arr = whtOrder.slice();
        arr.splice(arr.indexOf(act.k), 1);
        let idx = arr.indexOf(act.target);
        if (act.side === 'r') idx += 1;
        arr.splice(idx, 0, act.k);
        whtOrder = arr;
        whtLS.set('wht.order', whtOrder);
        whtApply();
      }
    }
    act = null;
  });
}
/* ---- 流水档：时间列宽（只有一个能拖的列）----
   时间轴的列序不能动（时间→轴→内容），所以只给时间列一个拖宽。
   窄卡（≤880）列宽是写死的 54px，表头也一起收掉。 */
const WHF = { w: (function () {
  try { return Number(localStorage.getItem('whf.w')) || 50; } catch (e) { return 50; }
})() };
function whfGrid() {
  const card = document.querySelector('.card.whost');
  if (card) card.style.setProperty('--whf-time', Math.max(38, Math.min(120, WHF.w)) + 'px');
}
function whfBind() {
  const head = $('whFlowHead');
  if (!head || head.dataset.bound) return;
  head.dataset.bound = '1';
  let act = null;
  head.addEventListener('mousedown', e => {
    const rz = e.target.closest('.wht-rz');
    if (!rz) return;
    const cell = rz.closest('[data-col]');
    if (!cell) return;
    act = { x0: e.clientX, w0: cell.getBoundingClientRect().width };
    document.body.classList.add('wht-drag');
    e.preventDefault();
  });
  document.addEventListener('mousemove', e => {
    if (!act) return;
    WHF.w = Math.max(38, Math.min(120, Math.round(act.w0 + e.clientX - act.x0)));
    whfGrid();
  });
  head.addEventListener('dblclick', e => {
    if (!e.target.closest('.wht-rz')) return;
    WHF.w = 50;
    whfGrid();
    try { localStorage.setItem('whf.w', '50'); } catch (e) { }
  });
  document.addEventListener('mouseup', () => {
    if (!act) return;
    document.body.classList.remove('wht-drag');
    try { localStorage.setItem('whf.w', String(WHF.w)); } catch (e) { }
    act = null;
  });
}

function whTableRow(it, day) {
  const id = it.id || ('k' + it.start + it.task);
  const n = it.count || 0, st = it.status || 'ok';
  const canXp = wlCanXp(it);
  const open = canXp && wlExpanded.has(id);
  const det = whDet(it, open);
  const dur = n > 1 ? '' : wlDur(it.secs);
  // 进行中那行的耗时是活的：本地每秒重算（起点用后端给的 t0），
  // 否则整页一分钟才刷一次，秒表看着像冻住了
  const rt = (st === 'run' && it.t0) ? ` data-rt="${Number(it.t0)}"` : '';
  const kids = whKids(it, open, day, 'wl-kids');
  const tk = Number((it.tokens || {}).total || 0);
  const tokTxt = whTok(tk);
  const proj = whProjName(it);
  return `<div class="wh-row${st === 'run' ? ' run' : ''}${canXp ? ' xp' : ''}${open ? ' exp' : ''}"`
    + (st === 'run' ? ` style="${wlRunTint(it)}"` : '')
    + (canXp ? ` data-wlx="${esc(id)}"` : '') + `>
    <div class="wh-c1"><b>${esc(wlTimeIn(it.start || it.end, day))}</b>${dur ? `<em${rt}>${esc(dur)}</em>` : ''}</div>
    <div class="wh-c2">
      <div class="wl-line1">
        ${st === 'ok' ? '' : `<span class="wl-st ${esc(st)}"><i></i>${WL_ST[st] || ''}</span>`}
        <span class="wl-task" title="${esc(it.task)}">${esc(it.task)}</span>
        ${n > 1 ? `<button type="button" class="wl-cnt" data-wlkid="${esc(id)}"
           title="${open ? '收起' : '展开'}这 ${n} 次${it.first ? '（今天最早 ' + esc(wlTime(it.first)) + '）' : ''}">×${n}${open ? ' ▾' : ' ▸'}</button>`
          : (canXp ? wlXpBtn(id, open) : '')}
      </div>
      ${det ? `<div class="wl-t2${open ? ' full' : ''}" title="${esc(it.detail)}">${esc(det)}${tk ? `<span class="wh-tokm">· ${esc(tokTxt)} token</span>` : ''}</div>` : ''}
      ${st === 'run' ? wlRunBar(it) : ''}
      ${kids}
    </div>
    <div class="wh-c3">${whWhoRows(it)}</div>
    <div class="wh-c4" title="token 消耗：${proj ? esc(proj) + ' · ' : ''}输入 ${Number((it.tokens || {}).in || 0)} / 输出 ${Number((it.tokens || {}).out || 0)}">
      ${proj ? `<b>${esc(proj)}</b>` : ''}<span class="${tk ? '' : 'zero'}">${tk ? esc(tokTxt) + '<small>token</small>' : esc(tokTxt)}</span>
    </div>
  </div>`;
}

/* 流水视图的一行：时间 / 竖轨 / 一条事。客户端靠右（名字短，挤不坏标题），
   模型挪到副标最前面 —— 副标本来就有「改了哪些文件、走了几步」。 */
function whFlowRow(it) {
  const id = it.id || ('k' + it.start + it.task);
  const n = it.count || 0, st = it.status || 'ok';
  const dur = n > 1 ? '' : wlDur(it.secs);
  const range = (it.start && it.end && it.end !== it.start)
    ? '起 ' + wlTime(it.start) + ' · 止 ' + wlTime(it.end) : '';
  const modelFull = whModel(it);
  const model = whShortModel(modelFull);
  const mAi = (it.sources || []).find(x => x.kind === 'ai');
  // 副标里只上色不出徽标：一行已经有一个客户端方块，两个挤在 10px 字旁边太闹
  const modelTag = model
    ? `<span class="wh-s ai"${idVars(modelFull, mAi ? 'ai' : 'code')} title="${mAi ? '模型' : '脚本'}：${esc(modelFull)}"><em>${esc(model)}</em></span>` : '';
  const canXp = wlCanXp(it) || (it.detail || '').length > 52;
  const open = canXp && wlExpanded.has(id);
  // 展开后详情行收成「文件 · 步数」，上下文交给 chips，别写两遍
  const detTxt = whDet(it, open);
  const tk = Number((it.tokens || {}).total || 0);
  const T = it.tokens || {};
  const proj = whProjName(it);
  const subHtml = [modelTag, detTxt ? esc(detTxt) : '',
    tk ? `<span class="wh-tokm" title="token 消耗：${proj ? esc(proj) + ' · ' : ''}输入 ${Number(T.in || 0)} / 输出 ${Number(T.out || 0)}">· ${esc(whTok(tk))} token</span>` : '']
    .filter(Boolean).join(' · ');
  const kids = whKids(it, open, null, 'wl-fkids');
  return `<div class="wl-fr${st === 'run' ? ' run' : ''}${canXp ? ' xp' : ''}${open ? ' exp' : ''}"`
    + (canXp ? ` data-wlx="${esc(id)}"` : '') + `>
    <div class="wl-ft"${range ? ` title="${esc(range)}"` : ''}>${esc(wlTime(it.start || it.end))}</div>
    <div class="wl-frail"><i class="${esc(st)}"></i></div>
    <div class="wl-fbody">
      <div class="wl-line1">
        ${st === 'ok' ? '' : `<span class="wl-st ${esc(st)}"><i></i>${WL_ST[st] || ''}</span>`}
        <span class="wl-task" title="${esc(it.task)}">${esc(it.task)}</span>
        ${n > 1 ? `<button type="button" class="wl-cnt" data-wlkid="${esc(id)}"
           title="${open ? '收起' : '展开'}这 ${n} 次${it.first ? '（今天最早 ' + esc(wlTime(it.first)) + '）' : ''}">×${n}${open ? ' ▾' : ' ▸'}</button>`
          : (canXp ? wlXpBtn(id, open) : '')}
        <span class="wh-fmeta">
          <span class="wh-c"${idVars(whClientName(it), 'sw')}>${idBadge({ name: whClientName(it), kind: 'sw' }, 'xs')}<em>${esc(whClientName(it))}</em></span>
          ${proj ? `<span class="wh-pj" title="项目：${esc(proj)}">${esc(proj)}</span>` : ''}
          ${dur ? `<span class="wh-d"${(st === 'run' && it.t0) ? ` data-rt="${Number(it.t0)}"` : ''}>${esc(dur)}</span>` : ''}
        </span>
      </div>
      ${subHtml ? `<div class="wl-t2${open ? ' full' : ''}">${subHtml}</div>` : ''}
      ${st === 'run' ? wlRunBar(it) : ''}
      ${kids}
    </div>
  </div>`;
}

function applyWhView() {
  const card = document.querySelector('.whost');
  if (card) card.dataset.view = whView;
  // 任务清单 / 合表这两片都是卡的直接子元素，靠 hidden 整块收放（[hidden] 打不过
  // display:flex，所以下面 CSS 里另有一条 .whost > [hidden] 兜底）
  const atk = document.getElementById('atkBody');
  if (atk) atk.hidden = whView !== 'tasks';
  const sm = document.getElementById('whSmart');
  if (sm) sm.hidden = whView !== 'smart';
  document.querySelectorAll('#whView button').forEach(b => {
    const on = b.dataset.whv === whView;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
  });
}
function setWhView(v) {
  whView = WH_VIEWS.includes(v) ? v : 'table';
  applyWhView();
  try { localStorage.setItem('dash_whview', whView); } catch (e) { /* 忽略 */ }
  renderHost();
}

/* ---- /api/overview 这一层数据 ----
   原来它只服务「资源」视图，2026-11-21 资源视图砍掉后，它照样要给本机工作页
   那几张卡（谁在干活 / 花费与用量 / 进程消耗 / 口袋）和卡头胶囊供数。 */
const HR = { at: 0, data: null, err: '', loading: false, loadingAt: 0, colPop: false,
  // 时间范围（原 8775 顶部那排筛选里的一项）。只作用于 /api/overview 这几张统计卡，
  // 「本机工作」那张是按天分组的流水，不跟这个变。
  // userRange = 人自己点过范围没有。没点过才允许下面「空窗口自愈」替它放宽。
  // cold = 首轮超时、正在补的那一轮。卡片这时说「首次扫描中」而不是「没读到」。
  range: '7d', userRange: false, cold: false };
const HR_RANGES = [['today', '今天'], ['7d', '7 天'], ['30d', '30 天'], ['all', '全部']];
function hrRangeInit() {
  try {
    const v = localStorage.getItem('dash_hwrange');
    if (v && HR_RANGES.some(r => r[0] === v)) { HR.range = v; HR.userRange = true; }
  } catch (e) { }
}
hrRangeInit();
function hrN(n) {
  if (n == null) return '—';
  if (n >= 1e8) return (n / 1e8).toFixed(2) + '亿';
  if (n >= 1e4) return (n / 1e4).toFixed(n >= 1e6 ? 0 : 1) + '万';
  return String(Math.round(n));
}
async function loadHostRes(force, fresh, retried) {
  // 单飞锁要看门狗：api() 虽然有 25 秒超时，但标签被浏览器挂起时请求可能永远不落地，
  // 一旦卡住这张卡就再也不刷（跟任务清单那次一模一样）。
  if (HR.loading) {
    if (Date.now() - (HR.loadingAt || 0) < 30000) return;
    HR.loading = false;
  }
  if (!force && HR.at && Date.now() - HR.at < 25000) return;
  HR.loading = true; HR.loadingAt = Date.now();
  try {
    // 超时只在 api() 那一处定（默认 25 秒），这里传 timeout 覆盖它。
    // 2026-11-26 修：原来这里另起了个 8 秒的 AbortController，把 signal 传进 api()——
    // 但 api() 建自己的控制器时会把 signal 整个覆盖掉，那 8 秒从来没生效过，
    // 实际一直是 25 秒。报错里也永远只会出现「25 秒」，查半天以为别处在管。
    // fresh=1 让服务端当场重新探测外置盘（插拔后点「刷新」立即生效），
    // 普通自动刷新仍吃服务端的短缓存，不反复 fork diskutil。
    // 同源取数，token 走 api() 的 x-token 头 —— 手机上走 tailscale 也不用管端口。
    HR.data = await api('/api/overview?range=' + encodeURIComponent(HR.range)
      + (fresh ? '&fresh=1' : ''), { timeout: retried ? 60000 : 25000 });
    HR.cold = false;
    if (HR.data && HR.data.ok === false) throw new Error(HR.data.error || '接口报错');
    HR.err = '';
    // —— 空窗口自愈（2026-11-26）——
    // 「7 天」里一次模型调用都没有、而人从没自己选过范围：多半是这台机器最近
    // 没跑 AI（账还在，只是更早）。不放宽的话，卡片上一排 0，看着就像
    // 「查不了 token 消耗」——EVO 上就是这么被误判的（最后一条记录停在 11-17）。
    // 只在没手动选过时放宽：Mac 这种天天有账的机器永远走不到这一步。
    if (!HR.userRange && HR.range === '7d') {
      const c = ((HR.data.tokens || {}).totals || {}).calls || 0;
      if (!c) {
        HR.range = '30d';
        HR.at = 0;
        HR.loading = false;
        renderHWRange();
        return loadHostRes(true, false, retried);
      }
    }
  } catch (e) {
    // —— 冷启动补一轮（2026-11-26）——
    // 刚重启时这一轮要把所有会话流水过一遍，EVO 实测 18.7 秒，Mac 会话更多还要更久，
    // 一头撞上 25 秒的窗口。一次没赶上就报「没读到这台机器」太武断 —— 再给一轮，
    // 这轮把窗口放到 60 秒，期间卡片说「首次扫描中」，不是报错。
    if (!retried && /超时|timeout|fetch|Network|load failed/i.test(String(e && e.message))) {
      HR.loading = false;
      HR.at = 0;
      HR.cold = true;
      renderHW();
      return loadHostRes(true, fresh, true);
    }
    HR.cold = false;
    HR.data = null;
    HR.err = /fetch|Network|load failed|HTTP 5/i.test(e.message) ? '口袋没响应' : e.message;
  }
  HR.at = Date.now();       // 失败也记时刻，否则每次全页刷新都去戳一遍
  HR.loading = false;
  renderHW();
  // 合表的「花费 / 客户端聚合」两列吃的也是这份数据，到了就得重画一次，
  // 否则刷新后第一屏的单价还没到，花费会一直显示 ¥0.00
  if (whView === 'smart') renderWhSmart();
}

/* ---- 任务清单卡（数据源：本机工作采集层，已并进口袋，同源 /api/tasks）----
   任务名取 WorkBuddy 侧栏标题，点开是该任务下的具体对话。 */
const ATK = { at: 0, data: null, err: '', loading: false, loadingAt: 0,
  agent: '', expanded: false, scanSeen: '', scanAt: 0,
  open: new Set(), view: 'list', win: 30 };   // view: list | gantt；win: 甘特看多少天，0=全部
async function loadTasks(force) {
  // 卡住的请求（服务端在扫大文件时会发生）不能让这张卡永久停更：
  // 超过 30 秒还挂着就当作废，重新发一次。
  if (ATK.loading && Date.now() - (ATK.loadingAt || 0) < 30000) return;
  // 10 秒：后端已经是 6 秒缓存 + 十几毫秒增量扫描，跟着整页 60 秒走会明显
  // 比旁边 /api/dash 的卡慢一拍（2026-11-23）。
  if (!force && ATK.at && Date.now() - ATK.at < 10000) return;
  ATK.loading = true;
  ATK.loadingAt = Date.now();
  try {
    // range=all：以前写死 7d，于是「母任务」「任务清单」最多只回溯一周 ——
    // 用户要的是「不止看到今天」。全量也只有 200 多 KB，跟整页 60 秒刷新一个量级。
    ATK.data = await api('/api/tasks?range=all', { timeout: 20000 });
    if (ATK.data && ATK.data.ok === false) throw new Error(ATK.data.error || '接口报错');
    ATK.err = '';
  } catch (e) {
    ATK.data = null;
    ATK.err = /fetch|Network|load failed|超时/i.test(e.message) ? '读不到任务清单：' + e.message : e.message;
  }
  ATK.at = Date.now();
  ATK.loading = false;
  renderTasks();
}
function atkDays(t) {
  // 一个任务到底算哪几天的：优先用后端给的真实活跃日（span.days），
  // 退一步用 date（老接口 / 只有一条记录的任务）。
  const sp = t.span;
  if (sp && sp.days && sp.days.length) return sp.days.map(x => x.d);
  return t.date ? [t.date] : [];
}
function atkDayLabel(d) { return d || '历史任务'; }

/* ---- 任务清单的列宽（2026-11-21）----
   六列：箭头 / 任务 / 跨天 / 轮数 / token / 来源。箭头和任务名不给拖（名字吃
   剩余宽度），四个数字列拖右缘改宽。列序不动 —— 这四列本来就是「先看名字、
   再看几个数」的读法，挪了反而要重新认。窄卡（<560）表头收掉、回自适应。 */
const ATKC_COLS = [
  { k: 'cv',   l: '',      w: 14 },
  { k: 'name', l: '任务',  grow: 1 },
  { k: 'span', l: '跨天',  w: 50, min: 40, num: 1 },
  { k: 'n',    l: '轮数',  w: 44, min: 32, num: 1 },
  { k: 'tok',  l: 'token', w: 62, min: 44, num: 1 },
  { k: 'src',  l: '来源',  w: 70, min: 56 }
];
const ATKC = { showTok: true };
let atkW = whtLS.get('atk.w', {});
if (!atkW || typeof atkW !== 'object') atkW = {};
const atkCols = showTok => ATKC_COLS.filter(c => showTok || c.k !== 'tok');
function atkGrid() {
  const body = document.querySelector('.atk-body');
  if (!body) return;
  body.style.setProperty('--atk-cols', atkCols(ATKC.showTok).map(c => {
    if (c.grow) return 'minmax(0,1fr)';
    const w = Number(atkW[c.k]) || c.w;          // 拖过就用拖的，没拖过用出厂值
    return Math.max(c.min || c.w, w) + 'px';
  }).join(' '));
}
function atkHeadApply(showTok) {
  ATKC.showTok = showTok;
  const head = $('atkHead');
  if (!head) return;
  head.innerHTML = atkCols(showTok).map(c =>
    '<span class="wht-h"' + (c.k === 'cv' ? '' : ' data-col="' + c.k + '"')
    + (c.num ? ' data-num="1"' : '') + '>'
    + (c.k === 'cv' ? '' : esc(c.l))
    + (c.k === 'cv' || c.grow ? '' : '<i class="wht-rz" data-rz="' + c.k + '"></i>')
    + '</span>').join('');
  atkGrid();
}
function atkBind() {
  const head = $('atkHead');
  if (!head || head.dataset.bound) return;
  head.dataset.bound = '1';
  let act = null;
  head.addEventListener('mousedown', e => {
    const rz = e.target.closest('.wht-rz');
    if (!rz) return;
    const cell = rz.closest('[data-col]');
    if (!cell) return;
    const c = ATKC_COLS.find(x => x.k === cell.dataset.col);
    if (!c) return;
    act = { k: c.k, x0: e.clientX, w0: cell.getBoundingClientRect().width, min: c.min || 32 };
    document.body.classList.add('wht-drag');
    e.preventDefault();
  });
  document.addEventListener('mousemove', e => {
    if (!act) return;
    atkW[act.k] = Math.max(act.min, Math.round(act.w0 + e.clientX - act.x0));
    atkGrid();                         // 只改变量：重建表头会把手里这支笔弄丢
  });
  head.addEventListener('dblclick', e => {
    const rz = e.target.closest('.wht-rz');
    if (!rz) return;
    const cell = rz.closest('[data-col]');
    if (!cell) return;
    delete atkW[cell.dataset.col];
    whtLS.set('atk.w', atkW);
    atkHeadApply(ATKC.showTok);
  });
  document.addEventListener('mouseup', () => {
    if (!act) return;
    document.body.classList.remove('wht-drag');
    whtLS.set('atk.w', atkW);
    act = null;
  });
}

function renderTasks() {
  // 这张卡已并入「本机工作」当第四档视图（2026-11-21）。不在那一档时一律不画 ——
  // loadTasks 是每轮 refresh 都会调的，不挡住就会把卡头统计改写成任务口径
  // （表格 / 流水视图里会突然冒出「80 项 · 2 个 agent」）。
  if (whView !== 'tasks') return;
  // agent 标签画在卡头那一行（#whTabs），跟右上那排视图按钮共处一行 ——
  // 原来它单独占一条 atk-bar，全宽时左边空出一大片。列表 / 甘特那个小开关
  // 仍留在 atk-bar 里，靠 margin-left:auto 贴右。
  const tabs = $('whTabs'), list = $('atkList'), stat = $('whStat');
  const atkBox = $('atkTabs');
  if (atkBox) atkBox.innerHTML = '';
  if (!tabs || !list) return;
  const gantt = $('atkGantt');
  // 读失败时：手上还有上一份数据就继续显示（旁边标一句「这次的没拉到」），
  // 一张卡因为一次超时变成大白板比显示旧数据更糟。
  const staleGroups = (ATK.data && ATK.data.groups) || [];
  if (ATK.err && !staleGroups.length) {
    stat.textContent = '离线';
    tabs.innerHTML = '';
    list.hidden = false; if (gantt) gantt.hidden = true;
    list.innerHTML = '<div class="atk-empty">' + esc(ATK.err) + '</div>';
    return;
  }
  const groups = (ATK.data && ATK.data.groups) || [];
  if (!groups.length) {
    stat.textContent = '—';
    tabs.innerHTML = '';
    list.hidden = false; if (gantt) gantt.hidden = true;
    list.innerHTML = '<div class="atk-empty">还没有任务清单数据'
      + '<br><span style="opacity:.7">这台机器上没找到任何 agent 的数据目录'
      + '（WorkBuddy / TRAE / Claude Code）—— 装上任何一个就会自动开始收集</span></div>';
    return;
  }
  // 记住上次选的 agent；不在了就退回最大的那组
  if (!groups.some(g => g.agent === ATK.agent)) ATK.agent = groups[0].agent;
  const total = groups.reduce((n, g) => n + (g.count || 0), 0);
  stat.textContent = total + ' 项 · ' + groups.length + ' 个 agent';
  // 数据到底扫到几点：这个数很久不动就说明是采集侧卡了，不是页面没刷
  const scanEl = $('atkScan');
  if (scanEl) {
    const scFull = String((ATK.data && ATK.data.scan_at) || '');
    const sc = scFull.slice(11, 16);
    // 记下 scan_at 上次变动的「本地时刻」：它停在原地变黄，才能区分
    // 「采集卡住」和「页面没刷新」—— 以前只按接口报错变黄，看不出来。
    if (scFull && scFull !== ATK.scanSeen) { ATK.scanSeen = scFull; ATK.scanAt = Date.now(); }
    const stale = !!(ATK.scanAt && Date.now() - ATK.scanAt > 150000);
    scanEl.textContent = sc ? '数据 ' + sc : '数据 —';
    scanEl.classList.toggle('old', !!ATK.err || stale);
    scanEl.title = stale ? '采集侧已经 150 秒没推进了（不是页面没刷）'
                         : '会话流水上一次扫描的时间';
  }
  tabs.innerHTML = groups.map(g =>
    '<button type="button" class="atk-tab' + (g.agent === ATK.agent ? ' on' : '') + '"'
    + ' data-agent="' + esc(g.agent) + '" title="' + esc(g.agent) + ' 的任务清单">'
    + idBadge({ name: g.agent, kind: 'sw' }, 'xs')
    + esc(g.agent) + '<span class="n">' + (g.count || 0) + '</span></button>'
  ).join('');
  const cur = groups.find(g => g.agent === ATK.agent) || groups[0];
  const tasks = cur.tasks || [];
  // 这一组压根没有 token 账（TRAE 对话库加密 / 只有命令证据）：整列都不画 ——
  // 只靠 CSS 收列不够，元素还在就会被挤到第二行，把「来源」标签顶下去
  const showTokCol = tasks.some(t => Number(t.tok) > 0);
  list.classList.toggle('notok', !showTokCol);
  // 表头 / 列宽：六列固定宽（箭头 + 任务名 + 四个数字列），甘特那档把它收掉
  const atkHead = $('atkHead');
  if (atkHead) {
    atkHeadApply(showTokCol);
    atkBind();
    atkHead.hidden = (ATK.view === 'gantt');
  }
  if (ATK.view === 'gantt') {
    list.hidden = true;
    if (gantt) gantt.hidden = false;
    if ($('atkMore')) $('atkMore').hidden = true;
    renderGantt(tasks);
    return;
  }
  list.hidden = false;
  if (gantt) gantt.hidden = true;
  if ($('atkMore')) $('atkMore').hidden = false;

  // 按「活跃日」归并：跨天的任务在它干过的每一天都出现一次（以前只挂在
  // 最后一天，看起来像「只干了一天」）。历史任务（没有日期）单列一组。
  const byDay = [];
  const dayMap = {};
  const push = (dk, t, idx, tot) => {
    if (!dayMap[dk]) { dayMap[dk] = []; byDay.push(dk); }
    dayMap[dk].push({ t: t, idx: idx, tot: tot });
  };
  tasks.forEach(t => {
    const ds = atkDays(t);
    if (!ds.length) { push('历史任务', t, 0, 0); return; }
    ds.forEach((d, i) => push(d, t, i, ds.length));
  });
  byDay.sort((a, b) => (a === '历史任务' ? 1 : b === '历史任务' ? -1 : (a < b ? 1 : -1)));
  const limit = ATK.expanded ? byDay.length : Math.min(byDay.length, 3);
  let html = '';
  byDay.slice(0, limit).forEach(dk => {
    const items = dayMap[dk];
    // 这一天合计烧了多少 token：各任务「当天」的量相加。TRAE 那组没有 token 账，
    // 加起来是 0 就干脆不写，别在卡上摆一个误导人的 0。
    const dayTok = items.reduce((s, it) => {
      const td = (it.t && it.t.tok_day) || {};
      return s + (dk === '历史任务' ? (Number(it.t.tok) || 0) : (Number(td[dk]) || 0));
    }, 0);
    html += '<div class="atk-day">' + esc(dk) + ' <span style="opacity:.6">· '
      + items.length + ' 项</span>'
      + (dayTok
        ? '<span class="atk-daytok" title="这一天这些任务合计消耗的 token（输入+输出；'
          + '缓存命中已含在输入里）">' + hwTokN(dayTok) + ' tok</span>'
        : '')
      + '</div>';
    items.forEach(it => {
      const t = it.t;
      const ocr = /OCR|截图/.test(t.source || '');
      const kids = (t.children || []).filter(k => {
        // 某一天只展开那一天说过的话：否则同一条任务天天展开都长一个样
        if (dk === '历史任务' || !k.at) return true;
        return String(k.at).slice(0, 5) === dk.slice(5);
      });
      const all = t.children || [];
      const key = ATK.agent + '\u0001' + (t.name || '') + '\u0001' + dk;
      const open = ATK.open.has(key);
      const n = t.asks || all.length;
      const sp = t.span || {};
      const spanN = sp.n || 0;
      const spanTip = spanN > 1 ? (sp.from + ' → ' + sp.to + ' · ' + spanN + ' 天有记录') : '';
      // token：这一行代表「这一天」。单天任务当天即全部；跨天任务只算这一天的量，
      // 「整条任务一共多少」放进 title —— 同一行数字混两种口径最容易看错。
      const tokAll = Number(t.tok) || 0;
      const tokTbl = t.tok_day || null;
      const dayToken = (tokTbl && dk !== '历史任务') ? (Number(tokTbl[dk]) || 0) : 0;
      const tokShow = dayToken || (spanN <= 1 || dk === '历史任务' ? tokAll : 0);
      const tokTip = tokAll
        ? ('token：输入 ' + hwTokN(t.tok_in || 0) + ' / 输出 ' + hwTokN(t.tok_out || 0)
          + ' / 缓存命中 ' + hwTokN(t.tok_cached || 0)
          + (spanN > 1
            ? '\n这天 ' + hwTokN(dayToken) + ' · 整条任务 ' + hwTokN(tokAll)
            : '\n这条任务 ' + hwTokN(tokAll)))
        : '这条还没有 token 记录（TRAE 对话库加密，或会话里没跑过模型）';
      html += '<div class="atk-row' + (open ? ' on' : '') + '" data-atk="' + esc(key) + '"'
        + (all.length ? '' : ' title="这条没有对话正文（TRAE 对话库加密 / 云端会话）"')
        + '><span class="atk-cv' + (all.length ? '' : ' off') + '">▶</span>'
        + '<span class="atk-name" title="' + esc(t.name) + '">' + esc(t.name) + '</span>'
        + (spanN > 1
          // 「3/5 天」比「续·5天」准：一眼知道这是第几天，不用自己数
          ? '<span class="atk-span' + (it.idx < it.tot - 1 ? ' q' : '') + '" title="'
            + esc(spanTip) + '">' + (it.idx + 1) + '/' + it.tot + ' 天</span>'
          // 列宽固定之后，缺这一格会把后面的轮数 / token / 来源整体左移一格。
          // 占位不能借用 atk-span（那是个胶囊，空的会画出一条灰线）
          : '<span class="atk-gap"></span>')
        + '<span class="atk-n">' + (n ? n + ' 轮' : '') + '</span>'
        + (showTokCol
          ? '<span class="atk-tok" title="' + esc(tokTip) + '">'
            + (tokShow ? hwTokN(tokShow) + '<i> tok</i>' : '') + '</span>'
          : '')
        + '<span class="atk-src' + (ocr ? ' ocr' : '') + '" title="来源：' + esc(t.source || '—') + '">'
        + esc(t.source || '—') + '</span></div>';
      if (open) {
        const shown = kids.slice(-14);
        html += '<div class="atk-kids">' + (shown.length
          ? shown.map(k =>
            '<div class="atk-kid"><span class="t">' + esc(k.at || '') + '</span>'
            + '<span class="x">' + esc(k.text || '') + '</span></div>').join('')
          : '<div class="atk-more">这天的对话没留下来'
            + (all.length ? '（每条任务只留最近 14 段，老日子容易被挤掉）' : '') + '</div>')
          + (all.length && n > all.length
            ? '<div class="atk-more">只列最近 ' + all.length + ' 段，这条任务一共 ' + n + ' 轮</div>'
            : '')
          + '</div>';
      }
    });
  });
  if (byDay.length > 3) {
    html += '<div class="atk-empty" style="padding:8px 13px">'
      + '还有 ' + (byDay.length - (ATK.expanded ? 0 : 3)) + ' 天 · 点「展开全部」</div>';
  }
  list.innerHTML = html || '<div class="atk-empty">这个 agent 还没有记录到任务</div>';
  const more = $('atkMore');
  if (more) more.textContent = ATK.expanded ? '收起' : '展开全部';
}

/* ---- 甘特：一根条 = 一个任务从第一个活跃日到最后一个 ----------
   清单里同一条任务会出现在好几天，数「到底干了几天」得靠这里。
   中间没干活的日子留空，不连成一条假的长条。 */
function ymdOffset(d, base) {
  const a = Date.parse(d + 'T00:00:00'), b = Date.parse(base + 'T00:00:00');
  return Math.round((a - b) / 86400000);
}
function ymdAdd(d, n) {
  const t = new Date(Date.parse(d + 'T00:00:00') + n * 86400000);
  const p = x => String(x).padStart(2, '0');
  return t.getFullYear() + '-' + p(t.getMonth() + 1) + '-' + p(t.getDate());
}
function renderGantt(tasks) {
  const box = $('atkGanttBody');
  if (!box) return;
  const today = (function () {
    const d = new Date(), p = x => String(x).padStart(2, '0');
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
  })();
  const rows = tasks.filter(t => (atkDays(t).length || (t.span && t.span.from)));
  if (!rows.length) {
    box.innerHTML = '<div class="atk-empty">这组任务没有日期，画不了甘特</div>';
    return;
  }
  // 轴：默认看最近 30 天，选「全部」就从头画（最多 120 天，再多就压不动了）
  let maxD = today;
  rows.forEach(t => {
    const ds = atkDays(t);
    (ds.length ? ds : [t.span && t.span.from]).forEach(d => { if (d && d > maxD) maxD = d; });
  });
  let minD = maxD;
  if (ATK.win) {
    minD = ymdAdd(maxD, -(ATK.win - 1));
  } else {
    rows.forEach(t => {
      const ds = atkDays(t);
      (ds.length ? ds : [t.span && t.span.from]).forEach(d => {
        if (d && d < minD) minD = d;
      });
    });
    if (ymdOffset(maxD, minD) > 119) minD = ymdAdd(maxD, -119);
  }
  const N = ymdOffset(maxD, minD) + 1;
  const cols = 'display:grid;grid-template-columns:repeat(' + N + ',minmax(6px,1fr))';
  // 刻度：日子多就每 5 天标一次，月初换行加粗
  // 刻度用绝对定位按百分比放：格子太窄（15px）塞不下「10/31」，
  // 用 grid 分列的话文字要么被切、要么把后面几格顶到第二行。
  const step = N <= 16 ? 1 : N <= 40 ? 5 : 10;
  // 第一个刻度不标：轴上左边已经写着「10-21 → 11-19」，再标一次会跟它挤在一起
  const marks = [];
  for (let i = step; i < N; i += step) marks.push(i);
  // 月初再补一个「M/01」，但离已有的刻度太近就不补（否则两行字糊一起）
  for (let i = 0; i < N; i++) {
    const d = ymdAdd(minD, i);
    if (d.slice(8) !== '01') continue;
    if (marks.some(m => Math.abs(m - i) < 3)) continue;
    marks.push(i);
  }
  const ticks = marks.sort((a, b) => a - b).map(i => {
    const d = ymdAdd(minD, i);
    const isM = d.slice(8) === '01';
    const pct = N === 1 ? 0 : (i / N) * 100;
    const shift = i === 0 ? '0' : (pct > 88 ? '-100%' : '-8%');
    return '<span style="left:' + pct.toFixed(3) + '%;transform:translateX(' + shift + ');'
      + (isM ? 'color:var(--tx2);font-weight:600' : '') + '">'
      + d.slice(5).replace('-', '/') + '</span>';
  }).join('');
  // 窗口外的（早就干完、这 30 天没动静）不画：留一排空行只会把有用的挤下去
  const inWin = rows.filter(t => {
    const e = (t.span && t.span.to) || atkDays(t).slice(-1)[0] || '';
    return !e || e >= minD;
  });
  // 最近动过的排最上：这是自己的工作日历，不是合同工期表，先看「刚干的」
  const sortRows = inWin.sort((a, b) => {
    const ae = (a.span && a.span.to) || atkDays(a).slice(-1)[0] || '';
    const be = (b.span && b.span.to) || atkDays(b).slice(-1)[0] || '';
    if (ae !== be) return ae < be ? 1 : -1;
    const af = (a.span && a.span.from) || '';
    const bf = (b.span && b.span.from) || '';
    return af < bf ? -1 : af > bf ? 1 : 0;
  });
  // token 列跟着「这一屏画出来的行」走：整组都没账（TRAE）就整列不画
  const tokRows = sortRows.filter(t => Number(t.tok) > 0);
  const tokSum = tokRows.reduce((a, t) => a + (Number(t.tok) || 0), 0);
  const hasTok = tokRows.length > 0;
  if (box.parentElement) box.parentElement.dataset.tok = hasTok ? '1' : '0';
  const body = sortRows.map((t, ri) => {
    const ds = atkDays(t);
    const cnt = {};
    ((t.span && t.span.days) || []).forEach(x => { cnt[x.d] = x.a || 1; });
    const coarse = !!(t.span && t.span.coarse);
    const f = (t.span && t.span.from) || ds[0] || '';
    const e = (t.span && t.span.to) || ds[ds.length - 1] || '';
    let cells = '';
    const tokN = Number(t.tok) || 0;
    const on = i => {
      const d = ymdAdd(minD, i);
      return !!cnt[d];
    };
    for (let i = 0; i < N; i++) {
      const d = ymdAdd(minD, i);
      let cls = 'gt-cell';
      let filled = false;
      if (cnt[d]) {
        const a = cnt[d];
        cls += ' d' + (a >= 8 ? ' a3' : a >= 4 ? ' a2' : a >= 2 ? ' a1' : '');
        filled = true;
      } else if (coarse && f && e && d > f && d < e) {
        cls += ' f';
        filled = true;
      }
      // 连续段的两头圆个角，中间不圆 —— 否则天天之间有缝，看着一串方点
      if (filled) {
        if (!on(i - 1)) cls += ' bs';
        if (!on(i + 1)) cls += ' be';
        if (d === today) cls += ' now';
      }
      cells += '<i class="' + cls + '"></i>';
    }
    const sp = t.span || {};
    const tip = (t.name || '') + '\n' + (sp.from || '—') + ' → ' + (sp.to || '—')
      + (sp.n ? ' · ' + sp.n + ' 天有记录' : '') + (coarse ? '（中间按项目会话估的）' : '');
    // token 是「整条任务累计」：甘特一行就是一条任务（清单里同一任务按天出现多次，
    // 那边写的是当天，这里写累计 —— 正好互补，看总量用甘特、看哪天贵用清单）
    const tokTip = tokN
      ? (t.name + '\n这条任务累计 ' + hwTokN(tokN) + ' token'
        + '（输入 ' + hwTokN(t.tok_in || 0) + ' / 输出 ' + hwTokN(t.tok_out || 0) + '）')
      : '这条没有 token 账（TRAE 对话库加密 / 没跑过模型）';
    return '<div class="gt-row" data-gt="' + ri + '" data-atk-name="' + esc(t.name) + '">'
      + '<span class="gt-name" title="' + esc(tip) + '">' + esc(t.name) + '</span>'
      + (hasTok ? '<span class="gt-tok' + (tokN >= 1e7 ? ' b' : '') + '" title="'
        + esc(tokTip) + '">' + (tokN ? hwTokN(tokN) : '—') + '</span>' : '')
      + '<span class="gt-track" style="' + cols + '">' + cells + '</span></div>';
  }).join('');
  const wins = [14, 30, 0].map(w =>
    '<button type="button" data-win="' + w + '" class="' + (ATK.win === w ? 'on' : '') + '">'
    + (w ? w + ' 天' : '全部') + '</button>').join('');
  box.innerHTML = '<div class="gt-wins" style="padding:6px 13px 0">'
    + (hasTok ? '<span class="gt-sum">' + tokRows.length + ' 条有 token 账 · 合计 '
      + hwTokN(tokSum) + ' token</span>' : '')
    + wins + '</div>'
    + '<div class="gt-axis"><span class="lab">' + esc(minD.slice(5)) + ' → ' + esc(maxD.slice(5))
    + ' · ' + N + ' 天</span>'
    + (hasTok ? '<span class="gt-th">token</span>' : '')
    + '<span class="gt-ticks" style="padding-right:13px">' + ticks + '</span></div>'
    + body;
}
