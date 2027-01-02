@testable import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("an app that runs is one line, and what started it is folded")
struct RunSummaryTests {
    private func result(_ state: String = "succeeded", kind: WorkflowKind = .up, metro: MetroProcess? = nil, buildLog: String? = nil,
                        found outcomes: CheckOutcome...) -> WorkflowResult {
        var context = UpContext()
        context.metro = metro
        context.buildLog = buildLog
        context.validation = DoctorReport(checks: outcomes.map { CheckResult(id: "c", category: "t", title: "t", outcome: $0) })
        return WorkflowResult(operation: WorkflowOperation(id: "op", kind: kind, state: state), up: UpReport(stages: [], context: context, failure: nil),
                              down: nil, devicesLoaded: false)
    }

    @Test("the line names the device and the server, and the logs are apart")
    func line() throws {
        let metro = MetroProcess(state: .spawned, pid: 1, logPath: "/tmp/metro.log", port: 8082)
        let run = try #require(RunSummary(result(metro: metro, buildLog: "/tmp/build.log"), device: "iPhone 17 · iOS 27.2"))
        #expect(run.line == "iPhone 17 · iOS 27.2 · Metro 8082")
        #expect(run.logs.map(\.label) == ["빌드 로그", "Metro 로그"] && run.logs.map(\.path) == ["/tmp/build.log", "/tmp/metro.log"])
        // A native app has no server, and a server that was there before has no log here.
        #expect(RunSummary(result(), device: "Pixel 10 · API 37")?.line == "Pixel 10 · API 37")
        let reused = try #require(RunSummary(result(metro: MetroProcess(state: .reused)), device: nil))
        #expect(reused.line == "Metro \(MetroVerdict.port)" && reused.logs.isEmpty)
        #expect(RunSummary(result(), device: nil)?.line == nil)
        for other in [result("failed"), result("cancelled"), result("needs-selection"), result(kind: .build), result(kind: .down)] {
            #expect(RunSummary(other, device: "x") == nil)
        }
        #expect(RunSummary(nil, device: "x") == nil)
    }

    @Test("the settings fold while a run goes on and once its app is up, and not while something there waits")
    func folds() {
        func folds(_ activity: ProjectHeadline.Activity? = nil, _ run: WorkflowResult? = nil, readiness: ProjectReadiness? = .unchecked, next: String? = nil) -> Bool {
            var targets = WorkflowOperation(id: "t", kind: .up, state: "ready")
            targets.nextAction = next
            return ProjectHeadline.foldsSettings(activity: activity, latestRun: run, readiness: readiness, targets: targets)
        }
        #expect(folds(.workflow(.up)) && folds(nil, result()))
        #expect(folds(nil, result(found: .warning(remediation: Remediation(summary: "x")))))
        for activity in [ProjectHeadline.Activity.checking, .preparing, .prebuild, .workflow(.build), .workflow(.down)] { #expect(!folds(activity, result())) }
        #expect(!folds() && !folds(nil, result("failed")) && !folds(nil, result(kind: .down)))
        #expect(!folds(nil, result(), readiness: .needsSelection(["--scheme"])))
        #expect(!folds(nil, result(), next: "simctl exited with 1") && !folds(.workflow(.up), next: "x"))
    }
}
