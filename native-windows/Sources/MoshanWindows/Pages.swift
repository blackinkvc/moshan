import Foundation
import MoshanCore
import SwiftCrossUI

/// 插件与网页：一个服务一行，能打开的就「用浏览器打开」。
///
/// **为什么不在窗口里嵌网页**：SwiftCrossUI 的 WinUI 后端没有实现
/// `BackendFeatures.WebViews`（只有 AppKit 后端有），`WebView` 在 Windows 上
/// 直接不可用。要在窗口里嵌 WebView2 得自己写一个 WinUI interop 层，那是另一件事。
/// 这一版先按「系统浏览器」这条路走 —— 打开的是同一个网页，功能不缺，只少了内嵌。
struct PluginsPage: View {
    let services: [Service]
    let config: MoshanConfig
    @Environment(\.openURL) var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if services.isEmpty {
                        emptyHint
                    } else {
                        ForEach(services) { service in
                            row(service)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background(T.page)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("插件与网页")
                    .font(T.font(16, .semibold))
                    .foregroundColor(T.text)
                Text("跟网页版同一批服务；点「打开」用系统浏览器进入")
                    .font(T.font(11.5))
                    .foregroundColor(T.text3)
            }
            Spacer()
            Text("网页版")
                .font(T.font(11.5, .medium))
                .foregroundColor(T.text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(T.chip)
                .cornerRadius(T.radiusSm)
                .onClick {
                    if let url = config.dashURL { openURL(url) }
                }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var emptyHint: some View {
        Text("还没拿到服务列表 —— 概览页先刷新一次。")
            .font(T.font(11.5))
            .foregroundColor(T.text3)
            .padding(14)
            .background(T.card)
            .cornerRadius(T.radiusSm)
    }

    private func row(_ service: Service) -> some View {
        let up = service.up == true
        let href = service.href ?? ""
        return HStack(spacing: 10) {
            Text("")
                .frame(width: 8, height: 8)
                .background(up ? T.ok : T.text3)
                .cornerRadius(4)
            VStack(alignment: .leading, spacing: 2) {
                Text(service.name ?? service.id)
                    .font(T.font(12.5, .medium))
                    .foregroundColor(T.text)
                Text(detail(service))
                    .font(T.font(11))
                    .foregroundColor(T.text3)
                    .lineLimit(1)
            }
            Spacer()
            if !href.isEmpty {
                Text(up ? "打开" : "仍可打开")
                    .font(T.font(11.5, .medium))
                    .foregroundColor(up ? T.priHi : T.text2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(T.priSoft)
                    .cornerRadius(T.radiusSm)
                    .onClick {
                        if let url = config.pluginURL(href) { openURL(url) }
                    }
            } else {
                Text(up ? "常驻" : "未运行")
                    .font(T.font(11))
                    .foregroundColor(T.text3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: Double.infinity, alignment: .leading)
        .background(T.card)
        .cornerRadius(T.radiusSm)
    }

    private func detail(_ service: Service) -> String {
        var parts: [String] = []
        if let port = service.port { parts.append("端口 \(port)") }
        if service.installed == false { parts.append("未安装") }
        if service.lazy == true { parts.append("按需启动") }
        if let why = service.why, !why.isEmpty { parts.append(why) }
        return parts.joined(separator: " · ")
    }
}

/// 设置：只读地摊开「我在连哪、连的是哪份配置」。
/// 这一版故意不给写权限 —— 配置归服务端（`config.json`），客户端改了会跟服务端打架。
struct SettingsPage: View {
    let config: MoshanConfig
    let snap: DashSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("设置")
                        .font(T.font(16, .semibold))
                        .foregroundColor(T.text)
                    Text("客户端只读；端口与令牌由中台自己维护")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    group("连接") {
                        line("端口", "\(config.localPort)（明文回环）")
                        line("TLS 端口", "\(config.tlsPort)")
                        line("令牌", config.token.isEmpty ? "空（服务端可能没开鉴权）" : "已读，\(config.token.prefix(6))…")
                        line("配置文件", config.sourcePath.isEmpty ? "没找到" : config.sourcePath)
                    }
                    group("数据") {
                        line("资料库", config.libraryDir.isEmpty ? (snap?.root ?? "—") : config.libraryDir)
                        line("日报", "\(snap?.report?.count ?? 0) 篇 · 最近 \(snap?.report?.latest?.key ?? "—")")
                        line("工作日志", "\(snap?.worklog?.total ?? 0) 条")
                    }
                    group("本体") {
                        line("版本", snap?.lifecycle?.ver ?? "—")
                        line("累计开机", "\(snap?.lifecycle?.boots ?? 0) 次")
                        line("崩溃", "\(snap?.lifecycle?.crashes ?? 0) 次")
                        line("本次已运行", uptime)
                    }
                    Text("Windows 客户端（SwiftCrossUI）· 界面与 macOS 原生版、网页版同源数据")
                        .font(T.font(10.5))
                        .foregroundColor(T.text3)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background(T.page)
    }

    private var uptime: String {
        guard let secs = snap?.lifecycle?.running?.secs else { return "—" }
        let hours = Int(secs) / 3600
        let minutes = (Int(secs) % 3600) / 60
        return "\(hours) 小时 \(minutes) 分"
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(T.font(11, .semibold))
                .foregroundColor(T.text3)
            content()
        }
        .padding(14)
        .frame(maxWidth: Double.infinity, alignment: .leading)
        .background(T.card)
        .cornerRadius(T.radius)
    }

    private func line(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(key)
                .font(T.font(11.5))
                .foregroundColor(T.text3)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(T.font(11.5))
                .foregroundColor(T.text2)
                .lineLimit(3)
            Spacer()
        }
    }
}
