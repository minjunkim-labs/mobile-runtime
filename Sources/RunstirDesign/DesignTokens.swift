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

/// Every color the GUI draws with. Provisional (dark only, purple accent): change a value here, nowhere else.
public enum RunstirPalette {
    public static let background = RGB(hex: 0x0F1115)
    public static let panel = RGB(hex: 0x161A21)
    public static let panelRaised = RGB(hex: 0x1D222B)
    /// Decorative separator. Never the only cue for state or selection.
    public static let border = RGB(hex: 0x272D38)
    public static let text = RGB(hex: 0xE8EAF0)
    public static let textSecondary = RGB(hex: 0x8B93A3)
    /// Fills and selection marks. As text on the dark surfaces it is below 4.5:1, so text uses `accentSoft`.
    public static let accent = RGB(hex: 0x6B5CFF)
    public static let accentSoft = RGB(hex: 0xA89DFF)
    /// Text drawn on an `accent` fill.
    public static let onAccent = RGB(hex: 0xFFFFFF)
    public static let success = RGB(hex: 0x3DD68C)
    public static let warning = RGB(hex: 0xF5B84B)
    public static let danger = RGB(hex: 0xFF6B6B)

    /// Text colors paired with the surfaces they are drawn on; the contrast test walks this list.
    public static let textPairs: [(name: String, foreground: RGB, background: RGB)] = {
        let surfaces = [("background", background), ("panel", panel), ("panelRaised", panelRaised)]
        let texts = [("text", text), ("textSecondary", textSecondary), ("accentSoft", accentSoft),
                     ("success", success), ("warning", warning), ("danger", danger)]
        return texts.flatMap { t in surfaces.map { s in ("\(t.0) on \(s.0)", t.1, s.1) } }
            + [("onAccent on accent", onAccent, accent)]
    }()
}

/// Window geometry and spacing, in points.
public enum RunstirMetrics {
    public static let windowWidth = 1000.0
    public static let windowHeight = 660.0
    public static let windowMinWidth = 840.0
    public static let windowMinHeight = 560.0
    public static let sidebarWidth = 220.0
    public static let cornerRadius = 10.0
    public static let spacing = 12.0
    public static let padding = 20.0
}
