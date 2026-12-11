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
                        planned: Bool = true, error: String? = nil) throws -> PreparationResult {
        let plan = planned ? PreparationPlan(id: "plan", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "native-ios", platforms: [], steps: steps, files: [:], installed: [:]) : nil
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
        #expect(GUIText.readiness(.ready(warnings: 1)) != GUIText.readiness(.ready(warnings: 0)))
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
        let all: [ProjectReadiness?] = [nil, .ready(warnings: 0), .needsChange(steps: 2), .manual(steps: 1),
            .needsSelection(["--scheme"]), .needsAttention(errors: 1, unknown: 0), .unchecked, .failed("x")]
        #expect(Set(all.map(GUIText.readiness)).count == all.count)
        #expect(GUIText.readiness(.needsSelection(["--scheme"])) == "Scheme 선택이 필요합니다.")
    }
}
