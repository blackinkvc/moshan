import Foundation
import MoshanCore
import SwiftCrossUI

/// 概览页：顶栏 + 卡片网格。卡片切分照 mac 版工作台能看到的几块
/// （磁盘 / 存图 / 阅读 / 影音 / 巡检 / 服务 / 日报 / 工作日志），
/// 数据全部来自 `/api/dash`，跟网页版同源。
struct Dashboard: View {
    let snap: DashSnapshot?
    let loadError: String?
    let loading: Bool
    let online: Bool
    let onReload: () -> Void

    private let cardWidth: Int = 452
    private let cardHeight: Int = 152

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            if let loadError {
                errorBanner(loadError)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: T.gap) {
                    HStack(alignment: .top, spacing: T.gap) {
                        diskCard.frame(width: cardWidth, height: cardHeight)
                        galleryCard.frame(width: cardWidth, height: cardHeight)
                    }
                    HStack(alignment: .top, spacing: T.gap) {
                        readerCard.frame(width: cardWidth, height: cardHeight)
                        mediaCard.frame(width: cardWidth, height: cardHeight)
                    }
                    HStack(alignment: .top, spacing: T.gap) {
                        healthCard.frame(width: cardWidth, height: cardHeight)
                        servicesCard.frame(width: cardWidth, height: cardHeight)
                    }
                    HStack(alignment: .top, spacing: T.gap) {
                        reportCard.frame(width: cardWidth, height: cardHeight)
                        worklogCard.frame(width: cardWidth, height: cardHeight)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background(T.page)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(snap?.today ?? "—")
                    .font(T.font(16, .semibold))
                    .foregroundColor(T.text)
                Text(subtitle)
                    .font(T.font(11.5))
                    .foregroundColor(T.text3)
            }
            Spacer()
            if loading {
                Text("载入中…")
                    .font(T.font(11.5))
                    .foregroundColor(T.text3)
            }
            Text("刷新")
                .font(T.font(11.5, .medium))
                .foregroundColor(T.text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(T.chip)
                .cornerRadius(T.radiusSm)
                .onClick { onReload() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var subtitle: String {
        let weekday = snap?.weekday ?? ""
        let ver = snap?.lifecycle?.ver.map { "中台 v\($0)" } ?? "中台"
        return [weekday, ver, online ? "已连接" : "未连接"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Text("!")
                .font(T.font(11, .semibold))
                .foregroundColor(.white)
                .frame(width: 18, height: 18)
                .background(T.bad)
                .cornerRadius(9)
            Text(message)
                .font(T.font(11.5))
                .foregroundColor(T.text2)
                .lineLimit(2)
            Spacer()
        }
        .padding(12)
        .background(T.card)
        .cornerRadius(T.radiusSm)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    // MARK: - 卡片

    private var diskCard: some View {
        let disk = snap?.disk
        let pct = disk?.usedPct ?? 0
        return CardBox(title: "磁盘", badge: disk?.totalH ?? "—") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(format: "%.1f", pct))
                        .font(T.font(24, .semibold))
                        .foregroundColor(T.text)
                    Text("%")
                        .font(T.font(12, .medium))
                        .foregroundColor(T.text3)
                    Spacer()
                }
                bar(pct: pct / 100)
                Text("已用 \(disk?.usedH ?? "—") · 剩余 \(disk?.freeH ?? "—")")
                    .font(T.font(11.5))
                    .foregroundColor(T.text2)
                    .lineLimit(1)
            }
        }
    }

