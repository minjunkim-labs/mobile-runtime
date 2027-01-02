import Core

/// One judgement of "does this project's environment match its requirements?", read from the
/// preparation plan and the environment check. The GUI shows it; the CLI reads the same plan.
public enum ProjectReadiness: Equatable, Sendable {
    /// Nothing is left to change. `warnings` are checks the user should still see; they are not hidden.
    /// Dependency `align` steps do not count here: `up` installs `node_modules` only when missing, incomplete or a
    /// workspace, and Pods only when `Manifest.lock` differs. They stay approvable through `approvalSteps`.
    case ready(warnings: Int)
    /// The plan has host-tool `install` steps Runstir performs after the user approves its exact plan-id.
    case needsChange(steps: Int)
    /// The check found only warnings, and the plan can align the dependencies. A run is allowed; the approval leads because
    /// the plan lists nothing else that settles the warnings.
    case alignment(steps: Int)
    /// The plan has steps for the user to do by hand and no install step.
    case manual(steps: Int)
    case needsSelection([String])
    /// The person has not allowed this folder's code yet. Until then only checks that do not run it are made, and no plan.
    case needsPermission
    /// No step is planned, but the environment check found errors or could not decide.
    case needsAttention(errors: Int, unknown: Int)
    /// The environment check ran, but no plan was made yet (or no check result exists), so readiness is unknown.
    case unchecked
    case failed(String)

    /// `실행`: only a folder that is not allowed and a host-tool install that waits for its approved plan hold it. Everything else is `up`'s to judge, like
    /// `mobile up`: its validate stage refuses errors in its own named checks and steps over unknown (ADR-0004),
    /// and it asks for what is missing, e.g. the Scheme of a multi-scheme native iOS project.
    public var allowsRun: Bool {
        switch self {
        case .needsChange, .needsPermission: false
        default: true
        }
    }

    /// The check found errors, so the window makes the plan for them without being asked.
    public var needsPlan: Bool { if case .needsAttention(let errors, _) = self { errors > 0 } else { false } }

    /// Steps the user can approve (or, for manual steps, read) in the current plan: any kind counts.
    /// Zero when there is no plan yet or the plan is no longer awaiting approval.
    public static func approvalSteps(_ preparation: PreparationResult?) -> Int {
        guard let preparation, ["needs-approval", "waiting-manual"].contains(preparation.operation.state) else { return 0 }
        return preparation.plan?.steps.count ?? 0
    }

    /// The approved preparation did all it could: what remains are warnings of `report`, which do not hold a run back.
    public static func leavesOnlyWarnings(_ preparation: PreparationResult, report: DoctorReport?) -> Bool {
        let operation = preparation.operation, warnings = report?.checks.filter { $0.status == .warning } ?? []
        return operation.state == "partial" && operation.error == nil && !operation.remaining.isEmpty
            && operation.remaining.allSatisfy { id in warnings.contains { $0.isNamed(by: id) } }
    }

    /// What the window asks to choose before the environment is ready. The device is a choice for the run, and a managed
    /// Expo app has no platform to choose until prebuild makes its folders.
    public static func requiredInput(_ inspected: [String], prebuildOffered: Bool) -> [String] {
        inspected.filter { $0 != "--device" && !(prebuildOffered && $0 == "--platform") }
    }

    /// Dependency alignment steps in the plan: approved setup runs them, `up` does not always.
    public static func alignSteps(_ preparation: PreparationResult?) -> Int {
        preparation?.plan?.steps.filter { $0.kind == "align" }.count ?? 0
    }

    /// Result of the read-only environment check alone, before any plan was made.
    public static func judge(report: DoctorReport, requiredInput: [String] = []) -> Self {
        if !requiredInput.isEmpty { return .needsSelection(requiredInput) }
        let errors = report.checks.filter { $0.status == .error }.count
        let unknown = report.checks.filter { $0.status == .unknown }.count
        return errors + unknown > 0 ? .needsAttention(errors: errors, unknown: unknown) : .unchecked
    }

    /// `requiredInput` is what the project check still needs chosen (app, platform, scheme ...).
    /// `aligned`: the input an approval or a run already settled the dependencies from. A plan lists its `align` steps every
    /// time, so only another input makes them work to do again.
    public static func judge(_ preparation: PreparationResult, requiredInput: [String] = [], report: DoctorReport? = nil, aligned: DependencyInput? = nil) -> Self {
        let operation = preparation.operation
        switch operation.state {
        case "succeeded": return .ready(warnings: 0)
        case "needs-selection": return .needsSelection(operation.requiredInput)
        case "waiting-manual" where !operation.requiredInput.isEmpty:
            // Core waits for an input such as repository trust; that is not a prepared environment.
            return .needsSelection(operation.requiredInput)
        case "needs-approval", "waiting-manual": break
        default: return .failed(operation.error ?? GUIText.state(operation.state))
        }
        guard let plan = preparation.plan else { return .needsSelection(operation.requiredInput) }
        if !operation.requiredInput.isEmpty, plan.steps.isEmpty { return .needsSelection(operation.requiredInput) }
        let installs = plan.steps.filter { $0.kind == "install" }.count
        if installs > 0 { return .needsChange(steps: installs) }
        // A warning does not hold the run back, and it stands under the headline, not in the plan's list.
        let warnings = report?.checks.filter { $0.status == .warning } ?? []
        let manual = plan.listedSteps.filter { step in step.kind != "align" && !warnings.contains { $0.isNamed(by: step.id) } }.count
        if manual > 0 { return .manual(steps: manual) }
        if !requiredInput.isEmpty { return .needsSelection(requiredInput) }
        // An empty report is not a pass: without it readiness is unknown, never ready.
        guard let report else { return .unchecked }
        let count = { (status: CheckStatus) in report.checks.filter { $0.status == status }.count }
        if count(.error) + count(.unknown) > 0 { return .needsAttention(errors: count(.error), unknown: count(.unknown)) }
        let aligns = plan.steps.filter { $0.kind == "align" }.count
        if !warnings.isEmpty, aligns > 0, aligned != plan.dependencyInput { return .alignment(steps: aligns) }
        return .ready(warnings: warnings.count)
    }
}

