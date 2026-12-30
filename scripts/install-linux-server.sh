#!/usr/bin/env bash
# Moshan 接入程序 + 服务端 一键安装（Ubuntu / Debian / Armbian 等 systemd Linux）
# 自动识别架构：arm64(aarch64) / x64(x86_64/amd64) / riscv64 / armv7(armhf)
# 用法：curl -fsSLk "https://<hub>:8781/api/fleet/install/linux.sh" | sudo bash -s -- \
#         --role node --hub https://192.168.0.114:8781 --token <fleet_token> \
#         --device-id myhost --name '我的主机'
# 角色：primary(主库) / standby(热备) / wechat(播报出口) / node(普通节点，仅 agent)
set -euo pipefail

ROLE="node"
HUB="https://192.168.0.114:8781"
HUB_BACKUP=""
DEVICE_ID=""
NAME=""
TOKEN=""
MOSHAN_TOKEN=""
MOSHAN_HOME_DIR="/srv/moshan"
SKIP_AGENT=0
SKIP_MOSHAN=0
DRY=0

usage() {
  cat <<'USAGE'
用法: install-linux.sh --hub <url> --token <fleet_token> [选项]
  --role node|primary|standby|wechat   角色（默认 node）
  --hub <url>                          虫巢主实例地址，如 https://192.168.0.114:8781
  --hub-backup <url>                   备用虫巢地址（可选）
  --device-id <id>                     设备 id（默认取主机名）
  --name <显示名>                      设备显示名
  --token <fleet_token>                agent 令牌 / 下载令牌
  --moshan-token <token>               Moshan 中台令牌（缺省自动生成）
  --moshan-home <dir>                  Moshan 数据根（默认 /srv/moshan）
  --skip-agent                         不装接入程序
  --skip-moshan                        不装 Moshan 服务端
  --dry-run                            只打印将执行的动作
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --role) ROLE="${2:-}"; shift 2 ;;
    --role=*) ROLE="${1#*=}"; shift ;;
    --hub) HUB="${2:-}"; shift 2 ;;
    --hub=*) HUB="${1#*=}"; shift ;;
    --hub-backup) HUB_BACKUP="${2:-}"; shift 2 ;;
    --hub-backup=*) HUB_BACKUP="${1#*=}"; shift ;;
    --device-id) DEVICE_ID="${2:-}"; shift 2 ;;
    --device-id=*) DEVICE_ID="${1#*=}"; shift ;;
    --name) NAME="${2:-}"; shift 2 ;;
    --name=*) NAME="${1#*=}"; shift ;;
    --token) TOKEN="${2:-}"; shift 2 ;;
    --token=*) TOKEN="${1#*=}"; shift ;;
    --moshan-token) MOSHAN_TOKEN="${2:-}"; shift 2 ;;
    --moshan-token=*) MOSHAN_TOKEN="${1#*=}"; shift ;;
    --moshan-home) MOSHAN_HOME_DIR="${2:-}"; shift 2 ;;
    --moshan-home=*) MOSHAN_HOME_DIR="${1#*=}"; shift ;;
    --skip-agent) SKIP_AGENT=1; shift ;;
    --skip-moshan) SKIP_MOSHAN=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage; exit 2 ;;
  esac
done

# 角色可组合（+ 分隔）：node / primary / standby / wechat
NEED_MOSHAN=0
NEED_PUSH=0
for part in $(printf '%s' "$ROLE" | tr '+' ' '); do
  case "$part" in
    node) ;;
    primary|standby) NEED_MOSHAN=1 ;;
    wechat) NEED_MOSHAN=1; NEED_PUSH=1 ;;
    *) echo "角色不合法: ${part}（可用 node / primary / standby / wechat，+ 可组合）" >&2; exit 2 ;;
  esac
done
HUB="${HUB%/}"

say() { printf '[moshan-install] %s\n' "$*"; }
die() { printf '[moshan-install] 错误: %s\n' "$*" >&2; exit 1; }

