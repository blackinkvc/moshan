fn main() {
    // 口袋页是远端来源（http://<桌面机>:<端口>/），远端页面默认调不到应用自定义命令。
    // 这里把离线存档三条命令登记进 ACL 清单，再由 capabilities/pocket-remote.json
    // 只对 http 远端放行这三条 —— 别的一律不放。
    let attrs = tauri_build::Attributes::new().app_manifest(
        tauri_build::AppManifest::new().commands(&[
            "pocket_chat_save",
            "pocket_chat_get",
            "pocket_chat_meta",
            "probe_host",
            "discover_hosts",
            "open_remote",
        ]),
    );
    tauri_build::try_build(attrs).expect("failed to run tauri-build");
}
