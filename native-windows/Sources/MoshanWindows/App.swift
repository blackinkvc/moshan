import DefaultBackend
import Foundation
import MoshanCore
import SwiftCrossUI

/// 入口。`DefaultBackend` 在 macOS 上解析成 AppKitBackend、Windows 上解析成
/// WinUIBackend —— 同一份 body，两边各用各的原生控件。
@main
struct MoshanWindowsApp: App {
    var body: some Scene {
        WindowGroup("中台 · Windows") {
            RootView()
        }
        .defaultSize(width: 1240, height: 820)
    }
}

struct RootView: View {
    @State private var section: Section = .overview
    @State private var snapshot: DashSnapshot?
    @State private var loadError: String?
    @State private var loading = false
    @State private var online = false
    @State private var version = ""

    private let config = MoshanConfig.load()

    private var client: HubClient {
        HubClient(config: config)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(current: section, online: online, version: version) { picked in
                section = picked
            }
            content
                .frame(maxWidth: Double.infinity, maxHeight: Double.infinity, alignment: .topLeading)
        }
        .frame(maxWidth: Double.infinity, maxHeight: Double.infinity)
        .background(T.page)
        .task {
            await reload()
        }
    }

    @ViewBuilder
    private var content: some View {
        if section == .overview {
            Dashboard(
                snap: snapshot,
                loadError: loadError,
                loading: loading,
                online: online,
                onReload: { Task { await reload() } }
            )
        } else if section == .plugins {
            PluginsPage(services: snapshot?.services ?? [], config: config)
        } else {
            SettingsPage(config: config, snap: snapshot)
        }
    }

    /// 一次拉齐：`/api/dash` 已经把所有卡片要的数都装在同一个响应里，
    /// 不用为了八张卡打八个接口（mac 版也是这么干的）。
    @MainActor
    private func reload() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }

        do {
            let fresh = try await client.dash()
            snapshot = fresh
            online = true
            version = fresh.lifecycle?.ver ?? ""
            loadError = nil
        } catch {
            online = false
            loadError = error.localizedDescription
        }
    }
}