# ---------- 环境识别 ----------
DISTRO="unknown"
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  DISTRO="${PRETTY_NAME:-${ID:-unknown}}"
fi
ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) PLATFORM="linux-x64" ;;
  aarch64|arm64) PLATFORM="linux-arm64" ;;
  riscv64) PLATFORM="linux-riscv64" ;;
  armv7l|armv7|armhf) PLATFORM="linux-armv7" ;;
  *) die "不支持的架构: ${ARCH_RAW}（支持 arm64 / x64 / riscv64 / armv7）" ;;
esac
say "系统: ${DISTRO} | 架构: ${ARCH_RAW} -> ${PLATFORM} | 角色: ${ROLE}"

[ "$(id -u)" = "0" ] || [ "$DRY" = "1" ] || die "请用 root 运行（sudo bash）"

# ---------- 依赖（curl / python3 / tar） ----------
NEED=()
command -v curl >/dev/null 2>&1 || NEED+=("curl")
command -v python3 >/dev/null 2>&1 || NEED+=("python3")
command -v tar >/dev/null 2>&1 || NEED+=("tar")
if [ "${#NEED[@]}" -gt 0 ]; then
  say "安装依赖: ${NEED[*]}"
  if [ "$DRY" = "1" ]; then
    say "[dry-run] 会安装 ${NEED[*]}"
  elif command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${NEED[@]}"
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y "${NEED[@]}"
  elif command -v yum >/dev/null 2>&1; then
    yum install -y "${NEED[@]}"
  else
    die "缺少 ${NEED[*]}，且没有可用的包管理器（apt/dnf/yum）"
  fi
fi

if [ -z "$DEVICE_ID" ]; then
  DEVICE_ID="$(hostname 2>/dev/null | tr 'A-Z' 'a-z' | cut -d. -f1 | tr -cd 'a-z0-9._-')"
  [ -n "$DEVICE_ID" ] || DEVICE_ID="dev-$(date +%s)"
fi
[ -n "$NAME" ] || NAME="$DEVICE_ID"
[ -n "$TOKEN" ] || die "缺少 --token（虫巢的 fleet_token，可在接入向导的安装命令里拿到）"

# ---------- 1) 接入程序 pocket-agent ----------
install_agent() {
  say "安装接入程序到 /opt/pocket-agent"
  mkdir -p /opt/pocket-agent
  local meta ver tmp
  tmp="$(mktemp -d)"
  meta="$(curl -sk -m 20 "${HUB}/api/fleet/agent/latest?k=${TOKEN}")" || die "取 agent 版本失败（hub 不可达？${HUB}）"
  ver="$(printf '%s' "$meta" | python3 -c 'import sys,json;d=json.load(sys.stdin);print((d.get("release") or {}).get("version") or "")')"
  [ -n "$ver" ] || die "主端还没发布 agent 版本"
  say "agent 最新版本: ${ver}"
  curl -sk -m 60 -H "X-Agent-Token: ${TOKEN}" -o "${tmp}/pocket_agent.py" \
    "${HUB}/api/fleet/agent/download/${ver}"
  [ -s "${tmp}/pocket_agent.py" ] || die "下载 agent 失败"
  python3 - "${tmp}/pocket_agent.py" "${ver}" <<'PY'
import sys, json
src, ver = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8", errors="replace").read()
assert "def main" in s or "if __name__" in s, "agent 下载内容不对"
print("agent ok:", len(s), "bytes, want version", ver)
PY
  install -m 755 "${tmp}/pocket_agent.py" /opt/pocket-agent/pocket_agent.py
  python3 - "$HUB" "$HUB_BACKUP" "$DEVICE_ID" "$NAME" "$TOKEN" <<'PY'
import json, os, secrets, sys
hub, backup, dev_id, name, token = sys.argv[1:6]
p = "/opt/pocket-agent/config.json"
old = {}
if os.path.exists(p):
    try:
        old = json.load(open(p, encoding="utf-8"))
    except Exception:
        old = {}
old.update({
    "hub": hub,
    "device_id": dev_id,
    "name": name,
    "token": token,
    "interval": int(old.get("interval") or 30),
    "insecure_tls": True,
})
if backup:
    old["hub_backup"] = backup
if not old.get("fp"):
    old["fp"] = secrets.token_hex(16)
open(p, "w", encoding="utf-8").write(json.dumps(old, ensure_ascii=False, indent=2))
os.chmod(p, 0o600)
print("config written, fp =", old["fp"][:8] + "…")
PY
  cat > /etc/systemd/system/pocket-agent.service <<UNIT
[Unit]
Description=Pocket Agent (Moshan device reporter)
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/opt/pocket-agent
ExecStart=/usr/bin/python3 /opt/pocket-agent/pocket_agent.py
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable pocket-agent >/dev/null 2>&1 || true
  systemctl restart pocket-agent
  sleep 2
  systemctl is-active pocket-agent >/dev/null 2>&1 && say "pocket-agent 已运行" || say "pocket-agent 启动失败，请查 journalctl -u pocket-agent"
  rm -rf "$tmp"
}

