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
# Python 侧车：文章链路（`/api/article/fetch|classify`）由中台起子进程跑 article.py，
# 服务端按 `app_dir/article.py` 定位 —— 而 app_dir 就是 assets/。
# 少了它，「存文章 / 纯文章」一按就回「article.py 或 cuntu 的 .venv 不存在」
# （2026-11-30 踩过：换成原生 App 后只拷了三个 html，py 全漏了）。
# 这几个模块只依赖标准库，跟 article.py 放同一层就能被它的 sys.path 找到。
for f in article.py judge.py naming.py textfmt.py paths.py; do
  if [ -f "${REPO}/moshan/${f}" ]; then
    cp "${REPO}/moshan/${f}" "${APP}/Contents/Resources/assets/${f}"
  fi
done
echo "==> assets: $(ls "${APP}/Contents/Resources/assets" | tr '\n' ' ')"

# 装到固定路径：用户要在「系统设置 → 隐私与安全性 → 完全磁盘访问」里指认它，
# 路径每次都变的话，授权过一次也会丢。
#
# 顺序很重要：**先装、再签**。
# 仓库在 exFAT 上，只要文件带 xattr（签名就会写），卷上就自动多出一个 AppleDouble
# 伴生文件 `._xxx`。cp -R 过来以后，在 APFS 上它们成了真文件，codesign --verify --strict
# 会报 `a sealed resource is missing: file added`。所以在最终位置清干净再签，封存就对得上。
echo "==> install -> ${DEST}"
rm -rf "${DEST}"
cp -R "${APP}" "${DEST}"

echo "==> codesign"
find "${DEST}" -name "._*" -delete >/dev/null 2>&1 || true
xattr -cr "${DEST}" 2>/dev/null || true

# 用固定的本地自签证书签名，不要退回 ad-hoc。
# ad-hoc 的「身份」就是二进制的 cdhash —— 每次重编都变，TCC 认为换了个新程序，
# 之前点过的「允许访问文稿文件夹」全部作废，启动时再问一遍。
# 换成固定证书后 TCC 认的是 (bundle id + 证书)，重编一百次也只问过一次。
# 证书准备见 ~/Library/Application Support/Moshan/signing/（一次性，10 年有效）。
SIGN_ID="${MOSHAN_SIGN_ID:-Moshan Local Code Signing}"
if security find-identity -v -p codesigning 2>/dev/null | grep -qF "${SIGN_ID}"; then
  echo "    sign: ${SIGN_ID}"
  codesign --force --sign "${SIGN_ID}" --timestamp=none --preserve-metadata=entitlements "${DEST}" 2>/dev/null \
    || codesign --force --sign "${SIGN_ID}" --timestamp=none "${DEST}"
else
  echo "    ⚠ 找不到证书「${SIGN_ID}」，退回 ad-hoc —— TCC 授权每次重编都会丢"
  codesign --force --sign - --preserve-metadata=entitlements "${DEST}" 2>/dev/null || codesign --force --sign - "${DEST}"
fi
codesign --verify --strict "${DEST}" && echo "    verify ok"
echo "==> done: ${DEST}"

# 换完包一定要重启本体：还在跑的那个进程映射的是**旧**二进制，它的签名跟磁盘上的
# 新包对不上，macOS 会把它当「身份无法核实」而拒绝外挂卷与文稿目录 —— 界面不报错，
# 只是存图、阅读、收件箱、存文章全变成 0（2026-11-30 就是这么「挂」的，不是新包没生效）。
echo "==> 下一步：pkill -x MoshanNative; open -a ${DEST}"
