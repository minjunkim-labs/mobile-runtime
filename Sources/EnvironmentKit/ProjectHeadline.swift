import Core

/// The project window's largest line: the task that runs now, else the newest result, else what the environment needs.
public struct ProjectHeadline: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case checking, preparing, prebuild, workflow(WorkflowKind) }

    /// What the line reports. The section below that shows the same result then needs no heading of its own.
    public enum Source: Equatable, Sendable { case activity, run, preparation, prebuild, readiness }

    public enum Tone: Equatable, Sendable { case pending, success, warning, unknown, failed, cancelled }

    public let title: String
    public private(set) var detail: String?
    public let tone: Tone
    public let source: Source
    /// Of the run, the preparation or the prebuild it reports.
    public let exitCode: Int32?
    /// What the title asks to choose.
    private var choices: [String] = []

    /// `applied` is the last approved preparation. `latestRun` is the last workflow, nil once a check or a preparation
    /// started after it or a prebuild ended. `report` is the check behind `readiness`: only `.ready` counts its warnings, so the others add them.
    /// `action` is the window's main one: a run that only lacks its device names that, and so does the prebuild; a run's
    /// result stays above both. `prebuildWaits` as in `ProjectMainAction`. `portInvalid`: the last run was not started
    /// because of the port that was typed. `latestPrebuild` is what the prebuild section shows. `notChecked`: the app's other
    /// platform, which this check and plan leave out, so a prepared one does not read as both.
    public init(activity: Activity? = nil, readiness: ProjectReadiness?, report: DoctorReport? = nil, applied: PreparationResult? = nil,
                latestRun: WorkflowResult? = nil, action: ProjectMainAction = .run,
                prebuildWaits: Bool = false, portInvalid: Bool = false, latestPrebuild: ExpoPrebuildResult? = nil,
                notChecked: ProjectPlatform? = nil) {
        let device: RunDevice? = if case .device(let device) = action { device } else { nil }
        let prebuild = action == .prebuild ? (prebuildWaits ? "prebuild 승인 필요" : "prebuild 필요") : nil
        let environment = readiness == .ready(warnings: 0) ? GUIText.readinessLines(readiness).title : Self.unsettled(readiness)
        if let activity {
            self.init(Self.activity(activity), nil, .pending, .activity)
        } else if portInvalid {
            self.init("포트를 다시 입력하세요", Self.joined(environment, Self.warnings(readiness, report)), .warning, .readiness)
        } else if let latestRun, let run = Self.run(latestRun, readiness, report) {
            self.init(run.title, Self.joined(run.detail, device?.title ?? prebuild), run.tone, run.source, exitCode: run.exitCode)
        } else if let prebuild {
            // Its section below lists what the plan does. Manual steps and a choice stand in their own places.
            let left: String? = switch readiness {
            case .unchecked?, .manual?, .needsSelection?: nil
            default: Self.unsettled(readiness)
            }
            // One that was cancelled did not fail, so it is only needed again.
            let state = latestPrebuild?.operation.state
            if let state, ["failed", "partial"].contains(state) {
                self.init("prebuild: \(GUIText.state(state))", Self.joined(left, Self.warnings(readiness, report)), state == "failed" ? .failed : .warning,
                          .prebuild, exitCode: latestPrebuild?.exitCode)
                return
            }
            self.init(prebuild, Self.joined(prebuildWaits ? "계획을 확인하고 승인하세요." : nil, Self.joined(left, Self.warnings(readiness, report))), .warning, .readiness)
        } else if action == .consent {
            self.init("Android SDK 라이선스 동의 필요", Self.joined("전문을 읽고 동의할지 정하세요.", Self.warnings(readiness, report)), .warning, .readiness)
        } else if let applied, let stopped = Self.stopped(applied) {
            self = stopped
        } else if device == .unread, report?.missesGradleFiles == true {
            // What to do and its command stand in their row below, so this only says why the list of devices is empty.
            self.init("Gradle 파일 내려받기 필요", "이 파일이 없어서 기기 목록도 읽지 못했습니다.", .warning, .readiness)
        } else if let device, let title = device.title {
            self.init(title, Self.joined(device.guidance, Self.joined(environment, Self.warnings(readiness, report))), device.tone, .readiness)
        } else {
            let lines = GUIText.readinessLines(readiness)
            self.init(lines.title, Self.joined(lines.detail, Self.warnings(readiness, report)), Self.tone(readiness, report), .readiness)
            if case .needsSelection(let fields)? = readiness { choices = fields }
        }
        if source == .readiness, let notChecked, Self.isAboutOnePlatform(readiness) {
            detail = Self.joined(detail, "\(GUIText.platformName(notChecked))는 확인하지 않았습니다.")
        }
    }

    private static func isAboutOnePlatform(_ readiness: ProjectReadiness?) -> Bool {
        switch readiness {
        case nil, .needsPermission?, .needsSelection?, .failed?: false
        default: true
        }
    }

    private init(_ title: String, _ detail: String?, _ tone: Tone, _ source: Source, exitCode: Int32? = nil) {
        self.title = title; self.detail = detail; self.tone = tone; self.source = source; self.exitCode = exitCode
    }

    /// The run only waits for choices that the title already asks for, so its result says nothing more.
    public func asks(for run: WorkflowResult) -> Bool {
        let needed = run.operation.requiredInput
        return run.operation.state == "needs-selection" && !needed.isEmpty && needed.allSatisfy(choices.contains)
    }

    /// Either line says that the folder's code is not allowed. Not while the project is stopped, nor after a stop that failed.
    public var asksPermission: Bool { spoken.contains(GUIText.readinessLines(.needsPermission).title) }

    /// Both lines as one announcement.
    public var spoken: String { GUIText.spoken(title, [detail]) }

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

    /// nil for a build, a stop that did not fail and an `up` that only waits for a choice: those keep the environment line.
    /// A stop that failed left something running, so no line without an error may stand above it.
    private static func run(_ workflow: WorkflowResult, _ readiness: ProjectReadiness?, _ report: DoctorReport?) -> Self? {
        guard workflow.operation.kind == .up || workflow.stopFailed else { return nil }
        // The app ran without a change plan, so that none was made is no news.
        let left = joined(readiness == .unchecked ? nil : unsettled(readiness), warnings(readiness, report))
        if let summary = FailureSummary(workflow: workflow) {
            return Self(summary.headline, summary.kind == .caution ? left : nil, summary.tone, .run, exitCode: workflow.exitCode)
        }
        guard workflow.operation.state == "succeeded" else { return nil }
        return Self("\(GUIText.operation(.up)): \(GUIText.state("succeeded"))", left, .success, .run, exitCode: workflow.exitCode)
    }

    /// What neither a run nor a chosen device settles: what the check found, or that it or the plan is missing.
    private static func unsettled(_ readiness: ProjectReadiness?) -> String? {
        switch readiness {
        case .ready(warnings: 0)?, .alignment?: nil
        case .unchecked?: GUIText.readinessLines(.unchecked).detail
        default: GUIText.readinessLines(readiness).title
        }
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

    private static func tone(_ readiness: ProjectReadiness?, _ report: DoctorReport?) -> Tone {
        switch readiness {
        // The title says that the check found no error. Only a report that says so too earns its mark.
        case .unchecked? where ProjectProgress.found(report) == .pass: .success
        case .unchecked? where ProjectProgress.found(report) == .warning: .warning
        case .ready(warnings: 0)?: .success
        case .ready?, .needsChange?, .alignment?, .manual?, .needsSelection?, .needsPermission?: .warning
        case .unchecked?, .needsAttention(errors: 0, _)?: .unknown
        case .needsAttention?, .failed?: .failed
        case nil: .pending
        }
    }
}

