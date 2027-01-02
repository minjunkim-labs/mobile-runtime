import Core
import Foundation

/// One judgement of "what stopped, at which stage, why, what to do next, and where the log is", read from the
/// result a `build`/`up`/`down`/`setup` run returns. The CLI reads the same fields (`UpReport.failedStageID`,
/// `operation.failedStep`, the build and Metro log paths); this type only gathers them for a window.
/// It never reads terminal text, and tool messages keep their original wording.
public struct FailureSummary: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The run stopped and the user has to look at why.
        case failed
        /// Runstir waits for something only the user can do (repository trust, a license, a manual provider step).
        /// This is not a failure and not a reason to press "다시 확인" before doing that step.
        case manual
        /// The user cancelled. Neither a failure nor a success.
        case cancelled
        /// The run ended with exit 0, but a warning or unknown result is left, or a stop left an item it
        /// may not touch. Never shown as plain success.
        case caution
    }

    /// One check or teardown item that is not a pass. `status` is the raw `CheckStatus`/`TeardownStatus` word.
    public struct Finding: Equatable, Sendable {
        public let id: String
        public let status: String
        public let detail: String?
        public let remediation: String?
        public let command: String?
    }

    /// A step only the user can do; the next run of the plan asks again.
    public struct ManualStep: Equatable, Sendable {
        public let id: String
        public let target: String?
        public let summary: String?
        public let command: String?
        public var required: String? = nil
        public var waitsFor: String? { PreparationStep.waitsFor(summary) }
        public var onlyReason: String? { required == nil && target == nil && command == nil ? summary : nil }
    }

    public struct Log: Equatable, Sendable {
        public let label: String
        public let path: String
    }

    public let kind: Kind
    /// The operation in words: 빌드, 실행, 종료 or 환경 준비.
    public let operation: String
    /// The stage or approved step that stopped, as the tool names it. nil when none was recorded.
    public let stage: String?
    /// The tool's own sentence. Never reworded.
    public let reason: String?
    public let findings: [Finding]
    public let nextAction: String?
    public let nextCommand: String?
    public let manualSteps: [ManualStep]
    /// Steps that only wait for another one: nothing to do yet, so they are not counted.
    public let waitingSteps: [ManualStep]
    /// Flags such as `--trust-repository` the run waits for; `GUIText.field` names them.
    public let requiredInput: [String]
    public let logs: [Log]
    public let completed: [String]
    public let remaining: [String]
    public let changedFiles: [String]

    /// The run's own state word, e.g. `failed` or `waiting-manual`.
    public let state: String

    // MARK: Workflow (build, up, down)

    /// nil for a run that succeeded with no warning, unknown or blocked item, and for one that only waits for a choice.
    public init?(workflow result: WorkflowResult) {
        let operation = result.operation
        let state = operation.state
        let names = GUIText.operation(operation.kind)
        var findings: [Finding] = []
        var logs: [Log] = []
        var stage: String?
        var reason: String?
        var command: String?
        let kind: Kind

        if let report = result.up {
            if let failure = report.failure, !(failure.isCancelled) {
                reason = failure.message
                command = failure.remediation?.command
                // A block before the first stage is the environment check: `up` never started a stage.
                stage = report.failedStageID ?? (report.stages.isEmpty && report.context.validation != nil ? "validate" : nil)
            }
            // Worst first: an error is read before a warning, and a warning before "could not tell".
            // Which AVD fits could not be told before the build. The app then ran on one.
            let ran = operation.kind == .up && state == "succeeded"
            findings = (report.context.validation?.checks ?? []).filter { $0.status != .pass && !(ran && $0.outcome.reason?.hasPrefix(Self.awaitsBuild) == true) }
                .sorted { Self.severity($0.status.rawValue) > Self.severity($1.status.rawValue) }.map {
                Finding(id: $0.id, status: $0.status.rawValue, detail: $0.outcome.observed ?? $0.outcome.reason,
                        remediation: $0.outcome.remediation?.summary, command: $0.outcome.remediation?.command)
            }
            if let path = report.context.buildLog { logs.append(Log(label: "빌드 로그", path: path)) }
            if let path = report.context.metro?.logPath { logs.append(Log(label: "Metro 로그", path: path)) }
        }
        if let report = result.down {
            let flagged = report.items.filter { [.failed, .blocked, .unknown].contains($0.status) }
            findings += flagged.map {
                Finding(id: $0.id, status: $0.status.rawValue, detail: $0.detail,
                        remediation: $0.remediation?.summary, command: $0.remediation?.command)
            }
            findings += report.toolFailures.map { Finding(id: "down", status: "failed", detail: $0, remediation: nil, command: nil) }
            reason = report.failure?.message ?? report.toolFailures.first ?? flagged.first(where: { $0.status != .unknown })?.detail
            command = report.failure?.remediation.command
            stage = flagged.first(where: { $0.status != .unknown })?.id ?? (report.failure != nil || !report.toolFailures.isEmpty ? "down" : nil)
            // The stage and the reason above already say what stopped, so its finding keeps only what they do not.
            // Only a failure shows them; a cancelled stop shows its findings alone.
            findings = findings.compactMap {
                guard state == "failed", $0.id == stage, $0.detail == reason else { return $0 }
                return $0.remediation == nil && $0.command == nil ? nil
                    : Finding(id: $0.id, status: $0.status, detail: nil, remediation: $0.remediation, command: $0.command)
            }
        }

        switch state {
        case "succeeded":
            // Exit 0 does not mean every check passed: a warning or unknown result stays on screen, and so does what a stop left.
            guard findings.contains(where: { ["warning", "unknown", "blocked"].contains($0.status) }) else { return nil }
            kind = .caution
        case "cancelled": kind = .cancelled
        case "needs-selection", "needs-approval", "running": return nil
        default: kind = .failed
        }
        // A conflict's command is for the project that owns the resource; the next step says it with that folder.
        if operation.conflict != nil { command = nil }
        // The log row already gives a path that is all the next step says, and a failure shows its reason above.
        let next = operation.nextAction.flatMap { text in
            state == "failed" && text == reason || logs.contains { log in Self.logSentences.contains { $0.replacingOccurrences(of: "{}", with: log.path) == text } } ? nil : text
        }
        // What a stop left stands above with its state: as the reason or as a finding.
        let shown = (result.down?.items ?? []).filter { [.failed, .blocked, .unknown].contains($0.status) }.map { "\($0.id): \($0.detail ?? $0.status.rawValue)" }
        self.init(kind: kind, operation: names, stage: stage, reason: reason, findings: findings,
                  nextAction: next, nextCommand: command, manualSteps: [], requiredInput: [],
                  logs: logs, completed: operation.completed, remaining: operation.remaining.filter { !shown.contains($0) }, changedFiles: [], state: state)
    }

    /// What the AVD check says when the project names no ABI.
    static let awaitsBuild = "the evaluated variant exposes no pre-build ABI evidence"
    /// What the iOS and the Android build stage say when the build tool failed; `{}` is the log's path.
    static let logSentences = ["The whole build log is at {}.", "The whole Gradle log is at {}."]

    /// The next step of a failed install only says where its log is, and what picked a command that a preparation does not
    /// show. The sentence comes from the table, so `test_project_text.py` notices when Core changes it.
    private static func onlyNames(_ log: String?, _ text: String) -> Bool {
        guard let log, let row = GUIText.projectSentences.first(where: { $0.core.hasPrefix("The whole install log is at") }) else { return false }
        let said = row.core.replacingOccurrences(of: "{}", with: log)
        return text == said || text.hasPrefix(said + " `") && text.hasSuffix(" is what picks it.")
    }

    // MARK: Preparation (setup)

    /// nil for a run that succeeded and for one that only waits for approval or a choice.
    public init?(preparation result: PreparationResult) {
        let operation = result.operation
        let kind: Kind
        switch operation.state {
        case "cancelled": kind = .cancelled
        case "waiting-manual": kind = .manual
        // Partly done: an error is a failure, manual steps are a manual wait, and steps that only need approval are neither.
        case "partial":
            if operation.error != nil { kind = .failed } else if !operation.manual.isEmpty { kind = .manual } else { return nil }
        case "failed": kind = .failed
        default: return nil
        }
        // Also after a failure or a cancellation: the plan that listed them may no longer be on screen.
        // As in the plan's own list, a step that another one stands for is left out.
        let listed = result.plan.map { Set($0.listedSteps.map(\.id)) }
        let covered = Set(result.plan?.steps.map(\.id) ?? []).subtracting(listed ?? [])
        let steps = operation.manual.filter { !covered.contains($0.id) }.map {
            ManualStep(id: $0.id, target: $0.place, summary: $0.remediation?.summary ?? $0.observed,
                       command: $0.remediation?.command ?? $0.command, required: $0.required)
        }
        self.init(kind: kind, operation: "환경 준비", stage: operation.failedStep, reason: operation.error, findings: [],
                  nextAction: operation.nextAction.flatMap { Self.onlyNames(operation.log, $0) ? nil : $0 }, nextCommand: nil, manualSteps: steps.filter { $0.waitsFor == nil },
                  waitingSteps: steps.filter { $0.waitsFor != nil },
                  requiredInput: operation.requiredInput, logs: operation.log.map { [Log(label: "설치 로그", path: $0)] } ?? [],
                  // The manual steps are listed with what to do, so what remains names only the rest.
                  completed: operation.completed, remaining: operation.remaining.filter { id in !covered.contains(id) && !steps.contains { $0.id == id } },
                  changedFiles: operation.changedFiles,
                  state: operation.state)
    }

    /// The same result beside a plan on screen that lists every manual step of it with the same words: only the rest is left.
    /// A step for a check in `shown` stands with that check. `prebuildOffered` as in `EnvironmentInstallPlan`.
    public func beside(_ plan: EnvironmentInstallPlan?, shown: [CheckResult] = [], prebuildOffered: Bool = false) -> Self {
        func left(_ steps: [ManualStep]) -> [ManualStep] {
            steps.filter { step in
                !shown.contains { $0.isNamed(by: step.id) } && !(prebuildOffered && EnvironmentInstallPlan.nativeFolders.contains(step.id))
            }
        }
        let manual = left(manualSteps), waiting = left(waitingSteps)
        let listed = plan.map { plan in
            (manual + waiting).allSatisfy { step in
                plan.humanSteps.contains { $0.id == step.id && $0.target == step.target && $0.summary == step.summary && $0.command == step.command && $0.required == step.required }
            }
        } ?? false
        return Self(kind: kind, operation: operation, stage: stage, reason: reason, findings: findings, nextAction: nextAction,
                    nextCommand: nextCommand, manualSteps: listed ? [] : manual, waitingSteps: listed ? [] : waiting, requiredInput: requiredInput, logs: logs, completed: completed,
                    remaining: remaining, changedFiles: changedFiles, state: state)
    }

    private init(kind: Kind, operation: String, stage: String?, reason: String?, findings: [Finding], nextAction: String?,
                 nextCommand: String?, manualSteps: [ManualStep], waitingSteps: [ManualStep] = [], requiredInput: [String], logs: [Log],
                 completed: [String], remaining: [String], changedFiles: [String], state: String) {
        self.kind = kind; self.operation = operation; self.stage = stage; self.reason = reason; self.findings = findings
        self.nextAction = nextAction; self.nextCommand = nextCommand; self.manualSteps = manualSteps; self.waitingSteps = waitingSteps
        self.requiredInput = requiredInput; self.logs = logs; self.completed = completed; self.remaining = remaining
        self.changedFiles = changedFiles; self.state = state
    }

    private static func severity(_ status: String) -> Int {
        switch status { case "error", "failed": 3; case "blocked": 3; case "warning": 2; default: 1 }
    }

    // MARK: Words

    /// The next step of a cancelled preparation and what remains after a cancelled run already say that finished changes stay.
    public var saysChangesStay: Bool {
        nextAction?.contains("were preserved") == true || remaining.contains { $0.hasPrefix("Completed changes remain.") }
    }

    /// The line above the details. Failure, waiting for the user and caution each read differently.
    public var headline: String {
        switch kind {
        case .failed: "\(operation): 실패"
        case .manual: "\(operation): " + (manualSteps.isEmpty ? "직접 준비 필요" : "직접 할 일 \(manualSteps.count)개")
        case .cancelled: "\(operation): 취소됨"
        case .caution: "\(operation): 확인할 항목 있음"
        }
    }

    /// Where it stopped, in words. A stage that was not recorded is said so instead of guessed: a run can also stop
    /// after every stage passed, e.g. when recording the app claim or the installed origin fails.
    public var stageText: String {
        stage.map(GUIText.stage) ?? "기록되지 않음"
    }

    public var findingCounts: (warnings: Int, unknown: Int, errors: Int) {
        let count = { (words: [String]) in findings.filter { words.contains($0.status) }.count }
        return (count(["warning"]), count(["unknown"]), count(["error", "failed", "blocked"]))
    }

    /// The one announcement for the run: the headline, then the facts a listener needs. A log path is not read out.
    public var spoken: String {
        let counts = findingCounts
        var details: [String?] = []
        switch kind {
        case .failed:
            // A log path is not read out; the rest of the next step is. The path stays on screen.
            let next = nextAction.map { text in logs.reduce(text) { $0.replacingOccurrences(of: $1.path, with: "화면의 로그 위치") } }
            details = [stage.map { "실패한 단계: \(GUIText.stage($0))" }, reason.map(GUIText.projectText), next.map(GUIText.projectText),
                       logs.isEmpty ? nil : "로그 위치는 화면에 있습니다"]
        case .manual:
            let names = manualSteps.prefix(3).map { GUIText.stage($0.id) }.joined(separator: ", ")
            details = [manualSteps.isEmpty ? nil : "직접 할 일 \(manualSteps.count)개: \(names)",
                       requiredInput.isEmpty ? nil : "\(requiredInput.map(GUIText.field).joined(separator: ", ")) 선택이 필요합니다",
                       "마친 뒤 다시 확인을 누르세요"]
        case .cancelled:
            details = ["실패가 아니라 취소입니다", nextAction.map(GUIText.projectText)]
        case .caution:
            // Only a stop can end well with an item it left alone.
            let left = findings.filter { $0.status == "blocked" }.compactMap { $0.detail.map(GUIText.projectText) }
            details = left + (counts.warnings + counts.unknown == 0 ? []
                : ["주의 \(counts.warnings)개, 확인 불가 \(counts.unknown)개가 남았습니다. 성공으로 확인되지 않았습니다"])
        }
        return GUIText.spoken(headline, details)
    }
}

