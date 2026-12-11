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

    @Test("only host-tool installs need approval; locked-dependency alignment is a routine run step")
    func changeOrManual() throws {
        let change = try result(state: "needs-approval", steps: [step("a", "install"), step("b", "provider"), step("c", "align")])
        #expect(ProjectReadiness.judge(change) == .needsChange(steps: 1))
        // A prepared RN project always plans align steps; they stay ready before and after approval.
        let align = try result(state: "needs-approval", steps: [step("dependencies.node", "align"), step("dependencies.pods", "align")])
        #expect(ProjectReadiness.judge(align, report: report(.pass())) == .ready(warnings: 0))
        let trust = try result(state: "waiting-manual", steps: [step("a", "align")], input: ["--trust-repository"])
        #expect(ProjectReadiness.judge(trust, report: report(.pass())) == .ready(warnings: 0))
        let manual = try result(state: "needs-approval", steps: [step("b", "provider"), step("c", "align")])
        #expect(ProjectReadiness.judge(manual) == .manual(steps: 1))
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
