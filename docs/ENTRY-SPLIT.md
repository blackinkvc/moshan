# 入口重构：五个插件入口，两端同源

> 2026-11-30 · 目标：删掉「文件 / 对话」，把「墨录」拆成三个入口，连同「存 / 虫巢」共五个，
> 全部由中台 `/api/apps` 的插件清单驱动；网页端与原生端不再各写一套。

## 1. 为什么现在这样是错的

入口在两个地方各写了一份：

| 位置 | 现状 | 问题 |
|---|---|---|
| `moshan/ui.html` | 底栏 `<nav>` 硬编码 5 个 `<button data-view>` + 5 个 `<section class="view">` | 中台加/删/改名插件，底栏不跟 |
| `native/.../Sidebar.swift` | 读 `/api/apps` 渲染「功能」组 | 这里跟中台，网页端不跟 |
| `native/.../Launch.swift` | `if app.id == "molu"` 特判 | 一个 id 只能对一个窗口 |

同一个「墨录」，网页端、原生端、中台清单三处各自表达，改一次要动三处 —— 必然漂移。

## 2. 唯一真源：插件条目

给插件条目加三个字段，中台清单成为入口的**唯一**定义：

| 字段 | 含义 | 例 |
|---|---|---|
| `nav` | 上底栏的序号；不填/0 = 不上底栏 | `1` |
| `shell` | `frame` = iframe 内嵌 url；`native` = 本页有实体视图（存） | `"frame"` |
| `group` | `core` = 一级入口（底栏 + 侧栏置顶）；其余照旧 `plugin/tool/other` | `"core"` |

五个条目（`routes/w6a/apps.rs` 的 `BUILTIN_APPS_JSON`）：

```json
{"id":"molu-notes","name":"墨录","scope":"view","port":null,
 "url":"/molu/?v=notes","note":"日程 / 待办","glyph":"molu",
 "group":"core","nav":1,"shell":"frame"}

{"id":"molu-money","name":"记账","scope":"view","port":null,
 "url":"/molu/?v=money","note":"记一笔 / 订单截图入账","glyph":"money",
 "group":"core","nav":2,"shell":"frame"}

{"id":"molu-clip","name":"摘录","scope":"view","port":null,
 "url":"/molu/?v=clip","note":"网页摘录 / HTML 剪藏","glyph":"clip",
 "group":"core","nav":3,"shell":"frame"}

{"id":"save","name":"存","scope":"view","port":null,
 "url":"/","note":"粘链接 / 发文件","glyph":"save",
 "group":"core","nav":4,"shell":"native"}

{"id":"nest","name":"虫巢","scope":"view","port":null,
 "url":"/px/nest/fleet","note":"电脑巡检 / 软件清单 / 远程锁定","glyph":"nest",
 "group":"core","nav":5,"shell":"frame"}
```

`/api/apps` 的 `apps_payload()` 是白名单式构造（`apps.rs:1124`），
新字段必须显式搬过去，否则被丢掉：

```rust
"nav": a.get("nav").cloned().unwrap_or(Value::Null),
"shell": a.get("shell").cloned().unwrap_or(Value::Null),
```

`/molu/` 本身不动 —— 三个入口是同一个页面加 `?v=`，仍是同一个后端模块、同一份数据。

## 3. 网页端（`moshan/ui.html`）

### 3.1 删

- `#v-files` 整段 DOM（344–367）、`#v-chat`（431–437）
- 底栏 `data-view="files"` / `data-view="chat"` 两个按钮
- `goView()` 里 `files` / `chat` 两个分支，`curView` 初值改 `'molu-notes'`
- 「浏览 / 多选 / 改名 / 移动 / 分享 / 回收站」几段 JS 里**顶层的** `addEventListener`
  （`#filelist`、`#btnUp`、`#btnSelect`、`#q`、`#selbar`）—— 元素没了，顶层绑定会抛
  `TypeError` 把后面所有脚本一起打断。函数体保留（上传/存组还在用 `loadDir` 的兄弟函数），
  只把绑定换成守卫：