private extension UpFailure {
    var isCancelled: Bool { if case .cancelled = self { true } else { false } }
}

extension GUIText {
    /// A stage or approved step in words. Unknown ids keep their own name.
    public static func stage(_ id: String) -> String {
        switch id {
        case "validate": "환경 검증"
        case "dependencies": "의존성 설치"
        case "metro": "Metro 개발 서버"
        case "device", "android.device": "실행 기기 준비"
        case "build", "android.build": "빌드"
        case "install", "android.install": "앱 설치"
        case "launch", "android.launch": "앱 실행"
        case "android.reverse": "포트 연결"
        case "android.flutter.service": "Flutter 서비스 연결"
        case "down": "종료"
        case "started": "작업 시작"
        case "finished": "작업 끝"
        case "cancelled": "작업 취소"
        default: stepName(id) ?? id
        }
    }

    /// How long a task has run, in whole seconds and at most two units.
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds)), minutes = total / 60
        if minutes == 0 { return "\(total)초" }
        return minutes < 60 ? "\(minutes)분 \(total % 60)초" : "\(minutes / 60)시간 \(minutes % 60)분"
    }

    /// One progress line of a project task. What a tool wrote itself is not reworded.
    public static func progress(_ event: WorkflowEvent) -> String {
        AppFileHumanOutput.escape(activity(event) ?? "\(stage(event.stageId ?? event.kind)): \(state(event.state))\(event.detail.map { " — \(projectText($0))" } ?? "")")
    }
}
