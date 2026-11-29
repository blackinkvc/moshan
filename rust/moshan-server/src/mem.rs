// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：把本进程用过的内存还给系统。
// 不做：不换分配器、不调 malloc 参数——macOS 上用的就是系统 malloc，问题不在它慢，
//       而在它「宁可留着空闲页也不还给 OS」，于是 RSS 只涨不落。

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::OnceLock;

/// 让系统回收本进程 malloc zone 里的空闲页，返回实际归还的字节数。
///
/// `malloc_zone_pressure_relief(NULL, 0)` 是 libc 的公开接口：遍历所有 zone，
/// 把完全空掉的页 `madvise(MADV_FREE)` 掉。正在用的页一颗都不动，所以可以随时调。
#[cfg(target_os = "macos")]
fn relief_once() -> usize {
    unsafe extern "C" {
        fn malloc_zone_pressure_relief(zone: *mut std::ffi::c_void, goal: usize) -> usize;
    }
    // zone = null：全部 zone；goal = 0：能还多少还多少。
    unsafe { malloc_zone_pressure_relief(std::ptr::null_mut(), 0) }
}

#[cfg(not(target_os = "macos"))]
fn relief_once() -> usize {
    // Linux/Windows 没有直接对应物，glibc 在 free 大块时会自己 munmap，不必额外做。
    0
}

/// 两次真正调用之间的最小间隔。pressure_relief 要拿 malloc 的锁、遍历 zone，
/// 一次是微秒级，但也没必要每秒来一遍。
const MIN_GAP_SECS: u64 = 25;
static LAST_CALL: AtomicU64 = AtomicU64::new(0);

fn now_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// 顺手还一次（带节流）。给「刚发完一张大图」这类时机用。
pub fn relief_soon() {
    if relief_once_ready() {
        let freed = relief_once();
        if freed >= 8 << 20 {
            eprintln!("[moshan-rs] 归还空闲内存 {:.1} MB", freed as f64 / 1048576.0);
        }
    }
}

fn relief_once_ready() -> bool {
    let now = now_secs();
    let last = LAST_CALL.load(Ordering::Relaxed);
    if now.saturating_sub(last) < MIN_GAP_SECS {
        return false;
    }
    LAST_CALL.compare_exchange(last, now, Ordering::Relaxed, Ordering::Relaxed).is_ok()
}

/// 后台每 60 秒还一次。闲着的机器上这是零成本；忙的时候顶多多几次页错误。
///
/// 用一条独立 std 线程而不是 tokio 任务：这活儿不要 runtime，也免得某个
/// 卡死的请求把整条 reactor 拖住时它还跟着停。
pub fn spawn(no_relief: bool) {
    static STARTED: OnceLock<()> = OnceLock::new();
    if no_relief || STARTED.set(()).is_err() {
        return;
    }
    std::thread::Builder::new()
        .name("moshan-mem".into())
        .spawn(|| loop {
            std::thread::sleep(std::time::Duration::from_secs(60));
            LAST_CALL.store(now_secs(), Ordering::Relaxed);
            let freed = relief_once();
            if freed >= 8 << 20 {
                eprintln!("[moshan-rs] 归还空闲内存 {:.1} MB", freed as f64 / 1048576.0);
            }
        })
        .ok();
}
