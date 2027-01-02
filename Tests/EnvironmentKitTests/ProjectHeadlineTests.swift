import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("the project window's largest line and its one filled button")
struct ProjectHeadlineTests {
    private func preparation(_ state: String, completed: [String] = [], error: String? = nil) -> PreparationResult {
        var operation = PreparationOperation(id: "op")
        operation.state = state
        operation.completed = completed
        operation.error = error
        return PreparationResult(plan: nil, selection: nil, operation: operation, exitCode: 1)
    }

    private func workflow(_ state: String, kind: WorkflowKind = .up, _ outcomes: CheckOutcome..., failure: UpFailure? = nil) -> WorkflowResult {
        var context = UpContext()
        context.validation = DoctorReport(checks: outcomes.enumerated().map {
            CheckResult(id: "c\($0.offset)", category: "t", title: "t", outcome: $0.element)
        })
        return WorkflowResult(operation: WorkflowOperation(id: "op", kind: kind, state: state),
                              up: UpReport(stages: [], context: context, failure: failure), down: nil, devicesLoaded: false)
    }

    private let warning = CheckOutcome.warning(remediation: Remediation(summary: "x"))

    @Test("a running task says what happens now, whatever the last result was",
          arguments: [ProjectHeadline.Activity.checking, .preparing, .prebuild, .workflow(.build), .workflow(.up), .workflow(.down)])
    func running(activity: ProjectHeadline.Activity) {
        let headline = ProjectHeadline(activity: activity, readiness: .needsChange(steps: 3), applied: preparation("failed", error: "boom"),
                                       latestRun: workflow("succeeded", .pass()))
        #expect(headline.title.hasSuffix("중"))
        #expect(headline.detail == nil)
        #expect(headline.tone == .pending)
        #expect(headline.source == .activity)
    }

