import Core
import Foundation

extension PreparationExecution {
    /// One approval in the window: runs the approved plan, then each later plan whose changes `ApprovalScope` covers. Every
    /// plan is still run by its exact plan-id, with its own rechecks and leases. Anything outside the scope stops here with
    /// the new plan, which needs a new approval. The approval ends with this call. The CLI approves one plan at a time.
    public static func runApproved(
        _ approved: PreparationPlan, input: ProjectInspectionInput, trustRepository: Bool,
        module: String? = nil, variant: String? = nil, only: ProjectPlatform? = nil, forecast: ApprovalForecast? = nil,
        runner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user,
        onEvent: (@Sendable (WorkflowEvent) -> Void)? = nil
    ) async -> PreparationResult {
        let scope = ApprovalScope(approved, trustsRepository: trustRepository, environment: input.environment, forecast: forecast)
        let events = ApprovedPreparationEvents(onEvent)
        var earlier: PreparationOperation?
        var settled = SettledAlignments()
        var started: [String] = []
        var plan = approved
        while true {
            started.append(plan.id)
            var result = await run(input: input, approvedPlanID: plan.id, trustRepository: trustRepository, module: module, variant: variant, only: only,
                runner: runner, leases: leases, flutterFactory: FlutterAndroidWorkflow.defaultFactory,
                settled: settled, onEvent: { events.receive($0) })
            let progressed = !Set(result.operation.completed).isSubset(of: earlier?.completed ?? [])
            if let earlier {
                result.operation.include(earlier)
                // One that was cancelled before it was read again leaves the plan that is still to do.
                if result.plan == nil { result.plan = plan }
            }
            result.startedPlanIDs = started
            settled.include(result.alignments)
            let completed = Set(result.operation.completed)
            // Only a plan that did its part and reports no problem leads to the next one.
            guard progressed, result.operation.state == "partial", result.operation.error == nil,
                  let next = result.plan, !next.changes(after: settled).isEmpty else {
                events.finish(result.operation)
                return result
            }
            guard scope.covers(next, completed: completed, settled: settled) else {
                result.operation.state = "needs-approval"
                result.operation.error = "Changes outside the approved scope remain. Completed steps were kept."
                result.operation.nextAction = "Review the new plan and approve its new plan-id."
                events.finish(result.operation)
                return result
            }
            earlier = result.operation
            plan = next
        }
    }
}

/// The dependency steps that one approval already finished. Every plan lists them again.
struct SettledAlignments: Sendable {
    private(set) var steps: [PreparationStep] = []
    /// Those whose command ran, or whose package manager found nothing to install.
    private(set) var satisfied: Set<String> = []
    /// Places that stayed absent although the commands ended well, e.g. with no package to install.
    private var absent: Set<String> = []

    init(steps: [PreparationStep] = [], satisfied: Set<String> = []) {
        self.steps = steps; self.satisfied = satisfied
        absent = Set(steps.map(\.target).filter { !FileManager.default.fileExists(atPath: $0) })
    }

    mutating func include(_ later: Self) {
        let ids = Set(later.steps.map(\.id))
        steps = steps.filter { !ids.contains($0.id) } + later.steps
        satisfied = satisfied.subtracting(ids).union(later.satisfied)
        absent = absent.union(later.absent)
    }

    /// The same step, and what it made was not removed since.
    func contains(_ step: PreparationStep, in plan: PreparationPlan) -> Bool {
        steps.contains { $0.isSameAlignment(as: step) } && (plan.installed[step.target] != false || absent.contains(step.target))
    }

    func isSatisfied(_ step: PreparationStep, in plan: PreparationPlan) -> Bool { satisfied.contains(step.id) && contains(step, in: plan) }
}

private extension PreparationOperation {
    /// What the earlier plans of the same approval did. This operation's own state, error and manual steps stay.
    mutating func include(_ earlier: PreparationOperation) {
        completed = earlier.completed + completed.filter { !earlier.completed.contains($0) }
        remaining.removeAll { completed.contains($0) }
        log = log ?? earlier.log
        // The next plan observes a resource that this approval made as one it reuses.
        let made = earlier.resources.filter { $0.origin != .reused }
        resources = made + resources.filter { resource in !made.contains { $0.kind == resource.kind && $0.identifier == resource.identifier } }
        let madeAndroid = (earlier.androidResources ?? []).filter { $0.origin != .reused }
        let android = madeAndroid + (androidResources ?? []).filter { resource in !madeAndroid.contains { $0.directory == resource.directory } }
        androidResources = android.isEmpty ? nil : android
    }
}

/// The plans of one approval read as one run: one numbering, and one end that carries the final state.
private final class ApprovedPreparationEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var sequence = 0
    private let callback: (@Sendable (WorkflowEvent) -> Void)?
    init(_ callback: (@Sendable (WorkflowEvent) -> Void)?) { self.callback = callback }

    func receive(_ event: WorkflowEvent) {
        guard event.kind != "finished", event.kind != "cancelled" else { return }
        emit(event.operationId, event.kind, event.stageId, event.state, event.detail)
    }

    func finish(_ operation: PreparationOperation) {
        emit(operation.id, operation.state == "cancelled" ? "cancelled" : "finished", nil, operation.state, operation.nextAction)
    }

    private func emit(_ id: String, _ kind: String, _ stage: String?, _ state: String, _ detail: String?) {
        lock.withLock {
            sequence += 1
            callback?(WorkflowEvent(operationId: id, sequence: sequence, kind: kind, stageId: stage, state: state, detail: detail))
        }
    }
}
