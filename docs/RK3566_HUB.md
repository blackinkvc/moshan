# RK3566 热备中台 / 虫巢主库（2026-12-25）

## 角色

| 机器 | 地址 | 运行 | 说明 |
|---|---|---|---|
| 泰山派 RK3566 (Armbian) | 192.168.0.114 | `moshan.service` / `nest.service` / `pocket-agent.service` | 虫巢主库 + Moshan 中台（arm64） |
| Mac mini | 192.168.0.115 | MoshanNative.app / com.local-ai.nest / agent 伴随进程 | 热备虫巢 + 每日播报微信出口 |

- 板子 Moshan：`MOSHAN_HOME=/srv/moshan`，state=/srv/moshan/state，library=/srv/moshan/library，
  data=/srv/moshan/data；端口 8321 TLS / 8322 明文LAN / 8323 本机。`MOSHAN_NO_PUSH=1`（播报推送由 Mac 出口）。
- 板子虫巢：`/opt/nest`，venv fastapi/uvicorn/psutil，`nest.json` 的 data_root=/srv/moshan/data，
  fleet_self=false（本机也由独立 agent 上报）；端口 8781 TLS / 8782 本机明文。
- 设备 agent：`pocket_agent` 1.1.x，纯标准库；主 hub=板子、备 hub=Mac；主优先，失败切备，
  主恢复自动切回；离线写 `spool.jsonl`，重连按时间顺序补传（3.2s 间隔避开主端节流）；
  每轮采集另按天写 `local_hist/YYYY-MM-DD.jsonl.gz`；支持 `--discover`、任务 `self_update` / `refresh`。

## 热备同步（Mac 侧）

板子上行带宽实测只有 ~30KB/s，整库 90MB 不现实，因此改增量：
- `nest-sync.py`（Mac，虫巢伴随线程每 45s 调）：`ssh root@板子 python3 /opt/nest/nest-sync-helper.py delta /dev/stdin`
  传回水位后的变化行（gzip JSON，约 20~30KB），用 `INSERT OR REPLACE` 写入 Mac 的 `fleet.db`。
- 板子离线：`board_up()` 失败 → role=primary，agent 自动走备 hub 报进 Mac 库。
- 板子恢复：先把 Mac 全库快照 gzip 上传到板子（`helper.py apply` 用 SQLite backup API 在线写回），
  再转 standby 恢复增量。日志：`MoshanRT/16-虫巢思维/nest-sync.log`，状态与游标同目录 `nest-sync-state.json` / `nest-sync-cursor.json`。
- 手动切换：`python3 MoshanRT/16-虫巢思维/nest-sync.py --switch auto|mac|board`。

## 发现 / 接入 / 版本推送

`/opt/nest/discover.py`（挂到 nest，同文件也在 Mac 副本）：
- `GET /api/fleet/discover`：扫描本机 /24 网段 22/445/8781/8321/8322/8325，返回候选并标出已接入设备。
- `POST /api/fleet/onboard`：`{ip, access, platform, push_agent}` → 登记设备（owner/control/limited/read），
  返回该平台接入命令、对应 Moshan Release 资产（linux-arm64 / macos-arm64 / windows-x64 …），
  已有 agent 的设备可入队 `self_update` 任务推送最新 agent。
- 页面：`https://<板子>:8781/onboard?k=<view_token>`（本机 `http://127.0.0.1:8782/onboard`）。

## 构建（macOS 交叉编译 arm64）

- `tokio-rustls` 关闭默认 aws-lc-rs，仅用 ring（见 `rust/moshan-server/Cargo.toml`），否则交叉编译汇编失败。
- 需要 Zig 作为 aarch64-linux-gnu 的 cc/ar/linker：包装脚本剥掉 cc-rs 传入的 `--target=` 与
  `-Wl,--fix-cortex-a53-843419`（zig 自带 LLD 不认后者），统一传 `-target aarch64-linux-gnu.2.31`。
- `cargo build --release --target aarch64-unknown-linux-gnu -p moshan-server`，产物约 31MB。