    @Test("the latest run is the headline, and what the check left stays under it")
    func run() {
        let clean = ProjectHeadline(readiness: .ready(warnings: 0), latestRun: workflow("succeeded", .pass()))
        #expect(clean.title == "실행: 완료")
        #expect(clean.detail == nil)
        #expect(clean.tone == .success)
        #expect(clean.source == .run)
        #expect(ProjectHeadline(readiness: .ready(warnings: 2), latestRun: workflow("succeeded", .pass())).detail == "환경 확인: 주의 2개")
        // The app runs, so a plan that was not made is no news.
        let unplanned = ProjectHeadline(readiness: .unchecked, latestRun: workflow("succeeded", .pass()))
        #expect(unplanned.title == "실행: 완료")
        #expect(unplanned.detail == nil)
        #expect(ProjectHeadline(readiness: .needsAttention(errors: 0, unknown: 1), latestRun: workflow("succeeded", .pass())).detail
            == "환경 확인: 확인 불가 1개")
        // A run that left something says it too; one that did not finish leaves the environment line out.
        let cautioned = ProjectHeadline(readiness: .unchecked, latestRun: workflow("succeeded", warning))
        #expect(cautioned.title == "실행: 확인할 항목 있음")
        #expect(cautioned.detail == unplanned.detail)
        #expect(cautioned.tone == .warning)
        for state in ["failed", "cancelled"] {
            #expect(ProjectHeadline(readiness: .unchecked, latestRun: workflow(state)).detail == nil)
        }
        #expect(ProjectHeadline(readiness: .ready(warnings: 1), latestRun: workflow("succeeded", warning)).tone == .warning)
        #expect(ProjectHeadline(readiness: .unchecked, latestRun: workflow("succeeded", .unknown(reason: "r"))).tone == .unknown)
        let failed = workflow("failed", failure: .domain(DomainError(summary: "boom", remediation: Remediation(summary: "x"))))
        #expect(ProjectHeadline(readiness: .ready(warnings: 0), latestRun: failed).tone == .failed)
        let cancelled = ProjectHeadline(readiness: .ready(warnings: 0), latestRun: workflow("cancelled"))
        #expect(cancelled.title == "실행: 취소됨")
        #expect(cancelled.tone == .cancelled)
        for other in [workflow("succeeded", kind: .build, .pass()), workflow("succeeded", kind: .down), workflow("needs-selection")] {
            #expect(ProjectHeadline(readiness: .ready(warnings: 0), latestRun: other).source == .readiness)
        }
    }

    @Test("a clean run does not hide manual work, an unfinished preparation, a missing check or a warning the check found")
    func leftAfterRun() {
        let warned = DoctorReport(checks: [CheckResult(id: "c", category: "t", title: "t", outcome: warning)])
        func detail(_ readiness: ProjectReadiness?, _ report: DoctorReport? = nil) -> String? {
            ProjectHeadline(readiness: readiness, report: report, latestRun: workflow("succeeded", .pass())).detail
        }
        #expect(detail(.manual(steps: 1)) == "직접 준비 필요")
        #expect(detail(.failed("boom")) == "환경 준비를 마치지 못함")
        #expect(detail(nil) == "환경 확인 결과 없음")
        #expect(detail(.unchecked, warned) == "환경 확인: 주의 1개")
        #expect(detail(.manual(steps: 1), warned) == "직접 준비 필요 · 환경 확인: 주의 1개")
        // Already counted in the readiness.
        #expect(detail(.ready(warnings: 1), warned) == "환경 확인: 주의 1개")
        // Before a run the plan's line does not hide it either.
        #expect(ProjectHeadline(readiness: .needsChange(steps: 1), report: warned).detail == "계획을 확인하고 승인하세요. 환경 확인: 주의 1개")
    }

    @Test("a cancelled or partly finished preparation is not called failed, and a failed one leaves its cause to the card")
    func stopped() {
        func headline(_ result: PreparationResult) -> ProjectHeadline { ProjectHeadline(readiness: .judge(result), applied: result) }
        #expect(headline(preparation("cancelled")).title == "환경 준비: 취소됨")
        #expect(headline(preparation("cancelled")).tone == .cancelled)
        #expect(headline(preparation("partial", completed: ["a"])).title == "환경 준비: 일부 완료")
        #expect(headline(preparation("partial", completed: ["a"])).tone == .warning)
        for failed in [preparation("failed", error: "boom"), preparation("partial", completed: ["a"], error: "boom")] {
            #expect(headline(failed).title == "환경 준비를 마치지 못함")
            #expect(headline(failed).detail == nil)
            #expect(headline(failed).tone == .failed)
            #expect(headline(failed).source == .preparation)
        }
        // A plan that could not be made has no card, so its cause stays here.
        #expect(ProjectHeadline(readiness: .failed("boom")).detail == "boom")
        #expect(ProjectHeadline(readiness: .ready(warnings: 0), applied: preparation("succeeded")).source == .readiness)
        #expect(ProjectHeadline(readiness: .needsSelection(["--app"]), applied: preparation("waiting-manual")).source == .readiness)
    }

    @Test("the environment line is a success only when nothing is left")
    func readiness() {
        let left: [ProjectReadiness?] = [nil, .ready(warnings: 1), .needsChange(steps: 1), .manual(steps: 1), .needsSelection([]),
                                         .needsAttention(errors: 0, unknown: 1), .needsAttention(errors: 1, unknown: 0), .unchecked, .failed("x")]
        #expect(ProjectHeadline(readiness: .ready(warnings: 0)).tone == .success)
        #expect(left.allSatisfy { ProjectHeadline(readiness: $0).tone != .success })
    }

    @Test("what the check left is shown worst first, unless the plan or the run on screen already names it")
    func openChecks() throws {
        func check(_ id: String, _ outcome: CheckOutcome) -> CheckResult { CheckResult(id: id, category: "t", title: "t", outcome: outcome) }
        let report = DoctorReport(checks: [check("ok", .pass()), check("unknown", .unknown(reason: "r")), check("warned", warning),
                                           check("node", .error(remediation: Remediation(summary: "x")))])
        #expect(report.openChecks(plan: nil, run: nil).map(\.id) == ["node", "warned", "unknown"])
        let steps = ["ios.node", "ios.warned"].map {
            PreparationStep(id: $0, platform: .ios, kind: "provider", target: "/t", observed: nil, required: nil,
                            source: CheckSource(tier: 1, origin: "t"), command: nil, remediation: nil)
        }
        let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".",
                                   projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:])
        // The headline counts the warning, so its cause stays with it.
        #expect(report.openChecks(plan: plan, run: nil).map(\.id) == ["warned", "unknown"])
        // The plan's list leaves out what stands there, and keeps the rest.
        #expect(EnvironmentInstallPlan(plan, shown: report.openChecks(plan: plan, run: nil)).humanSteps.map(\.id) == ["ios.node"])
        // The run's own card lists c0; the same check with another result is news.
        let run = FailureSummary(workflow: workflow("succeeded", warning))
        #expect(DoctorReport(checks: [check("c0", warning)]).openChecks(plan: nil, run: run).isEmpty)
        #expect(DoctorReport(checks: [check("c0", .unknown(reason: "r"))]).openChecks(plan: nil, run: run).map(\.id) == ["c0"])
    }

    @Test("a preparation that stopped after a change outdates its plan; one that changed nothing does not")
    func outdatedPlan() {
        for state in ["partial", "failed", "cancelled"] {
            #expect(preparation(state, completed: ["install"]).outdatesPlan)
            #expect(!preparation(state).outdatesPlan)
        }
        #expect(!preparation("succeeded", completed: ["install"]).outdatesPlan)
    }

    @Test("the filled button is the approval or a new check while installs are left or a preparation stopped")
    func mainAction() {
        func action(_ readiness: ProjectReadiness?, _ applied: PreparationResult? = nil, approvable: Bool = false) -> ProjectMainAction {
            ProjectMainAction(readiness: readiness, applied: applied, approvable: approvable)
        }
        #expect(action(.needsChange(steps: 1), approvable: true) == .approve)
        for state in ["failed", "cancelled", "partial"] {
            let stopped = preparation(state)
            // A run stays allowed there; it is only not the filled button.
            #expect(ProjectReadiness.judge(stopped).allowsRun)
            // Its text says to check again, so a plan that could still be approved does not take the button.
            #expect(action(.judge(stopped), stopped, approvable: true) == .recheck)
            #expect(action(.judge(stopped), stopped) == .recheck)
        }
        #expect(action(.failed("boom")) == .recheck)
        // Manual steps: the check after them is next, though a run is allowed and an alignment could be approved.
        #expect(ProjectReadiness.manual(steps: 1).allowsRun)
        for applied in [nil, preparation("waiting-manual")] {
            #expect(action(.manual(steps: 1), applied) == .recheck)
            #expect(action(.manual(steps: 1), applied, approvable: true) == .recheck)
        }
        // Nothing of the folder runs before it is allowed, so that leads over a plan, a prebuild and a device.
        #expect(!ProjectReadiness.needsPermission.allowsRun)
        #expect(action(.needsPermission, approvable: true) == .allow)
        #expect(ProjectMainAction(readiness: .needsPermission, applied: nil, approvable: false, prebuildWaits: true, prebuildOffered: true, device: .open) == .allow)
        #expect(ProjectMainAction(readiness: .needsPermission, applied: nil, approvable: false, needsCheck: true) == .allow)
        let permission = ProjectHeadline(readiness: .needsPermission, action: .allow, prebuildWaits: true)
        #expect(permission.title == "이 폴더의 코드 실행 허용 필요" && permission.tone == .warning)
        #expect(ProjectProgress(readiness: .needsPermission, report: nil, action: .allow).check == nil)
        // Errors come first, though the run stays allowed; an unknown does not hold it back.
        #expect(ProjectReadiness.needsAttention(errors: 1, unknown: 0).allowsRun)
        #expect(action(.needsAttention(errors: 1, unknown: 1)) == .recheck)
        #expect(action(.needsAttention(errors: 0, unknown: 1)) == .run)
        // Optional alignment that is unfolded can be approved, but the run is next.
        #expect(action(.ready(warnings: 0), preparation("succeeded"), approvable: true) == .run)
        #expect(action(nil) == .run)
        #expect(action(.unchecked) == .run)
        // The title names the choice, so no button is filled: the picker is next, and choosing checks again. A folder without an
        // app has nothing to choose.
        for field in ["--app", "--platform", "--scheme"] {
            #expect(ProjectHeadline(readiness: .needsSelection([field])).title == "\(GUIText.field(field)) 선택 필요")
            #expect(action(.needsSelection([field])) == .choose)
            #expect(action(.needsSelection([field]), preparation("succeeded"), approvable: true) == .choose)
        }
        #expect(action(.needsSelection([])) == .recheck)
    }

    private let actions: [ProjectMainAction] = [.approve, .recheck, .run, .consent, .allow, .choose, .prebuild, .device(.open), .device(.absent), .device(.unread),
                                                .recheckAfterStop(next: .run), .fixPort(next: .run), .fixPort(next: .recheck)]

    @Test("the header has one button at most, no command is lost, and it fills only the command that is next")
    func headerCommands() {
        for action in actions {
            for isRunning in [true, false] {
                for canRun in [true, false] {
                    for run in [nil, workflow("succeeded"), workflow("failed"), workflow("succeeded", kind: .down), workflow("succeeded", kind: .build)] {
                        let header = ProjectHeaderCommands(action: action, isRunning: isRunning, canRun: canRun, latestRun: run)
                        let all = (header.lead.map { [$0] } ?? []) + header.menu
                        #expect(all.count == 3 && Set(all) == [.recheck, .stop, .run])
                        if header.isFilled { #expect(header.lead == .recheck ? action.rechecks : header.lead == .run && action == .run) }
                        // Offered as a button only where it can be used.
                        // While the app is up, only a run that failed is offered again.
                        if header.lead == .run { #expect(canRun && (!isRunning || run?.operation.state == "failed")) }
                        if header.lead == .stop { #expect(isRunning) }
                    }
                }
            }
        }
    }

    @Test("the header's button is the new check when that is next, 종료 while the app runs, and the run otherwise")
    func headerLead() {
        func header(_ action: ProjectMainAction, running: Bool = false, canRun: Bool = true, run: WorkflowResult? = nil) -> ProjectHeaderCommands {
            ProjectHeaderCommands(action: action, isRunning: running, canRun: canRun, latestRun: run)
        }
        #expect(header(.run).lead == .run && header(.run).isFilled)
        for action in actions where action.rechecks {
            #expect(header(action).lead == .recheck && header(action).isFilled)
            // A check after the run asks for another one, e.g. it failed.
            #expect(header(action, running: true).lead == .recheck)
        }
        for action in actions where !action.rechecks {
            #expect(header(action, running: true).lead == .stop && !header(action, running: true).isFilled)
        }
        // The approval and the permission are filled where they stand, so the header fills nothing.
        for action: ProjectMainAction in [.approve, .allow, .consent, .prebuild] {
            #expect(!header(action).isFilled)
            #expect(header(action, canRun: false).lead == nil)
        }
    }

    @Test("a run that just succeeded leads to 종료 though manual steps are left, and a stop that failed leads to a new check")
    func headerAfterRun() {
        func header(_ run: WorkflowResult) -> ProjectHeaderCommands {
            ProjectHeaderCommands(action: ProjectMainAction(readiness: .manual(steps: 1), applied: nil, approvable: false, latestRun: run),
                                  isRunning: true, canRun: true, latestRun: run)
        }
        #expect(header(workflow("succeeded")).lead == .stop)
        #expect(!header(workflow("succeeded")).isFilled)
        #expect(header(workflow("failed", kind: .down)).lead == .recheck)
        #expect(header(workflow("failed", kind: .down)).isFilled)
    }

    @Test("while a task runs, the command that started it stays the header's button, and nothing is filled")
    func headerDuringTask() {
        for action in actions {
            for isRunning in [true, false] {
                for canRun in [true, false] {
                    let before = ProjectHeaderCommands(action: action, isRunning: isRunning, canRun: canRun)
                    #expect(before.during(.workflow(.up)).lead == .run)
                    #expect(before.during(.workflow(.down)).lead == .stop)
                    #expect(before.during(.checking).lead == .recheck)
                    // Started elsewhere, so the header does not move.
                    for task: ProjectHeadline.Activity in [.workflow(.build), .preparing, .prebuild] { #expect(before.during(task).lead == before.lead) }
                    for task: ProjectHeadline.Activity in [.checking, .preparing, .prebuild, .workflow(.build), .workflow(.up), .workflow(.down)] {
                        let header = before.during(task)
                        #expect(!header.isFilled)
                        #expect(Set(header.menu + [header.lead].compactMap { $0 }) == [.recheck, .stop, .run])
                    }
                }
            }
        }
    }

    private func stoppedRun(_ failure: UpFailure, state: String = "failed", metro: MetroProcess? = nil) -> WorkflowResult {
        var context = UpContext()
        context.metro = metro
        return WorkflowResult(operation: WorkflowOperation(id: "op", kind: .up, state: state),
                              up: UpReport(stages: [], context: context, failure: failure), down: nil, devicesLoaded: false)
    }

    private let broken = UpFailure.domain(DomainError(summary: "boom", remediation: Remediation(summary: "x")))

    @Test("a run that failed while the app is up and left nothing offers the run again, and the focus goes there")
    func headerAfterFailedRerun() {
        let again = ProjectHeaderCommands(action: .run, isRunning: true, canRun: true, latestRun: stoppedRun(broken))
        #expect(again.lead == .run && again.isFilled)
        #expect(again.focus(for: .recheck) == .run)
        // Something else is next, so the run is a plain button; what has to be checked first still comes first.
        let waiting = ProjectHeaderCommands(action: .device(.open), isRunning: true, canRun: true, latestRun: stoppedRun(broken))
        #expect(waiting.lead == .run && !waiting.isFilled)
        #expect(ProjectHeaderCommands(action: .recheck, isRunning: true, canRun: true, latestRun: stoppedRun(broken)).lead == .recheck)
        // No run is allowed: the app can still be stopped, but a key press must not do it by surprise.
        let blocked = ProjectHeaderCommands(action: .approve, isRunning: true, canRun: false, latestRun: stoppedRun(broken))
        #expect(blocked.lead == .stop)
        #expect(blocked.focus(for: .recheck) == nil)
        // What the failed run left comes before a new run, and a cancelled one leaves the app's own button.
        let left = stoppedRun(broken, metro: MetroProcess(state: .spawned, pid: 1, listenerPid: 2))
        let cleanup = ProjectHeaderCommands(action: .run, isRunning: true, canRun: true, latestRun: left)
        #expect(cleanup.lead == .stop && !cleanup.isFilled)
        #expect(cleanup.focus(for: .recheck) == nil)
        let cancelled = ProjectHeaderCommands(action: .run, isRunning: true, canRun: true, latestRun: stoppedRun(.cancelled, state: "cancelled"))
        #expect(cancelled.lead == .stop)
        #expect(cancelled.focus(for: .recheck) == nil)
    }

    @Test("a failed first run that left something, or whose next step is the stop, offers 종료 without giving it the focus")
    func headerAfterFailedFirstRun() throws {
        func header(_ run: WorkflowResult, running: Bool = false) -> ProjectHeaderCommands {
            ProjectHeaderCommands(action: .run, isRunning: running, canRun: true, latestRun: run)
        }
        let metro = MetroProcess(state: .spawned, pid: 1, listenerPid: 2)
        #expect(header(stoppedRun(broken)).lead == .run)
        #expect(header(stoppedRun(broken, metro: MetroProcess(state: .reused))).lead == .run)
        for left in [stoppedRun(broken, metro: metro), stoppedRun(.cancelled, state: "cancelled", metro: metro)] {
            #expect(header(left).lead == .stop && !header(left).isFilled)
            #expect(header(left).focus(for: .recheck) == nil)
            // Also over a new check, as its text says.
            #expect(ProjectHeaderCommands(action: .recheck, isRunning: false, canRun: true, latestRun: left).lead == .stop)
        }
        // The recorded run holds the port or the device, so nothing but the stop goes on, whether or not this window started it.
        let held = DomainError(summary: "s", remediation: Remediation(summary: "x", command: "mobile down --platform android"))
        for running in [true, false] { #expect(header(stoppedRun(.domain(held)), running: running).lead == .stop) }
        // A built Flutter app may be left on the simulator.
        let app = #"{"path":"/a","volume":1,"file":1}"#
        let candidate = #"{"id":"a","app":\#(app),"platforms":["ios"],"framework":"flutter","isExpo":false}"#
        var operation = WorkflowOperation(id: "op", kind: .up, state: "failed")
        operation.selection = try JSONDecoder().decode(ProjectSelection.self, from: Data(
            #"{"directory":\#(app),"candidates":[\#(candidate)],"selected":\#(candidate),"platform":"ios","requiredInput":[]}"#.utf8))
        for (product, lead) in [(nil, .run), (BuiltProduct(path: "/a.app", bundleIdentifier: "a"), .stop)] as [(BuiltProduct?, ProjectHeaderCommands.Command)] {
            var context = UpContext()
            context.product = product
            let run = WorkflowResult(operation: operation, up: UpReport(stages: [], context: context, failure: broken), down: nil, devicesLoaded: false)
            #expect(header(run).lead == lead)
        }
    }

    @Test("the focus goes to 종료 only when it was asked for, and to the menu otherwise")
    func headerFocus() {
        let up = ProjectHeaderCommands(action: .run, isRunning: true, canRun: true, latestRun: workflow("succeeded"))
        #expect(up.focus(for: .stop) == .stop)
        #expect(up.focus(for: .recheck) == nil)
        #expect(up.focus(for: .run) == nil)
        let down = ProjectHeaderCommands(action: .run, isRunning: false, canRun: true)
        #expect(down.focus(for: .recheck) == .run)
        #expect(down.focus(for: .stop) == .run)
    }

    @Test("a run without a device names the device, and the run is no filled button until one is chosen")
    func device() {
        var listed = WorkflowOperation(id: "op", kind: .up, state: "ready")
        #expect(RunDevice(id: "", targets: nil) == .unread)
        #expect(RunDevice(id: "", targets: listed) == .absent)
        listed.nextAction = "simctl exited with 1"
        #expect(RunDevice(id: "", targets: listed) == .unread)
        listed.devices = [RuntimeDeviceCandidate(id: "a", name: "iPhone", detail: "iOS")]
        #expect(RunDevice(id: "", targets: listed) == .open)
        #expect(RunDevice(id: "a", targets: listed) == .chosen)

        func action(_ readiness: ProjectReadiness?, _ device: RunDevice, applied: PreparationResult? = nil, approvable: Bool = false, offered: Bool = false) -> ProjectMainAction {
            ProjectMainAction(readiness: readiness, applied: applied, approvable: approvable, prebuildOffered: offered, device: device)
        }
        let runnable: [ProjectReadiness] = [.unchecked, .ready(warnings: 0), .ready(warnings: 2), .needsAttention(errors: 0, unknown: 1), .alignment(steps: 1)]
        for readiness in runnable {
            #expect(action(readiness, .open) == .device(.open))
            #expect(!action(readiness, .open).rechecks)
            // Nothing can be chosen there, so the list is read again.
            #expect(action(readiness, .absent).rechecks && action(readiness, .unread).rechecks)
            #expect(action(readiness, .chosen) == .run)
        }
        // Everything that comes before the run comes before its device too.
        #expect(action(.alignment(steps: 1), .open, approvable: true) == .approve)
        #expect(action(.needsChange(steps: 1), .open, approvable: true) == .approve)
        #expect(action(.needsAttention(errors: 1, unknown: 0), .open) == .recheck)
        #expect(action(.manual(steps: 1), .open) == .recheck)
        #expect(action(.needsSelection(["--scheme"]), .open) == .choose)
        #expect(action(.ready(warnings: 0), .open, offered: true) == .prebuild)
        #expect(action(nil, .unread) == .choose)
        let stopped = preparation("cancelled")
        #expect(action(.judge(stopped), .open, applied: stopped) == .recheck)
        // A run that would only be refused asks for no device: no app was found, or a check could not be run.
        for device in [RunDevice.open, .unread, .chosen] {
            let refused = ProjectMainAction(readiness: .unchecked, applied: nil, approvable: false, runnable: false, device: device)
            #expect(refused == .recheck)
            #expect(ProjectHeadline(readiness: .unchecked, action: refused) == ProjectHeadline(readiness: .unchecked))
        }

        func headline(_ readiness: ProjectReadiness, _ device: RunDevice, _ report: DoctorReport? = nil, run: WorkflowResult? = nil) -> ProjectHeadline {
            ProjectHeadline(readiness: readiness, report: report, latestRun: run, action: action(readiness, device))
        }
        for readiness in runnable {
            #expect(headline(readiness, .open).title == "실행할 기기를 선택하세요")
            #expect(headline(readiness, .open).tone == .pending)
            #expect(headline(readiness, .chosen) == ProjectHeadline(readiness: readiness))
        }
        let warned = DoctorReport(checks: [CheckResult(id: "c", category: "t", title: "t", outcome: warning)])
        #expect(headline(.ready(warnings: 0), .open).detail == "환경 준비됨")
        #expect(headline(.ready(warnings: 2), .open).detail == "환경 확인: 주의 2개")
        #expect(headline(.unchecked, .open, warned).detail == "변경 계획은 아직 확인하지 않았습니다. 환경 확인: 주의 1개")
        #expect(headline(.ready(warnings: 0), .absent).title == "실행할 기기 없음")
        #expect(headline(.ready(warnings: 0), .absent).detail == "기기를 준비한 뒤 다시 확인하세요. 환경 준비됨")
        #expect(headline(.ready(warnings: 0), .unread).title == "실행할 기기를 읽지 못함")
        #expect(headline(.ready(warnings: 0), .unread).tone == .unknown)
        // A run's result stays the headline when its device is gone.
        let failed = headline(.ready(warnings: 0), .open, run: workflow("failed"))
        #expect(failed.title == "실행: 실패")
        #expect(failed.detail == "실행할 기기를 선택하세요")
        #expect(headline(.ready(warnings: 0), .chosen, run: workflow("failed")).detail == nil)
    }

    @Test("a check without an error has the mark of what it found")
    func checkMark() {
        func tone(_ outcomes: CheckOutcome..., failures: [String] = []) -> ProjectHeadline.Tone {
            let checks = outcomes.map { CheckResult(id: "c", category: "t", title: "t", outcome: $0) }
            return ProjectHeadline(readiness: .unchecked, report: DoctorReport(checks: checks, toolFailures: failures)).tone
        }
        #expect(tone(.pass()) == .success)
        #expect(tone(.pass(), warning) == .warning)
        #expect(tone() == .unknown)
        #expect(tone(.pass(), failures: ["spawn"]) == .unknown)
    }

    @Test("the native folders an Expo app lacks come before the run, but not before a choice or a new check")
    func prebuildAction() {
        func action(_ readiness: ProjectReadiness?, needsCheck: Bool = false, waits: Bool = false, offered: Bool = true) -> ProjectMainAction {
            ProjectMainAction(readiness: readiness, applied: nil, approvable: false, needsCheck: needsCheck, prebuildWaits: waits, prebuildOffered: offered)
        }
        for readiness in [.ready(warnings: 0), .unchecked, .manual(steps: 1), .needsAttention(errors: 1, unknown: 0)] as [ProjectReadiness] {
            #expect(action(readiness) == .prebuild)
            #expect(action(readiness, needsCheck: true) == .recheck)
            #expect(action(readiness, offered: false) != .prebuild)
        }
        #expect(action(.needsSelection(["--platform"])) == .choose)
        #expect(action(.needsChange(steps: 1)) == .recheck)
        // Its plan is on screen, so its approval is next whatever else is left.
        #expect(action(.needsChange(steps: 1), needsCheck: true, waits: true, offered: false) == .prebuild)
    }

    @Test("while prebuild is the filled button the headline names it, before and after a new check")
    func prebuildHeadline() {
        func headline(_ readiness: ProjectReadiness?, waits: Bool, run: WorkflowResult? = nil, applied: PreparationResult? = nil) -> ProjectHeadline {
            let action = ProjectMainAction(readiness: readiness, applied: applied, approvable: false, needsCheck: readiness == nil,
                                           prebuildWaits: waits, prebuildOffered: true, latestRun: run)
            #expect(action == .prebuild)
            return ProjectHeadline(readiness: readiness, applied: applied, latestRun: run, action: action, prebuildWaits: waits)
        }
        for readiness in [.needsSelection(["--platform"]), .unchecked, .manual(steps: 2)] as [ProjectReadiness] {
            #expect(headline(readiness, waits: true).title == "prebuild 승인 필요")
            #expect(headline(readiness, waits: true).detail == "계획을 확인하고 승인하세요.")
            #expect(headline(readiness, waits: true).tone == .warning)
        }
        #expect(headline(.manual(steps: 2), waits: false).title == "prebuild 필요")
        // What prebuild does not settle stays under it.
        #expect(headline(.needsAttention(errors: 1, unknown: 0), waits: true).detail == "계획을 확인하고 승인하세요. 환경 확인: 오류 1개")
        #expect(headline(nil, waits: true).detail == "계획을 확인하고 승인하세요. 환경 확인 결과 없음")
        let stopped = preparation("cancelled")
        #expect(headline(.judge(stopped), waits: true, applied: stopped).source == .readiness)
        // A run's result stays the headline.
        let failed = headline(.unchecked, waits: true, run: workflow("failed"))
        #expect(failed.title == "실행: 실패")
        #expect(failed.detail == "prebuild 승인 필요")
    }

    @Test("a prebuild that failed is the headline and prebuild stays the button; a cancelled one is only needed again")
    func failedPrebuild() {
        func result(_ state: String) -> ExpoPrebuildResult {
            var operation = ExpoPrebuildOperation(id: "op")
            operation.state = state
            return ExpoPrebuildResult(plan: nil, selection: nil, operation: operation, exitCode: 1)
        }
        func headline(_ state: String, waits: Bool = false) -> ProjectHeadline {
            let action = ProjectMainAction(readiness: .manual(steps: 2), applied: nil, approvable: false, prebuildWaits: waits, prebuildOffered: true)
            #expect(action == .prebuild)
            return ProjectHeadline(readiness: .manual(steps: 2), action: action, prebuildWaits: waits,
                                   latestPrebuild: result(state))
        }
        #expect(headline("failed").title == "prebuild: 실패")
        #expect(headline("failed").tone == .failed)
        #expect(headline("failed").source == .prebuild)
        // It changed something before it stopped, as its own section says.
        #expect(headline("partial").title == "prebuild: 일부 완료")
        #expect(headline("partial").tone == .warning)
        #expect(headline("cancelled").title == "prebuild 필요")
        #expect(headline("needs-approval", waits: true).title == "prebuild 승인 필요")
        // The folders are there, so prebuild is not what is next.
        #expect(ProjectHeadline(readiness: .unchecked, latestPrebuild: result("partial")).source == .readiness)
    }

    @Test("a prebuild that stopped goes with the next thing the user does; a plan to approve, a success and unplanned changes stay")
    func lastingPrebuild() throws {
        let folder = try FolderIdentity(directory: FileManager.default.temporaryDirectory)
        let plan = ExpoPrebuildPlan(id: "p", project: folder, app: ".", directory: "/a", command: [], creates: [], mayModify: [])
        func result(_ state: String, _ plan: ExpoPrebuildPlan?) -> ExpoPrebuildResult {
            ExpoPrebuildResult(plan: plan, selection: nil, operation: ExpoPrebuildOperation(id: "op", state: state), exitCode: 1)
        }
        for state in ["failed", "partial", "cancelled"] {
            for plan in [nil, plan] { #expect(!result(state, plan).waitsForApproval && result(state, plan).lasting == nil) }
        }
        #expect(result("needs-approval", plan).waitsForApproval && result("needs-approval", plan).lasting != nil)
        // Without a plan there is nothing to approve.
        #expect(!result("waiting-manual", nil).waitsForApproval)
        #expect(result("succeeded", plan).lasting != nil)
        // Only this result lists what changed outside the approved plan.
        for (unplanned, stays) in [(["app.json"], true), ([], false)] {
            let operation = ExpoPrebuildOperation(id: "op", state: "partial", changes: .init(modified: ["app.json"], unplanned: unplanned))
            #expect((ExpoPrebuildResult(plan: plan, selection: nil, operation: operation, exitCode: 1).lasting != nil) == stays)
        }
    }

    @Test("only a success that left nothing to look at folds, and not during the check that follows it by itself")
    func foldedResults() {
        func prebuild(_ state: String, _ changes: ExpoPrebuildChanges?, during activity: ProjectHeadline.Activity? = .workflow(.up)) -> Bool {
            ExpoPrebuildResult(plan: nil, selection: nil, operation: ExpoPrebuildOperation(id: "op", state: state, changes: changes), exitCode: 0).folds(during: activity)
        }
        #expect(prebuild("succeeded", ExpoPrebuildChanges(added: ["ios/a"], modified: ["app.json"])))
        #expect(!prebuild("succeeded", ExpoPrebuildChanges(modified: ["App.js"], unplanned: ["App.js"])))
        // Without the difference nobody knows.
        #expect(!prebuild("succeeded", nil))
        for state in ["failed", "partial", "cancelled", "needs-approval"] { #expect(!prebuild(state, ExpoPrebuildChanges())) }

        func preparation(during activity: ProjectHeadline.Activity? = .workflow(.up), _ change: (inout PreparationOperation) -> Void) -> Bool {
            var operation = PreparationOperation(id: "op")
            operation.state = "succeeded"
            operation.completed = ["dependencies.node"]
            change(&operation)
            return PreparationResult(plan: nil, selection: nil, operation: operation, exitCode: 0).folds(during: activity)
        }
        #expect(preparation { _ in })
        #expect(!preparation { $0.remaining = ["xcode.license"] })
        #expect(!preparation { $0.error = "origin not recorded" })
        for state in ["failed", "partial", "cancelled"] { #expect(!preparation { $0.state = state }) }

        for activity in [ProjectHeadline.Activity.prebuild, .preparing, .workflow(.build), .workflow(.down)] {
            #expect(prebuild("succeeded", ExpoPrebuildChanges(), during: activity) && preparation(during: activity) { _ in })
        }
        for activity in [nil, ProjectHeadline.Activity.checking] {
            #expect(!prebuild("succeeded", ExpoPrebuildChanges(), during: activity) && !preparation(during: activity) { _ in })
        }
    }

    @Test("a managed Expo app is not asked for a platform it does not have yet")
    func prebuildInput() {
        let input = ["--platform", "--device", "--scheme"]
        #expect(ProjectReadiness.requiredInput(input, prebuildOffered: true) == ["--scheme"])
        #expect(ProjectReadiness.requiredInput(input, prebuildOffered: false) == ["--platform", "--scheme"])
    }

    @Test("the folders that prebuild makes are no step for the person; the other steps stay")
    func prebuildFolders() throws {
        let steps = ["ios.host", "android.host", "android.host.storage"].map {
            PreparationStep(id: $0, platform: nil, kind: "migration", target: "/app", observed: nil, required: nil,
                            source: CheckSource(tier: 1, origin: "t"), command: nil, remediation: nil)
        }
        let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".",
                                   projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:])
        #expect(EnvironmentInstallPlan(plan).manualCount == 3)
        #expect(EnvironmentInstallPlan(plan, prebuildOffered: true).humanSteps.map(\.id) == ["android.host.storage"])
        var waiting = preparation("waiting-manual")
        waiting.operation.manual = steps
        let summary = try #require(FailureSummary(preparation: waiting))
        #expect(summary.beside(nil).manualSteps.count == 3)
        #expect(summary.beside(nil, prebuildOffered: true).manualSteps.map(\.id) == ["android.host.storage"])
        #expect(summary.beside(EnvironmentInstallPlan(plan, prebuildOffered: true), prebuildOffered: true).manualSteps.isEmpty)
    }

    @Test("a stop that failed is the headline, and a new check is next; any other stop keeps the environment line")
    func failedStop() {
        func down(_ state: String, _ item: TeardownItem) -> WorkflowResult {
            WorkflowResult(operation: WorkflowOperation(id: "op", kind: .down, state: state), up: nil, down: TeardownReport(items: [item]), devicesLoaded: false)
        }
        let failed = down("failed", .failed("metro", DomainError(summary: "still on 8081", remediation: Remediation(summary: "x"))))
        for readiness in [.unchecked, .ready(warnings: 0)] as [ProjectReadiness] {
            for device in [RunDevice.chosen, .open] {
                let action = ProjectMainAction(readiness: readiness, applied: nil, approvable: false, device: device, latestRun: failed)
                #expect(action == .recheckAfterStop(next: device == .open ? .device(.open) : .run))
                #expect(action.rechecks)
                let headline = ProjectHeadline(readiness: readiness, latestRun: failed, action: action)
                #expect(headline.title == "종료: 실패")
                #expect(headline.tone == .failed)
                #expect(headline.source == .run)
            }
        }
        for other in [down("succeeded", .stopped("metro", "pid 1")), down("cancelled", .unknown("metro", "x")), workflow("failed")] {
            #expect(ProjectMainAction(readiness: .unchecked, applied: nil, approvable: false, latestRun: other) == .run)
        }
        #expect(ProjectHeadline(readiness: .unchecked, latestRun: down("succeeded", .stopped("metro", "pid 1"))).source == .readiness)
    }

    @Test("a result with a cause stands before the plan and the checks; a clean, a cancelled and a waiting one do not")
    func resultWithCause() {
        func down(_ state: String, _ item: TeardownItem) -> WorkflowResult {
            WorkflowResult(operation: WorkflowOperation(id: "op", kind: .down, state: state), up: nil, down: TeardownReport(items: [item]), devicesLoaded: false)
        }
        let left = DomainError(summary: "still on 8081", remediation: Remediation(summary: "x"))
        for result in [stoppedRun(broken), workflow("failed", kind: .build, failure: broken), workflow("succeeded", warning),
                       down("failed", .failed("metro", left)), down("succeeded", .blocked("metro", left))] {
            #expect(result.leavesCause)
        }
        for result in [workflow("succeeded", .pass()), stoppedRun(.cancelled, state: "cancelled"), workflow("needs-selection"),
                       down("succeeded", .stopped("metro", "pid 1"))] {
            #expect(!result.leavesCause)
        }
    }

    @Test("a run that waits for a choice adds nothing to a headline that asks for all of it")
    func askedChoice() {
        func asks(_ readiness: ProjectReadiness, _ input: [String], state: String = "needs-selection", portInvalid: Bool = false) -> Bool {
            var operation = WorkflowOperation(id: "op", kind: .up, state: state)
            operation.requiredInput = input
            let run = WorkflowResult(operation: operation, up: nil, down: nil, devicesLoaded: false)
            return ProjectHeadline(readiness: readiness, latestRun: run, portInvalid: portInvalid).asks(for: run)
        }
        #expect(asks(.needsSelection(["--scheme", "--configuration"]), ["--scheme"]))
        // Anything the title does not name stays with the run.
        #expect(!asks(.needsSelection(["--scheme"]), ["--scheme", "--device"]))
        #expect(!asks(.unchecked, ["--scheme"]))
        #expect(!asks(.needsSelection(["--scheme"]), ["--scheme"], portInvalid: true))
        #expect(!asks(.needsSelection(["--scheme"]), []))
        #expect(!asks(.needsSelection(["--scheme"]), ["--scheme"], state: "failed"))
    }

    @Test("a port that cannot be used is the headline, not a clean environment")
    func invalidPort() {
        let clean = DoctorReport(checks: [CheckResult(id: "c", category: "t", title: "t", outcome: .pass())])
        let headline = ProjectHeadline(readiness: .unchecked, report: clean, latestRun: workflow("succeeded", .pass()), portInvalid: true)
        #expect(headline.title == "포트를 다시 입력하세요")
        #expect(headline.tone == .warning)
        #expect(headline.source == .readiness)
        #expect(ProjectHeadline(activity: .checking, readiness: .unchecked, portInvalid: true).source == .activity)
        // Its field is next, so no button is filled, whatever else could be. The steps stay.
        for readiness in [.unchecked, .manual(steps: 1), .needsSelection([])] as [ProjectReadiness] {
            for (waits, run) in [(false, nil), (true, nil), (false, workflow("succeeded", .pass()))] as [(Bool, WorkflowResult?)] {
                func action(_ portInvalid: Bool) -> ProjectMainAction {
                    ProjectMainAction(readiness: readiness, applied: nil, approvable: true, prebuildWaits: waits, latestRun: run, portInvalid: portInvalid)
                }
                #expect(!action(true).rechecks && ![.run, .approve, .prebuild].contains(action(true)))
                #expect(ProjectProgress(readiness: readiness, report: clean, action: action(true))
                    == ProjectProgress(readiness: readiness, report: clean, action: action(false)))
            }
        }
    }
}