```js
const fl=$('#filelist');           // 文件页已下线：有就接，没有就算了
if(fl) fl.addEventListener('click', ...);
```

- 「更多菜单」里的「文件」入口、`btnBack` 回 files 的兜底 → 回第一个 nav 插件

### 3.2 底栏改数据驱动

骨架保留 5 个 `<button>`（首屏不闪），`data-app` 取代 `data-view`；页面起来后拉一次
`/api/apps`，按 `nav` 校正名字、顺序、url：

```js
let APPS=[];                                   // nav 插件，按 nav 升序
async function loadApps(){
  const d=await api('/api/apps');
  APPS=(d.builtin||[]).filter(a=>Number(a.nav)>0)
        .sort((a,b)=>Number(a.nav)-Number(b.nav));
  renderNav();                                 // 重排/改名，不改身份
}
```

### 3.3 一个通用容器，不再一个插件一段 HTML

```html
<section class="view" id="v-frame">
  <div class="nest-h"><b id="frName"></b><span id="frNote"></span>
    <span class="grow"></span><button id="frReload">刷新</button></div>
  <iframe id="frFrame" referrerpolicy="no-referrer"></iframe>
</section>
```

```js
let curApp='';                                  // 当前入口 id
function openApp(id){
  const a=APPS.find(x=>x.id===id); if(!a) return;
  const shell=a.shell||'frame';
  curApp=id;
  document.querySelectorAll('nav button').forEach(b=>b.classList.toggle('on',b.dataset.app===id));
  document.querySelectorAll('.view').forEach(v=>v.classList.remove('active'));
  if(shell==='native'){ $('#v-save').classList.add('active'); loadRead...(); return; }
  $('#v-frame').classList.add('active');
  $('#frName').textContent=a.name; $('#frNote').textContent=a.note||'';
  const f=$('#frFrame');
  const url=withEmbed(a.url);                   // /molu/?v=notes → +&embed=1&k=
  if(f.dataset.app!==id){ f.src=url; f.dataset.app=id; }   // 同入口再点不重载
}
```

懒加载规矩不变：第一次点才设 `src`；同一个入口重复点不重载（原 `moluOn`/`nestOn`
两个布尔量合并成 `f.dataset.app` 一处状态）。

### 3.4 与旧行为的三处差别

1. 虫巢的 170KB 页面现在也走同一个容器，`nest-h` 顶栏文案从插件 `note` 来。
2. 墨录三个入口进了 iframe 后，墨录自己那条左侧 nav 必须收掉 —— 见 §4。
3. 「存」是 `shell:native`，仍走本地 `#v-save`（上传/链接/阅读库都在这里，没必要 iframe）。

## 4. 墨录页面（`moshan/molu.html`）

一个页面三个视图，靠 `?v=` 定初始态：

```js
const QS=new URLSearchParams(location.search);
const START=['money','notes','clip'].includes(QS.get('v'))?QS.get('v'):'money';
setView(START);
if(QS.get('embed')){                 // 被底栏 iframe 包着：外面已经有入口名，收掉自己的导航
  document.body.classList.add('embed','single');
}
```

```css
body.single .side{display:none}      /* 左侧 nav 与底栏 tabbar 都收掉，只留一个视图 */
body.single .tabbar{display:none}
body.single .main{padding:14px}
```

`#view-clip` 先给占位（摘录怎么做等细则）：

```html
<section id="view-clip" class="hide">
  <div class="card" style="padding:18px">
    <div class="h1">摘录</div>
    <div class="sub">网页摘录 / HTML 剪藏。规则待定，先占住入口。</div>
  </div>
</section>
```

## 5. 原生端

### 5.1 分发（`Launch.swift`）

一个 id 只能对一个窗口的写法，改成一张表：

