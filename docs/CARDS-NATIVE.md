# 卡片原生化进度（2026-12-02）

> 目标：工作台每一张卡都是 AppKit 画的，数据来自中台同一个接口；不再有
> 「还在网页版里跑」的占位。卡片只在 `Cards.swift` 里造，**不持状态**，数据一变整片重建。

## 现状：20 / 20

| 卡 | id | 数据源 | 备注 |
|---|---|---|---|
| 待办 | `todo` | `/api/notes` → `todos` | 点一下打钩（写回 notes） |
| 行程 | `event` | `/api/notes` → `events` | 今天优先，点一下打钩 |
| 工作流水 | `flowlog` | `/api/flow` | 近 3 天 |
| 服务与磁盘 | `svcgrid` | `/api/dash` → `services` / `disk` / `health` | 两列排 |
| 看图与阅读 | `collect` | `/api/dash` → `gallery` / `reader` / `media` | 库读不到时红字 |
| Agent 监控 | `hostwork` | `/api/overview` | 慢接口，单独补画 |
| 中台在做的事 | `pocketwork` | `/api/dash` → `worklog` | 最近 4 条 |
| 文件传输助手 | `transfer` | `/api/dash` → `files` | 今日 / 体积 / 待整理 + 最近 3 个 |
| 阅读进度 | `read` | `/api/dash` → `reader` | 进度条 + 未读 3 篇 |
| 系统巡检 | `ops` | `/api/dash` → `health` | 异常条 + 上次巡检 |
| 趋势 | `trends` | `/api/dash` → `trends` | 新增 / 新闻 / GitHub / HF |
| 媒体库 | `media` | `/api/dash` → `media` | 影片 / 集数 / 待看 |
| Token 价格追踪 | `llmcost` | `/api/dash` → `llmcost` | 最低价 + 套餐 |
| 我的应用 | `apps` | `/api/apps` | 在线数 + 两列点 |
| 备忘 | `memo` | `/api/notes` → `memo` | 近 3 条 |
| 日记 | `diary` | `/api/notes` → `diary` | 今天没有就退回最近一篇 |
| 记账 | `ledger` | `/api/ledger` | 汇总 + 近 3 件 |
| 月相 | `moon` | 本地算 | 朔望月 29.530588853 天 |
| 每日简报 | `brief` | `/api/brief` | 5 个小节 |
| AI 工作计划 | `aiplan` | `/api/plan` | 项目数 / 待办 / 收尾进度 |

数据都在 `Hub.refreshOnce()` 的**快路径**里（合计几十毫秒）；只有 `/api/overview` 慢，
单独补画 —— 卡不能陪着它等。

## 插件页的卡（2026-12-02 补）

巡检页 `?v=ops` 和 Agent 监控页 `?v=host` 原生化时只画了三张，网页版分别有 12 / 17 张。
现在按 `dash-src/js/17-pages.js` 的 `PAGES` 表一张不少地补齐，**卡本身复用 `makeCard`**：

| 页 | 卡（按页面顺序） |
|---|---|
| 巡检 | `ops` `svcgrid` `hwkpi` `mspec` `diskbrowse` `inspLog` `sysmap` `fdocs` `storm` `hwproc` `hwmemday` `pocketwork` |
| Agent 监控 | `hostwork` `hwtask` `hwtok` `hwbill` `hwptok` `hwpsec` `hwagent` `hwprm` `hwphr` `hwlink` `hwcal` `hwhod` `hwscreen` `hwtime` `hwhour` `hwstrat` `hwindex` |

页面只声明 `cardIDs`，铺卡、拉数、刷新都在 `PluginPage` 基类里做（`PluginPages.swift`）。
新卡的实现集中在 `PluginCards.swift`，取值一律手取（`cjD/cjA/cjS/cjN`），不用 Decodable ——
这几路接口字段随业务长，少一个字段不该让整张卡空白。

数据来源：

- `/api/overview` → `Hub.overviewRaw`（机器、规格、进程表、token、计费、series、daily、clients）
- `/api/workstat?days=180` → `Hub.workstatRaw`（提示词、时长、分 agent/专家/MCP、热力、分时、屏幕时间）
- `/api/pulse?days=90` → `Hub.pulseRaw`（知识地层）
- `/api/inspect/state` → `Hub.inspectRaw`（巡检结果）
- `/api/dash` → `hub.dash`（服务、磁盘、风暴看门狗）

后三路只在进插件页时拉（`Hub.loadExtras()`），工作台日常不付这份扫描开销。

## 还没做的

- **可编辑**：日记 / 备忘 / 待办只做到「读 + 打钩」，卡里直接改写还没接（网页版能写）。
- **记账丢截图**：网页版那张卡支持拖入订单截图走 OCR，原生这边只读。
- 卡里点具体条目跳转（现在只有占位卡给「去看看」）。

## 加一张新卡的步骤

1. `Models.swift`：给对应 payload 补结构（解码用 `convertFromSnakeCase`，字段写驼峰）。
2. `Hub`：加 `private(set) var` + 在 `refreshOnce()` 里 `async let` 拉一次。
3. `Cards.swift`：`cardShell(标题, icon:)` 拿 `(panel, body)` 往里塞，别自己画外框。
4. `makeCard(id:)` 加一条 `case`，`CardCatalog.native` 加 id（不加会在右栏标题后挂「（待迁移）」）。