# ---------- 2) Moshan 服务端（primary / standby / wechat 都要装） ----------
install_moshan() {
  say "安装 Moshan 服务端（${PLATFORM}）"
  mkdir -p /opt/moshan "${MOSHAN_HOME_DIR}/state/certs" "${MOSHAN_HOME_DIR}/state/logs" \
           "${MOSHAN_HOME_DIR}/library/收件箱" "${MOSHAN_HOME_DIR}/library/.回收站" \
           "${MOSHAN_HOME_DIR}/data"
  local tmp tgz
  tmp="$(mktemp -d)"
  tgz="${tmp}/moshan-server.tar.gz"
  local json url=""
  say "尝试 GitHub Release 下载 ${PLATFORM} 服务端包"
  json="$(curl -fsk -m 20 "https://api.github.com/repos/blackinkvc/moshan/releases/latest" || true)"
  if [ -n "$json" ]; then
    url="$(printf '%s' "$json" | ARCHWANT="${PLATFORM#linux-}" python3 -c '
import sys, json, os, re
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
want = os.environ.get("ARCHWANT", "")
for a in d.get("assets") or []:
    n = a.get("name", "")
    if re.search(r"moshan-server.*linux.*" + re.escape(want), n, re.I):
        print(a.get("browser_download_url", ""))
        break
' 2>/dev/null || true)"
  fi
  if [ -n "$url" ] && curl -fskL -m 600 -o "$tgz" "$url" && [ -s "$tgz" ]; then
    say "已从 GitHub Release 下载: ${url##*/}"
  else
    say "GitHub Release 没有${PLATFORM}包或下载失败，回退主库分发（板子 WiFi 上行慢，可能较久）"
    rm -f "$tgz"
    curl -fsk -m 900 -o "$tgz" "${HUB}/api/fleet/server/download?arch=${PLATFORM}&k=${TOKEN}" || die "拿不到 ${PLATFORM} 的 moshan-server 包（GitHub Release 与主库分发都失败）"
    [ -s "$tgz" ] || die "下载到的服务端包为空"
  fi
  mkdir -p "${tmp}/unp"
  tar -xzf "$tgz" -C "${tmp}/unp" || die "服务端包解压失败"
  local bin
  bin="$(find "${tmp}/unp" -maxdepth 3 -type f -name 'moshan-server*' ! -name '*.tar.gz' | head -1)"
  [ -n "$bin" ] || die "包里没找到 moshan-server"
  install -m 755 "$bin" /opt/moshan/moshan-server
  # 页面资源：服务端按可执行文件旁边的 assets/ 认 app_dir（ui.html / dash.html / 文章链路的 .py）。
  local adir
  adir="$(find "${tmp}/unp" -maxdepth 3 -type d -name assets | head -1)"
  if [ -n "$adir" ] && [ -f "${adir}/dash.html" ]; then
    mkdir -p /opt/moshan/assets
    cp -f "${adir}/"* /opt/moshan/assets/ 2>/dev/null || true
    say "页面资源已就位: /opt/moshan/assets（$(ls /opt/moshan/assets 2>/dev/null | wc -l | tr -d ' ') 个文件）"
  else
    say "警告：服务端包里没有 assets/（旧版包），Web 首页会显示 ui.html 缺失；请换新版服务端包"
  fi
  rm -rf "$tmp"
  say "可执行文件已就位: /opt/moshan/moshan-server ($(du -h /opt/moshan/moshan-server | cut -f1))"

  if [ ! -f "${MOSHAN_HOME_DIR}/state/config.json" ]; then
    python3 - "$MOSHAN_HOME_DIR" "$MOSHAN_TOKEN" <<'PY'
import json, os, secrets, sys
root, tok = sys.argv[1], sys.argv[2]
if not tok:
    tok = secrets.token_hex(16)
cfg = {
    "token": tok,
    "port": 8321,
    "local_port": 8323,
    "plain_port": 8322,
    "host": "0.0.0.0",
    "tls": True,
    "library_dir": os.path.join(root, "library"),
    "runtime_dir": os.path.join(root, "data"),
}
p = os.path.join(root, "state", "config.json")
open(p, "w", encoding="utf-8").write(json.dumps(cfg, ensure_ascii=False, indent=2))
os.chmod(p, 0o600)
print("moshan config written, token =", tok)
PY
  else
    say "已有 ${MOSHAN_HOME_DIR}/state/config.json，保留原配置"
  fi
  touch "${MOSHAN_HOME_DIR}/state/welcome_done"

  local extra_env=""
  if [ "$NEED_MOSHAN" = "1" ] && [ "$NEED_PUSH" = "0" ]; then
    extra_env="Environment=MOSHAN_NO_PUSH=1"
  fi
  cat > /etc/systemd/system/moshan.service <<UNIT
[Unit]
Description=Moshan Server (${ROLE})
After=network-online.target
Wants=network-online.target

[Service]
Environment=MOSHAN_HOME=${MOSHAN_HOME_DIR}
Environment=MOSHAN_NO_BOOT=1
${extra_env}
ExecStart=/opt/moshan/moshan-server
Restart=always
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable moshan >/dev/null 2>&1 || true
  systemctl restart moshan
  sleep 3
  systemctl is-active moshan >/dev/null 2>&1 && say "moshan 已运行（数据根 ${MOSHAN_HOME_DIR}）" || say "moshan 启动失败，请查 journalctl -u moshan"
}

if [ "$DRY" = "1" ]; then
  say "[dry-run] 角色=${ROLE} 平台=${PLATFORM} hub=${HUB}"
  if [ "$NEED_MOSHAN" = "1" ]; then
    say "[dry-run] 安装 /opt/moshan/moshan-server + ${MOSHAN_HOME_DIR} + systemd moshan（NO_PUSH=${NEED_PUSH}→0 则关闭）"
  fi
  [ "$SKIP_AGENT" = "1" ] || say "[dry-run] 安装 /opt/pocket-agent + systemd pocket-agent"
  exit 0
fi

if [ "$NEED_MOSHAN" = "1" ] && [ "$SKIP_MOSHAN" = "0" ]; then
  install_moshan
fi
if [ "$SKIP_AGENT" = "0" ]; then
  install_agent
fi

say "完成。角色=${ROLE} 设备=${DEVICE_ID} 平台=${PLATFORM}"
if [ "$NEED_MOSHAN" = "1" ]; then
  say "Moshan 端口: 8321(HTTPS) / 8322(HTTP LAN) / 8323(本机)；数据根 ${MOSHAN_HOME_DIR}"
fi
