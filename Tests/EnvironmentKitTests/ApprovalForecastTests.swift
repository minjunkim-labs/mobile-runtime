import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("what a folder will need is read before it is allowed")
struct ApprovalForecastTests {
    private func project() async throws -> (input: ProjectInspectionInput, runner: ToolPreparationFixtureRunner, environment: [String: String]) {
        let fixture = try await ToolPreparationTests().fixture(manager: false)
        try fixture.repo.write("app/package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try fixture.repo.write("app/.nvmrc", "22.23.2\n")
        try fixture.repo.directory("app/android")
        let environment = ["MISE_DATA_DIR": fixture.repo.url("store").path, "PATH": "/usr/bin:/bin"]
        return (ProjectInspectionInput(directory: fixture.repo.url("app"), environment: environment), fixture.runner, environment)
    }

    @Test("a tool that this Mac lacks is the exact one that the later plan installs, and no command of the folder runs for it")
    func missingTool() async throws {
        let (input, runner, environment) = try await project()
        let forecast = try #require(try await ApprovalForecast.read(input: input, platform: .android, runner: runner))
        #expect(Set(forecast.installs.map(\.id)).isSuperset(of: ["tools.00.mise", "tools.node"]))
        #expect(runner.downloads == 0)
        #expect(runner.commands.allSatisfy { ["/usr/bin/which", "curl"].contains($0.executable) })
        let request = ToolPreparationRequirement(tool: .node, version: "22.23.2", source: CheckSource(tier: 1, origin: ".nvmrc"))
        let later = try await ToolPreparation.inspect(requirements: [request], directory: input.directory, environment: environment, runner: runner)
        #expect(later.steps.count == 2)
        for step in later.steps { #expect(forecast.expects(step)) }
    }

    @Test("a whole plan has nothing more to expect, and a cancelled reading says so")
    func wholeOrCancelled() async throws {
        let (input, runner, _) = try await project()
        let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: input.directory), app: ".", projectKind: "react-native",
                                   platforms: [PreparationPlatform(platform: .android, state: "waiting-manual", checks: [])], steps: [], files: [:], installed: [:])
        #expect(try await ApprovalForecast.read(after: plan, input: input, runner: runner) == nil)
        runner.setFault(.metadataCancel)
        await #expect(throws: CancellationError.self) { _ = try await ApprovalForecast.read(input: input, platform: .android, runner: runner) }
    }
}
