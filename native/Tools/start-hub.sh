#!/bin/bash
# 在终端上下文里跑中台：终端已持有文档目录授权，绕开 App 子进程的 TCC 挂起。
# 用「包里的 sidecar」，跟 App 拉起来的是同一个二进制。
exec "$HOME/Applications/MoshanNative.app/Contents/MacOS/moshan" "$@"
