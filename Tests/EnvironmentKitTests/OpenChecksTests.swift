import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("the check rows under the project window's headline say nothing twice")
struct OpenChecksTests {
    private func check(_ id: String, _ outcome: CheckOutcome) -> CheckResult {
        CheckResult(id: id, category: "t", title: "t", outcome: outcome)
    }

    private func plan(_ steps: (id: String, kind: String)...) throws -> PreparationPlan {
        PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".",
                        projectKind: "react-native", platforms: [],
                        steps: steps.map {
                            PreparationStep(id: $0.id, platform: nil, kind: $0.kind, target: "/t", observed: nil, required: nil,
                                            source: CheckSource(tier: 1, origin: "t"), command: nil, remediation: nil)
                        }, files: [:], installed: [:])
    }

    private func missing(_ tool: String) -> CheckOutcome {
        .error(observed: "\(tool) is not on PATH", remediation: Remediation(summary: "Install it, then re-run mobile doctor."))
    }

    @Test("a tool that the plan on screen installs is not also a check row that asks to install it by hand")
    func installedByThePlan() throws {
        let report = DoctorReport(checks: [check("node.version", missing("node")), check("ruby.version", missing("ruby")), check("xcode.version", missing("xcodebuild"))])
        #expect(report.openChecks(plan: nil, run: nil).map(\.id) == ["node.version", "ruby.version", "xcode.version"])
        // The approval installs Node and Ruby (#548). Nothing in the plan settles the third check.
        #expect(report.openChecks(plan: try plan(("tools.00.mise", "install"), ("tools.node", "install"), ("tools.ruby", "install")), run: nil).map(\.id) == ["xcode.version"])
        #expect(report.openChecks(plan: try plan(("tools.node", "install")), run: nil).map(\.id) == ["ruby.version", "xcode.version"])
        // A step that installs nothing leaves the tool to the person, so the cause stays under the headline.
        #expect(report.openChecks(plan: try plan(("tools.node", "provider"), ("tools.ruby", "reuse")), run: nil).count == 3)
        // The plan does not say that the Node that is there refused or is too old, so that cause stays.
        for observed in ["`node --version` did not report a version — asdf rejected the shim", "Node 18.0.0"] {
            let broken = DoctorReport(checks: [check("node.version", .error(observed: observed, remediation: Remediation(summary: "x")))])
            #expect(broken.openChecks(plan: try plan(("tools.node", "install")), run: nil).map(\.id) == ["node.version"], "\(observed)")
        }
        // The headline counts a warning, and the install may not be what it asks for.
        let pinned = DoctorReport(checks: [check("node.version", .warning(remediation: Remediation(summary: "x")))])
        #expect(pinned.openChecks(plan: try plan(("tools.node", "install")), run: nil).map(\.id) == ["node.version"])
    }

    @Test("the permission's own group keeps its heading whenever the headline says something else")
    func permissionHeadline() {
        #expect(ProjectHeadline(readiness: .needsPermission).asksPermission)
        // A mistyped port leads, and the line under it still names the permission.
        #expect(ProjectHeadline(readiness: .needsPermission, portInvalid: true).asksPermission)
        // A project can be stopped while its folder is not allowed.
        #expect(!ProjectHeadline(activity: .workflow(.down), readiness: .needsPermission).asksPermission)
        #expect(!ProjectHeadline(readiness: .ready(warnings: 0)).asksPermission)
    }

    @Test("checks that only wait for the folder's permission are not listed under the headline that asks for it")
    func waitingForPermission() {
        let withheld = CheckOutcome.unknown(reason: WithheldCommand().description)
        func waits(for id: String) -> CheckOutcome { .unknown(reason: "depends on `\(id)`, which did not pass") }
        let report = DoctorReport(checks: [
            check("project.detected", .pass()), check("project.execution-environment", withheld),
            check("node.version", waits(for: "project.execution-environment")), check("package-manager.version", waits(for: "node.version")),
            check("android.project", withheld), check("xcode.version", missing("xcodebuild")),
            check("simulator.runtime", waits(for: "xcode.version")), check("host.storage", .unknown(reason: "free storage could not be measured for /tmp")),
        ])
        // Each of the four would repeat the headline (#550). What else the check found stays.
        #expect(report.openChecks(plan: nil, run: nil, asksPermission: true).map(\.id) == ["xcode.version", "simulator.runtime", "host.storage"])
        // Under any other headline they are the only place that says why nothing was checked.
        #expect(report.openChecks(plan: nil, run: nil).count == 8 - 1)
    }
}
