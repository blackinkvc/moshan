"""灰色 · 扫码下载（手机端插件页 `/gray`）。

为什么单独成模块而不是直接改 ui.html：
  ui.html 是与上游开发目录**逐字同步**的文件（同 about.py 顶部的说明）。往里加
  DOM 或脚本，下一次同步就被覆盖，且不报错。所以页面正文单独放 `gray.html`，入口挂在口袋首页顶栏「更多」抽屉里。
  2026-12-06 起 /gray 由 Rust 本体直接应答（读同一份 gray.html），本模块只剩 parity 参考价值。

这一页干两件事（用户 2026-11-25 提的）：
  1. 放二维码 → 填文件夹名 → 开始，调本机 `/Volumes/AI仓库/灰色` 的 CLI 下载网盘
  2. 另一个框：批量选图片（文件名就是最终名字）→ 存进同一个 `输出/<名字>/`

二维码与图片上传都走口袋自己的这条 HTTP 通道（同端口、同令牌），不另开服务；
口令校验与 pocket 一致：X-Token / ?k= / moshan_k cookie 三选一。
"""
from __future__ import annotations

import hmac
import json
import os
import re
import subprocess
import threading
import time
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, HTTPException, Request, UploadFile, File
from fastapi.responses import HTMLResponse

GRAY_DIR = Path(os.environ.get("GRAY_DIR", "/Volumes/AI仓库/灰色")).expanduser()
CLI = GRAY_DIR / "qrget.sh"
OUT_ROOT = GRAY_DIR / "输出"

MAX_LINES = 2000

_GRAY_HTML = Path(__file__).with_name("gray.html")
_TASKS: dict[str, dict] = {}
_QUEUE: list[str] = []            # 排队等跑的任务 id：CLI 单实例 + 共用 profile，只能串行
_ACTIVE: Optional[str] = None
_LOCK = threading.RLock()

_BAD_CHARS = re.compile(r'[\\/:*?"<>|\x00-\x1f]')
_SIZE_UNITS = {"B": 1, "KB": 1024, "MB": 1024 ** 2, "GB": 1024 ** 3}
_RE_TOTAL = re.compile(r"共 (\d+) 个目录 / (\d+) 个文件 / ([\d.]+)\s*(B|KB|MB|GB)")
_RE_FILE = re.compile(r"\[(\d+)/(\d+)\]\s+([\d.]+)%\s+([\d.]+)\s*(B|KB|MB|GB)")
_RE_TS = re.compile(r"^\[\d{2}:\d{2}:\d{2}\]\s*")


def _clean_name(raw: str) -> str:
    """文件夹名：去掉路径分隔符与控制字符，别让它跑出输出目录。"""
    s = _BAD_CHARS.sub("", (raw or "").strip()).strip(". ")
    s = s.replace("..", "")
    return s[:60]


def human(n: int) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024.0
    return f"{n:.1f} GB"


def _unique_path(directory: Path, name: str) -> Path:
    dest = directory / name
    if not dest.exists():
        return dest
    stem, suffix = Path(name).stem, Path(name).suffix
    i = 2
    while (directory / f"{stem}-{i}{suffix}").exists():
        i += 1
    return directory / f"{stem}-{i}{suffix}"


def _to_bytes(num: str, unit: str) -> float:
    return float(num) * _SIZE_UNITS.get(unit.upper(), 1)


def _push(t: dict, line: str) -> None:
    t["lines"].append(line)
    if len(t["lines"]) > MAX_LINES:
        del t["lines"][: len(t["lines"]) - MAX_LINES]
    m = re.search(r"保存位置：(.+)$", line)
    if m:
        t["out"] = m.group(1).strip()

    # 进度只认 CLI 这两行：目录列完报总量、每下完一个文件报 [i/N]
    body = _RE_TS.sub("", line)
    p = t["prog"]
    m = _RE_TOTAL.search(body)
    if m:
        p["files_total"] = int(m.group(2))
        p["bytes_total"] = _to_bytes(m.group(3), m.group(4))
        p["phase"] = "download"
        p["t0"] = p["t0"] or time.time()
        return
    m = _RE_FILE.search(body)
    if m:
        p["files_done"] = int(m.group(1))
        p["files_batch"] = int(m.group(2))
        p["bytes_done"] += _to_bytes(m.group(4), m.group(5))
        p["t0"] = p["t0"] or time.time()
        p["phase"] = "download"
        return
    if "保存位置：" in body:
        p["phase"] = "done"


