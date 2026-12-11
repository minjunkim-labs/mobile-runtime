#if canImport(SwiftUI)
import SwiftUI

extension RGB {
    public var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }
}

/// Type styles by role. Decided in #455 (docs/brand-assets.md): system fonts stand in for the spec's families —
/// SF Pro for Inter, the system Korean fallback (Apple SD Gothic Neo) for Noto Sans KR, SF Mono for JetBrains Mono.
/// Nothing is bundled, so the app ships no font files or font licenses.
public enum RunstirFont {
    public static let title = Font.system(size: 22, weight: .semibold)
    public static let heading = Font.system(size: 15, weight: .semibold)
    public static let body = Font.system(size: 13)
    public static let caption = Font.system(size: 11)
    public static let mono = Font.system(size: 12, design: .monospaced)
}

extension View {
    /// Dark surface, text color and scheme shared by every Runstir window. Links and controls tint with `accentSoft`,
    /// the accent shade that reads as text on the dark surfaces.
    public func runstirTheme() -> some View {
        self.foregroundStyle(RunstirPalette.text.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RunstirPalette.background.color)
            .tint(RunstirPalette.accentSoft.color)
            .preferredColorScheme(.dark)
    }
}

/// The one filled call-to-action style: `onAccent` text on an `accent` fill.
public struct RunstirPrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RunstirFont.body.weight(.semibold))
            .foregroundStyle(RunstirPalette.onAccent.color)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RunstirPalette.accent.color.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
    }
}
#endif