    private var galleryCard: some View {
        let gallery = snap?.gallery
        return CardBox(title: "存图", badge: gallery?.bytesH ?? "—") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(gallery?.images ?? 0)")
                        .font(T.font(24, .semibold))
                        .foregroundColor(T.text)
                    Text("张图 · \(gallery?.articles ?? 0) 篇")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                    Spacer()
                }
                kv("今日新增", "\(gallery?.todayNew ?? 0)")
                kv("实况 / 视频", "\(gallery?.live ?? 0) / \(gallery?.video ?? 0)")
            }
        }
    }

    private var readerCard: some View {
        let reader = snap?.reader
        let pct = reader?.pct ?? 0
        return CardBox(title: "阅读", badge: reader?.charsH ?? "—") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(reader?.read ?? 0)")
                        .font(T.font(24, .semibold))
                        .foregroundColor(T.text)
                    Text("/ \(reader?.total ?? 0) 篇")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                    Spacer()
                    Text(String(format: "%.0f%%", pct))
                        .font(T.font(12, .medium))
                        .foregroundColor(T.priHi)
                }
                bar(pct: pct / 100)
                kv("未读", "\(reader?.unread ?? 0)")
            }
        }
    }

    private var mediaCard: some View {
        let media = snap?.media
        return CardBox(title: "影音", badge: media?.up == true ? "服务在线" : "服务停着") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(media?.episodes ?? 0)")
                        .font(T.font(24, .semibold))
                        .foregroundColor(T.text)
                    Text("集 · \(media?.titles ?? 0) 部")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                    Spacer()
                }
                kv("占用", media?.bytesH ?? "—")
                kv("待看", "\(media?.pending ?? 0)")
            }
        }
    }

    private var healthCard: some View {
        let health = snap?.health
        let bad = (health?.anomalyCount ?? 0) > 0
        return CardBox(title: "巡检", badge: health?.status ?? "—") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(health?.anomalyCount ?? 0)")
                        .font(T.font(24, .semibold))
                        .foregroundColor(bad ? T.bad : T.text)
                    Text("条异常")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                    Spacer()
                }
                kv("上次跑", health?.lastRunAt ?? "—")
                kv("距今", health?.ageMinutes.map { String(format: "%.0f 分钟", $0) } ?? "—")
            }
        }
    }

    private var servicesCard: some View {
        let services = snap?.services ?? []
        let up = services.filter { $0.up == true }.count
        let downNames = services.filter { $0.up != true }.map { $0.name ?? $0.id }
        return CardBox(title: "插件服务", badge: "\(up)/\(services.count) 在线") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(up)")
                        .font(T.font(24, .semibold))
                        .foregroundColor(up > 0 ? T.text : T.text3)
                    Text("个在跑")
                        .font(T.font(11.5))
                        .foregroundColor(T.text3)
                    Spacer()
                }
                Text(downNames.isEmpty ? "全部在线" : "没起：" + downNames.prefix(3).joined(separator: "、"))
                    .font(T.font(11.5))
                    .foregroundColor(downNames.isEmpty ? T.text2 : T.warn)
                    .lineLimit(2)
            }
        }
    }

    private var reportCard: some View {
        let report = snap?.report
        return CardBox(title: "最近日报", badge: report?.latest?.key ?? "—") {
            VStack(alignment: .leading, spacing: 8) {
                Text(report?.latest?.head ?? "还没有日报")
                    .font(T.font(11.5))
                    .foregroundColor(T.text2)
                    .lineLimit(3)
                Spacer()
                kv("共", "\(report?.count ?? 0) 篇 · 更新 \(report?.updatedAt ?? "—")")
            }
        }
    }

    private var worklogCard: some View {
        let worklog = snap?.worklog
        let last = worklog?.items?.first
        return CardBox(title: "工作日志", badge: "\(worklog?.total ?? 0) 条") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    miniStat("跑", worklog?.runs ?? 0, T.text)
                    miniStat("成", worklog?.ok ?? 0, T.ok)
                    miniStat("败", worklog?.fail ?? 0, T.bad)
                    Spacer()
                }
                Text(last?.task ?? "还没跑过")
                    .font(T.font(11.5))
                    .foregroundColor(T.text2)
                    .lineLimit(1)
                Text(last?.start ?? "—")
                    .font(T.font(10.5))
                    .foregroundColor(T.text3)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 小零件

    private func bar(pct: Double) -> some View {
        let clamped = max(0, min(1, pct))
        let width = Double(cardWidth - 2 * T.pad) 
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(T.chip)
                .frame(width: width, height: 6)
                .cornerRadius(3)
            Rectangle()
                .fill(T.priHi)
                .frame(width: max(2, width * clamped), height: 6)
                .cornerRadius(3)
        }
        .frame(width: width, height: 6, alignment: .leading)
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .font(T.font(11.5))
                .foregroundColor(T.text3)
                .frame(width: 68, alignment: .leading)
            Text(value)
                .font(T.font(11.5))
                .foregroundColor(T.text2)
                .lineLimit(1)
            Spacer()
        }
    }

    private func miniStat(_ label: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Text("\(value)")
                .font(T.font(13, .semibold))
                .foregroundColor(color)
            Text(label)
                .font(T.font(10.5))
                .foregroundColor(T.text3)
        }
    }
}

/// 卡片外壳：白底、圆角 16、1px 边线、标题 12.5 灰、右上角一个胶囊小字。
struct CardBox<Content: View>: View {
    let title: String
    let badge: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(T.font(12.5, .semibold))
                    .foregroundColor(T.text2)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(T.font(10.5))
                        .foregroundColor(T.text3)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(T.chip)
                        .cornerRadius(6)
                        .lineLimit(1)
                }
            }
            content()
            Spacer(minLength: 0)
        }
        .padding(T.pad)
        .background(T.card)
        .cornerRadius(T.radius)
    }
}
