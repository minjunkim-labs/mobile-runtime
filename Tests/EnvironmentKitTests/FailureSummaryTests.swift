import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("one failure judgement for the project window and the CLI result")
struct FailureSummaryTests {
    private func workflow(_ kind: WorkflowKind = .up, state: String, up: UpReport? = nil, down: TeardownReport? = nil,
                          next: String? = nil, remaining: [String] = []) -> WorkflowResult {
        var operation = WorkflowOperation(id: "op", kind: kind, state: state)
        operation.nextAction = next
        operation.remaining = remaining
        return WorkflowResult(operation: operation, up: up, down: down, devicesLoaded: false)
    }

    private func stage(_ id: String, _ status: StageStatus) -> StageResult {
        StageResult(id: id, status: status, duration: .zero)
    }

    private func report(_ outcomes: CheckOutcome...) -> DoctorReport {
        DoctorReport(checks: outcomes.enumerated().map {
            CheckResult(id: "check.\($0.offset)", category: "t", title: "t", outcome: $0.element)
        })
    }

    @Test("a failed build names its stage, the tool's own sentence, the next step and the build log")
    func failedBuild() throws {
        var context = UpContext()
        context.buildLog = "/tmp/mobile/App/build.log"
        let failure = DomainError(summary: "the build failed", observed: "error: no such module 'React'",
                                  remediation: Remediation(summary: "The whole build log is at /tmp/mobile/App/build.log.", command: "xcodebuild build"))
        let up = UpReport(stages: [stage("dependencies", .pass), stage("device", .pass), stage("build", .failed)],
                          context: context, failure: .domain(failure))
        let result = workflow(state: "failed", up: up, next: failure.remediation.summary)
        let summary = try #require(FailureSummary(workflow: result))
        #expect(summary.kind == .failed)
        #expect(summary.stage == "build")
        #expect(summary.stageText == "빌드")
        #expect(summary.reason == "the build failed — error: no such module 'React'")
        // The next step says only where the log is, and the log row says that.
        #expect(summary.nextAction == nil)
        #expect(summary.nextCommand == "xcodebuild build")
        #expect(summary.logs == [.init(label: "빌드 로그", path: "/tmp/mobile/App/build.log")])
        #expect(summary.headline == "실행: 실패")
        #expect(summary.spoken.hasPrefix("실행: 실패. 실패한 단계: 빌드."))
        // The path is on screen, not read out.
        #expect(!summary.spoken.contains("/tmp"))
        #expect(summary.spoken.contains("로그 위치는 화면에 있습니다"))
        // Another log, or anything more than that sentence, stays.
        for next in ["The whole build log is at /tmp/other.log.", "The whole build log is at /tmp/mobile/App/build.log. Free disk space first."] {
            #expect(try #require(FailureSummary(workflow: workflow(state: "failed", up: up, next: next))).nextAction == next)
        }
    }

    @Test("a block before the first stage is the environment check, listing what is not a pass")
    func blockedByValidation() throws {
        var context = UpContext()
        // Listed in a different order than they are shown: the worst result comes first.
        context.validation = report(.unknown(reason: "could not run"), .pass(), .warning(observed: "slow disk", remediation: Remediation(summary: "Free space")),
                                    .error(observed: "Node 18", required: "22", remediation: Remediation(summary: "Install Node 22", command: "mise use node@22")))
        let up = UpReport(stages: [], context: context, failure: .domain(DomainError(
            summary: "Environment is not ready: tools.node", remediation: Remediation(summary: "Run mobile doctor"))))
        let summary = try #require(FailureSummary(workflow: workflow(state: "failed", up: up)))
        #expect(summary.stage == "validate")
        #expect(summary.findings.map(\.status) == ["error", "warning", "unknown"])
        #expect(summary.findings.first?.command == "mise use node@22")
        #expect(summary.findings.last?.detail == "could not run")
        #expect(summary.logs.isEmpty)
    }

    @Test("a tool failure with no stage, log or remediation invents none of them")
    func toolFailure() throws {
        let up = UpReport(stages: [], failure: .tool("--port requires React Native"))
        let summary = try #require(FailureSummary(workflow: workflow(state: "failed", up: up)))
        #expect(summary.stage == nil)
        #expect(summary.logs.isEmpty)
        #expect(summary.nextAction == nil)
        #expect(summary.reason == "--port requires React Native")
        #expect(!summary.stageText.isEmpty)
    }

