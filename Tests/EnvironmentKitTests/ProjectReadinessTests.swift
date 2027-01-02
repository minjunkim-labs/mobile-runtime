import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("one readiness judgement for the project window and the CLI plan")
struct ProjectReadinessTests {
    private func step(_ id: String, _ kind: String) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: id, observed: nil, required: nil,
                        source: CheckSource(tier: 1, origin: "test"), command: nil, remediation: nil)
    }

    private func result(state: String, steps: [PreparationStep] = [], input: [String] = [],
                        planned: Bool = true, error: String? = nil, files: [String: String] = [:]) throws -> PreparationResult {
        let plan = planned ? PreparationPlan(id: "plan", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "native-ios", platforms: [], steps: steps, files: files, installed: [:]) : nil
        var operation = PreparationOperation(id: "op")
        operation.state = state
        operation.requiredInput = input
        operation.error = error
        return PreparationResult(plan: plan, selection: nil, operation: operation, exitCode: 0)
    }

    private func report(_ outcomes: CheckOutcome...) -> DoctorReport {
        DoctorReport(checks: outcomes.enumerated().map {
            CheckResult(id: "c\($0.offset)", category: "t", title: "t", outcome: $0.element)
        })
    }

    @Test("a plan with no step is ready, and warnings stay visible")
    func ready() throws {
        let empty = try result(state: "needs-approval")
        #expect(ProjectReadiness.judge(empty, report: report(.pass())) == .ready(warnings: 0))
        let warned = report(.pass(), .warning(remediation: Remediation(summary: "x")))
        #expect(ProjectReadiness.judge(empty, report: warned) == .ready(warnings: 1))
        #expect(ProjectHeadline(readiness: .ready(warnings: 1)).spoken != ProjectHeadline(readiness: .ready(warnings: 0)).spoken)
    }

    @Test("an empty plan is not ready while the environment check has errors or unknowns")
    func attention() throws {
        let empty = try result(state: "needs-approval")
        let doctor = report(.error(remediation: Remediation(summary: "x")), .unknown(reason: "r"), .pass())
        #expect(ProjectReadiness.judge(empty, report: doctor) == .needsAttention(errors: 1, unknown: 1))
    }

    @Test("an unknown check is shown, but 실행 stays as available as `up`, which steps over unknown (ADR-0004)")
    func unknownDoesNotBlockRun() throws {
        let doctor = report(.unknown(reason: "r"))
        let planned = ProjectReadiness.judge(try result(state: "needs-approval"), report: doctor)
        #expect(planned == .needsAttention(errors: 0, unknown: 1))
        #expect(planned.allowsRun)
        let opened = ProjectReadiness.judge(report: doctor)
        #expect(opened == .needsAttention(errors: 0, unknown: 1))
        #expect(opened.allowsRun)
    }

    @Test("a prepared RN project with only align steps can run and its plan stays approvable")
    func alignOnly() throws {
        let align = try result(state: "needs-approval", steps: [step("dependencies.node", "align"), step("dependencies.pods", "align")])
        let state = ProjectReadiness.judge(align, report: report(.pass()))
        #expect(state == .ready(warnings: 0))
        #expect(state.allowsRun)
        #expect(ProjectReadiness.approvalSteps(align) == 2)
        #expect(ProjectReadiness.alignSteps(align) == 2)
    }

    @Test("warnings alone are no manual work: an alignment beside them leads until it is settled, and the run stays allowed")
    func warningsOnly() throws {
        let warned = DoctorReport(checks: ["host.storage", "android.avd"].map {
            CheckResult(id: $0, category: "t", title: "t", outcome: .warning(remediation: Remediation(summary: "x")))
        })
        let named = [step("android.host.storage", "provider"), step("android.android.avd", "provider")]
        let plan = try result(state: "needs-approval", steps: named + [step("dependencies.node", "align"), step("dependencies.pods", "align")])
        let state = ProjectReadiness.judge(plan, report: warned)
        #expect(state == .alignment(steps: 2))
        #expect(state.allowsRun)
        // Headline, step and filled button name the approval, and the warnings stay counted.
        let headline = ProjectHeadline(readiness: state, report: warned)
        #expect(headline.title == "의존성 정렬 권장")
        #expect(headline.detail == "계획을 확인하고 승인하세요. 환경 확인: 주의 2개")
        #expect(headline.tone == .warning)
        #expect(ProjectMainAction(readiness: state, applied: nil, approvable: true) == .approve)
        #expect(ProjectMainAction(readiness: state, applied: nil, approvable: false) == .run)
        let progress = ProjectProgress(readiness: state, report: warned)
        #expect(progress.check == .pass && progress.install == nil && progress.left == .warning)
        #expect(warned.openChecks(plan: plan.plan, run: nil).count == 2)
        // The plan lists `align` every time, so once settled the warnings are all that is left.
        #expect(ProjectReadiness.judge(plan, report: warned, aligned: try #require(plan.plan).dependencyInput) == .ready(warnings: 2))
        #expect(ProjectReadiness.judge(try result(state: "needs-approval", steps: named), report: warned) == .ready(warnings: 2))
        // Work that no warning names is still manual work.
        let license = try result(state: "needs-approval", steps: named + [step("xcode", "license"), step("dependencies.node", "align")])
        #expect(ProjectReadiness.judge(license, report: warned) == .manual(steps: 1))
        // The approved alignment ends partly done because of the warnings only.
        func done(_ remaining: [String], error: String? = nil) throws -> Bool {
            var operation = PreparationOperation(id: "op")
            operation.state = "partial"; operation.remaining = remaining; operation.error = error
            return ProjectReadiness.leavesOnlyWarnings(PreparationResult(plan: nil, selection: nil, operation: operation, exitCode: 1), report: warned)
        }
        #expect(try done(named.map(\.id)))
        #expect(try !done(named.map(\.id) + ["xcode"]))
        #expect(try !done(named.map(\.id), error: "boom"))
        #expect(try !done([]))
    }

    @Test("the window checks again by itself after warnings, for the run, and for a license that came up, but not after an error")
    func goesOn() throws {
        func outcome(_ state: String, _ manual: [PreparationStep], error: String? = nil) throws -> AppliedPreparation {
            var made = try result(state: state, steps: manual)
            made.operation.manual = manual; made.operation.remaining = manual.map(\.id); made.operation.error = error
            return AppliedPreparation(made, report: nil)
        }
        let license = step("android.sdk.package.emulator", "license"), xcode = step("ios.xcode.ready", "provider")
        #expect(try outcome("partial", [license]).goesOnToCheck(thenRun: false))
        #expect(try !outcome("partial", [license], error: "boom").goesOnToCheck(thenRun: true))
        #expect(try !outcome("partial", [xcode]).goesOnToCheck(thenRun: false))
        #expect(try outcome("partial", [xcode]).goesOnToCheck(thenRun: true))
        #expect(try outcome("needs-approval", [license]).isReplanned)
        #expect(try !outcome("partial", [license]).isReplanned)
    }

    @Test("after the check that follows a part done, its plan leads, so a license that is left can be read and accepted")
    func recheckedPart() throws {
        let license = step("android.sdk.package.emulator", "license"), java = step("tools.java", "install")
        var partial = try result(state: "partial", steps: [java, license])
        partial.operation.completed = [java.id]; partial.operation.remaining = [license.id]; partial.operation.manual = [license]
        let stopped = AppliedPreparation(partial, report: nil), rechecked = AppliedPreparation(partial, report: nil, isRechecked: true)
        #expect(stopped.goesOnToCheck(thenRun: false) && stopped.stopped?.outdatesPlan == true && !stopped.leavesRestToCheck)
        #expect(rechecked.stopped == nil && !rechecked.isDone && rechecked.summary == nil && rechecked.leavesRestToCheck)
        #expect(rechecked.result.operation.completed == [java.id])
        // Dependencies that it aligned are not offered again only because a license is left.
        #expect(rechecked.settledInput == nil)
        let align = step("dependencies.node", "align")
        var aligned = try result(state: "partial", steps: [align, license])
        aligned.operation.completed = [align.id]; aligned.operation.remaining = [license.id]; aligned.operation.manual = [license]
        #expect(AppliedPreparation(aligned, report: nil).settledInput == aligned.plan?.dependencyInput)
        let plan = try result(state: "needs-approval", steps: [license])
        let next = ProjectReadiness.judge(rechecked.stopped ?? plan, report: nil)
        #expect(next == .manual(steps: 1))
        #expect(ProjectMainAction(readiness: next, applied: rechecked.stopped, approvable: false, consentWaits: true) == .consent)
    }

    @Test("a preparation that leaves only warnings keeps its result and hands the window to the next check")
    func appliedWithWarnings() throws {
        let warned = DoctorReport(checks: [CheckResult(id: "host.storage", category: "t", title: "t", outcome: .warning(remediation: Remediation(summary: "x")))])
        let storage = step("ios.host.storage", "provider"), align = step("dependencies.node", "align")
        var partial = try result(state: "partial", steps: [storage, align])
        partial.operation.completed = [align.id]; partial.operation.remaining = [storage.id]; partial.operation.manual = [storage]
        partial.operation.log = "/log"
        let done = AppliedPreparation(partial, report: warned)
        // The result stays readable, still as partly done and not as manual work.
        #expect(done.isDone && done.stopped == nil && done.summary == nil)
        #expect(done.result.operation.state == "partial" && done.result.operation.completed == [align.id] && done.result.operation.log == "/log")
        // The next plan leads: neither the title, the step nor the button stays on the stopped preparation.
        let plan = try result(state: "needs-approval", steps: [storage, align])
        let next = ProjectReadiness.judge(done.stopped ?? plan, report: warned, aligned: partial.plan?.dependencyInput)
        #expect(next == .ready(warnings: 1))
        #expect(ProjectHeadline(readiness: next, applied: done.stopped).source == .readiness)
        #expect(ProjectProgress(readiness: next, report: warned, applied: done.stopped).install == .pass)
        #expect(ProjectMainAction(readiness: next, applied: done.stopped, approvable: false) == .run)
        // A check after it that failed or was cancelled leaves nothing to approve.
        #expect(ProjectMainAction(readiness: next, applied: done.stopped, approvable: true, needsCheck: true) == .recheck)
        // Judged with the check it started from; without one, or with other work left, it is a stopped preparation.
        let stopped = AppliedPreparation(partial, report: nil)
        // Checked again since: what it did stays readable, and the new check alone says what is left.
        let rechecked = AppliedPreparation(partial, report: nil, isRechecked: true)
        #expect(rechecked.stopped == nil && !rechecked.isDone && rechecked.summary == nil && rechecked.leavesRestToCheck)
        #expect(!stopped.leavesRestToCheck)
        #expect(!stopped.isDone && stopped.stopped?.outdatesPlan == true && stopped.summary?.kind == .manual)
        #expect(AppliedPreparation(try result(state: "succeeded"), report: nil).isDone)
    }

    @Test("a preparation that succeeded leaves what comes next to the build or run that ended after it")
    func followedByRun() throws {
        func run(_ kind: WorkflowKind, _ state: String) -> WorkflowResult {
            WorkflowResult(operation: WorkflowOperation(id: "op", kind: kind, state: state), up: nil, down: nil, devicesLoaded: false)
        }
        let done = AppliedPreparation(try result(state: "succeeded"), report: nil)
        // Until then its own line says that neither the build nor the launch was checked (#549).
        #expect(!done.leavesRestToCheck)
        for ended in [run(.up, "succeeded"), run(.up, "failed"), run(.build, "succeeded")] {
            #expect(done.followed(by: ended).leavesRestToCheck, "\(ended.operation.kind) \(ended.operation.state)")
            // Stopping the app afterwards does not make it unchecked again.
            #expect(done.followed(by: ended).followed(by: run(.down, "succeeded")).leavesRestToCheck)
        }
        // A stop builds nothing, and a run that waits for a choice did not start.
        #expect(!done.followed(by: run(.down, "succeeded")).leavesRestToCheck)
        #expect(!done.followed(by: run(.up, "needs-selection")).leavesRestToCheck)
        // What a preparation left is still to do after a run, and it stays the stopped preparation.
        var partial = try result(state: "partial", steps: [step("tools.node", "install")])
        partial.operation.remaining = ["tools.node"]
        let left = AppliedPreparation(partial, report: nil).followed(by: run(.up, "failed"))
        #expect(!left.leavesRestToCheck && left.stopped != nil)
    }

    @Test("a settled alignment stays settled for the same dependency input only")
    func alignedInput() throws {
        let warned = report(.warning(remediation: Remediation(summary: "x")))
        func plan(_ files: [String: String]) throws -> PreparationResult {
            try result(state: "needs-approval", steps: [step("dependencies.node", "align")], files: files)
        }
        let settled = try #require(try plan(["/app/yarn.lock": "1", "/app/ios/Podfile.lock": "1", "/app/mobile.yml": "1"]).plan).dependencyInput
        func judge(_ files: [String: String]) throws -> ProjectReadiness { ProjectReadiness.judge(try plan(files), report: warned, aligned: settled) }
        // A file that no dependency is made from does not matter.
        #expect(try judge(["/app/yarn.lock": "1", "/app/ios/Podfile.lock": "1", "/app/mobile.yml": "2"]) == .ready(warnings: 1))
        #expect(try judge(["/app/yarn.lock": "2", "/app/ios/Podfile.lock": "1"]) == .alignment(steps: 1))
        #expect(try judge(["/app/yarn.lock": "1"]) == .alignment(steps: 1))
        #expect(try judge(["/app/yarn.lock": "1", "/app/ios/Podfile.lock": "1", "/app/ios/Gemfile.lock": "1"]) == .alignment(steps: 1))
    }

    @Test("every lockfile a package manager here writes is part of the dependency input",
          arguments: ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "Podfile.lock", "Gemfile.lock", "pubspec.lock"])
    func lockfileNames(name: String) {
        #expect(DependencyInput(files: ["/app/\(name)": "1"]) != DependencyInput(files: ["/app/\(name)": "2"]))
    }

    @Test("a lockfile the run created is settled; an edit during or after the run is not")
    func settledRun() {
        let before = DependencyInput(files: ["/app/yarn.lock": "1", "/app/ios/Podfile": "1"])
        let left = DependencyInput(files: ["/app/yarn.lock": "1", "/app/ios/Podfile": "1", "/app/ios/Podfile.lock": "1"])
        #expect(before.settled(leaving: left) == left)
        // Edited after the run: the next plan differs from what the run left.
        #expect(before.settled(leaving: left) != DependencyInput(files: ["/app/yarn.lock": "2", "/app/ios/Podfile": "1", "/app/ios/Podfile.lock": "1"]))
        // Edited or removed during the run.
        #expect(before.settled(leaving: DependencyInput(files: ["/app/yarn.lock": "2", "/app/ios/Podfile": "1"])) == before)
        #expect(before.settled(leaving: DependencyInput(files: ["/app/yarn.lock": "1"])) == before)
        #expect(before.settled(leaving: nil) == before)
    }

    @Test("a host-tool install blocks run and is approvable")
    func install() throws {
        let change = try result(state: "needs-approval", steps: [step("a", "install"), step("b", "provider"), step("c", "align")])
        let state = ProjectReadiness.judge(change)
        #expect(state == .needsChange(steps: 1))
        #expect(!state.allowsRun)
        #expect(ProjectReadiness.approvalSteps(change) == 3)
    }

    @Test("align steps with a check error show the error, keep the approval path, and leave the refusal to up")
    func alignWithError() throws {
        let align = try result(state: "needs-approval", steps: [step("dependencies.flutter", "align")])
        let state = ProjectReadiness.judge(align, report: report(.error(remediation: Remediation(summary: "x"))))
        #expect(state == .needsAttention(errors: 1, unknown: 0))
        #expect(state.allowsRun)
        #expect(ProjectReadiness.approvalSteps(align) == 1)
    }

    @Test("manual steps are listed and approvable; a wait for repository trust is not ready")
    func manualAndTrust() throws {
        let manual = try result(state: "needs-approval", steps: [step("b", "provider"), step("c", "align")])
        #expect(ProjectReadiness.judge(manual) == .manual(steps: 1))
        #expect(ProjectReadiness.approvalSteps(manual) == 2)
        let trust = try result(state: "waiting-manual", steps: [step("a", "align")], input: ["--trust-repository"])
        #expect(ProjectReadiness.judge(trust, report: report(.pass())) == .needsSelection(["--trust-repository"]))
        #expect(ProjectReadiness.approvalSteps(try result(state: "succeeded", steps: [step("a", "align")])) == 0)
        #expect(ProjectReadiness.approvalSteps(nil) == 0)
    }

    @Test("without a check report an empty plan is unknown, not ready")
    func noReport() throws {
        #expect(ProjectReadiness.judge(try result(state: "needs-approval")) == .unchecked)
        #expect(ProjectReadiness.judge(report: report(.pass())) == .unchecked)
        #expect(ProjectReadiness.judge(report: report(.pass()), requiredInput: ["--app"]) == .needsSelection(["--app"]))
        #expect(ProjectReadiness.judge(report: report(.error(remediation: Remediation(summary: "x")))) == .needsAttention(errors: 1, unknown: 0))
    }

    @Test("missing input, failure and success keep their own meaning")
    func other() throws {
        #expect(ProjectReadiness.judge(try result(state: "needs-selection", input: ["--app"], planned: false)) == .needsSelection(["--app"]))
        #expect(ProjectReadiness.judge(try result(state: "failed", planned: false, error: "boom")) == .failed("boom"))
        #expect(ProjectReadiness.judge(try result(state: "cancelled", steps: [step("a", "install")])) == .failed("취소됨"))
        let empty = try result(state: "needs-approval")
        #expect(ProjectReadiness.judge(empty, requiredInput: ["--platform"], report: report(.pass())) == .needsSelection(["--platform"]))
        let change = try result(state: "needs-approval", steps: [step("a", "install")])
        #expect(ProjectReadiness.judge(change, requiredInput: ["--platform"]) == .needsChange(steps: 1))
        #expect(ProjectReadiness.judge(try result(state: "succeeded", steps: [step("a", "install")])) == .ready(warnings: 0))
    }

    @Test("every state has its own plain Korean sentence")
    func text() {
        let all: [ProjectReadiness?] = [nil, .ready(warnings: 0), .needsChange(steps: 2), .alignment(steps: 1), .manual(steps: 1),
            .needsSelection(["--scheme"]), .needsAttention(errors: 1, unknown: 0), .unchecked, .failed("x")]
        #expect(Set(all.map { ProjectHeadline(readiness: $0).spoken }).count == all.count)
        #expect(ProjectHeadline(readiness: .needsSelection(["--scheme"])).spoken == "Scheme 선택 필요.")
    }
}
