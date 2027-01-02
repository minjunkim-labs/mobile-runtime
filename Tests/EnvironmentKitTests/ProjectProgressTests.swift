import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("each step until the app runs passes only on a finished check")
struct ProjectProgressTests {
    private func preparation(_ state: String, _ kinds: [String] = [], completed: [String] = [], input: [String] = [],
                             planned: Bool = true, error: String? = nil) throws -> PreparationResult {
        let steps = kinds.map {
            PreparationStep(id: $0, platform: nil, kind: $0, target: $0, observed: nil, required: nil,
                            source: CheckSource(tier: 1, origin: "test"), command: nil, remediation: nil)
        }
        let plan = planned ? PreparationPlan(id: "plan", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:]) : nil
        var operation = PreparationOperation(id: "op")
        operation.state = state
        operation.completed = completed
        operation.requiredInput = input
        operation.error = error
        return PreparationResult(plan: plan, selection: nil, operation: operation, exitCode: 0)
    }

    private func report(_ outcomes: CheckOutcome...) -> DoctorReport {
        DoctorReport(checks: outcomes.enumerated().map {
            CheckResult(id: "c\($0.offset)", category: "t", title: "t", outcome: $0.element)
        })
    }

    private let warning = CheckOutcome.warning(remediation: Remediation(summary: "x"))
    private let error = CheckOutcome.error(remediation: Remediation(summary: "x"))

    /// The steps for a fresh plan, judged as the window judges it.
    private func planned(_ kinds: [String], _ report: DoctorReport) throws -> ProjectProgress {
        ProjectProgress(readiness: .judge(try preparation("needs-approval", kinds), report: report), report: report)
    }

    private func steps(_ progress: ProjectProgress) -> [CheckStatus?] { [progress.check, progress.install, progress.manual, progress.run] }

    private func up(_ state: String, kind: WorkflowKind = .up, _ report: DoctorReport? = nil, failure: UpFailure? = nil) -> WorkflowResult {
        var context = UpContext()
        context.validation = report
        return WorkflowResult(operation: WorkflowOperation(id: "op", kind: kind, state: state),
                              up: UpReport(stages: [], context: context, failure: failure), down: nil, devicesLoaded: false)
    }

    @Test("before a check has a result no step has ended, and a check that failed says so")
    func noResult() {
        #expect(steps(ProjectProgress(readiness: nil, report: nil)) == [nil, nil, nil, nil])
        #expect(steps(ProjectProgress(readiness: .ready(warnings: 0), report: report(.pass()), checkFailed: true)) == [.error, nil, nil, nil])
    }

    @Test("opening a folder makes no plan, so a clean check stays open instead of naming an install as the step to do")
    func opened() {
        func opened(_ report: DoctorReport) -> [CheckStatus?] {
            steps(ProjectProgress(readiness: .judge(report: report), report: report))
        }
        #expect(opened(report(.pass())) == [nil, nil, nil, nil])
        #expect(opened(report(.pass(), warning)) == [.warning, nil, nil, nil])
        #expect(opened(report(.unknown(reason: "r"))) == [.unknown, nil, nil, nil])
        #expect(opened(report(error, .unknown(reason: "r"))) == [.error, nil, nil, nil])
        #expect(opened(report()) == [nil, nil, nil, nil])
        #expect(opened(DoctorReport(checks: [CheckResult(id: "c", category: "t", title: "t", outcome: .pass())], toolFailures: ["spawn"])) == [.error, nil, nil, nil])
    }

    @Test("a plan passes only the steps it has nothing left for; optional alignment does not hold the run back")
    func planned() throws {
        #expect(steps(try planned([], report(.pass()))) == [.pass, .pass, .pass, nil])
        #expect(steps(try planned(["align"], report(.pass()))) == [.pass, .pass, .pass, nil])
        #expect(steps(try planned([], report(.pass(), warning))) == [.warning, .pass, .pass, nil])
        #expect(steps(try planned([], report(.unknown(reason: "r")))) == [.unknown, nil, nil, nil])
        #expect(steps(try planned(["install", "provider"], report(error))) == [.pass, nil, nil, nil])
        // Hand work can appear once the tools exist, so an install left keeps that step open too.
        #expect(steps(try planned(["install"], report(error))) == [.pass, nil, nil, nil])
        #expect(steps(try planned(["license", "align"], report(error))) == [.pass, .pass, nil, nil])
    }

    @Test("a missing choice and a plan that could not be made are not a finished check")
    func notPlanned() throws {
        #expect(steps(ProjectProgress(readiness: .needsSelection(["--scheme"]), report: report(.pass()))) == [nil, nil, nil, nil])
        let failed = try preparation("failed", planned: false, error: "boom")
        #expect(steps(ProjectProgress(readiness: .judge(failed), report: report(.pass()))) == [.error, nil, nil, nil])
    }

    @Test("an approved preparation that stopped keeps its step open or failed")
    func applied() throws {
        func applied(_ result: PreparationResult) -> [CheckStatus?] {
            steps(ProjectProgress(readiness: .judge(result), report: report(.pass()), applied: result))
        }
        #expect(applied(try preparation("failed", ["install"], error: "boom")) == [.pass, .error, nil, nil])
        #expect(applied(try preparation("partial", ["license"], completed: ["install"], error: "boom")) == [.pass, .error, nil, nil])
        // A device that was created but not recorded: its step is completed and nothing is planned, yet work is left.
        #expect(applied(try preparation("partial", ["install"], completed: ["install"], error: "boom")) == [.pass, .error, nil, nil])
        #expect(applied(try preparation("partial", ["license"], completed: ["install"])) == [.pass, .pass, nil, nil])
        #expect(applied(try preparation("partial", ["install", "license"])) == [.pass, nil, nil, nil])
        #expect(applied(try preparation("cancelled", ["install"])) == [.pass, nil, nil, nil])
        #expect(applied(try preparation("cancelled", ["install"], completed: ["install"])) == [.pass, .pass, nil, nil])
        // Cancelled is not failed, even when the tool left a message.
        #expect(applied(try preparation("cancelled", ["install"], error: "signal")) == [.pass, nil, nil, nil])
        // Repository trust is the person's to give, even when the plan lists no manual step.
        #expect(applied(try preparation("waiting-manual", ["align"], input: ["--trust-repository"])) == [.pass, .pass, nil, nil])
        // A succeeded one is judged by the plan made after it.
        let after = try preparation("needs-approval", ["license"])
        #expect(steps(ProjectProgress(readiness: .judge(after), report: report(.pass()),
                                      applied: try preparation("succeeded", ["install"]))) == [.pass, .pass, nil, nil])
    }

    @Test("a finding that a plan carries is not shown as a clean check")
    func left() throws {
        func left(_ kinds: [String], _ report: DoctorReport) throws -> CheckStatus? { try planned(kinds, report).left }
        for kinds in [["install"], ["license"]] {
            #expect(try left(kinds, report(error, warning)) == .error)
            #expect(try left(kinds, report(.pass(), warning)) == .warning)
            #expect(try left(kinds, report(.unknown(reason: "r"))) == .unknown)
            #expect(try left(kinds, report(.pass())) == nil)
        }
        // Without such a plan the step has the finding itself.
        #expect(try left([], report(warning)) == nil)
        let partial = try preparation("partial", ["license"], completed: ["install"])
        #expect(ProjectProgress(readiness: .judge(partial), report: report(error), applied: partial).left == .error)
    }

    @Test("a run older than the last check only tells that the app started")
    func olderRun() {
        func run(_ workflow: WorkflowResult) -> CheckStatus? {
            ProjectProgress(readiness: .needsChange(steps: 1), report: report(.pass()), workflow: workflow, runIsLatest: false).run
        }
        #expect(run(up("failed")) == nil)
        #expect(run(up("succeeded", report(warning))) == nil)
        #expect(run(up("succeeded", report(.pass()))) == .pass)
    }

    @Test("only a plain up success passes the run")
    func run() {
        func run(_ workflow: WorkflowResult) -> CheckStatus? {
            ProjectProgress(readiness: .ready(warnings: 0), report: report(.pass()), workflow: workflow).run
        }
        #expect(run(up("succeeded", report(.pass()))) == .pass)
        #expect(run(up("succeeded", report(warning, .unknown(reason: "r")))) == .warning)
        #expect(run(up("succeeded", report(.unknown(reason: "r")))) == .unknown)
        #expect(run(up("failed", failure: .domain(DomainError(summary: "boom", remediation: Remediation(summary: "x"))))) == .error)
        #expect(run(up("cancelled")) == nil)
        #expect(run(up("needs-selection")) == nil)
        #expect(run(up("succeeded", kind: .build)) == nil)
        #expect(run(up("succeeded", kind: .down)) == nil)
    }

    @Test("a run that stopped after its own check proves the check and nothing after it; a cancelled one has no result")
    func stoppedRun() throws {
        func after(_ state: String, _ completed: [String], kind: WorkflowKind = .up, readiness: ProjectReadiness? = nil,
                   _ found: DoctorReport? = nil, latest: Bool = true) -> ProjectProgress {
            var operation = WorkflowOperation(id: "op", kind: kind, state: state)
            operation.completed = completed
            let failure: UpFailure? = state == "failed" ? .domain(DomainError(summary: "boom", remediation: Remediation(summary: "x"))) : nil
            let result = WorkflowResult(operation: operation, up: UpReport(stages: [], failure: failure), down: nil, devicesLoaded: false)
            let found = found ?? report(.pass())
            return ProjectProgress(readiness: readiness ?? .judge(report: found), report: found, workflow: result, runIsLatest: latest)
        }
        #expect(steps(after("cancelled", ["validate", "dependencies"])) == [.pass, nil, nil, nil])
        #expect(steps(after("failed", ["validate", "dependencies"])) == [.pass, nil, nil, .error])
        #expect(after("cancelled", []).stand == .run && after("failed", ["validate"]).stand == nil)
        // It stopped before or in its check, or a newer check started since.
        #expect(steps(after("cancelled", [])) == [nil, nil, nil, nil])
        #expect(steps(after("failed", [])) == [nil, nil, nil, .error])
        #expect(steps(after("cancelled", ["validate"], latest: false)) == [nil, nil, nil, nil])
        #expect(after("cancelled", ["validate"], latest: false).stand == nil)
        #expect(after("cancelled", ["validate"], kind: .build).stand == nil)
        // What the check found stays, and a plan that lists work keeps it open.
        #expect(steps(after("cancelled", ["validate"], report(warning))) == [.warning, nil, nil, nil])
        #expect(steps(after("cancelled", ["validate"], readiness: .manual(steps: 1))) == [.pass, .pass, nil, nil])
    }

    @Test("a clean start proves the steps before it, unless a plan or a check has findings")
    func cleanStart() throws {
        func after(_ workflow: WorkflowResult, _ readiness: ProjectReadiness?, _ report: DoctorReport, applied: PreparationResult? = nil) -> [CheckStatus?] {
            steps(ProjectProgress(readiness: readiness, report: report, applied: applied, workflow: workflow))
        }
        let clean = report(.pass()), started = up("succeeded", report(.pass()))
        #expect(after(started, .judge(report: clean), clean) == [.pass, .pass, .pass, .pass])
        // Anything but a plain success of `up` proves nothing.
        for other in [up("succeeded", report(warning)), up("succeeded", report(.unknown(reason: "r"))), up("failed"), up("cancelled"), up("succeeded", kind: .build)] {
            #expect(after(other, .judge(report: clean), clean).prefix(3) == [nil, nil, nil])
        }
        for (found, status) in [(warning, CheckStatus.warning), (.unknown(reason: "r"), .unknown), (error, .error)] {
            #expect(after(started, .judge(report: report(found)), report(found)) == [status, nil, nil, .pass])
        }
        let install = try preparation("needs-approval", ["install"]), manual = try preparation("needs-approval", ["license"])
        #expect(after(started, .judge(install, report: clean), clean) == [.pass, nil, nil, .pass])
        #expect(after(started, .judge(manual, report: clean), clean) == [.pass, .pass, nil, .pass])
        let failed = try preparation("failed", ["install"], error: "boom")
        #expect(after(started, .judge(failed), clean, applied: failed) == [.pass, .error, nil, .pass])
        // A check that is running or was cancelled leaves nothing to build on.
        #expect(after(started, nil, clean) == [nil, nil, nil, .pass])
    }

    @Test("the step to do now is the one the main action does: the device first, then the run")
    func stand() {
        func progress(_ readiness: ProjectReadiness?, _ report: DoctorReport, _ device: RunDevice, applied: PreparationResult? = nil,
                      run: WorkflowResult? = nil, latest: Bool = true) -> ProjectProgress {
            let action = ProjectMainAction(readiness: readiness, applied: applied, approvable: true, device: device)
            return ProjectProgress(readiness: readiness, report: report, applied: applied, workflow: run, runIsLatest: latest, chosen: device, action: action)
        }
        let clean = report(.pass()), warned = report(warning)
        // Opening a clean project: the check is done, and no install is named as the step to do.
        let opened = progress(.unchecked, clean, .open)
        #expect(steps(opened) == [.pass, nil, nil, nil])
        #expect(opened.device == nil && opened.stand == .device)
        #expect(progress(.unchecked, clean, .chosen).stand == .run)
        #expect(progress(.unchecked, clean, .chosen).device == .pass)
        // A warning or an unknown holds back neither the choice nor the run, and keeps its mark.
        for (readiness, found) in [(ProjectReadiness.ready(warnings: 1), warned), (.unchecked, warned), (.needsAttention(errors: 0, unknown: 1), report(.unknown(reason: "r")))] {
            #expect(progress(readiness, found, .open).stand == .device)
            #expect(progress(readiness, found, .chosen).stand == .run)
            #expect(progress(readiness, found, .open).check != .pass)
        }
        // A list without devices says so on its step.
        #expect(progress(.ready(warnings: 0), clean, .absent).device == .warning)
        #expect(progress(.ready(warnings: 0), clean, .unread).device == .unknown)
        // Whatever comes first stays the step to do.
        for readiness in [nil, .needsChange(steps: 1), .alignment(steps: 1), .manual(steps: 1), .needsSelection(["--scheme"]), .needsAttention(errors: 1, unknown: 0), .failed("x")] as [ProjectReadiness?] {
            #expect(progress(readiness, warned, .open).stand == nil)
        }
        let broken = DoctorReport(checks: [CheckResult(id: "c", category: "t", title: "t", outcome: .pass())], toolFailures: ["spawn"])
        #expect(progress(.unchecked, broken, .open).stand == nil)
        // The latest run had a device, so a device that is gone since does not take the run's place. After a new check it does.
        for run in [up("failed", failure: .domain(DomainError(summary: "boom", remediation: Remediation(summary: "x")))), up("cancelled")] {
            #expect(progress(.ready(warnings: 0), clean, .open, run: run).device == .pass)
            #expect(progress(.ready(warnings: 0), clean, .open, run: run).stand == .run)
            #expect(progress(.ready(warnings: 0), clean, .open, run: run, latest: false).stand == .device)
        }
    }

    @Test("the step of the work that runs now is the one to stand at, without a result, and what the steps before it found stays")
    func working() throws {
        let found = report(.unknown(reason: "r"))
        func progress(_ kinds: [String], _ activity: ProjectHeadline.Activity?, run: WorkflowResult? = nil) throws -> ProjectProgress {
            let readiness = ProjectReadiness.judge(try preparation("needs-approval", kinds), report: found)
            return ProjectProgress(readiness: readiness, report: found, workflow: run, action: ProjectMainAction(readiness: readiness, applied: nil, approvable: true),
                                   activity: activity)
        }
        // Manual work is left, which does not hold the run back: the window stands at the run, not at that step.
        #expect(try progress(["license"], nil).stand == nil)
        let running = try progress(["license"], .workflow(.up))
        #expect(running.stand == .run && running.left == .unknown)
        #expect(steps(running) == [.pass, .pass, nil, nil])
        // The run has its result before the window is done with it, and until then it is not shown.
        for run in [up("succeeded", report(.pass())), up("failed")] {
            #expect(try progress(["license"], .workflow(.up), run: run).run == nil)
        }
        let preparing = try progress(["install", "license"], .preparing)
        #expect(preparing.stand == .install && preparing.left == .unknown)
        #expect(steps(preparing) == [.pass, nil, nil, nil])
        // A plan that only aligns has no install left, and the step is still not done while it is applied.
        let aligning = ProjectProgress(readiness: .ready(warnings: 1), report: report(warning), activity: .preparing)
        #expect(aligning.stand == .install && steps(aligning) == [.warning, nil, .pass, nil])
        #expect(ProjectProgress(readiness: nil, report: found, activity: .checking).stand == .check)
        for other in [ProjectHeadline.Activity.prebuild, .workflow(.build), .workflow(.down)] {
            #expect(try progress(["license"], other) == progress(["license"], nil))
        }
    }

    @Test("a stop that failed leaves the steps as they were: only the headline and the button name it")
    func failedStop() {
        let clean = report(.pass())
        let item = TeardownItem.failed("metro", DomainError(summary: "still on 8081", remediation: Remediation(summary: "x")))
        let stop = WorkflowResult(operation: WorkflowOperation(id: "op", kind: .down, state: "failed"), up: nil,
                                  down: TeardownReport(items: [item]), devicesLoaded: false)
        func progress(_ readiness: ProjectReadiness, _ device: RunDevice, stopped: Bool) -> ProjectProgress {
            let action = ProjectMainAction(readiness: readiness, applied: nil, approvable: true, device: device, latestRun: stopped ? stop : nil)
            return ProjectProgress(readiness: readiness, report: clean, workflow: stopped ? stop : nil, chosen: device, action: action)
        }
        #expect(progress(.unchecked, .chosen, stopped: true).check == .pass)
        #expect(progress(.unchecked, .chosen, stopped: true).device == .pass)
        for readiness in [.unchecked, .ready(warnings: 0), .alignment(steps: 1), .manual(steps: 1)] as [ProjectReadiness] {
            for device in [RunDevice.chosen, .open, .absent] {
                #expect(progress(readiness, device, stopped: true) == progress(readiness, device, stopped: false))
            }
        }
    }
}