/// The device a run needs. The window chooses one in advance where it can (`DeviceSelection`), and the person may change it.
public enum RunDevice: Equatable, Sendable {
    case chosen
    /// The list has devices and none is chosen.
    case open
    /// The list was read and is empty.
    case absent
    case unread

    /// `id` is empty until one is chosen. `targets` is what the last check or run could choose from.
    public init(id: String, targets: WorkflowOperation?) {
        self = if !id.isEmpty { .chosen } else if targets?.devices.isEmpty == false { .open }
            else if let targets, targets.nextAction == nil { .absent } else { .unread }
    }

    /// What is missing. nil once a device is chosen.
    public var title: String? {
        switch self {
        case .chosen: nil
        case .open: "실행할 기기를 선택하세요"
        case .absent: "실행할 기기 없음"
        case .unread: "실행할 기기를 읽지 못함"
        }
    }

    var guidance: String? {
        switch self {
        case .chosen, .open: nil
        case .absent: "기기를 준비한 뒤 다시 확인하세요."
        case .unread: "원인은 아래에 있습니다."
        }
    }

    var tone: ProjectHeadline.Tone {
        switch self {
        case .chosen, .open: .pending
        case .absent: .warning
        case .unread: .unknown
        }
    }
}

/// The project window's one filled button. It never decides what is allowed: `ProjectReadiness.allowsRun` does.
public enum ProjectMainAction: Equatable, Sendable {
    case approve, recheck, run
    /// An SDK license waits for the person's own consent. Each text has its button, and none is filled: agreeing is not a default.
    case consent
    /// The button that allows the folder's code. Nothing else of the window runs before it.
    case allow
    /// Something must be chosen first. Its picker is no button, so none is filled.
    case choose
    /// Only the device is missing for the run. Its picker is no button either; a list without devices is read again.
    case device(RunDevice)
    /// The Expo section's button: the prebuild approval while its plan waits, its plan otherwise.
    case prebuild
    /// After a stop that failed, a new check is the button. The steps still stand at `next`.
    indirect case recheckAfterStop(next: ProjectMainAction)
    /// The port that was typed cannot be used. Its field is no button either, and the run stays allowed.
    indirect case fixPort(next: ProjectMainAction)