def _snapshot(t: dict) -> dict:
    """把内部进度算成前端要的：百分比、速度、剩余秒数。"""
    p = t["prog"]
    denom = p["files_batch"] or p["files_total"]
    done = p["files_done"]
    pct = (100.0 * done / denom) if denom else 0.0
    if p["phase"] == "done":
        pct = 100.0
    elapsed = (time.time() - p["t0"]) if p["t0"] else 0.0
    speed = int(p["bytes_done"] / elapsed) if elapsed > 1 and p["bytes_done"] else 0
    eta = None
    if p["phase"] == "download" and done > 0 and denom > done and elapsed > 0:
        eta = int(elapsed / done * (denom - done))
    return {
        "phase": p["phase"],
        "pct": round(min(pct, 100.0), 1),
        "files_total": p["files_total"] or denom,
        "files_batch": p["files_batch"] or denom,
        "files_done": done,
        "bytes_total": int(p["bytes_total"]),
        "bytes_done": int(p["bytes_done"]),
        "speed": speed,
        "eta": eta,
        "elapsed": int(elapsed),
    }


def _queue_position(tid: str) -> int:
    """队列里的第几位（把正在跑的那单也算进去）；不在队列里返回 0。"""
    with _LOCK:
        if tid not in _QUEUE:
            return 0
        return _QUEUE.index(tid) + (2 if _ACTIVE else 1)


