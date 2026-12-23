#if os(macOS)
import SwiftUI

/// The icon's stir: a spiral that starts at the top and widens as it turns, clockwise when `sweep` (radians) is positive.
/// Radii are fractions of the shape's width.
struct Swirl: Shape {
    let sweep: Double, from: Double, to: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            for index in 0...120 {
                let part = Double(index) / 120
                let angle = part * sweep - Double.pi / 2
                let radius = Double(rect.width) * (from + (to - from) * part)
                let point = CGPoint(x: Double(rect.midX) + radius * cos(angle), y: Double(rect.midY) + radius * sin(angle))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}

/// The app mark, in the icon's proportions (packaging/make-icon.swift) without its outer margin and edge.
/// Hidden from VoiceOver, so the name must stand next to it.
public struct RunstirMark: View {
    private let size: CGFloat

    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225).fill(RunstirPalette.accent.color)
            Swirl(sweep: -2.5 * Double.pi, from: 0.206, to: 0.4)
                .stroke(RunstirPalette.onAccent.color.opacity(0.5), style: StrokeStyle(lineWidth: size * 0.078, lineCap: .round))
            Image(systemName: "play.fill").font(.system(size: size * 0.24)).foregroundStyle(RunstirPalette.onAccent.color)
                .offset(x: size * 0.015)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Draws a `StepTrack`: done steps hold a check mark, and the current one is filled and wrapped in the icon's swirl.
/// A current step that ended without success shows a status symbol in place of the filled circle.
public struct StepTrackView: View {
    private let track: StepTrack

    public init(_ track: StepTrack) { self.track = track }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(track.items, id: \.number) { item in
                if item.number > 1 {
                    // The line into a step turns green once every step before it is done.
                    let done = track.items.prefix(item.number - 1).allSatisfy { $0.state == .done }
                    Capsule().fill((done ? RunstirPalette.success : RunstirPalette.border).color)
                        .frame(height: 2).padding(.horizontal, RunstirMetrics.spacing).accessibilityHidden(true)
                }
                step(item)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("실행까지의 단계")
    }

    private func step(_ item: StepTrack.Item) -> some View {
        HStack(spacing: 8) {
            ZStack {
                circle(item)
                mark(item.mark).foregroundStyle(markColor(item).color)
            }.frame(width: 34, height: 34)
            Text(item.step.title).font(.system(size: 12, weight: item.state == .current ? .semibold : .regular))
                .foregroundStyle((item.state == .upcoming ? RunstirPalette.textSecondary : RunstirPalette.text).color)
                .fixedSize()
        }.accessibilityElement(children: .ignore).accessibilityLabel(item.spoken)
    }

    @ViewBuilder private func circle(_ item: StepTrack.Item) -> some View {
        if item.state == .current {
            if item.result == nil { Circle().fill(RunstirPalette.accent.color).frame(width: 22, height: 22) }
            Swirl(sweep: 1.7 * Double.pi, from: 0.38, to: 0.47)
                .stroke(RunstirPalette.accentSoft.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        } else if item.result == nil {
            Circle().stroke(markColor(item).color, lineWidth: 1.5).frame(width: 22, height: 22)
        }
    }

    @ViewBuilder private func mark(_ mark: StepTrack.Mark) -> some View {
        switch mark {
        case .check: Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
        case .play: Image(systemName: "play.fill").font(.system(size: 9))
        case .warning: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 16))
        case .unknown: Image(systemName: "questionmark.circle.fill").font(.system(size: 18))
        case .failed: Image(systemName: "xmark.octagon.fill").font(.system(size: 18))
        case .number(let number): Text("\(number)").font(.system(size: 11, weight: .bold))
        }
    }

    private func markColor(_ item: StepTrack.Item) -> AdaptiveRGB {
        switch item.mark {
        case .check: RunstirPalette.success
        case .warning: RunstirPalette.warning
        case .failed: RunstirPalette.danger
        case .unknown: RunstirPalette.textSecondary
        case .number, .play: item.state == .current ? RunstirPalette.onAccent : RunstirPalette.textSecondary
        }
    }
}
#endif