```swift
private static let moluTabs: [String: Int] = [
    "molu-money": 0,      // 记账
    "molu-notes": 1,      // 日程 / 笔记
    "molu-clip":  2,      // 摘录
]
...
if let tab = Self.moluTabs[app.id] {
    MoluWindowController.shared.show(tab: tab)
    onFinished?(); return
}
```

`Models.swift` 的 `AppEntry` 补三个可选字段（`nav` / `shell` / `order`），
`Glyph.symbol()` 补 `money → yensign.circle`、`clip → scissors`、
`save → tray.and.arrow.down`、`nest → hexagon`。

### 5.2 窗口（`Molu.swift`）

- `seg` 从两项变三项：`["记账","日程","摘录"]`；标题随 tab 变（`墨录 · 日程`）
- `clip` 先挂一个占位视图，跟网页同一个说法
- `show(tab:)` 签名不变 —— `AppDelegate` 的 `MOSHAN_MOLU=notes|money|clip` 自测入口照旧

### 5.3 侧栏（`Sidebar.swift`）

`group == "core"` 的排到「功能」组最前，组标题按 `core` / 其余拆成两节：

```
功能
  墨录    记账    摘录    存    虫巢
  ─────────────
  看图    阅读    影音    巡检 …
```

排序在 `ordered()` 里先按 `core` 分桶、再按 `nav`、最后按原序。

## 6. 数据与向后兼容

- 三个入口共用 `~ /Documents/Moshan/21-墨录/`：`记账/`、`笔记/`、`摘录/`（新目录，先建空）。
- 旧链接 `/molu/`（无 `?v=`）默认进记账；`?embed=1&k=` 仍可用。
- 旧 id `molu` 不再出现在清单里，但 `/px/`、路由、数据层都不依赖它。
- `plugins.json` 里如果有人手工覆盖过 `molu` 条目，`all_specs()` 的 merge 按 id 匹配，
  找不到就原样追加 —— 旧的 `molu` 条目会多出来一行。实施时加一条：
  `specs.retain(|a| id != "molu")`。

## 7. 实施顺序与验收

| 步 | 改哪 | 验收 |
|---|---|---|
| 1 | `apps.rs` 清单 + payload 透传 | `curl /api/apps` 见 5 条 `nav` |
| 2 | `ui.html` 删两页 + 底栏数据驱动 | 手机页 5 个 tab；文件/对话 404 不存在 |
| 3 | `molu.html` `?v=` + 收侧栏 + clip 占位 | 三个 `?v=` 各自只显示一个视图 |
| 4 | `Molu.swift` 三视图 / `Launch.swift` 分发 / `Glyph` | 侧栏点三条各开对应页 |
| 5 | 打包 + 重启 + 两端点一遍 | 网页与原生同样五个入口、同样名字顺序 |

不改：`molu.rs` 数据接口、`molu_ai.rs`、订单整理台、`/px` 反代。

## 8. 留给后面决定的

- 「摘录」的数据模型（HTML 全文 / 片段 / 标签 / 来源 URL）与摘取动作（选中即存？粘贴？）
- 日程是否要日历视图（不是列表）
- 五个入口是否允许在侧栏拖动改序（现在 `appOrder` 只记本机，不落中台）

## 9. 实施结果（2026-12-01）

方案基本照做，实际踩到四处和设想不一样的地方，记下来免得下次再犯：

1. **`?v=` 参数名对不上**。清单里写的是 `/molu/?v=notes`，页面里读的是 `QS.get("view")`，
   三个入口全落回默认的记账页 —— 表面看「拆了入口但没生效」。现在读 `v`（兼容旧 `view`），
   并且不再等 `loadMoney()` 完成才切（等它就是在赌网络）。
2. **单入口必须真的收导航**。`body.single` 的 CSS 早就写好了，但没人加这个 class。
   现在 `if (QS.get("v")) body.classList.add("single")`，侧栏与切页条一起收掉，
   否则手机上「口袋底栏 + 墨录切页条」两层导航叠着，看着像两个 App。
