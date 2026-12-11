import Core

/// One judgement of "does this project's environment match its requirements?", read from the
/// preparation plan and the environment check. The GUI shows it; the CLI reads the same plan.
public enum ProjectReadiness: Equatable, Sendable {
    /// Nothing is left to change. `warnings` are checks the user should still see; they are not hidden.
    /// Dependency `align` steps do not count: `up` realigns the project's own locked dependencies each run.
    case ready(warnings: Int)
    /// The plan has host-tool `install` steps Runstir performs after the user approves its exact plan-id.
    case needsChange(steps: Int)
    /// The plan has steps for the user to do by hand and no install step.
    case manual(steps: Int)
    case needsSelection([String])
    /// No step is planned, but the environment check found errors or could not decide.
    case needsAttention(errors: Int, unknown: Int)
    /// The environment check ran, but no plan was made yet (or no check result exists), so readiness is unknown.
    case unchecked
    case failed(String)

    /// Result of the read-only environment check alone, before any plan was made.
    public static func judge(report: DoctorReport, requiredInput: [String] = []) -> Self {
        if !requiredInput.isEmpty { return .needsSelection(requiredInput) }
        let errors = report.checks.filter { $0.status == .error }.count
        let unknown = report.checks.filter { $0.status == .unknown }.count
        return errors + unknown > 0 ? .needsAttention(errors: errors, unknown: unknown) : .unchecked
    }

    /// `requiredInput` is what the project check still needs chosen (app, platform, scheme ...).
    public static func judge(_ preparation: PreparationResult, requiredInput: [String] = [], report: DoctorReport? = nil) -> Self {
        let operation = preparation.operation
        switch operation.state {
        case "succeeded": return .ready(warnings: 0)
        case "needs-selection": return .needsSelection(operation.requiredInput)
        case "needs-approval", "waiting-manual": break
        default: return .failed(operation.error ?? GUIText.state(operation.state))
        }
        guard let plan = preparation.plan else { return .needsSelection(operation.requiredInput) }
        if !operation.requiredInput.isEmpty, plan.steps.isEmpty { return .needsSelection(operation.requiredInput) }
        let installs = plan.steps.filter { $0.kind == "install" }.count
        if installs > 0 { return .needsChange(steps: installs) }
        let manual = plan.steps.filter { $0.kind != "align" }.count
        if manual > 0 { return .manual(steps: manual) }
        if !requiredInput.isEmpty { return .needsSelection(requiredInput) }
        // An empty report is not a pass: without it readiness is unknown, never ready.
        guard let report else { return .unchecked }
        let count = { (status: CheckStatus) in report.checks.filter { $0.status == status }.count }
        if count(.error) + count(.unknown) > 0 { return .needsAttention(errors: count(.error), unknown: count(.unknown)) }
        return .ready(warnings: count(.warning))
    }
}