    /// A new check comes first after manual steps, after a preparation that stopped, while the check has errors and where no
    /// app was found, even where a run is allowed or a plan could be approved: that is what the text beside it says.
    /// `approvable`: a plan that can be approved is on screen. `needsCheck`: the last check failed or was cancelled.
    /// `prebuildWaits`: a prebuild plan waits for its approval. `prebuildOffered`: the native folders are missing, also
    /// after a prebuild that failed. The change plan lists those folders as manual steps and the check as errors, and prebuild is how they
    /// are made, so it also leads there. `device`: the run is the button only once its device is chosen.
    /// `latestRun` and `portInvalid` as in `ProjectHeadline`: after a stop that failed, the next thing is to look at what still runs.
    /// `runnable`: false when a run would only be refused, because no app was found or a check could not be run.
    public init(readiness: ProjectReadiness?, applied: PreparationResult?, approvable: Bool, needsCheck: Bool = false,
                prebuildWaits: Bool = false, prebuildOffered: Bool = false, runnable: Bool = true, device: RunDevice = .chosen,
                latestRun: WorkflowResult? = nil, portInvalid: Bool = false, consentWaits: Bool = false) {
        if portInvalid {
            self = .fixPort(next: Self(readiness: readiness, applied: applied, approvable: approvable, needsCheck: needsCheck, prebuildWaits: prebuildWaits,
                                       prebuildOffered: prebuildOffered, runnable: runnable, device: device, latestRun: latestRun, consentWaits: consentWaits))
            return
        }
        if prebuildWaits, readiness != .needsPermission { self = .prebuild; return }
        if readiness == .needsPermission, latestRun?.stopFailed != true { self = .allow; return }
        if needsCheck { self = .recheck; return }
        if latestRun?.stopFailed == true {
            self = .recheckAfterStop(next: Self(readiness: readiness, applied: applied, approvable: approvable, prebuildOffered: prebuildOffered,
                                                runnable: runnable, device: device, consentWaits: consentWaits))
            return
        }
        self.init(readiness, applied, approvable)
        // Before the approval: without the consent it would leave those packages out.
        if consentWaits, self == .approve || self == .recheck { self = .consent }
        let missing = switch readiness {
        case .manual?, .needsAttention?: true
        default: false
        }
        if prebuildOffered, self == .run || missing { self = .prebuild }
        if self == .run, !runnable { self = .recheck }
        // Without a result there is nothing to choose from yet.
        if self == .run, device != .chosen { self = readiness == nil ? .choose : .device(device) }
    }

    /// A new check is next, and `다시 확인` the filled button. Right after a run its result may put another command first:
    /// `ProjectHeaderCommands`.
    public var rechecks: Bool {
        if case .recheckAfterStop = self { return true }
        return [.recheck, .device(.absent), .device(.unread)].contains(self)
    }

    /// What the steps stand at: the action without the result that only the headline and the button name.
    var next: Self {
        switch self {
        case .recheckAfterStop(let next), .fixPort(let next): next.next
        default: self
        }
    }

    private init(_ readiness: ProjectReadiness?, _ applied: PreparationResult?, _ approvable: Bool) {
        let state = applied?.operation.state ?? "succeeded"
        switch readiness {
        case .manual?, .failed?, .needsSelection([])?: self = .recheck
        case .needsAttention(let errors, _)? where errors > 0: self = .recheck
        case .needsSelection?: self = .choose
        case .alignment? where approvable && state == "succeeded": self = .approve
        default:
            if ["failed", "cancelled", "partial"].contains(state) { self = .recheck; return }
            self = state == "succeeded" && readiness?.allowsRun ?? true ? .run : approvable ? .approve : .recheck
        }
    }
}

