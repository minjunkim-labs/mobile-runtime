import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("what a folder will need is read before it is allowed")
final class ApprovalForecastTests {
    /// Its folder is deleted with it, so it lives as long as the test.
    private var repo: FixtureRepo?

    private func project() async throws -> (input: ProjectInspectionInput, runner: ToolPreparationFixtureRunner, environment: [String: String]) {
        let fixture = try await ToolPreparationTests().fixture(manager: false)
        repo = fixture.repo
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

    @Test("a workspace above the opened folder is not approved with it")
    func workspaceAbove() async throws {
        let (input, runner, environment) = try await project()
        let parent = input.directory.deletingLastPathComponent()
        try #"{"private":true,"workspaces":["app"]}"#.write(to: parent.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "# yarn lockfile v1\n".write(to: parent.appendingPathComponent("yarn.lock"), atomically: true, encoding: .utf8)
        #expect(try input.selection().selected?.workspace != nil)
        #expect(try await ApprovalForecast.read(input: input, platform: .android, runner: runner)?.roots.count == 1)
        let whole = ProjectInspectionInput(directory: parent, environment: environment)
        #expect(try await ApprovalForecast.read(input: whole, platform: .android, runner: runner)?.roots.count == 2)
    }

    @Test("macOS's own Ruby is enough when it satisfies the project", arguments: [("2.6.10", false), ("3.1.0", true)])
    func systemRuby(_ least: String, _ installs: Bool) async throws {
        let (input, runner, _) = try await project()
        try "source 'https://rubygems.org'\nruby \">= \(least)\"\n".write(to: input.directory.appendingPathComponent("Gemfile"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: input.directory.appendingPathComponent("ios"), withIntermediateDirectories: true)
        let forecast = try #require(try await ApprovalForecast.read(input: input, platform: .ios, runner: MacRuby(base: runner)))
        #expect(forecast.installs.contains { $0.id == "tools.node" })
        #expect(forecast.installs.contains { $0.id == "tools.ruby" } == installs)
    }

    /// The Ruby 2.6.10 that macOS has.
    private struct MacRuby: ProcessRunner {
        let base: ToolPreparationFixtureRunner
        func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
            func ok(_ text: String) -> ProcessResult { ProcessResult(terminationStatus: .exited(0), standardOutput: text, standardError: "") }
            if command.executable == "/usr/bin/which", command.arguments == ["ruby"] { return ok("/usr/bin/ruby\n") }
            if command.executable == "/usr/bin/ruby" { return ok("ruby 2.6.10p210 (2022-04-12 revision 67958) [universal.arm64e-darwin26]\n") }
            return try await base.run(command, onLine: onLine)
        }
        func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 { try await base.spawnDetached(command, logFile: logFile) }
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
