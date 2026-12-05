import SwiftCrossUI

/// 左栏：品牌 +「工作台」组 +「功能」组 + 页脚。
/// 信息架构照 mac 版 `Sidebar.swift`：244 宽、行高 31、分组标题 11pt。
enum Section: String, CaseIterable {
    case overview
    case plugins
    case settings

    var title: String {
        switch self {
            case .overview: return "概览"
            case .plugins: return "插件与网页"
            case .settings: return "设置"
        }
    }

    var glyph: String {
        switch self {
            case .overview: return "▦"
            case .plugins: return "❏"
            case .settings: return "⚙"
        }
    }
}

struct Sidebar: View {
    let current: Section
    let online: Bool
    let version: String
    let onPick: (Section) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
            Divider(T.line).padding(.horizontal, 14)

            VStack(alignment: .leading, spacing: 1) {
                groupTitle("工作台")
                row(.overview)
                groupTitle("功能")
                row(.plugins)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            Spacer()

            Divider(T.line).padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 1) {
                row(.settings)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            foot
        }
        .frame(
            minWidth: Double(T.sideWidth),
            maxWidth: Double(T.sideWidth),
            maxHeight: Double.infinity,
            alignment: .topLeading
        )
        .background(T.side)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            Text("山")
                .font(T.font(15, .semibold))
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(T.priHi)
                .cornerRadius(9)

            VStack(alignment: .leading, spacing: 1) {
                Text("工作台")
                    .font(T.font(15.5, .semibold))
                    .foregroundColor(T.text)
                Text("AI 项目 · 本机")
                    .font(T.font(11))
                    .foregroundColor(T.text3)
            }
            Spacer()
            dot
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var dot: some View {
        // 没有 Circle 裁剪的自绘点：小方块 + 圆角就够了，48 点不到的直径看不出区别。
        Text("")
            .frame(width: 8, height: 8)
            .background(online ? T.ok : T.text3)
            .cornerRadius(4)
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(T.font(11, .semibold))
            .foregroundColor(T.text3)
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    private func row(_ section: Section) -> some View {
        let selected = section == current
        return HStack(spacing: 9) {
            Text(section.glyph)
                .font(T.font(12))
                .foregroundColor(selected ? T.priHi : T.text3)
                .frame(width: 16)
            Text(section.title)
                .font(T.font(12.5, selected ? .medium : .regular))
                .foregroundColor(selected ? T.text : T.text2)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: Double(T.rowHeight), alignment: .leading)
        .background(selected ? T.priSoft : Color.clear)
        .cornerRadius(T.radiusSm)
        .onClick { onPick(section) }
    }

    private var foot: some View {
        HStack(spacing: 6) {
            Text(version.isEmpty ? "未连接" : "v\(version)")
                .font(T.font(10.5))
                .foregroundColor(T.text3)
            Spacer()
            Text(online ? "在线" : "离线")
                .font(T.font(10.5))
                .foregroundColor(online ? T.ok : T.text3)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }
}