def _launch_next() -> None:
    """空闲就取队头起进程。所有启动都走这里，保证同一时刻只有一个 CLI 在跑。"""
    global _ACTIVE
    with _LOCK:
        if _ACTIVE:
            return
        task = None
        while _QUEUE:
            tid = _QUEUE.pop(0)
            cand = _TASKS.get(tid)
            if not cand or cand.get("cancelled"):
                continue
            task = cand
            break
        if not task:
            return
        _ACTIVE = task["id"]
        task["state"] = "running"
        task["running"] = True
        task["started"] = time.time()
        task["prog"]["phase"] = "list"
        task["prog"]["t0"] = 0.0
    try:
        proc = subprocess.Popen(
            task["cmd"], cwd=str(GRAY_DIR), env=task["env"], text=True, bufsize=1,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
    except OSError as exc:
        task["running"] = False
        task["state"] = "error"
        task["code"] = -1
        _push(task, f"启动失败：{exc}")
        with _LOCK:
            if _ACTIVE == task["id"]:
                _ACTIVE = None
        _launch_next()
        return
    task["proc"] = proc
    threading.Thread(target=_consume, args=(task, proc), daemon=True).start()


def _consume(t: dict, proc: subprocess.Popen) -> None:
    """逐行读 CLI 输出；@@QR 那一行是给界面用的登录二维码，不混进日志。"""
    try:
        for raw in proc.stdout or []:
            line = raw.rstrip("\n")
            if not line.strip():
                continue
            if line.startswith("@@QR "):
                try:
                    t["qr"] = json.loads(line[5:])
                except ValueError:
                    pass
                continue
            _push(t, line)
    except Exception as exc:                                  # noqa: BLE001
        _push(t, f"[读取输出失败] {exc}")
    finally:
        code = proc.wait()
        t["code"] = code
        t["running"] = False
        if t.get("stopped"):
            t["state"] = "cancelled"
        else:
            t["state"] = "done" if code == 0 else "error"
        if t["prog"]["phase"] != "done":
            t["prog"]["phase"] = "done" if (code == 0 and not t.get("stopped")) else "error"
        if code != 0 and not any("失败" in x for x in t["lines"][-5:]):
            _push(t, f"任务结束（退出码 {code}）")
        with _LOCK:
            global _ACTIVE
            if _ACTIVE == t["id"]:
                _ACTIVE = None
        _launch_next()


def register(app: FastAPI, cfg: dict, token: str) -> None:
    qr_dir = Path(cfg.get("inbox_dir") or (Path.home() / "Documents")) / "_灰色二维码"
    max_mb = int(cfg.get("max_upload_mb", 500) or 500)
    limit = max_mb * 1024 * 1024

    def auth(request: Request) -> None:
        k = (request.query_params.get("k") or request.headers.get("x-token")
             or request.cookies.get("moshan_k") or "")
        if not k or not hmac.compare_digest(k, token):
            raise HTTPException(401, "令牌无效")

    def _save_upload(file: UploadFile, dest: Path) -> int:
        written = 0
        try:
            with dest.open("wb") as out:
                while True:
                    chunk = file.file.read(1 << 20)
                    if not chunk:
                        break
                    written += len(chunk)
                    if written > limit:
                        raise ValueError(f"超过 {max_mb}MB 上限")
                    out.write(chunk)
        except Exception:
            dest.unlink(missing_ok=True)
            raise
        return written

    def _image_name(file: UploadFile) -> str:
        raw = Path(file.filename or f"图片-{int(time.time())}").name
        return _BAD_CHARS.sub("", raw).strip() or f"图片-{int(time.time())}"

    # ------------------------------------------------------------------ 状态
    @app.get("/api/gray/status")
    def gray_status(request: Request) -> dict:
        auth(request)
        ready = CLI.exists() and os.access(CLI, os.X_OK)
        active = _TASKS.get(_ACTIVE or "")
        return {
            "ok": ready and OUT_ROOT.exists(),
            "root": str(GRAY_DIR),
            "out": str(OUT_ROOT),
            "running": bool(active and active.get("running")),
            "task": active["id"] if active and active.get("running") else "",
            "queue": len(_QUEUE),
            "mounted": GRAY_DIR.exists(),
        }

    # ------------------------------------------------------------ 二维码上传
    @app.post("/api/gray/qr")
    def gray_qr(request: Request, file: UploadFile = File(...)) -> dict:
        auth(request)
        if not GRAY_DIR.exists():
            raise HTTPException(400, "移动硬盘没挂上（找不到 灰色 目录）")
        qr_dir.mkdir(parents=True, exist_ok=True)
        safe = _image_name(file)
        dest = _unique_path(qr_dir, safe)
        try:
            n = _save_upload(file, dest)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return {"path": str(dest), "name": dest.name, "size": human(n), "bytes": n}

    # -------------------------------------------------------------- 起下载
    @app.post("/api/gray/run")
    async def gray_run(request: Request) -> dict:
        """进队列就返回：忙的时候不挡人，接着填下一单即可，轮到了自动开跑。"""
        auth(request)
        body = await request.json()
        name = _clean_name(body.get("name", ""))
        if not name:
            raise HTTPException(400, "请先填文件夹名")
        target = str(body.get("path") or "").strip()
        if not target:
            raise HTTPException(400, "还没放二维码")
        qr_size = 0
        if target.startswith(("http://", "https://")):
            arg = target
        else:
            p = Path(target)
            if not p.is_file():
                raise HTTPException(400, "二维码没收到：文件不见了，请重新放一次")
            arg = str(p)
            qr_size = p.stat().st_size
        if not CLI.exists():
            raise HTTPException(400, "找不到灰色 CLI（移动硬盘没挂上？）")

        env = dict(os.environ)
        env["QRGET_GUI"] = "1"              # 让 CLI 把二维码送出来，不另开浏览器窗口
        env["FORCE_COLOR"] = "0"
        cmd = ["/bin/zsh", str(CLI), arg, "--name", name]
        lim = body.get("limit")             # 自检用：只下前 n 个，页面不放这个入口
        if isinstance(lim, int) and 0 < lim <= 20:
            cmd += ["--limit", str(lim)]

        with _LOCK:
            tid = f"{int(time.time() * 1000):x}{os.urandom(2).hex()}"
            task = {"id": tid, "name": name, "state": "queued", "running": False,
                    "code": None, "lines": [], "qr": None, "out": "",
                    "started": 0.0, "cmd": cmd, "env": env, "cancelled": False,
                    "prog": {"phase": "queued", "files_total": 0, "files_batch": 0,
                             "files_done": 0, "bytes_total": 0.0, "bytes_done": 0.0,
                             "t0": 0.0}}
            _TASKS[tid] = task
            _QUEUE.append(tid)
            for old in list(_TASKS)[:-6]:                     # 只留最近几个任务的日志
                if old not in _QUEUE and old != _ACTIVE:
                    _TASKS.pop(old, None)
        position = _queue_position(tid)
        _launch_next()
        running = task["state"] == "running"
        return {"id": tid, "name": name, "queued": not running, "position": position,
                "qr_received": True, "qr_size": human(qr_size) if qr_size else "链接"}

    @app.get("/api/gray/task/{tid}")
    def gray_task(tid: str, request: Request) -> dict:
        auth(request)
        t = _TASKS.get(tid)
        if not t:
            raise HTTPException(404, "没有这个任务")
        pos = _queue_position(tid)
        return {"id": tid, "name": t["name"], "lines": t["lines"], "qr": t["qr"],
                "out": t["out"], "running": t["running"], "code": t["code"],
                "state": t["state"], "queue_pos": pos,
                "progress": _snapshot(t)}

    @app.post("/api/gray/stop")
    def gray_stop(request: Request) -> dict:
        auth(request)
        stopped_queued = 0
        with _LOCK:
            for tid in list(_QUEUE):
                t = _TASKS.get(tid)
                if t:
                    t["cancelled"] = True
                    t["state"] = "cancelled"
                    _push(t, "已取消排队")
                _QUEUE.remove(tid)
                stopped_queued += 1
            t = _TASKS.get(_ACTIVE or "")
        if not t or not t.get("running"):
            return {"ok": True, "stopped": False, "cancelled": stopped_queued}
        proc = t.get("proc")
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=6)
            except subprocess.TimeoutExpired:
                proc.kill()
        t["running"] = False
        t["stopped"] = True
        _push(t, "已手动停止（已下好的文件保留，重跑同一条会增量补齐）")
        return {"ok": True, "stopped": True, "cancelled": stopped_queued}

    # ----------------------------------------------------------- 批量存图
    @app.post("/api/gray/images")
    def gray_images(request: Request, files: list[UploadFile] = File(...)) -> dict:
        auth(request)
        name = _clean_name(request.query_params.get("name", ""))
        if not name:
            raise HTTPException(400, "请先填文件夹名")
        if not GRAY_DIR.exists():
            raise HTTPException(400, "移动硬盘没挂上（找不到 灰色 目录）")
        target = OUT_ROOT / name
        target.mkdir(parents=True, exist_ok=True)
        saved, failed = [], []
        batch = 0
        for f in files:
            ctype = (f.content_type or "").lower()
            if ctype and not ctype.startswith("image/"):
                failed.append({"name": f.filename or "", "error": "只收图片"})
                continue
            dest = _unique_path(target, _image_name(f))
            try:
                n = _save_upload(f, dest)
                if batch + n > 2 * 1024 * 1024 * 1024:      # 单次两 G，防止误选整段视频
                    dest.unlink(missing_ok=True)
                    raise ValueError("这一批太大，请分几次传")
                batch += n
                saved.append({"name": dest.name, "size": human(n), "path": str(dest)})
            except ValueError as exc:
                failed.append({"name": f.filename or "", "error": str(exc)})
            except OSError as exc:
                failed.append({"name": f.filename or "", "error": str(exc)[:120]})
        return {"saved": saved, "failed": failed, "dir": str(target)}

    # ---------------------------------------------------------------- 页面
    @app.get("/gray", response_class=HTMLResponse)
    def gray_page() -> HTMLResponse:
        return HTMLResponse(_page_html(), headers={"Cache-Control": "no-store"})


