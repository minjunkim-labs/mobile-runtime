#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import SwiftUI

/// A titled region of a window. The title is a heading so VoiceOver can jump between regions.
struct StepSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(4)
        } label: {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }
}

/// The whole plan-id stays on screen and copyable. VoiceOver hears only a short prefix.
struct PlanIdentifierView: View {
    let id: String

    var body: some View {
        HStack {
            Text("계획 식별자: \(id)").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .accessibilityLabel("계획 식별자, \(GUIText.spokenPrefix(id))로 시작")
                .accessibilityHint("전체 값은 복사 버튼으로 복사합니다.")
            Button("복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(id, forType: .string)
                announce("계획 식별자를 복사했습니다.")
            }.controlSize(.small)
        }
    }
}

/// A log or file path with a way to reach it, since a path in text alone cannot be opened.
struct PathLine: View {
    let label: String
    let path: String

    var body: some View {
        HStack {
            Text("\(label): \(path)").textSelection(.enabled)
            Button("Finder에서 보기") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }.controlSize(.small).accessibilityLabel("\(label)를 Finder에서 보기")
        }
    }
}

/// Status is never colour alone: the symbol and the word carry it, and the symbol is hidden from VoiceOver.
struct CheckStatusMark: View {
    let status: CheckStatus

    var body: some View {
        Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
    }

    private var symbol: String {
        switch status {
        case .pass: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .pass: .green
        case .warning: .orange
        case .error: .red
        case .unknown: .secondary
        }
    }
}

/// One environment check. Passing checks use the same row inside a collapsed group.
struct CheckRow: View {
    let check: CheckResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                CheckStatusMark(status: check.status)
                Text("\(GUIText.state(check.status.rawValue)) · \(check.title)").font(.headline)
            }
            Text(check.id).font(.caption).foregroundStyle(.secondary)
            if let observed = check.outcome.observed { Text(observed) }
            if let reason = check.outcome.reason { Text(reason) }
            if let remediation = check.outcome.remediation {
                Text(remediation.summary)
                if let command = remediation.command { Text(command).font(.system(.body, design: .monospaced)) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
#endif
