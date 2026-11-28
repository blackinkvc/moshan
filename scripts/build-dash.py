#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 dash-src/ 合回 moshan/dash.html（单文件）。

为什么是「源码分文件、产物仍单文件」：
  · 分发链路只认一个 dash.html —— `pages.rs:ensure_page` 拿整份字节比对后铺到数据根，
    打包（Tauri resources）也只带这一个文件。改成多文件的话，这两处都得跟着改，
    而它们属于「别乱动」的部分。
  · 编辑体验要的是「一个文件只装一件事」—— 2.1 万行滚一下就迷路，改一张卡得在
    一万四千行里找位置。所以源码留在 dash-src/，产物照旧单文件。

用法：
  python3 scripts/build-dash.py            # 生成 moshan/dash.html
  python3 scripts/build-dash.py --check     # 只检查产物是否与源码一致（CI/check.sh 用）

标记格式（各自占一整行，行首不能有缩进）：
  /*@css:css/00-tokens-base.css*/      → 换成该文件全文
  //@js:js/01-core.js                   → 换成该文件全文

顺序即 manifest：index.html 里标记的先后就是拼接顺序，脚本不排序、不猜测。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, 'dash-src')
TEMPLATE = os.path.join(SRC_DIR, 'index.html')
TARGET = os.path.join(ROOT, 'moshan', 'dash.html')

CSS_RE = re.compile(r'^\s*/\*@css:([^\s*]+)\*/\s*$')
JS_RE = re.compile(r'^\s*//@js:([^\s]+)\s*$')


def render():
    with open(TEMPLATE, encoding='utf-8') as f:
        tpl = f.read().split('\n')

    out = []
    seen = set()
    for no, line in enumerate(tpl, 1):
        m = CSS_RE.match(line) or JS_RE.match(line)
        if not m:
            out.append(line)
            continue
        rel = m.group(1)
        path = os.path.join(SRC_DIR, rel)
        if not os.path.isfile(path):
            raise SystemExit(f'index.html:{no} 引用的 {rel} 不存在')
        seen.add(rel)
        with open(path, encoding='utf-8') as f:
            body = f.read()
        # 按行拼回去：文件里保留着原文的空行与缩进，一个字节都不改。
        # 末尾那个换行由 join('\n') 负责，所以 split 出来的空尾要丢掉。
        parts = body.split('\n')
        if parts and parts[-1] == '':
            parts.pop()
        out.extend(parts)

    # 源码目录里没被引用的文件 = 忘了挂上去，直接报出来（静默丢代码最难查）
    stray = []
    for sub in ('css', 'js'):
        d = os.path.join(SRC_DIR, sub)
        if not os.path.isdir(d):
            continue
        for name in sorted(os.listdir(d)):
            if name.endswith('.css') or name.endswith('.js'):
                rel = f'{sub}/{name}'
                if rel not in seen and not name.startswith('.'):
                    stray.append(rel)
    if stray:
        sys.stderr.write('警告：这些文件没被 index.html 引用，产物里不会有它们：\n')
        for s in stray:
            sys.stderr.write(f'  - {s}\n')

    return '\n'.join(out)


def main(argv):
    text = render()
    check = '--check' in argv
    if check:
        try:
            with open(TARGET, encoding='utf-8') as f:
                cur = f.read()
        except FileNotFoundError:
            sys.stderr.write('dash.html 不存在\n')
            return 1
        if cur == text:
            print(f'ok: dash.html 与 dash-src/ 一致（{len(text)} 字节）')
            return 0
        # 给出可定位的差异行
        a, b = cur.split('\n'), text.split('\n')
        for i in range(min(len(a), len(b))):
            if a[i] != b[i]:
                sys.stderr.write(f'不一致：第 {i+1} 行\n  产物: {a[i][:100]}\n  源码: {b[i][:100]}\n')
                break
        else:
            sys.stderr.write(f'不一致：行数不同（产物 {len(a)} / 源码 {len(b)}）\n')
        sys.stderr.write('跑一次 python3 scripts/build-dash.py 重新生成\n')
        return 1

    out = argv[argv.index('--out') + 1] if '--out' in argv else TARGET
    tmp = out + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write(text)
    os.replace(tmp, out)
    print(f'已生成 {out}（{len(text)} 字节，{text.count(chr(10)) + 1} 行）')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
