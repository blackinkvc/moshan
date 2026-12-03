import AppKit
import Vision

// 墨录 · 图片取字（macOS 自带的 Vision，不是大模型）
//
// 分工是这样的：**系统认字，4B 认钱**。
// 本地 4B 没有眼睛，让它看图既慢又瞎；而 Vision 的 `VNRecognizeTextRequest`
// 认中文账单几乎是满分的，一张手机截图 0.2~0.6 秒，全程本地、不联网、不要 key。
// 认出来的文字再交给 4B 去抽字段、归账本 —— 那是纯文本任务，4B 才行。
//
// 排版信息要留着：账单截图的价值一半在「哪一行是合计」。Vision 给的是一个个
// 文本块（带 boundingBox），默认顺序不保证是阅读顺序，所以自己按坐标聚行，
// 让「实付」「¥38.50」落在同一行里，模型才认得出这是一对。

enum MoluOCR {
    enum Failure: LocalizedError {
        case noImage
        case empty

        var errorDescription: String? {
            switch self {
            case .noImage: return "这张图打不开（HEIC / 无损格式先转成 PNG 再试）"
            case .empty: return "图里没认出字。换张清楚的截图，或者手填。"
            }
        }
    }

    /// 主入口：图片字节 → 按阅读顺序排好的文字。内部丢到后台线程，不堵 UI。
    static func text(from data: Data) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do { cont.resume(returning: try sync(data)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private struct Frag {
        let s: String
        let x: CGFloat
        let y: CGFloat   // 已翻成「上大下小」，跟屏幕直觉一致
        let h: CGFloat
    }

    private static func sync(_ data: Data) throws -> String {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw Failure.noImage }
        return try sync(cg)
    }

    private static func sync(_ cg: CGImage) throws -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate          // .fast 认中文账单会掉字
        req.usesLanguageCorrection = true
        // 中文优先、英文兜底：账单里金额和店铺名常常中英混排。
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        if #available(macOS 13.0, *) {
            req.automaticallyDetectsLanguage = true
        }

        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])

        let frags: [Frag] = (req.results ?? []).compactMap { ob in
            guard let top = ob.topCandidates(1).first else { return nil }
            let t = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            let bb = ob.boundingBox
            return Frag(s: t, x: bb.minX, y: 1 - bb.maxY, h: bb.height)
        }
        guard !frags.isEmpty else { throw Failure.empty }

        // 先按行分组：竖直方向重叠超过一半就算同一行（截图里同一行的字高低不齐，
        // 用 `abs(y - y0) < h` 这种硬阈值会把「实付」和「¥38.50」拆成两行）。
        let sorted = frags.sorted { a, b in
            if abs(a.y - b.y) <= max(a.h, b.h) * 0.55 { return a.x < b.x }
            return a.y < b.y
        }

        var lines: [[Frag]] = []
        for f in sorted {
            if let i = lines.indices.last,
               let ref = lines[i].first,
               abs(f.y - ref.y) <= max(f.h, ref.h) * 0.55 {
                lines[i].append(f)
            } else {
                lines.append([f])
            }
        }

        return lines.map { line in
            line.sorted { $0.x < $1.x }
                .map(\.s)
                // 同一行里各列用空格隔开：中文词本身不会被空格切开（Vision 一块就是一段），
                // 而「商品名  ¥38.00」这种两列关系靠空格才看得见。
                .joined(separator: " ")
        }
        .joined(separator: "\n")
    }
}