/// The header of the project's view: one button at most, and every other command in the menu beside it.
public struct ProjectHeaderCommands: Equatable, Sendable {
    public enum Command: CaseIterable, Sendable { case recheck, stop, run }

    /// The button on screen. nil while the next thing is elsewhere and no run is allowed yet.
    public let lead: Command?
    /// `lead` is what `ProjectMainAction` names. Another one is a plain button: the filled one, if any, stands elsewhere.
    public let isFilled: Bool
    public var menu: [Command] { Command.allCases.filter { $0 != lead } }

    /// `isRunning`: the app that this window started is up, as in `ProjectRowAction`. `latestRun` as in `ProjectHeadline`.
    /// Right after a run, its result comes first: stopping an app that just started or what a run that stopped has left, also
    /// over a new check that the environment still needs. A run that failed while the app was up and left nothing offers the
    /// run again. A later check, or a stop that failed, puts the new check first again.
    public init(action: ProjectMainAction, isRunning: Bool, canRun: Bool, latestRun: WorkflowResult? = nil) {
        let isUp = latestRun?.operation.kind == .up, state = latestRun?.operation.state
        let justStarted = isRunning && isUp && state == "succeeded"
        let runsAgain = isRunning && canRun && isUp && state == "failed"
        if latestRun?.leavesStop == true || justStarted { lead = .stop
        } else if action.rechecks { lead = .recheck
        } else if isRunning, !runsAgain { lead = .stop
        } else { lead = canRun ? .run : nil }
        isFilled = lead == .recheck || (lead == .run && action == .run)
    }

    private init(lead: Command?) { self.lead = lead; isFilled = false }

    /// The header while a task runs; `self` is the one from before it. The command that started the task stays in its place, and
    /// a task from elsewhere moves nothing. Nothing can be pressed, so nothing is filled.
    public func during(_ activity: ProjectHeadline.Activity) -> Self {
        switch activity {
        case .checking: Self(lead: .recheck)
        case .workflow(.up): Self(lead: .run)
        case .workflow(.down): Self(lead: .stop)
        case .workflow(.build), .preparing, .prebuild: Self(lead: lead)
        }
    }

    /// Where the focus goes when `command` should have it: the button, or nil for the menu. `종료` takes it only when it was
    /// asked for: a key press must not stop the app by surprise.
    public func focus(for command: Command) -> Command? {
        lead == .stop && command != .stop ? nil : lead
    }
}

extension WorkflowResult {
    var stopFailed: Bool { operation.kind == .down && FailureSummary(workflow: self)?.kind == .failed }

    /// It says what went wrong or what it left, so it stands before the change plan and the open checks. The person who cancelled
    /// needs no cause.
    public var leavesCause: Bool {
        guard let kind = FailureSummary(workflow: self)?.kind else { return false }
        return kind != .cancelled
    }

    /// A run that stopped says in a value that `종료` is next: its next step is that command, or it left something to clean
    /// up. A failure that says so only in its sentence is not seen here, and `종료` may stay in the menu then.
    var leavesStop: Bool {
        guard operation.kind == .up, let up, let failure = up.failure else { return false }
        // The next step of a conflict is for the project that owns the resource.
        if case .domain(let error) = failure, operation.conflict == nil,
           error.remediation.command?.hasPrefix("mobile down") == true { return true }
        // A Flutter app on a simulator may be left once it was built; the result says so in every case.
        if operation.selection?.platform == .ios, operation.selection?.selected?.framework == .flutter, up.context.product != nil { return true }
        return up.teardownHint != nil
    }

    private var message: String? { up?.failure?.message ?? down?.failure?.message }
    /// The next step, unless the message above it is the same sentence.
    public var unsaidNextAction: String? { operation.nextAction == message ? nil : operation.nextAction }
    /// What has to be chosen, unless the message names all of it.
    public var unsaidInput: [String] {
        operation.requiredInput.allSatisfy { message?.contains($0) == true } ? [] : operation.requiredInput
    }
}

extension ProjectHeadline.Activity {
    /// Not a check: the window starts one by itself right after a success, which must stay readable.
    fileprivate var foldsEarlierResults: Bool { self != .checking }
}

