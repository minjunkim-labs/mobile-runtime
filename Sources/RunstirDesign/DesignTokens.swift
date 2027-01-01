import Foundation

/// An sRGB color kept as plain bytes so tokens and their contrast can be tested without AppKit.
public struct RGB: Equatable, Sendable {
    public let red: UInt8, green: UInt8, blue: UInt8

    public init(hex: UInt32) {
        red = UInt8((hex >> 16) & 0xFF); green = UInt8((hex >> 8) & 0xFF); blue = UInt8(hex & 0xFF)
    }

    /// WCAG 2.x relative luminance.
    var luminance: Double {
        func linear(_ byte: UInt8) -> Double {
            let value = Double(byte) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.x contrast ratio, 1...21, regardless of argument order.
    public func contrast(with other: RGB) -> Double {
        let (high, low) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (high + 0.05) / (low + 0.05)
    }
}

/// One token's value in each appearance. Views draw it with `.color`, which follows the window's appearance.
public struct AdaptiveRGB: Equatable, Sendable {
    public let light: RGB, dark: RGB

    public init(light: UInt32, dark: UInt32) {
        self.light = RGB(hex: light); self.dark = RGB(hex: dark)
    }
}

/// Every color the GUI draws with, for the light and the dark appearance. Change a value here, nowhere else.
public enum RunstirPalette {
    // MARK: Brand accent
    // Ink (monochrome), so hue is left to status. These three tokens are the whole accent: a new brand color changes
    // only this block and the app icon, which keeps its own copy (docs/brand-assets.md).

    /// Fills and selection marks.
    public static let accent = AdaptiveRGB(light: 0x1F2328, dark: 0xF2F2F4)
    /// The accent as text and tint, and the outline of the focused device row. The system draws every other focus ring
    /// in its own color. It reads like body text, so a link also needs an underline or a border.
    public static let accentSoft = accent
    /// Text drawn on an `accent` fill.
    public static let onAccent = AdaptiveRGB(light: 0xFFFFFF, dark: 0x16161A)

    // MARK: Surfaces, text and status

    public static let background = AdaptiveRGB(light: 0xFFFFFF, dark: 0x0F1115)
    public static let panel = AdaptiveRGB(light: 0xF5F5F8, dark: 0x161A21)
    public static let panelRaised = AdaptiveRGB(light: 0xECECF1, dark: 0x1D222B)
    /// Decorative separator. Never the only cue for state or selection.
    public static let border = AdaptiveRGB(light: 0xD8D8DF, dark: 0x272D38)
    public static let text = AdaptiveRGB(light: 0x1D1D1F, dark: 0xE8EAF0)
    public static let textSecondary = AdaptiveRGB(light: 0x5F5F66, dark: 0xA9A9B0)
    public static let success = AdaptiveRGB(light: 0x14713F, dark: 0x3DD68C)
    public static let warning = AdaptiveRGB(light: 0x8A5200, dark: 0xF5B84B)
    public static let danger = AdaptiveRGB(light: 0xB3261E, dark: 0xFF6B6B)

    /// Text colors paired with the surfaces they are drawn on, in both appearances; the contrast test walks this list.
    public static let textPairs: [(name: String, foreground: RGB, background: RGB)] = {
        let surfaces = [("background", background), ("panel", panel), ("panelRaised", panelRaised)]
        let texts = [("text", text), ("textSecondary", textSecondary), ("accentSoft", accentSoft),
                     ("success", success), ("warning", warning), ("danger", danger)]
        let pairs = texts.flatMap { t in surfaces.map { s in ("\(t.0) on \(s.0)", t.1, s.1) } }
            + [("onAccent on accent", onAccent, accent)]
        return pairs.flatMap { [("light: \($0.0)", $0.1.light, $0.2.light), ("dark: \($0.0)", $0.1.dark, $0.2.dark)] }
    }()
}

/// Window geometry and spacing, in points.
public enum RunstirMetrics {
    public static let windowWidth = 1160.0
    public static let windowHeight = 660.0
    public static let windowMinWidth = 1024.0
    public static let windowMinHeight = 560.0
    public static let sidebarWidth = 184.0
    public static let cornerRadius = 10.0
    public static let spacing = 12.0
    public static let padding = 20.0
}
