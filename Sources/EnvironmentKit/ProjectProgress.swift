import Core

/// How each step until a project's app runs ended, read from the same results the window shows. nil means the step has
/// not ended: nobody checked it yet, or work is left. `pass` needs a finished check that found nothing left for the step,
/// or an app that started cleanly while no plan lists work; a warning, an unknown and an error keep their own status.
public struct ProjectProgress: Equatable, Sendable {
    /// The read-only environment check, open until a plan is read too or the run is next: a clean report alone cannot say
    /// what is left, and passing it would name 도구 설치 as the step to do. Once a plan lists what is left, the later steps carry the findings.
    public let check: CheckStatus?
    /// The plan's `install` steps. Dependency `align` steps hold it open only in `ProjectReadiness.alignment`.
    public let install: CheckStatus?
    /// The plan's steps for a person.
    public let manual: CheckStatus?
    /// The device chosen for the run, or the one the latest run had. A list that is empty or could not be read keeps its mark.
    public let device: CheckStatus?
    /// The latest `up`. A build or a stop says nothing about a running app.
    public let run: CheckStatus?
    /// Where the window stands although an earlier step has not passed: that step is being worked on, the main
    /// action is the run or the choice of its device, or the latest `up` was cancelled, which leaves no result to mark. nil: the first step that has not passed.
    public let stand: Stand?
    public enum Stand: Equatable, Sendable { case check, install, device, run }
    /// What the check found although it passed here because a plan carries it. Shown instead of a check mark.
    public let left: CheckStatus?

    /// `readiness` and `report` must describe the current selection: pass nil while a check runs or after it was cancelled.
    /// `applied` is the last approved preparation; one that succeeded is judged by the plan made after it.
    /// `chosen` is the device and `action` the main action of the window; without them only the results decide.
    /// `activity` is what runs now: its step is the current one and has no result yet. A prebuild, a build and a stop are no step
    /// of their own, so they leave the steps as they were.
    /// `runIsLatest`: no check or preparation started and no prebuild ended after `workflow`. An older run only tells that the app started.
    public init(readiness: ProjectReadiness?, report: DoctorReport?, checkFailed: Bool = false,
                applied: PreparationResult? = nil, workflow: WorkflowResult? = nil, runIsLatest: Bool = true,
                chosen: RunDevice = .chosen, action: ProjectMainAction? = nil, activity: ProjectHeadline.Activity? = nil) {
        let working: Stand? = switch activity {
        case .checking?: .check
        case .preparing?: .install
        case .workflow(.up)?: .run
        case .prebuild?, .workflow?, nil: nil
        }
        let latest = Self.run(workflow), run = runIsLatest || latest == .pass ? latest : nil
        self.run = working == .run ? nil : run
        let runCancelled = runIsLatest && workflow?.operation.kind == .up && workflow?.operation.state == "cancelled"
        device = if chosen == .chosen || runCancelled || runIsLatest && run != nil { .pass } else {
            // Gradle's missing files keep the list from being read, and that is no finding about a device.
            switch chosen { case .absent: .warning; case .unread: report?.missesGradleFiles == true ? nil : .unknown; default: nil }
        }
        // An unknown or a warning holds no run back, and neither does a plan that was not made. An error does.
        let leads: Stand? = if checkFailed || readiness == nil || Self.found(report) == .error || chosen == .unread && report?.missesGradleFiles == true { nil } else {
            switch action?.next { case .run?: .run; case .device?: device == .pass ? .run : .device; default: nil }
        }
        stand = working ?? (runCancelled ? .run : leads)
        // A run that stopped later had checked the environment first.
        let validated = (runCancelled || runIsLatest && run == .error) && workflow?.operation.completed.contains("validate") == true
        let steps: (check: CheckStatus?, install: CheckStatus?, manual: CheckStatus?)
        if checkFailed {
            steps = (.error, nil, nil)
        } else if let readiness {
            if let applied, applied.operation.state != "succeeded" {
                steps = Self.unfinished(applied)
            } else {
                steps = Self.planned(readiness, report, ran: run == .pass, checked: validated || leads != nil)
            }
        } else {
            steps = (nil, nil, nil)
        }
        check = working == .check ? nil : steps.check
        install = working == .install ? nil : steps.install
        manual = steps.manual
        let found = Self.found(report)
        left = check == .pass && found != .pass ? found : nil
    }

    /// An empty report is not a pass.
    static func found(_ report: DoctorReport?) -> CheckStatus? {
        report.flatMap { $0.hasToolFailure ? .error : $0.checks.isEmpty ? nil : $0.status }
    }

    private static func planned(_ readiness: ProjectReadiness, _ report: DoctorReport?, ran: Bool, checked: Bool) -> (CheckStatus?, CheckStatus?, CheckStatus?) {
        let found = found(report)
        switch readiness {
        case .ready(let warnings): return (warnings > 0 ? .warning : found, .pass, .pass)
        case .needsChange, .alignment: return (.pass, nil, nil)
        case .manual: return (.pass, .pass, nil)
        case .needsAttention(let errors, _): return (errors > 0 || found == .error ? .error : .unknown, nil, nil)
        // No plan was made. Findings stay on the check; a clean start proves the rest, a run that stopped only the check. A clean
        // check passes too where the run is next, for then no install is named as the step to do.
        case .unchecked:
            guard found == .pass else { return (found, nil, nil) }
            return ran ? (.pass, .pass, .pass) : (checked ? .pass : nil, nil, nil)
        case .needsSelection, .needsPermission: return (nil, nil, nil)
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
