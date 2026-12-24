import Core

/// How each step until a project's app runs ended, read from the same results the window shows. nil means the step has
/// not ended: nobody checked it yet, or work is left. `pass` needs a finished check that found nothing left for the step,
/// or an app that started cleanly while no plan lists work; a warning, an unknown and an error keep their own status.
public struct ProjectProgress: Equatable, Sendable {
    /// The read-only environment check, open until a plan is read too: a clean report alone cannot say what is left, and
    /// passing it would name 도구 설치 as the step to do. Once a plan lists what is left, the later steps carry the findings.
    public let check: CheckStatus?
    /// The plan's `install` steps. Dependency `align` steps hold it open only in `ProjectReadiness.alignment`.
    public let install: CheckStatus?
    /// The plan's steps for a person, and repository trust once an approved preparation waits for it.
    public let manual: CheckStatus?
    /// The latest `up`. A build or a stop says nothing about a running app.
    public let run: CheckStatus?
    /// The latest `up` was cancelled. It has no result to mark, yet the run is where the window stands.
    public let runCancelled: Bool
    /// What the check found although it passed here because a plan carries it. Shown instead of a check mark.
    public let left: CheckStatus?

    /// `readiness` and `report` must describe the current selection: pass nil while a check runs or after it was cancelled.
    /// `applied` is the last approved preparation; one that succeeded is judged by the plan made after it.
    /// `runIsLatest`: no check or preparation started after `workflow`. An older run only tells that the app started.
    public init(readiness: ProjectReadiness?, report: DoctorReport?, checkFailed: Bool = false,
                applied: PreparationResult? = nil, workflow: WorkflowResult? = nil, runIsLatest: Bool = true) {
        let latest = Self.run(workflow), run = runIsLatest || latest == .pass ? latest : nil
        self.run = run
        runCancelled = runIsLatest && workflow?.operation.kind == .up && workflow?.operation.state == "cancelled"
        // A run that stopped later had checked the environment first.
        let validated = (runCancelled || runIsLatest && run == .error) && workflow?.operation.completed.contains("validate") == true
        let steps: (check: CheckStatus?, install: CheckStatus?, manual: CheckStatus?)
        if checkFailed {
            steps = (.error, nil, nil)
        } else if let readiness {
            if let applied, applied.operation.state != "succeeded" {
                steps = Self.unfinished(applied)
            } else {
                steps = Self.planned(readiness, report, ran: run == .pass, validated: validated)
            }
        } else {
            steps = (nil, nil, nil)
        }
        (check, install, manual) = steps
        let found = Self.found(report)
        left = steps.check == .pass && found != .pass ? found : nil
    }

    /// An empty report is not a pass.
    private static func found(_ report: DoctorReport?) -> CheckStatus? {
        report.flatMap { $0.hasToolFailure ? .error : $0.checks.isEmpty ? nil : $0.status }
    }

    private static func planned(_ readiness: ProjectReadiness, _ report: DoctorReport?, ran: Bool, validated: Bool) -> (CheckStatus?, CheckStatus?, CheckStatus?) {
        let found = found(report)
        switch readiness {
        case .ready(let warnings): return (warnings > 0 ? .warning : found, .pass, .pass)
        case .needsChange, .alignment: return (.pass, nil, nil)
        case .manual: return (.pass, .pass, nil)
        case .needsAttention(let errors, _): return (errors > 0 || found == .error ? .error : .unknown, nil, nil)
        // No plan was made. Findings stay on the check; a clean start proves the rest, a run that stopped only the check.
        case .unchecked:
            guard found == .pass else { return (found, nil, nil) }
            return ran ? (.pass, .pass, .pass) : (validated ? .pass : nil, nil, nil)
        case .needsSelection: return (nil, nil, nil)
        case .failed: return (.error, nil, nil)
        }
    }

    /// An approved preparation that stopped. Its plan shows that the check itself had finished.
    private static func unfinished(_ applied: PreparationResult) -> (CheckStatus?, CheckStatus?, CheckStatus?) {
        let operation = applied.operation
        // A cancelled or a waiting preparation is not a failed one.
        if FailureSummary(preparation: applied)?.kind == .failed { return (.pass, .error, nil) }
        guard let plan = applied.plan, operation.state != "needs-selection" else { return (nil, nil, nil) }
        let installs = plan.steps.contains { $0.kind == "install" && !operation.completed.contains($0.id) }
        // A cancelled run did not look again, so manual work that the installs uncover is still unknown.
        let manual = operation.state == "cancelled" || !operation.requiredInput.isEmpty
            || plan.steps.contains { !["install", "align"].contains($0.kind) }
        return (.pass, installs ? nil : .pass, installs || manual ? nil : .pass)
    }

    private static func run(_ workflow: WorkflowResult?) -> CheckStatus? {
        guard let workflow, workflow.operation.kind == .up else { return nil }
        guard let summary = FailureSummary(workflow: workflow) else {
            return workflow.operation.state == "succeeded" ? .pass : nil
        }
        switch summary.kind {
        case .failed: return .error
        case .caution: return summary.findingCounts.warnings > 0 ? .warning : .unknown
        case .manual, .cancelled: return nil
        }
    }
}
