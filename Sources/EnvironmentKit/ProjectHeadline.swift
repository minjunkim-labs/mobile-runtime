import Core

/// The project window's largest line: the task that runs now, else the newest result, else what the environment needs.
public struct ProjectHeadline: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case checking, preparing, prebuild, workflow(WorkflowKind) }

    /// What the line reports. The section below that shows the same result then needs no heading of its own.
    public enum Source: Equatable, Sendable { case activity, run, preparation, readiness }

    public enum Tone: Equatable, Sendable { case pending, success, warning, unknown, failed, cancelled }

    public let title: String
    public let detail: String?
    public let tone: Tone
    public let source: Source
    /// Of the run or the preparation it reports.
    public let exitCode: Int32?

    /// `applied` is the last approved preparation. `latestRun` is the last workflow, nil once a check or a preparation
    /// started after it. `report` is the check behind `readiness`: only `.ready` counts its warnings, so the others add them.
    public init(activity: Activity? = nil, readiness: ProjectReadiness?, report: DoctorReport? = nil, applied: PreparationResult? = nil, latestRun: WorkflowResult? = nil) {
        if let activity {
            self.init(Self.activity(activity), nil, .pending, .activity)
        } else if let latestRun, let run = Self.run(latestRun, readiness, report) {
            self = run
        } else if let applied, let stopped = Self.stopped(applied) {
            self = stopped
        } else {
            let lines = GUIText.readinessLines(readiness)
            self.init(lines.title, Self.joined(lines.detail, Self.warnings(readiness, report)), Self.tone(readiness), .readiness)
        }
    }

    private init(_ title: String, _ detail: String?, _ tone: Tone, _ source: Source, exitCode: Int32? = nil) {
        self.title = title; self.detail = detail; self.tone = tone; self.source = source; self.exitCode = exitCode
    }

    private static func warnings(_ readiness: ProjectReadiness?, _ report: DoctorReport?) -> String? {
        if case .ready? = readiness { return nil }
        let count = report?.checks.filter { $0.status == .warning }.count ?? 0
        return count > 0 ? GUIText.readinessLines(.ready(warnings: count)).title : nil
    }

    private static func joined(_ first: String?, _ second: String?) -> String? {
        let parts = [first, second].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func activity(_ activity: Activity) -> String {
        switch activity {
        case .checking: "환경을 확인하는 중입니다."
        case .preparing: "승인한 환경 준비를 하는 중입니다."
        case .prebuild: "Expo prebuild 작업을 하는 중입니다."
        case .workflow(.build): "앱을 빌드하는 중입니다."
        case .workflow(.up): "앱을 실행하는 중입니다."
        case .workflow(.down): "앱과 개발 서버를 종료하는 중입니다."
        }
    }

    /// nil for a build, a stop and an `up` that only waits for a choice: those keep the environment line.
    private static func run(_ workflow: WorkflowResult, _ readiness: ProjectReadiness?, _ report: DoctorReport?) -> Self? {
        guard workflow.operation.kind == .up else { return nil }
        // A run does not settle what the check found, nor that it or the plan is missing.
        let state: String? = switch readiness {
        case .ready(warnings: 0)?: nil
        case .unchecked?: "변경 계획은 아직 확인하지 않았습니다."
        default: GUIText.readinessLines(readiness).title
        }
        let left = joined(state, warnings(readiness, report))
        if let summary = FailureSummary(workflow: workflow) {
            let tone: Tone = switch summary.kind {
            case .failed: .failed
            case .cancelled: .cancelled
            case .manual: .warning
            case .caution: summary.findingCounts.warnings > 0 ? .warning : .unknown
            }
            return Self(summary.headline, summary.kind == .caution ? left : nil, tone, .run, exitCode: workflow.exitCode)
        }
        guard workflow.operation.state == "succeeded" else { return nil }
        return Self("\(GUIText.operation(.up)): \(GUIText.state("succeeded"))", left, .success, .run, exitCode: workflow.exitCode)
    }

    /// An approved preparation that stopped. The cause stays in its card. nil when it succeeded or waits for the person:
    /// the environment line then names what is left.
    private static func stopped(_ applied: PreparationResult) -> Self? {
        let state = applied.operation.state
        if FailureSummary(preparation: applied)?.kind == .failed {
            return Self(GUIText.readinessLines(.failed("")).title, nil, .failed, .preparation, exitCode: applied.exitCode)
        }
        guard ["cancelled", "partial"].contains(state) else { return nil }
        return Self("환경 준비: \(GUIText.state(state))", nil, state == "cancelled" ? .cancelled : .warning, .preparation, exitCode: applied.exitCode)
    }

    private static func tone(_ readiness: ProjectReadiness?) -> Tone {
        switch readiness {
        case .ready(warnings: 0)?: .success
        case .ready?, .needsChange?, .manual?, .needsSelection?: .warning
        case .unchecked?, .needsAttention(errors: 0, _)?: .unknown
        case .needsAttention?, .failed?: .failed
        case nil: .pending
        }
    }
}

/// The project window's one filled button. It never decides what is allowed: `ProjectReadiness.allowsRun` does.
public enum ProjectMainAction: Equatable, Sendable {
    case approve, recheck, run

    /// While installs are left or a preparation stopped, the next thing to do is not the run, even where a run is allowed.
    /// `approvable`: a plan that can be approved is on screen.
    public init(readiness: ProjectReadiness?, applied: PreparationResult?, approvable: Bool) {
        var stopped = applied.map { $0.operation.state != "succeeded" } ?? false
        if case .failed? = readiness { stopped = true }
        self = !stopped && readiness?.allowsRun ?? true ? .run : approvable ? .approve : .recheck
    }
}
