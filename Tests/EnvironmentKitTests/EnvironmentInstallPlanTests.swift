import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("one approval installs only the approved plan")
struct EnvironmentInstallPlanTests {
    private func step(_ id: String, _ kind: String, installation: InstallationMetadata? = nil) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: "/target/\(id)", observed: nil, required: nil,
                        source: CheckSource(tier: 1, origin: "test"), command: kind == "align" ? "npm ci" : nil,
                        remediation: Remediation(summary: "do \(id)"), installation: installation)
    }

    @Test("installs and alignments are the approval scope; human steps are listed apart, with repository trust when scripts run")
    func grouping() throws {
        let metadata = InstallationMetadata(package: "tools.node", revision: "22.23.2", destination: URL(fileURLWithPath: "/store/node/22.23.2"),
                                            resourceRoot: URL(fileURLWithPath: "/store"), requiredFile: "bin/node")
        let steps = [step("tools.node", "install", installation: metadata), step("dependencies.node", "align"),
                     step("xcode", "license"), step("host.workspace-access", "permission"),
                     step("project.execution-environment", "trust"), step("tools.java", "provider"), step("dependencies.gems", "migration")]
        let plan = EnvironmentInstallPlan(PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:]))
        #expect(plan.approvalScope == ["tools.node", "dependencies.node"])
        #expect(plan.installs.map(\.destinations) == [["/store/node/22.23.2"]])
        #expect(plan.installs.map(\.version) == ["22.23.2"])
        #expect(plan.installs.map(GUIText.plannedVersion) == ["22.23.2"])
        #expect(GUIText.plannedVersion(.init(id: "android.sdk.package.platforms;android-36", package: "platforms;android-36", version: "2",
                                             destinations: [], note: nil)) == "리비전 2")
        #expect(plan.humanSteps.map(\.kind) == [.repositoryTrust, .license, .adminRights, .executionTrust, .manual, .manual])
        // The person sees where to act, e.g. the folder that needs write access.
        #expect(plan.humanSteps.first { $0.kind == .adminRights }?.target == "/target/host.workspace-access")
        #expect(Set(plan.humanSteps.map(\.id)).isDisjoint(with: plan.approvalScope))
        // Every kind the person must handle has its own guidance.
        #expect(Set(EnvironmentInstallPlan.HumanKind.allCases.map { GUIText.humanStep($0).title }).count == EnvironmentInstallPlan.HumanKind.allCases.count)

        // Both kinds are named and counted; nothing a person does is part of it.
        #expect(GUIText.approvalScope(plan) == "승인하면 도구 1개 설치 · 의존성 정렬 1단계만 합니다.")
        #expect(GUIText.installNote("Install it with care.") == "Install it with care.")

        let manualOnly = EnvironmentInstallPlan(PreparationPlan(id: "m", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "react-native", platforms: [], steps: [step("xcode", "license")], files: [:], installed: [:]))
        #expect(!manualOnly.isApprovable)
        #expect(!manualOnly.humanSteps.contains { $0.kind == .repositoryTrust })
    }

    @Test("the same project plans the same plan-id and steps, without downloading anything")
    func samePlan() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let first = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let second = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let plan = try #require(first.plan)
        #expect(plan.id == second.plan?.id)
        #expect(EnvironmentInstallPlan(plan) == EnvironmentInstallPlan(try #require(second.plan)))
        #expect(EnvironmentInstallPlan(plan).approvalScope.contains("tools.node"))
        // What the approval says about each install is known in Korean, so a reworded Core sentence shows here.
        let notes = EnvironmentInstallPlan(plan).installs.compactMap(\.note)
        #expect(!notes.isEmpty && notes.allSatisfy { GUIText.installNote($0) != $0 })
        #expect(fixture.runner.downloads == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("store/installs").path))
    }

    @Test("approving a plan-id installs only that plan's steps and leaves everything else as it was")
    func approvedScope() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let planned = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let plan = EnvironmentInstallPlan(try #require(planned.plan))
        let result = await PreparationExecution.run(input: input, approvedPlanID: plan.planID, runner: runner,
            leases: ResourceLeases(directory: fixture.repo.url(".mobile/leases")))
        #expect(!result.operation.completed.isEmpty)
        #expect(Set(result.operation.completed).isSubset(of: plan.approvalScope))
        // One download per approved install, and only the approved versions appear in the store.
        #expect(fixture.runner.downloads == plan.installs.count)
        let installed = try FileManager.default.contentsOfDirectory(atPath: fixture.repo.url("store/installs").path)
        #expect(installed == ["node"])
        #expect(try String(contentsOf: fixture.repo.url(".nvmrc"), encoding: .utf8) == "22.23.2\n")
        #expect(try String(contentsOf: fixture.repo.url("global-selection"), encoding: .utf8) == "old")
        #expect(try String(contentsOf: fixture.repo.url("store/existing/keep"), encoding: .utf8) == "original")
    }

    @Test("a plan that changed after approval needs a new approval and installs nothing")
    func changedPlan() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let approved = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        try fixture.repo.write("package.json", #"{"dependencies":{"react-native":"0.83.11"}}"#)
        let stale = await PreparationExecution.run(input: input, approvedPlanID: approved.id, runner: runner,
            leases: ResourceLeases(directory: fixture.repo.url(".mobile/leases")))
        #expect(stale.operation.state == "needs-approval")
        #expect(stale.operation.completed.isEmpty)
        #expect(fixture.runner.downloads == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("store/installs").path))
        let replanned = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        #expect(replanned.id != approved.id)
    }

    /// A React Native project whose pinned Node is absent and whose tool manager must be bootstrapped.
    private func nodeProject() async throws -> (fixture: (repo: FixtureRepo, runner: ToolPreparationFixtureRunner),
                                                input: ProjectInspectionInput, runner: MissingProjectToolchainRunner) {
        let fixture = try await ToolPreparationTests().fixture(manager: false)
        try fixture.repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try fixture.repo.write(".nvmrc", "22.23.2\n")
        try fixture.repo.directory("ios")
        let input = ProjectInspectionInput(directory: fixture.repo.root, environment: ["MISE_DATA_DIR": fixture.repo.url("store").path])
        return (fixture, input, MissingProjectToolchainRunner(base: fixture.runner))
    }
}
