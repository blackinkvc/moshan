#!/bin/bash
# 一条命令：编译 → 组装 .app（图标 / sidecar / 页面资源）→ ad-hoc 签名 → 校验 → 装到 ~/Applications
#
# 在主仓里的位置是 native/，仓库根在上一层。构建目录放本机缓存盘，不放外挂卷：
# 主仓常在 exFAT 上，swift build 的 .build 每轮要写几万个中间文件，放上面慢得离谱。
set -euo pipefail

cd "$(dirname "$0")/.."
HERE="$(pwd)"                       # <repo>/native
REPO="$(cd "${HERE}/.." && pwd)"    # <repo>
APP="${HERE}/dist/MoshanNative.app"
SCRATCH="${HOME}/Library/Caches/moshan-swift-build"
# Rust 的 target 也别放外挂卷（跟 scripts/tauri-build.sh 同一个理由）
CARGO_TARGET="${HOME}/Library/Caches/moshan-tauri-target"
DEST="$HOME/Applications/MoshanNative.app"

echo "==> swift build (scratch: ${SCRATCH})"
swift build --disable-sandbox -c release --scratch-path "${SCRATCH}"
BIN="$(swift build --disable-sandbox -c release --scratch-path "${SCRATCH}" --show-bin-path)/MoshanNative"
[ -f "${BIN}" ] || { echo "构建产物不存在：${BIN}"; exit 1; }

echo "==> assemble ${APP}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}" "${APP}/Contents/MacOS/MoshanNative"
cp "${HERE}/Tools/Info.plist" "${APP}/Contents/Info.plist"
printf 'APPL????' > "${APP}/Contents/PkgInfo"
cp "${HERE}/Tools/icon.icns" "${APP}/Contents/Resources/icon.icns"

# 中台本体（sidecar）打进包：这样 App 自己就能起服务，不依赖任何外部安装。
# 注意 Cargo 的 bin 名叫 moshan-server，装进包要改名 moshan —— ServiceHost 按 moshan 定位，
# 服务端也靠「可执行文件旁边有没有 assets/」来认 app_dir。
SIDECAR_SRC=""
for c in "${CARGO_TARGET}/release/moshan-server" "${CARGO_TARGET}/release/moshan" \
         "${REPO}/rust/target/release/moshan-server" "${REPO}/rust/target/release/moshan"; do
  if [ -x "$c" ]; then SIDECAR_SRC="$c"; break; fi
done
if [ -n "${SIDECAR_SRC}" ]; then
  # 必须放 Contents/MacOS/：放 Resources/ 的话服务端认不出 app_dir，
  # 会退回源码路径（外挂卷），第一个同步 open 就卡死、端口永远绑不上。
  cp "${SIDECAR_SRC}" "${APP}/Contents/MacOS/moshan"
  chmod +x "${APP}/Contents/MacOS/moshan"
  echo "==> sidecar: ${SIDECAR_SRC} ($(du -h "${SIDECAR_SRC}" | cut -f1))"
else
  echo "!! 没找到 moshan 二进制（先 cd rust && cargo build --release -p moshan-server）"
  echo "   包里没有 sidecar 时，本 App 只能连已经在跑的服务"
fi

# 页面资源：网页模式（浏览器 / 手机）仍要用，服务端认 app_dir 靠它。
# 取运行目录那份最新的（它就是线上在跑的那份），退回仓库里的。
mkdir -p "${APP}/Contents/Resources/assets"
for f in dash.html ui.html hostwork_ui.html; do
  for c in "$HOME/MoshanRT/_工作台/${f}" "${REPO}/moshan/${f}"; do
    if [ -f "$c" ]; then cp "$c" "${APP}/Contents/Resources/assets/${f}"; break; fi
  done
done
echo "==> assets: $(ls "${APP}/Contents/Resources/assets" | tr '\n' ' ')"

echo "==> codesign (ad-hoc)"
# 仓库在 exFAT 上时，cp 会在每个文件旁撒一个 AppleDouble（._MoshanNative），
# codesign 会把它当成「没签名的子组件」直接失败（code object is not signed at all）。
# 进签名之前先清掉，不然在移动硬盘上永远打不出包。
find "${APP}" -name "._*" -delete >/dev/null 2>&1 || true
xattr -cr "${APP}" 2>/dev/null || true
codesign --force --sign - --preserve-metadata=entitlements "${APP}" 2>/dev/null || codesign --force --sign - "${APP}"
codesign --verify --strict "${APP}" && echo "verify ok"

# 装到固定路径：用户要在「系统设置 → 隐私与安全性 → 完全磁盘访问」里指认它，
# 路径每次都变的话，授权过一次也会丢。
echo "==> install -> ${DEST}"
rm -rf "${DEST}"
cp -R "${APP}" "${DEST}"
echo "==> done: ${DEST}"
