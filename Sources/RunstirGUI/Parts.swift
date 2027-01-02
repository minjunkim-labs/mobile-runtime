#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// Names on the left, their values beside them. VoiceOver reads each pair as one element.
struct FactRows: View {
    struct Fact {
        let name: String
        let value: String
        var mono = false
        /// One line cut in the middle; the help shows it whole. For a place to look at, never for something to approve.
        var oneLine = false
        var warning = false
        /// Read instead of the name and the value.
        var spoken: String?
        var help: String?
        /// Stays on screen when `ResultRows` folds the others: what to do next.
        var kept = false
    }

    let facts: [Fact]
    init(_ facts: [Fact?]) { self.facts = facts.compactMap { $0 } }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: RunstirMetrics.spacing, verticalSpacing: 8) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                GridRow {
                    Text(fact.name).foregroundStyle(RunstirPalette.textSecondary.color).fixedSize().accessibilityHidden(true)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if fact.warning {
                            let mark = ProjectHeadline.Tone.warning.mark
                            Image(systemName: mark.symbol).foregroundStyle(mark.color.color).accessibilityHidden(true)
                        }
                        Text(fact.value).font(fact.mono ? RunstirFont.mono : RunstirFont.body)
                            .lineLimit(fact.oneLine ? 1 : nil).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: !fact.oneLine)
                            .accessibilityLabel(fact.spoken ?? "\(fact.name), \(fact.value)")
                            .help(fact.help ?? (fact.oneLine ? fact.value : ""))
                    }
                }
            }
        }
    }
}

/// The rows of a result under its heading. `folds` puts them behind `자세히`, but never the next step or a warning.
struct ResultRows: View {
    let facts: [FactRows.Fact]
    let folds: Bool
    init(_ facts: [FactRows.Fact?], folds: Bool) { self.facts = facts.compactMap { $0 }; self.folds = folds }

    var body: some View {
        if folds {
            let kept = facts.filter { $0.kept || $0.warning }, details = facts.filter { !$0.kept && !$0.warning }
            if !kept.isEmpty { FactRows(kept) }
            if !details.isEmpty {
                DisclosureGroup("자세히") { FactRows(details).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6) }
            }
        } else {
            FactRows(facts)
        }
    }
}

/// A group that stands right under a headline which already names it.
@MainActor func group(@ViewBuilder content: () -> some View) -> some View {
    GroupBox {
        VStack(alignment: .leading, spacing: 8) { content() }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(6)
    }
}

/// A header with an icon and words, so the group is never told apart by color alone. `focus` takes the VoiceOver focus of a
/// new plan.
@MainActor func group(_ title: String, symbol: String, focus: AccessibilityFocusState<ProjectView.Region?>.Binding? = nil,
                      @ViewBuilder content: () -> some View) -> some View {
    GroupBox {
        VStack(alignment: .leading, spacing: 8) { content() }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(6)
    } label: {
        let label = Label(title, systemImage: symbol).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
        if let focus { label.accessibilityFocused(focus, equals: .plan) } else { label }
    }
}

/// A header's device picker, as wide as the chosen name, from 160 to 360 points: the path beside it gets the rest. A pop-up
/// button fills any width it is offered, so a hidden text sets the size; its side padding stands for the button's edge and arrows.
@MainActor func fitted(_ chosen: String?, @ViewBuilder picker: () -> some View) -> some View {
    Text(chosen ?? "기기를 선택하세요").lineLimit(1).padding(.horizontal, 22).padding(.vertical, 4).hidden()
        .frame(minWidth: 160)
        .overlay(alignment: .center) { picker().labelsHidden().help(chosen ?? "") }
        .frame(maxWidth: 360, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
}

/// A screen with nothing in it yet: what to do and its one filled button, which Return presses.
@MainActor func emptyState(_ title: String, symbol: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
    ContentUnavailableView {
        Label { Text(title) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
    } description: {
        Text(detail).foregroundStyle(RunstirPalette.textSecondary.color)
    } actions: {
        Button(button, action: action).buttonStyle(RunstirPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
}

extension View {
    /// The screen's one filled button when `filled`; a plain system button otherwise.
    @ViewBuilder func primary(_ filled: Bool, enabled: Bool) -> some View {
        if filled {
            buttonStyle(RunstirPrimaryButtonStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.5)
        } else {
            disabled(!enabled)
        }
    }
}

extension ProjectHeadline.Tone {
    var mark: (symbol: String, color: AdaptiveRGB) {
        switch self {
        case .success: ("checkmark.circle.fill", RunstirPalette.success)
        case .warning: ("exclamationmark.triangle.fill", RunstirPalette.warning)
        case .unknown: ("questionmark.circle", RunstirPalette.textSecondary)
        case .failed: ("xmark.octagon.fill", RunstirPalette.danger)
        case .cancelled: ("minus.circle.fill", RunstirPalette.textSecondary)
        case .pending: ("ellipsis.circle", RunstirPalette.textSecondary)
        }
    }
}

extension StepResult {
    init(_ status: CheckStatus) {
        self = switch status {
        case .pass: .succeeded
        case .warning: .warning
        case .unknown: .unknown
        case .error: .failed
        }
    }
}

extension TrackStep {
    init(_ stand: ProjectProgress.Stand) {
        self = switch stand {
        case .check: .checkEnvironment
        case .install: .installTools
        case .device: .chooseDevice
        case .run: .run
        }
    }
}

/// Warning and unknown are never drawn like a pass: each has its own icon and word.
func statusMark(_ value: String) -> (word: String, symbol: String, color: AdaptiveRGB) {
    switch value {
    case "pass": (GUIText.state(value), "checkmark.circle.fill", RunstirPalette.success)
    case "warning": (GUIText.state(value), "exclamationmark.triangle.fill", RunstirPalette.warning)
    case "unknown": (GUIText.state(value), "questionmark.circle.fill", RunstirPalette.textSecondary)
    default: (GUIText.state(value), "xmark.octagon.fill", RunstirPalette.danger)
    }
}
#endif