# ---------------------------------------------------------------- 入口注入
# 底部标签栏在 ui.html 里是 `<nav>` 五颗按钮，ui.html 自己的脚本在 body 末尾就
# `querySelectorAll('nav button')` 绑过事件了；注入脚本（拼在 </body> 前）后插入，
# 不会被它接管，所以这颗按钮自己绑 click，只负责跳 /gray。
_TAB = """
<style>
  #mosh-gray-tab svg{width:21px;height:21px}
  #mosh-gray-tab .gb{width:21px;height:21px;border-radius:6px;display:flex;
    align-items:center;justify-content:center;color:#f1ede6;font-size:10px;
    font-weight:600;letter-spacing:.5px;background:linear-gradient(160deg,#5a5a55,#2c2c29);
    box-shadow:inset 0 1px 0 rgba(255,255,255,.16)}
</style>
<script>
(function(){
  function mount(){
    var nav = document.querySelector('nav');
    if (!nav || document.getElementById('mosh-gray-tab')) return;
    var K = new URLSearchParams(location.search).get('k')
          || localStorage.getItem('pocket_token') || '';
    var b = document.createElement('button');
    b.id = 'mosh-gray-tab';
    b.setAttribute('aria-label', '灰色');
    b.innerHTML = '<span class="gb">灰</span><span>灰色</span>';
    b.addEventListener('click', function(){
      location.href = '/gray' + (K ? '?k=' + encodeURIComponent(K) : '');
    });
    nav.appendChild(b);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mount);
  else mount();
  setTimeout(mount, 600); setTimeout(mount, 2000);
})();
</script>
"""


def inject(html: str) -> str:
    """2026-11-26 起不再往口袋首页底栏插格。

    底栏已经收成三格（文件 / 存 / 对话），再被插件插一格就是第四格、风格也不一路
    （深色方块 vs 线性图标）。入口改挂在顶栏「更多」抽屉里，跳到 /gray 时自己带令牌。
    保留这个函数是为了 server.py 里那处调用点不用改。
    """
    return html


def _page_html() -> str:
    """页面正文在 `gray.html`（与 ui.html 同级，打包时随 assets 一起走）。

    2026-12-06 起 Rust 本体也读这同一份文件来应答 `/gray` —— Python 服务已经不是
    主服务，这里只留作 parity 对拍。**改页面去改 `moshan/gray.html`**，别在这里加字符串。
    """
    return _GRAY_HTML.read_text(encoding="utf-8")