/// The last approved preparation. It is judged with the check it started from, or with the one the window made right after it.
public struct AppliedPreparation: Sendable {
    public let result: PreparationResult
    /// It did all it could, so the window goes on as after a success, but its result still reads partly done.
    public let leavesOnlyWarnings: Bool
    /// A check was made after it, so that check and its plan say what comes next. The result only keeps what was done.
    public let isRechecked: Bool
    /// A build or a run ended after it succeeded. Its own next step only says that neither was checked yet, which the
    /// result of that build or run now answers.
    public private(set) var isFollowedByRun = false

    public init(_ result: PreparationResult, report: DoctorReport?, isRechecked: Bool = false) {
        self.result = result
        self.isRechecked = isRechecked
        leavesOnlyWarnings = ProjectReadiness.leavesOnlyWarnings(result, report: report)
    }

    /// The same result beside `run`, the build or run on screen that ended after it. A stop builds and starts nothing, and
    /// a run that only waits for a choice did not start either. A preparation that left something keeps its next step.
    public func followed(by run: WorkflowResult?) -> AppliedPreparation {
        guard let run, run.operation.kind != .down, run.operation.state != "needs-selection",
              result.operation.state == "succeeded" else { return self }
        var copy = self
        copy.isFollowedByRun = true
        return copy
    }

    /// Nothing is left to approve, so the next check and its plan say what comes next.
    public var isDone: Bool { leavesOnlyWarnings || result.operation.state == "succeeded" }
    /// The result that describes the environment better than the plan it started from. nil once it is done or checked again.
    public var stopped: PreparationResult? { isDone || isRechecked ? nil : result }
    /// What it left is not said again: warnings stand under the headline, after another check its plan says the rest, and
    /// after a build or a run that result does.
    public var leavesRestToCheck: Bool { leavesOnlyWarnings || isRechecked || isFollowedByRun }
    public var summary: FailureSummary? { stopped.flatMap(FailureSummary.init(preparation:)) }

    /// The dependency input that it aligned everything from, also when something else is left.
    public var settledInput: DependencyInput? {
        let aligns = result.plan?.steps.filter { $0.kind == "align" }.map(\.id) ?? []
        return isDone || (!aligns.isEmpty && Set(aligns).isSubset(of: result.operation.completed)) ? result.plan?.dependencyInput : nil
    }

    /// The window checks again by itself. Only warnings are left, as after a success; or an approval that goes on to the run did
    /// its part, and with its tools there the rest may be warnings only; or a license came up, which the next plan shows in full.
    public func goesOnToCheck(thenRun: Bool) -> Bool {
        let operation = result.operation
        let goesOn = thenRun || operation.manual.contains(where: AndroidLicenseConsent.isWaiting)
        return leavesOnlyWarnings || (goesOn && operation.state == "partial" && operation.error == nil)
    }
    /// It stopped for a changed plan, which takes the place of the one shown.
    public var isReplanned: Bool { result.operation.state == "needs-approval" && result.plan != nil }
}

/// The dependency declarations and lockfiles as the plan's own content digests: what an alignment is made from.
public struct DependencyInput: Equatable, Sendable {
    static let names: Set<String> = ["package.json", "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "pnpm-workspace.yaml", "bun.lock", "bun.lockb",
                                     "Podfile", "Podfile.lock", "Gemfile", "Gemfile.lock", "pubspec.yaml", "pubspec.lock", "pubspec_overrides.yaml"]
    let files: [String: String]

    init(files: [String: String]) {
        self.files = files.filter { Self.names.contains(String($0.key.split(separator: "/").last ?? "")) }
    }

    /// What a successful run that started from `self` settled, when `left` was read right after it. A run may create a
    /// lockfile, but Core fails it when an install changes one that was there (`DependenciesStage`). So a changed file is a
    /// person's edit during the run, and only the input from before the run is settled.
    public func settled(leaving left: DependencyInput?) -> DependencyInput {
        guard let left, files.allSatisfy({ left.files[$0.key] == $0.value }) else { return self }
        return left
    }
}

extension PreparationPlan {
    public var dependencyInput: DependencyInput { DependencyInput(files: files) }
}