    @Test("a command for the project that holds the device is not offered as this window's next command")
    func conflictOfAnotherProject() throws {
        let next = Remediation(summary: "Run it in /other.", command: "mobile down --platform android")
        let conflict = ResourceConflict(key: .device(.android, "avd:A"), owner: nil, reason: "held", next: next)
        let up = UpReport(stages: [], failure: .domain(conflict.domainError))
        let own = workflow(state: "failed", up: up, next: next.summary)
        #expect(try #require(FailureSummary(workflow: own)).nextCommand == next.command)
        var operation = own.operation
        operation.conflict = conflict
        let summary = try #require(FailureSummary(workflow: WorkflowResult(operation: operation, up: up, down: nil, devicesLoaded: false)))
        #expect(summary.nextCommand == nil)
        #expect(summary.nextAction == next.summary)
    }

    @Test("a Metro log counts as a log, beside the build log")
    func metroLog() throws {
        var context = UpContext()
        context.metro = MetroProcess(state: .spawned, pid: 1, logPath: "/tmp/mobile/App/metro.log")
        context.buildLog = "/tmp/mobile/App/build.log"
        let up = UpReport(stages: [stage("metro", .failed)], context: context, failure: .tool("metro: not listening"))
        let next = "Run the project start command and inspect the log at /tmp/mobile/App/metro.log."
        let summary = try #require(FailureSummary(workflow: workflow(state: "failed", up: up, next: next)))
        #expect(summary.stage == "metro")
        #expect(summary.logs.map(\.label) == ["빌드 로그", "Metro 로그"])
        // The next step is still read out; only the path in it is not.
        #expect(summary.spoken.contains("프로젝트의 시작 명령을 직접 실행"))
        #expect(!summary.spoken.contains("/tmp"))
    }

    @Test("a failure after every stage passed records no stage and does not claim it stopped before the stages")
    func failureAfterStages() throws {
        let up = UpReport(stages: [stage("build", .pass), stage("launch", .pass)], failure: .tool("Could not record the app claim"))
        let summary = try #require(FailureSummary(workflow: workflow(state: "failed", up: up)))
        #expect(summary.stage == nil)
        #expect(!summary.stageText.contains("들어가기 전"))
        #expect(summary.stageText == "기록되지 않음")
    }

