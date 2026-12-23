#if os(macOS)
import AppKit
import SwiftUI

extension AdaptiveRGB {
    /// Resolved each time it is drawn, so an open window follows a change of the system appearance.
    public var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
        }
    }

    public var color: Color { Color(nsColor: nsColor) }
}

/// Type styles by role. Decided in #455 (docs/brand-assets.md): system fonts stand in for the spec's families —
/// SF Pro for Inter, the system Korean fallback (Apple SD Gothic Neo) for Noto Sans KR, SF Mono for JetBrains Mono.
/// Nothing is bundled, so the app ships no font files or font licenses.
public enum RunstirFont {
    public static let title = Font.system(size: 22, weight: .semibold)
    public static let heading = Font.system(size: 15, weight: .semibold)
    /// The one line a decision needs: what an approval changes, a risk, a cause, the name of an item.
    public static let emphasis = Font.system(size: 13, weight: .semibold)
    public static let body = Font.system(size: 13)
    public static let caption = Font.system(size: 11)
    public static let mono = Font.system(size: 12, design: .monospaced)
}

extension View {
    /// Surface and text color shared by every Runstir window, in the system's light or dark appearance. Links and
    /// controls tint with `accentSoft`.
    public func runstirTheme() -> some View {
        self.foregroundStyle(RunstirPalette.text.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RunstirPalette.background.color)
            .tint(RunstirPalette.accentSoft.color)
    }
}

/// The one filled call-to-action style: `onAccent` text on an `accent` fill.
public struct RunstirPrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RunstirFont.emphasis)
            .foregroundStyle(RunstirPalette.onAccent.color)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RunstirPalette.accent.color.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
    }
}
#endif