extension ExpoPrebuildResult {
    /// The plan is on screen and only the user can go on: approve it, or allow the repository's scripts first.
    /// Any other result has ended, planned or run, and is newer than the run before it.
    public var waitsForApproval: Bool { plan != nil && ["needs-approval", "waiting-manual"].contains(operation.state) }
    /// What stays once the user checks again or starts a run or a preparation: a plan to approve, what a prebuild made,
    /// and changes outside the approved plan, which nothing else lists.
    public var lasting: Self? {
        waitsForApproval || operation.state == "succeeded" || operation.changes?.unplanned.isEmpty == false ? self : nil
    }
    /// It succeeded and the difference shows nothing outside the plan, so its details make room for the work that runs now.
    public func folds(during activity: ProjectHeadline.Activity?) -> Bool {
        activity?.foldsEarlierResults == true && operation.state == "succeeded" && operation.error == nil && operation.changes?.unplanned.isEmpty == true
    }
}

extension PreparationResult {
    /// It succeeded and left nothing, so its details make room for the work that runs now.
    public func folds(during activity: ProjectHeadline.Activity?) -> Bool {
        activity?.foldsEarlierResults == true && operation.state == "succeeded" && operation.error == nil && operation.remaining.isEmpty && operation.manual.isEmpty && operation.requiredInput.isEmpty
    }

    /// It stopped after it changed something. The plan-id covers what is installed and the project's files, so the plan it
    /// came from can no longer be approved.
    public var outdatesPlan: Bool {
        operation.state != "succeeded" && !(operation.completed.isEmpty && operation.changedFiles.isEmpty)
    }
}

extension FailureSummary {
    /// How the result is marked: a run that only left unknown results is not a warning. What a stop left alone is one.
    public var tone: ProjectHeadline.Tone {
        switch kind {
        case .failed: .failed
        case .cancelled: .cancelled
        case .manual: .warning
        case .caution: findingCounts.warnings + findingCounts.errors > 0 ? .warning : .unknown
        }
    }
}

extension DoctorReport {
    /// The checks that did not pass and that nothing else on screen explains, worst first. `plan` is the change plan on
    /// screen: a step that settles an error or an unknown already names it. A warning stays, because the headline counts it,
    /// and the plan's own list leaves it out.
    /// `run` is the result on screen that lists its own checks.
    /// `asksPermission`: the headline asks to allow the folder's code. A check that was withheld for it, or that waits for
    /// one that was, would only say so again, once for each check.
    public func openChecks(plan: PreparationPlan?, run: FailureSummary?, asksPermission: Bool = false) -> [CheckResult] {
        let withheld = asksPermission ? waitingForPermission : []
        return [CheckStatus.error, .warning, .unknown].flatMap { status in
            checks.filter { check in
                check.status == status
                    && (status == .warning || plan?.steps.contains { check.isNamed(by: $0.id) || check.isSettled(byInstalling: $0) } != true)
                    && run?.findings.contains { $0.id == check.id && $0.status == status.rawValue } != true
                    && !withheld.contains(check.id)
            }
        }
    }

    /// The checks that were not made because the folder's code is not allowed, and those that wait for one of them.
    private var waitingForPermission: Set<String> {
        let unknown = checks.filter { $0.status == .unknown }
        var waiting = Set(unknown.filter { $0.outcome.reason == WithheldCommand().description }.map(\.id))
        while true {
            let next = unknown.filter { check in
                guard !waiting.contains(check.id), let blocker = PreparationStep.waitsFor(check.outcome.reason) else { return false }
                return waiting.contains(blocker)
            }
            if next.isEmpty { return waiting }
            waiting.formUnion(next.map(\.id))
        }
    }
}

extension CheckResult {
    /// The plan names the check of one platform `ios.<id>` or `android.<id>`.
    func isNamed(by step: String) -> Bool { step == id || step.hasSuffix("." + id) }

    /// The step installs the tool that this check did not find, so the plan on screen already says what settles it, and the
    /// check's own advice to install it by hand is what the approval does. A tool that is there but refuses or has the wrong
    /// version is a cause that the plan does not name.
    func isSettled(byInstalling step: PreparationStep) -> Bool {
        guard step.kind == "install", let tool = Self.installedTools[id] else { return false }
        return step.id == "tools.\(tool)" && outcome.observed == "\(tool) is not on PATH"
    }

    private static let installedTools = ["node.version": "node", "ruby.version": "ruby"]
}