    @Test("cancellation is neither a failure nor a success")
    func cancelled() throws {
        let up = UpReport(stages: [stage("build", .failed)], failure: .cancelled)
        let summary = try #require(FailureSummary(workflow: workflow(state: "cancelled", up: up, next: "Inspect completed stages")))
        #expect(summary.kind == .cancelled)
        #expect(summary.reason == nil)
        #expect(summary.stage == nil)
        #expect(summary.headline == "실행: 취소됨")
        #expect(summary.spoken.contains("실패가 아니라 취소입니다"))
        // The card says once that finished changes stay.
        #expect(!summary.saysChangesStay)
        #expect(FailureSummary(workflow: workflow(state: "cancelled", up: up,
            remaining: ["Completed changes remain. Inspect this project's resources before retrying or running down."]))?.saysChangesStay == true)
    }

    @Test("a missing choice and a success without warnings are not failures")
    func notAFailure() {
        #expect(FailureSummary(workflow: workflow(state: "needs-selection", up: UpReport(stages: [], failure: .tool("Select --scheme")))) == nil)
        var context = UpContext()
        context.validation = report(.pass(observed: "ok"))
        #expect(FailureSummary(workflow: workflow(state: "succeeded", up: UpReport(stages: [stage("build", .pass)], context: context))) == nil)
    }

    @Test("an up that exits 0 with a warning or unknown check is not shown as plain success")
    func successWithCaution() throws {
        var context = UpContext()
        context.validation = report(.pass(), .warning(observed: "Xcode is old", remediation: Remediation(summary: "Update Xcode")), .unknown(reason: "no simulator list"))
        let up = UpReport(stages: [stage("build", .pass)], context: context)
        #expect(up.exitCode == 0)
        let summary = try #require(FailureSummary(workflow: workflow(state: "succeeded", up: up)))
        #expect(summary.kind == .caution)
        #expect(summary.stage == nil)
        #expect(summary.headline == "실행: 확인할 항목 있음")
        #expect(summary.findingCounts == (warnings: 1, unknown: 1, errors: 0))
        #expect(summary.spoken.contains("성공으로 확인되지 않았습니다"))
    }

    @Test("which AVD fits is no open question once the app runs on one")
    func unknownAVD() {
        func summary(_ reason: String, _ state: String = "succeeded") -> FailureSummary? {
            var context = UpContext()
            context.validation = DoctorReport(checks: [CheckResult(id: "android.avd", category: "t", title: "t", outcome: .unknown(reason: reason))])
            return FailureSummary(workflow: workflow(state: state, up: UpReport(stages: [stage("build", .pass)], context: context)))
        }
        let waits = "the evaluated variant exposes no pre-build ABI evidence; the APK will be authoritative after build"
        #expect(summary(waits) == nil)
        #expect(summary(waits, "cancelled")?.findings.map(\.id) == ["android.avd"])
        // Any other open question of the same check stays.
        #expect(summary("SDK license metadata or records could not be verified: x")?.kind == .caution)
    }

    @Test("a down that exits 0 with an unknown item is not shown as plain success")
    func downWithUnknown() throws {
        let down = TeardownReport(items: [.stopped("metro", "stopped"), .unknown("android.claim", "could not observe")])
        #expect(down.exitCode == 0)
        let summary = try #require(FailureSummary(workflow: workflow(.down, state: "succeeded", down: down)))
        #expect(summary.kind == .caution)
        #expect(summary.findings.map(\.id) == ["android.claim"])
        #expect(summary.findings.first?.status == "unknown")
    }

    /// Exit 0, as ADR-0007 has it: the port is not this project's to stop, or it cannot be told whose it is.
    @Test("a down that left a server running is not shown as plain success")
    func downWithBlocked() throws {
        let blocker = try #require(MetroVerdict.unidentifiable(observed: "/a/My%20App fits two folders, with and without URL escapes",
                                                               cause: .fitsAlso(["/a/My%20App"])).blocker)
        let down = TeardownReport(items: [.blocked("metro", blocker), .stopped("app", "stopped")])
        #expect(down.exitCode == 0)
        let result = workflow(.down, state: "succeeded", down: down, remaining: ["metro: \(blocker.message)"])
        let summary = try #require(FailureSummary(workflow: result))
        #expect(summary.headline == "종료: 확인할 항목 있음")
        #expect(summary.tone == .warning)
        #expect(summary.findings.map(\.id) == ["metro"])
        #expect(summary.findings.first?.command == "lsof -nP -iTCP:8081 -sTCP:LISTEN")
        #expect(summary.findings.first?.remediation.map(GUIText.projectText)
            == "아래 명령으로 8081번 포트를 쓰는 프로세스를 찾아 끄고, 겹치는 폴더에서 켠 Metro도 끄세요. 그다음 그 폴더의 이름을 바꾸고 실행하세요: /a/My%20App")
        // The item says it, so what remains does not say it again.
        #expect(summary.remaining.isEmpty)
        #expect(summary.spoken.contains("8081번 포트가 응답했지만"))
        #expect(!summary.spoken.contains("확인 불가 0개"))
    }

    @Test("a down that could not stop something names that item")
    func downFailure() throws {
        let down = TeardownReport(items: [.stopped("app", "stopped"), .failed("metro", DomainError(summary: "port 8081 is held", remediation: Remediation(summary: "Stop it")))])
        let summary = try #require(FailureSummary(workflow: workflow(.down, state: "failed", down: down)))
        #expect(summary.kind == .failed)
        #expect(summary.stage == "metro")
        #expect(summary.reason == "port 8081 is held")
        #expect(summary.operation == "종료")
        // The reason stands once; what to do about it stays with the item.
        #expect(summary.findings.map(\.id) == ["metro"])
        #expect(summary.findings.first?.detail == nil)
        #expect(summary.findings.first?.remediation == "Stop it")
        #expect(summary.spoken.contains("port 8081 is held"))
    }

    @Test("a stop that a tool failure ended says it once, and another failure stays")
    func downToolFailures() throws {
        func findings(_ failures: String...) throws -> [String?] {
            let down = TeardownReport(items: [.unknown("android.claim", "could not observe")], toolFailures: failures)
            let summary = try #require(FailureSummary(workflow: workflow(.down, state: "failed", down: down)))
            #expect(summary.reason == failures.first)
            return summary.findings.map(\.detail)
        }
        #expect(try findings("adb exited 1") == ["could not observe"])
        // A cancelled stop shows no reason, so the finding is the only place that says it.
        let cut = TeardownReport(items: [.unknown("metro", "could not observe")], toolFailures: ["metro: boom"])
        #expect(FailureSummary(workflow: workflow(.down, state: "cancelled", down: cut))?.findings.map(\.detail) == ["could not observe", "metro: boom"])
        #expect(try findings("adb exited 1", "simctl exited 1") == ["could not observe", "simctl exited 1"])
    }

    // MARK: Preparation

    private func preparation(_ state: String, error: String? = nil, failedStep: String? = nil, manual: [PreparationStep] = [],
                             input: [String] = [], log: String? = nil, completed: [String] = []) -> PreparationResult {
        var operation = PreparationOperation(id: "op")
        operation.state = state
        operation.error = error
        operation.failedStep = failedStep
        operation.manual = manual
        operation.requiredInput = input
        operation.log = log
        operation.completed = completed
        operation.nextAction = "Next"
        return PreparationResult(plan: nil, selection: nil, operation: operation, exitCode: 1)
    }

    private func step(_ id: String, kind: String, remediation: Remediation? = nil) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: "/tmp/\(id)", observed: "missing", required: nil,
                        source: CheckSource(tier: 1, origin: "test"), command: nil, remediation: remediation)
    }

    @Test("a failed preparation names the step, its log and what was already done")
    func failedPreparation() throws {
        let result = preparation("failed", error: "Locked command failed", failedStep: "dependencies.pods", log: "/tmp/setup.log", completed: ["dependencies.node"])
        let summary = try #require(FailureSummary(preparation: result))
        #expect(summary.kind == .failed)
        #expect(summary.stage == "dependencies.pods")
        #expect(summary.stageText == "CocoaPods 의존성")
        #expect(summary.logs == [.init(label: "설치 로그", path: "/tmp/setup.log")])
        #expect(summary.completed == ["dependencies.node"])
        #expect(summary.manualSteps.isEmpty)
    }

    @Test("a stopped preparation still says what is left to do by hand", arguments: ["failed", "cancelled"])
    func stoppedWithManualSteps(state: String) throws {
        let license = PreparationStep(id: "licenses", platform: nil, kind: "license", target: "/sdk", observed: nil, required: "android-sdk-license",
                                      source: CheckSource(tier: 1, origin: "test"), command: nil, remediation: Remediation(summary: "Accept", command: "sdkmanager --licenses"))
        let summary = try #require(FailureSummary(preparation: preparation(state, manual: [license], completed: ["tools.node"])))
        #expect(summary.kind == (state == "failed" ? .failed : .cancelled))
        #expect(summary.manualSteps == [.init(id: "licenses", target: "/sdk", summary: "Accept", command: "sdkmanager --licenses", required: "android-sdk-license")])
    }

    @Test("waiting for the user lists their steps and is not a failure")
    func manualPreparation() throws {
        let result = preparation("waiting-manual", manual: [step("android.licenses", kind: "license", remediation: Remediation(summary: "Accept the licenses", command: "sdkmanager --licenses"))],
                                 input: ["--trust-repository"])
        let summary = try #require(FailureSummary(preparation: result))
        #expect(summary.kind == .manual)
        #expect(summary.headline == "환경 준비: 직접 할 일 1개")
        #expect(summary.manualSteps == [.init(id: "android.licenses", target: "/tmp/android.licenses", summary: "Accept the licenses", command: "sdkmanager --licenses")])
        #expect(summary.requiredInput == ["--trust-repository"])
        #expect(summary.reason == nil)
        #expect(summary.spoken.contains("직접 할 일 1개: android.licenses"))
        #expect(summary.spoken.contains("이 폴더의 코드 실행 허용 선택이 필요합니다"))
        #expect(summary.spoken.contains("마친 뒤 다시 확인을 누르세요"))
        #expect(!summary.spoken.contains("실패"))
    }

    @Test("manual steps stand once: beside a plan that lists them the result keeps only the rest")
    func besidePlan() throws {
        func plan(_ steps: [PreparationStep]) throws -> EnvironmentInstallPlan {
            EnvironmentInstallPlan(PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".",
                                                   projectKind: "ios", platforms: [], steps: steps, files: [:], installed: [:]))
        }
        let license = step("xcode", kind: "license", remediation: Remediation(summary: "Accept it", command: "sudo xcodebuild -license"))
        let access = step("folder", kind: "permission")
        let summary = try #require(FailureSummary(preparation: preparation("partial", manual: [license, access], completed: ["tools.node"])))
        let rest = summary.beside(try plan([license, access]))
        #expect(rest.manualSteps.isEmpty && rest.kind == .manual)
        #expect(rest.completed == ["tools.node"] && rest.nextAction == "Next")
        #expect(rest.headline == "환경 준비: 직접 준비 필요")
        // A plan that says less, or something else, does not replace them.
        #expect(summary.beside(try plan([license])) == summary)
        #expect(summary.beside(try plan([license, step("folder", kind: "permission", remediation: Remediation(summary: "Other", command: "x"))])) == summary)
        #expect(summary.beside(nil) == summary)
        // A step for a check on screen stands with that check, in the plan and in the result.
        let shown = [CheckResult(id: "xcode", category: "t", title: "t", outcome: .warning(remediation: Remediation(summary: "x")))]
        #expect(summary.beside(nil, shown: shown).manualSteps.map(\.id) == ["folder"])
        #expect(summary.beside(try plan([access]), shown: shown).manualSteps.isEmpty)
        // What a check read is no place to act; a path is.
        func place(_ target: String) -> String? {
            PreparationStep(id: "a", platform: nil, kind: "provider", target: target, observed: nil, required: nil,
                            source: CheckSource(tier: 1, origin: target), command: nil, remediation: nil).place
        }
        #expect(place("host") == nil && place("/tmp/a") == "/tmp/a")
        #expect(access.place == "/tmp/folder")
    }

    @Test("a partly done preparation with only manual steps left is manual; with an error it is a failure; with only approval left it is neither")
    func partialPreparation() throws {
        let manual = [step("provider.android", kind: "provider")]
        #expect(try #require(FailureSummary(preparation: preparation("partial", manual: manual, completed: ["dependencies.node"]))).kind == .manual)
        #expect(try #require(FailureSummary(preparation: preparation("partial", error: "origin not recorded", manual: manual))).kind == .failed)
        #expect(FailureSummary(preparation: preparation("partial", completed: ["dependencies.node"])) == nil)
    }

    @Test("approval and choice waits, and success, are not failures")
    func notAPreparationFailure() {
        for state in ["needs-approval", "needs-selection", "succeeded"] {
            #expect(FailureSummary(preparation: preparation(state)) == nil)
        }
        #expect(FailureSummary(preparation: preparation("cancelled"))?.kind == .cancelled)
    }

    @Test("stage ids the tool already names are kept when there is no Korean word for them")
    func stageNames() {
        #expect(GUIText.stage("build") == "빌드")
        #expect(GUIText.stage("android.build") == "빌드")
        func line(_ stage: String?, _ state: String, _ detail: String? = nil) -> String {
            GUIText.progress(WorkflowEvent(operationId: "op", sequence: 1, kind: "started", stageId: stage, state: state, detail: detail))
        }
        #expect(line("build", "running", "xcodebuild -scheme App") == "빌드: 진행 중 — xcodebuild -scheme App")
        #expect(line(nil, "later") == "작업 시작: later")
        // #560: what an event says of itself is no word of the window.
        func said(_ kind: String, _ stage: String? = nil, _ detail: String) -> String {
            GUIText.progress(WorkflowEvent(operationId: "op", sequence: 1, kind: kind, stageId: stage, state: "running", detail: detail))
        }
        #expect(said("detail", nil, "android.build running… — :app:assembleDebug") == "빌드 중 · :app:assembleDebug")
        #expect(said("detail", nil, FlutterAndroidWorkflow.viewReadyDetail) == GUIText.projectText(FlutterAndroidWorkflow.viewReadyDetail))
        #expect(said("stage", "tools.00.mise", "tools.mise revision 2026.10.7") == "mise 2026.10.7 설치 중")
        #expect(said("stage", "flutter.sdk", "flutter;3.41.9;stable;arm64 revision 00b0c91f06") == "Flutter 3.41.9 설치 중")
        #expect(said("stage", "android.sdk.package.platforms;android-36", "platforms;android-36 revision 2") == "platforms;android-36 리비전 2 설치 중")
        #expect(said("stage", "dependencies.node", "npm ci").hasSuffix(" — npm ci"))
        // A step without a word of its own is named once.
        #expect(GUIText.stage("dependencies.other") == "dependencies.other")
    }

    @Test("what a stop left is not said again as what remains")
    func downRemaining() throws {
        let down = TeardownReport(items: [.failed("metro", DomainError(summary: "still on 8081", remediation: Remediation(summary: "Look"))),
                                          .unknown("android.claim", "could not observe")])
        let left = down.items.map { "\($0.id): \($0.detail ?? $0.status.rawValue)" }
        let summary = try #require(FailureSummary(workflow: workflow(.down, state: "failed", down: down, remaining: left + ["Another resource"])))
        #expect(summary.reason == down.items[0].detail)
        #expect(summary.findings.last?.detail == "could not observe")
        #expect(summary.remaining == ["Another resource"])
    }

    @Test("a failed stop whose next step is its reason says that sentence once")
    func stopReasonOnce() throws {
        let said = "No app selected."
        func next(_ action: String, state: String = "failed") throws -> String? {
            var operation = WorkflowOperation(id: "op", kind: .down, state: state)
            operation.nextAction = action
            let down = TeardownReport(items: [], failure: DomainError(summary: said, remediation: Remediation(summary: action)))
            return try #require(FailureSummary(workflow: WorkflowResult(operation: operation, up: nil, down: down, devicesLoaded: false))).nextAction
        }
        #expect(try next(said) == nil)
        #expect(try next("Choose an app.") == "Choose an app.")
        // A cancelled stop does not show the reason.
        #expect(try next(said, state: "cancelled") == said)
    }

    @Test("an install log that has its own row is not named again as the next step, and anything more stays")
    func installLog() throws {
        let said = "The whole install log is at /tmp/setup.log. An installer that fails usually says why in more lines than fit here."
        func next(_ text: String, log: String? = "/tmp/setup.log") throws -> String? {
            var result = preparation("failed", error: "installing node_modules failed", log: log)
            result.operation.nextAction = text
            return try #require(FailureSummary(preparation: result)).nextAction
        }
        #expect(try next(said) == nil)
        #expect(try next(said + " `Gemfile` is what picks it.") == nil)
        for (text, log) in [(said, nil), (said, "/tmp/other.log"), (said + " Free disk space first.", "/tmp/setup.log")] as [(String, String?)] {
            #expect(try next(text, log: log) == text)
        }
    }

    @Test("a run that waits for a choice says once what to choose")
    func choiceSaidOnce() {
        func run(_ message: String, next: String?) -> WorkflowResult {
            var operation = WorkflowOperation(id: "op", kind: .up, state: "needs-selection")
            operation.requiredInput = ["--scheme"]
            operation.nextAction = next
            return WorkflowResult(operation: operation, up: UpReport(stages: [], failure: .tool(message)), down: nil, devicesLoaded: false)
        }
        let said = "Select --scheme before starting changes."
        #expect(run(said, next: said).unsaidNextAction == nil)
        #expect(run(said, next: said).unsaidInput.isEmpty)
        #expect(run("Other", next: said).unsaidNextAction == said)
        #expect(run("Other", next: said).unsaidInput == ["--scheme"])
    }
}
