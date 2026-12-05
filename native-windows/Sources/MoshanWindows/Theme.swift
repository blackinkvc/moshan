import SwiftCrossUI

/// 视觉口径逐项抄网页版（`moshan/dash.html` 的 CSS 变量），跟 mac 原生版
/// `native/Sources/MoshanNative/Theme.swift` 同一张表 —— 两边的数字不该有两种说法。
///
/// SwiftCrossUI 没有 `NSColor`，所以这里全用 `Color`，深浅两套走
/// `.adaptive(light:dark:)`，由后端按系统主题挑一个。
enum T {
    // MARK: - 颜色

    static let page = Color.adaptive(light: hex(0xF3F4F8), dark: hex(0x0A0D13))
    static let side = Color.adaptive(light: hex(0xFAFBFD), dark: hex(0x10141A))
    static let card = Color.adaptive(light: hex(0xFFFFFF), dark: hex(0x14181F))
    static let card2 = Color.adaptive(light: hex(0xF8F9FC), dark: hex(0x1A1E27))
    static let line = Color.adaptive(light: hex(0xE5E8EF), dark: hex(0x252A35))
    static let chip = Color.adaptive(light: hex(0xF1F3F8), dark: hex(0x1A1E27))

    static let text = Color.adaptive(light: hex(0x111420), dark: hex(0xE9ECF3))
    static let text2 = Color.adaptive(light: hex(0x565F6E), dark: hex(0xB4BCCB))
    static let text3 = Color.adaptive(light: hex(0x7C8698), dark: hex(0x8D97A9))

    static let pri = Color.adaptive(light: hex(0x3B4252), dark: hex(0x8D919B))
    static let priHi = Color.adaptive(light: hex(0x7C72F2), dark: hex(0xC3BEFD))
    static let priSoft = Color.adaptive(light: hex(0xEEF0FE), dark: hex(0x1C1B31))

    static let ok = Color.adaptive(light: hex(0x0D9F6E), dark: hex(0x35C48F))
    static let warn = Color.adaptive(light: hex(0xC07908), dark: hex(0xE0A33A))
    static let bad = Color.adaptive(light: hex(0xDC2626), dark: hex(0xF07070))

    // MARK: - 尺寸（CSS 那套 px 直接当 pt 用，96dpi 下两边观感接近）

    static let sideWidth: Int = 244
    static let rowHeight: Int = 31
    static let gap: Int = 14
    static let pad: Int = 15
    static let radius: Int = 16
    static let radiusSm: Int = 10

    // MARK: - 字体

    static func font(_ size: Double, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func hex(_ value: Int, _ opacity: Double = 1) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: opacity
        )
    }
}