3. **设置页要有去处**。收掉切页条后 `?v=settings` 就没有入口了，加到口袋的「更多」菜单：
   `data-act="moluSettings"` → iframe 直接指 `/molu/?v=settings&embed=1&k=`。
4. **虫巢的地址被 plugins.json 覆盖成绝对地址**（`http://127.0.0.1:8782/fleet`），
   手机上 127.0.0.1 是手机自己。`openApp()` 里对 `nest` 强制走同源反代 `/px/nest/fleet`
   （服务端去请求 8782），刷新按钮同一套映射。

原生端的实际映射（`Launch.swift` 用 switch，没有再建表）：

| 插件 id | `MoluWindowController.show(tab:)` |
|---|---|
| `molu-notes` | 0 · 日程 |
| `molu-money` / `molu` | 1 · 记账 |
| `molu-clip` | 2 · 摘录 |

`AppEntry` 只补了 `nav` / `shell` 两个字段（`order` 侧栏本地已有 `moshan.appOrder.v1`，没加）。
侧栏没按 `core` 拆两节 —— 清单里三条 `core` 本来就排在最前，效果一样，少改一处。

验收：`/api/apps` 返回 5 条 nav；手机页底栏「墨录 / 记账 / 摘录 / 存 / 虫巢思维」；
三个 `?v=` 各自只显示一个视图且无第二层导航；原生三页各开各的；`/px/nest/fleet` 200。

## 10. 2026-12-02 补齐：清单是唯一真源，两端都别再各写一份

上一轮做完后还剩四个「看着像两套东西」的地方，这轮补掉：

1. **`group` 被 plugins.json 覆盖掉**。`nest` 那条手工覆盖写了 `group:plugin`，
   合并时原样盖上去，一级入口被降级、左栏排到最后，而网页底栏还在（它只看 `nav`）。
   现在 `all_specs()` 的 merge 跳过 `nav` / `shell` / `group` —— 骨架字段不许被覆盖，
   名字、地址、备注仍可覆盖。
2. **同名入口并存**。`ledger`（记账卡片）与 `molu-money`（记账）在左栏并排两行。
   现在按名字去重：非 `core` 条目与某个一级入口重名就丢掉（不写死 id ——
   卡片入口是 `auto_view_apps()` 按卡片名现场生成的）。
3. **原生左栏不分组**。之前全按本机 `appOrder` 排，而旧顺序里没有 `molu-*`，
   五个一级入口全被排到最底下。现在 `core`（或 `nav>0`）单独一组排最前、按 `nav` 升序，
   与网页底栏完全同序；一组与其余插件之间补一条细线。一级入口不给拖（顺序由清单定）。
4. **图标兜底成拼图块**。`Glyph.symbol()` 只认 `molu`，`money/clip/save/nest` 全落到
   `puzzlepiece` —— 底栏五个入口四个长得一样。补上 `yensign.circle / scissors /
   tray.and.arrow.down / hexagon`。

### 顺带修的启动等待

「打开后要很久才出插件」不是服务慢（sidecar 冷启 0.3–0.5 秒），是界面在等：

- `Hub.refresh()` 把 `/api/overview`（2–5 秒）跟插件清单一起 `await`，清单陪着最慢的
  那一路等。现在快的四路先回、先重画，`overview` 回来再补一次。
- 服务在**建窗之后**才 `bootUp()`。现在先拉服务再建窗，跟 AppKit 搭界面并行。
- 端口刚通时没有人叫界面，得等下一轮轮询（原来 5 秒）。现在 `ServiceHost.onChange`
  看到 `running` 立刻 `serviceCameUp()`；刷新的重入不再是「直接丢弃」，改成排队再来一轮。
- 在线但清单为空时轮询 1 秒一轮（原来不管怎样都 60 秒）。
- 网页端 `loadApps()` 失败只 `catch`，底栏一直停在骨架名字上、点了没反应。现在退避重试 6 次。

实测（`pkill` 全套后 `open -a` 计时）：`/api/ping` 200 于 **1.17s**，同一时刻清单已返回 5 条。

