import Core
import Foundation

/// What a check or a tool said, as the project window shows it: a line or two, and a longer output apart. The cause is never
/// only in `original`.
public struct ToolText: Equatable, Sendable {
    /// In words, with the tool's own sentence that says why.
    public let summary: String
    /// What the tool printed, unchanged. nil when `summary` says it all.
    public let original: String?

    /// This many lines are read at a glance, so they stay as they are.
    private static let shortLines = 3

    public init(_ text: String) {
        guard text.split(whereSeparator: \.isNewline).count > Self.shortLines else {
            summary = GUIText.projectText(text); original = nil
            return
        }
        // Core puts its own sentence before what the tool printed.
        if let joint = text.range(of: " — "), !text[..<joint.lowerBound].contains(where: \.isNewline) {
            let printed = String(text[joint.upperBound...])
            summary = GUIText.projectText("\(text[..<joint.lowerBound]) — \(Self.cause(in: printed))"); original = printed
        } else {
            summary = GUIText.projectText(Self.cause(in: text)); original = text
        }
    }

    /// Gradle says what failed and why under its own heading, up to the next one that starts with `* `. A long output can arrive
    /// without its start. Elsewhere the first error says it, and without one the first line.
    private static func cause(in printed: String) -> String {
        let lines = printed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let heading = lines.firstIndex { $0.hasPrefix("* What went wrong:") }
        let section = lines[(heading.map { $0 + 1 } ?? 0)...]
        if heading != nil || section.contains(where: { $0.hasPrefix("* ") }) {
            // What was running, and which module asked for a file, are no cause.
            let noise = ["> Task ", "> Configure ", "Required by:", "project :"]
            let said = section.prefix { !$0.hasPrefix("* ") && !$0.hasPrefix("BUILD FAILED") }
                .filter { line in !noise.contains { line.hasPrefix($0) } }
                .map { $0.hasPrefix("> ") ? String($0.dropFirst(2)) : $0 }
            if !said.isEmpty { return said.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " ") }
        }
        return lines.first { $0.localizedCaseInsensitiveContains("error:") } ?? lines.first ?? printed
    }
}

/// The checks under the window's headline, each cause once. A check that only waits for one of them has nothing to do yet, so
/// those share one line that names them (#555). What the approval on screen settles, or its manual step for Flutter's generated
/// files, is left to the folded details, as `openChecks` does for a step that the plan names (#561).
public struct OpenCheckRows: Equatable, Sendable {
    public let causes: [CheckResult]
    public let waiting: [CheckResult]

    public init(_ open: [CheckResult], plan: PreparationPlan?) {
        let left = open.filter { check in !Self.isSettled(check, by: plan, among: open) }
        waiting = left.filter { check in Self.waits(check, for: left) }
        let ids = Set(waiting.map(\.id))
        causes = left.filter { !ids.contains($0.id) }
    }

    /// Where the full text of a check stands: here, or else in the details.
    public var shownInFull: Set<String> { Set(causes.map(\.id)) }

    private static func waits(_ check: CheckResult, for others: [CheckResult]) -> Bool {
        guard check.status == .unknown, let reason = check.outcome.reason else { return false }
        let others = others.filter { $0.id != check.id }
        if let blocker = PreparationStep.waitsFor(reason) { return others.contains { $0.id == blocker } }
        if ["the selected Gradle target is unavailable", "the evaluated Android tuple is unavailable"].contains(reason) {
            return others.contains { $0.id == "android.target" }
        }
        // The same output of one tool under another check, which says what to do about it.
        guard let printed = ToolText(reason).original else { return false }
        return others.contains { $0.outcome.remediation != nil && $0.outcome.observed?.contains(printed) == true }
    }

    private static func isSettled(_ check: CheckResult, by plan: PreparationPlan?, among open: [CheckResult]) -> Bool {
        guard let plan else { return false }
        let installs = Set(plan.steps.filter { $0.kind == "install" }.map(\.id))
        // npm tells its cache only once Node is there.
        func lacksNode(_ check: CheckResult) -> Bool {
            check.id == "host.workspace-access" && check.status == .unknown && installs.contains("tools.node")
                && check.outcome.reason?.hasPrefix("npm's effective cache path could not be read") == true
        }
        if check.id == "android.flutter.execution" {
            return !installs.isDisjoint(with: ["flutter.sdk", "tools.java"]) || plan.steps.contains { $0.id == "android.flutter.generated" && $0.kind != "reuse" }
        }
        guard !lacksNode(check) else { return true }
        guard check.status == .unknown, let blocker = PreparationStep.waitsFor(check.outcome.reason) else { return false }
        return open.contains { $0.id == blocker && lacksNode($0) }
    }
}

extension DoctorReport {
    /// Gradle has not downloaded what this project needs. Nothing about Android can be read before that, its devices included,
    /// so this is what the window names (#555). Without the project's own dependencies Gradle is not even asked, and those come first.
    public var missesGradleFiles: Bool {
        !checks.contains { $0.id == "android.project" && $0.status != .pass } && checks.contains {
            $0.status == .warning && ["android.target", "android.gradle.wrapper"].contains($0.id)
                && $0.outcome.remediation?.summary.hasPrefix("Materialize the ") == true
        }
    }

    /// A check already says this, so the same text elsewhere would only repeat it.
    public func says(_ text: String) -> Bool {
        checks.contains { check in
            check.status != .pass && [check.outcome.observed, check.outcome.reason].contains { $0?.contains(text) == true }
        }
    }
}

public extension GUIText {
    /// One line for the checks that wait for the ones on screen. They are still unknown, so the line says so.
    static func waitingChecks(_ checks: [CheckResult]) -> String {
        "위 항목을 해결하면 확인합니다: " + checks.map(checkTitle).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
    }
}
