#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// What the check left, under the headline or a result with a cause: each cause with its next step, then one line for the checks
/// that wait for those.
struct CheckRows: View {
    let rows: OpenCheckRows
    /// The plan on screen shows the command that its approval runs.
    let planShows: @MainActor (String) -> Bool

    var body: some View {
        ForEach(rows.causes, id: \.id) { CheckRow(check: $0, planShows: planShows) }
        if !rows.waiting.isEmpty {
            let mark = statusMark("unknown")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("\(mark.word) \(rows.waiting.count)개", systemImage: mark.symbol).foregroundStyle(mark.color.color).fixedSize()
                Text(GUIText.waitingChecks(rows.waiting)).fixedSize(horizontal: false, vertical: true)
            }.textSelection(.enabled).help(rows.waiting.map(\.id).joined(separator: ", ")).accessibilityElement(children: .combine)
        }
    }
}

struct CheckRow: View {
    let check: CheckResult
    let planShows: @MainActor (String) -> Bool

    var body: some View {
        // An unknown often gives what was observed again as the start of its reason.
        let observed = check.outcome.observed.flatMap { check.outcome.reason?.contains($0) == true ? nil : ToolText($0) }
        let reason = check.outcome.reason.map { ToolText($0) }
        // The button that opens the output is a control of its own, so it stays out of the row that is read as one.
        VStack(alignment: .leading, spacing: 4) {
            facts(observed, reason).accessibilityElement(children: .combine)
            OriginalText(observed?.original ?? reason?.original)
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).help(check.id)
    }

    private func facts(_ observed: ToolText?, _ reason: ToolText?) -> some View {
        let mark = statusMark(check.status.rawValue)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(mark.word, systemImage: mark.symbol).foregroundStyle(mark.color.color)
                Text(GUIText.checkTitle(check)).font(RunstirFont.emphasis)
            }
            if let observed { Text(observed.summary) }
            if let reason { Text(reason.summary) }
            // The plan leaves a warning out, so what it must reach stands here.
            if check.status != .pass, let required = check.outcome.required { FactRows([.init(name: "요구", value: GUIText.projectText(required))]) }
            if let remediation = check.outcome.remediation {
                Text(GUIText.projectText(remediation.summary))
                if let command = remediation.command, !planShows(command) { Text(command).font(RunstirFont.mono) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a tool printed, unchanged and folded: the line above it already says why.
struct OriginalText: View {
    private let text: String?
    init(_ text: String?) { self.text = text }

    var body: some View {
        if let text {
            DisclosureGroup("원문 보기") {
                Text(text).font(RunstirFont.mono).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.top, 6)
            }
        }
    }
}
#endif
