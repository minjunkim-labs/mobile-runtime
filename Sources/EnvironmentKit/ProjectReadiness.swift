import Core

/// One judgement of "does this project's environment match its requirements?", read from the
/// preparation plan and the environment check. The GUI shows it; the CLI reads the same plan.
public enum ProjectReadiness: Equatable, Sendable {
    /// No step is left. `warnings` are checks the user should still see; they are not hidden.
    case ready(warnings: Int)
    /// The plan has steps Runstir performs (align, install) after the user approves its exact plan-id; `steps` counts only those.
    case needsChange(steps: Int)
    /// Every step is for the user to do by hand.
    case manual(steps: Int)
    case needsSelection([String])
    /// No step is planned, but the environment check found errors or could not decide.
    case needsAttention(errors: Int, unknown: Int)
    case failed(String)

    /// `requiredInput` is what the project check still needs chosen (app, platform, scheme ...).
    public static func judge(_ preparation: PreparationResult, requiredInput: [String] = [], report: DoctorReport? = nil) -> Self {
        let operation = preparation.operation
        switch operation.state {
        case "succeeded": return .ready(warnings: 0)
        case "needs-selection": return .needsSelection(operation.requiredInput)
        case "needs-approval", "waiting-manual": break
        default: return .failed(operation.error ?? operation.state)
        }
        guard let plan = preparation.plan else { return .needsSelection(operation.requiredInput) }
        if !operation.requiredInput.isEmpty, plan.steps.isEmpty { return .needsSelection(operation.requiredInput) }
        if !plan.steps.isEmpty {
            let changes = plan.steps.filter { $0.kind == "align" || $0.kind == "install" }.count
            return changes == 0 ? .manual(steps: plan.steps.count) : .needsChange(steps: changes)
        }
        if !requiredInput.isEmpty { return .needsSelection(requiredInput) }
        let count = { (status: CheckStatus) in report?.checks.filter { $0.status == status }.count ?? 0 }
        if count(.error) + count(.unknown) > 0 { return .needsAttention(errors: count(.error), unknown: count(.unknown)) }
        return .ready(warnings: count(.warning))
    }
}
