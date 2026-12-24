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
        return parts.isEmpty ? nil : parts.joined(separator: parts[0].hasSuffix(".") ? " " : " · ")
    }

    private static func activity(_ activity: Activity) -> String {
        switch activity {
        case .checking: "환경 확인 중"
        case .preparing: "승인한 환경 준비 중"
        case .prebuild: "Expo prebuild 진행 중"
        case .workflow(.build): "앱 빌드 중"
        case .workflow(.up): "앱을 실행하는 중"
        case .workflow(.down): "앱과 개발 서버 종료 중"
        }
    }

    /// nil for a build, a stop and an `up` that only waits for a choice: those keep the environment line.
    private static func run(_ workflow: WorkflowResult, _ readiness: ProjectReadiness?, _ report: DoctorReport?) -> Self? {
        guard workflow.operation.kind == .up else { return nil }
        // A run does not settle what the check found, nor that it or the plan is missing.
        let state: String? = switch readiness {
        case .ready(warnings: 0)?, .alignment?: nil
        case .unchecked?: "변경 계획은 아직 확인하지 않았습니다."
        default: GUIText.readinessLines(readiness).title
        }
        let left = joined(state, warnings(readiness, report))
        if let summary = FailureSummary(workflow: workflow) {
            return Self(summary.headline, summary.kind == .caution ? left : nil, summary.tone, .run, exitCode: workflow.exitCode)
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
        case .ready?, .needsChange?, .alignment?, .manual?, .needsSelection?: .warning
        case .unchecked?, .needsAttention(errors: 0, _)?: .unknown
        case .needsAttention?, .failed?: .failed
        case nil: .pending
        }
    }
}

/// The project window's one filled button. It never decides what is allowed: `ProjectReadiness.allowsRun` does.
public enum ProjectMainAction: Equatable, Sendable {
    case approve, recheck, run
    /// Something must be chosen first. Its picker is no button, so none is filled.
    case choose
    /// The Expo section's button: the prebuild approval while its plan waits, its plan otherwise.
    case prebuild

    /// A new check comes first after manual steps, after a preparation that stopped, while the check has errors and where no
    /// app was found, even where a run is allowed or a plan could be approved: that is what the text beside it says.
    /// `approvable`: a plan that can be approved is on screen. `needsCheck`: the last check failed or was cancelled.
    /// `prebuildWaits`: a prebuild plan waits for its approval. `prebuildOffered`: the native folders are missing and no
    /// prebuild ran. The change plan lists those folders as manual steps and the check as errors, and prebuild is how they
    /// are made, so it also leads there.
    public init(readiness: ProjectReadiness?, applied: PreparationResult?, approvable: Bool, needsCheck: Bool = false,
                prebuildWaits: Bool = false, prebuildOffered: Bool = false) {
        if prebuildWaits { self = .prebuild; return }
        if needsCheck { self = .recheck; return }
        self.init(readiness, applied, approvable)
        let missing = switch readiness {
        case .manual?, .needsAttention?: true
        default: false
        }
        if prebuildOffered, self == .run || missing { self = .prebuild }
    }

    private init(_ readiness: ProjectReadiness?, _ applied: PreparationResult?, _ approvable: Bool) {
        let state = applied?.operation.state ?? "succeeded"
        switch readiness {
        case .manual?, .failed?, .needsSelection([])?: self = .recheck
        case .needsAttention(let errors, _)? where errors > 0: self = .recheck
        // Repository trust is no choice: it stands in the plan that is approved next.
        case .needsSelection(let fields)? where fields != ["--trust-repository"]: self = .choose
        case .alignment? where approvable && state == "succeeded": self = .approve
        default:
            if ["failed", "cancelled", "partial"].contains(state) { self = .recheck; return }
            self = state == "succeeded" && readiness?.allowsRun ?? true ? .run : approvable ? .approve : .recheck
        }
    }
}

extension PreparationResult {
    /// It stopped after it changed something. The plan-id covers what is installed and the project's files, so the plan it
    /// came from can no longer be approved.
    public var outdatesPlan: Bool {
        operation.state != "succeeded" && !(operation.completed.isEmpty && operation.changedFiles.isEmpty)
    }
}

extension FailureSummary {
    /// How the result is marked: a run that only left unknown results is not a warning.
    public var tone: ProjectHeadline.Tone {
        switch kind {
        case .failed: .failed
        case .cancelled: .cancelled
        case .manual: .warning
        case .caution: findingCounts.warnings > 0 ? .warning : .unknown
        }
    }
}

extension DoctorReport {
    /// The checks that did not pass and that nothing else on screen explains, worst first. `plan` is the change plan on
    /// screen: a step that settles an error or an unknown already names it. A warning stays, because the headline counts it,
    /// and the plan's own list leaves it out.
    /// `run` is the result on screen that lists its own checks.
    public func openChecks(plan: PreparationPlan?, run: FailureSummary?) -> [CheckResult] {
        [CheckStatus.error, .warning, .unknown].flatMap { status in
            checks.filter { check in
                check.status == status
                    && (status == .warning || plan?.steps.contains { check.isNamed(by: $0.id) } != true)
                    && run?.findings.contains { $0.id == check.id && $0.status == status.rawValue } != true
            }
        }
    }
}

extension CheckResult {
    /// The plan names the check of one platform `ios.<id>` or `android.<id>`.
    func isNamed(by step: String) -> Bool { step == id || step.hasSuffix("." + id) }
}
