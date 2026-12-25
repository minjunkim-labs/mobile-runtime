import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("Expo managed prebuild plan and approval")
struct ExpoPrebuildExecutionTests {
    @Test("without an exact approval and repository trust nothing runs and no file on disk changes",
          arguments: [Approval.none, .planOnly, .wrongID, .noTrust])
    func nothingChangesWithoutApproval(_ approval: Approval) async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let planned = await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases(), logs: try logs(repo))
        let id = try #require(planned.plan?.id)
        let tree = try fileTree(repo.root)

        let result: ExpoPrebuildResult
        switch approval {
        case .none: result = await ExpoPrebuildExecution.run(input: input, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))
        case .planOnly: result = await ExpoPrebuildExecution.run(input: input, planOnly: true, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))
        case .wrongID: result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: String(id.reversed()), trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))
        case .noTrust: result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, runner: runner, leases: leases(), logs: try logs(repo))
        }

        #expect(try fileTree(repo.root) == tree)
        #expect(runner.commands.isEmpty)
        #expect(result.operation.changes == nil)
        #expect(result.operation.state == (approval == .noTrust ? "waiting-manual" : "needs-approval"))
        #expect(result.exitCode == (approval == .planOnly ? 0 : 1))
        if approval == .noTrust { #expect(result.operation.requiredInput == ["--trust-repository"]) }
    }

    @Test("the plan names the folders, the rewritable files and the project's own expo; the same folder gives the same plan")
    func planContents() async throws {
        let repo = try managedExpo()
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let first = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: PrebuildRunner(), leases: leases()).plan)
        let second = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: PrebuildRunner(), leases: leases()).plan)

        #expect(first == second)
        #expect(first.creates == ["android/", "ios/", ".expo/"])
        #expect(first.mayModify == ["app.json", "package.json"])
        #expect(first.command == [repo.url("node_modules/.bin/expo").path, "prebuild", "--no-install"])
        #expect(first.directory == repo.root.path)
    }

    @Test("an approval for an older folder content is refused and nothing runs")
    func staleApproval() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases()).plan?.id)
        try repo.write("app.json", #"{"expo":{"name":"Changed"}}"#)
        let tree = try fileTree(repo.root)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "needs-approval")
        #expect(result.plan?.id != id)
        #expect(runner.commands.isEmpty)
        #expect(try fileTree(repo.root) == tree)
    }

    @Test("approved and trusted, the project's expo runs once in the app folder and the before/after difference is reported")
    func approvedRun() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner { directory in
            try write(directory, "ios/HelloWorld/AppDelegate.swift", "app")
            try write(directory, "ios/Podfile", "pods")
            try write(directory, "android/app/build.gradle", "gradle")
            try write(directory, ".expo/cache/icon.png", "png")
            try write(directory, "app.json", #"{"expo":{"name":"HelloWorld","ios":{"bundleIdentifier":"com.example"}}}"#)
        }
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases()).plan?.id)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "succeeded")
        #expect(result.exitCode == 0)
        #expect(runner.commands.map(\.description) == ["\(repo.url("node_modules/.bin/expo").path) prebuild --no-install"])
        #expect(runner.commands.first?.workingDirectory?.path == repo.root.path)
        let changes = try #require(result.operation.changes)
        #expect(changes.added == [".expo/cache/icon.png", "android/app/build.gradle", "ios/HelloWorld/AppDelegate.swift", "ios/Podfile"])
        #expect(changes.modified == ["app.json"])
        #expect(changes.removed.isEmpty && changes.unplanned.isEmpty)
        #expect(changes.addedByFolder.map(\.folder) == [".expo/", "android/", "ios/"])
        #expect(changes.addedByFolder.map(\.count) == [1, 1, 2])
        #expect(changes.filesAfter == changes.filesBefore + 4)
    }

    @Test("changes outside the plan, and a missing native folder, are reported and nothing is restored")
    func unplannedChanges() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner { directory in
            try write(directory, "ios/Podfile", "pods")
            try write(directory, "package-lock.json", "rewritten")
            try FileManager.default.removeItem(at: directory.appendingPathComponent("App.js"))
        }
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases()).plan?.id)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "partial")
        #expect(result.exitCode == 1)
        #expect(result.operation.changes?.unplanned == ["App.js", "package-lock.json"])
        #expect(result.operation.error?.contains("android/") == true)
        #expect(FileManager.default.fileExists(atPath: repo.url("ios/Podfile").path))
    }

    @Test("a failing prebuild is a failure even when it already wrote files; the files stay")
    func failedRun() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner(status: .exited(1)) { directory in try write(directory, "ios/Podfile", "pods") }
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases()).plan?.id)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "partial")
        #expect(result.exitCode == 1)
        #expect(result.operation.changes?.added == ["ios/Podfile"])
        #expect(FileManager.default.fileExists(atPath: repo.url("ios/Podfile").path))
    }

    @Test("a prebuild cancelled after it wrote files is cancelled, reports those files and keeps them")
    func cancelledRun() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner { directory in
            try write(directory, "ios/Podfile", "pods")
            throw CancellationError()
        }
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases()).plan?.id)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "cancelled")
        #expect(result.exitCode == 130)
        #expect(result.operation.changes?.added == ["ios/Podfile"])
        #expect(FileManager.default.fileExists(atPath: repo.url("ios/Podfile").path))
    }

    @Test("a committed mise config whose Git tracking cannot be read stops before expo runs, as doctor does")
    func unverifiedToolchain() async throws {
        let repo = try managedExpo()
        try repo.write(".mise.toml", "[tools]\nnode = \"26\"\n")
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let id = try #require(await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: PrebuildRunner(), leases: leases()).plan?.id)
        // `git ls-files` exits 128: the tracking state is unknown, so the host PATH must not be used.
        let runner = PrebuildRunner(status: .exited(128)) { directory in try write(directory, "ios/Podfile", "pods") }
        let tree = try fileTree(repo.root)

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner, leases: leases(), logs: try logs(repo))

        #expect(result.operation.state == "waiting-manual")
        #expect(result.exitCode == 1)
        #expect(!runner.commands.contains { $0.arguments.contains("prebuild") })
        #expect(try fileTree(repo.root) == tree)
    }

    @Test("an app with a native folder, or without its own expo installed, gets no runnable plan")
    func noPlan() async throws {
        let native = try managedExpo()
        try native.directory("ios")
        let missing = try managedExpo()
        try FileManager.default.removeItem(at: missing.url("node_modules"))

        let notNeeded = await ExpoPrebuildExecution.run(input: ProjectInspectionInput(directory: native.root, environment: [:]),
            approvedPlanID: "any", trustRepository: true, runner: PrebuildRunner(), leases: leases())
        let uninstalled = await ExpoPrebuildExecution.run(input: ProjectInspectionInput(directory: missing.root, environment: [:]),
            planOnly: true, runner: PrebuildRunner(), leases: leases())

        #expect(notNeeded.plan == nil && notNeeded.operation.state == "not-required" && notNeeded.exitCode == 0)
        #expect(uninstalled.plan == nil && uninstalled.operation.state == "waiting-manual" && uninstalled.exitCode == 1)
        #expect(uninstalled.operation.nextAction?.contains("npm install") == true)
    }

    @Test("a project file that cannot be read stops the plan with its path and cause, and no change to look at", .enabled(if: geteuid() != 0))
    func unreadablePlan() async throws {
        let repo = try managedExpo()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: repo.url("App.js").path)
        let runner = PrebuildRunner()

        let result = await ExpoPrebuildExecution.run(input: ProjectInspectionInput(directory: repo.root, environment: [:]), planOnly: true,
            runner: runner, leases: leases(), logs: try logs(repo))

        #expect((result.operation.state, result.exitCode) == ("failed", 1))
        #expect(result.plan == nil && result.operation.changes == nil && runner.commands.isEmpty)
        let error = GUIText.projectText(try #require(result.operation.error))
        #expect(error.hasPrefix("읽지 못했습니다: /") && error.hasSuffix("/App.js — 읽을 권한이 없습니다"), "\(error)")
        #expect(GUIText.prebuildNextStep(result.operation) == "원인을 해결한 뒤 계획을 다시 확인하세요.")
    }

    @Test("a prebuild that ran and left a file nobody can read still asks to look at the changes", .enabled(if: geteuid() != 0))
    func unreadableAfterRun() async throws {
        let repo = try managedExpo()
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let runner = PrebuildRunner { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: $0.appendingPathComponent("App.js").path) }
        let planned = await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases(), logs: try logs(repo))

        let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: try #require(planned.plan?.id), trustRepository: true,
            runner: runner, leases: leases(), logs: try logs(repo))

        #expect(runner.commands.count == 1 && result.operation.changes == nil)
        #expect(GUIText.prebuildNextStep(result.operation)?.hasPrefix("바뀐 파일을 살펴보고 계획을 다시 확인하세요.") == true)
    }

    @Test("a plan cancelled before prebuild starts does not speak of changes")
    func cancelledPlan() async throws {
        let repo = try managedExpo()
        let runner = PrebuildRunner()
        let (leases, logs) = (leases(), try logs(repo))
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return await ExpoPrebuildExecution.run(input: ProjectInspectionInput(directory: repo.root, environment: [:]), planOnly: true,
                runner: runner, leases: leases, logs: logs)
        }
        task.cancel()
        let result = await task.value

        #expect((result.operation.state, result.exitCode) == ("cancelled", 130))
        #expect(result.operation.changes == nil && runner.commands.isEmpty)
        #expect(GUIText.prebuildNextStep(result.operation) == "계획을 다시 확인하세요.")
    }

    @Test("a file error is told in one line with its path and cause, and an unknown cause keeps the system's words and code")
    func fileErrors() async throws {
        func told(_ effect: @escaping @Sendable () throws -> Void) async throws -> String {
            let repo = try managedExpo()
            let input = ProjectInspectionInput(directory: repo.root, environment: [:])
            let runner = PrebuildRunner { _ in try effect() }
            let planned = await ExpoPrebuildExecution.run(input: input, planOnly: true, runner: runner, leases: leases(), logs: try logs(repo))
            let result = await ExpoPrebuildExecution.run(input: input, approvedPlanID: try #require(planned.plan?.id), trustRepository: true,
                runner: runner, leases: leases(), logs: try logs(repo))
            #expect((result.operation.state, result.exitCode) == ("failed", 1))
            return GUIText.projectText(try #require(result.operation.error))
        }
        let file = [NSFilePathErrorKey: "/tmp/my app/App.js"]
        #expect(try await told { throw CocoaError(.fileReadNoPermission, userInfo: file) } == "읽지 못했습니다: /tmp/my app/App.js — 읽을 권한이 없습니다")
        #expect(try await told { throw CocoaError(.fileReadNoPermission) } == "파일을 읽지 못했습니다 — 읽을 권한이 없습니다")
        #expect(try await told { _ = try Data(contentsOf: URL(fileURLWithPath: "/nonexistent/App.js")) } == "읽지 못했습니다: /nonexistent/App.js — 찾을 수 없습니다")
        let corrupt = try await told { throw CocoaError(.fileReadCorruptFile, userInfo: file) }
        #expect(corrupt.hasPrefix("읽지 못했습니다: /tmp/my app/App.js — ") && corrupt.hasSuffix("(NSCocoaErrorDomain 259)"), "\(corrupt)")
        let write = try await told { throw CocoaError(.fileWriteNoPermission, userInfo: file) }
        #expect(!write.contains("읽지 못했습니다") && write.contains("/tmp/my app/App.js") && write.contains("513"), "\(write)")
        // Foundation gives a decoding error the same domain; which key is missing is its cause.
        let decoding = try await told { _ = try JSONDecoder().decode([String: [String: Int]].self, from: Data(#"{"outer":{"inner":"x"}}"#.utf8)) }
        #expect(decoding.contains("outer") && decoding.contains("inner"), "\(decoding)")
        struct Named: Decodable { let bundleName: String }
        let missing = try await told { _ = try JSONDecoder().decode(Named.self, from: Data("{}".utf8)) }
        #expect(missing.contains("bundleName"), "\(missing)")
        #expect(try await told { throw ProcessError.timedOut(command: "expo", timeout: .seconds(1)) } == "`expo` 명령이 제한 시간을 넘겼습니다: 1.0 seconds")
    }

    @Test("a window offers prebuild only for a managed Expo app, which has no platform to choose")
    func offered() throws {
        let managed = try managedExpo()
        let native = try managedExpo()
        try native.directory("ios")
        let selection = { (repo: FixtureRepo) in try ProjectInspectionInput(directory: repo.root, environment: [:]).selection() }
        #expect(ExpoPrebuildExecution.isOffered(try selection(managed)))
        #expect(!ExpoPrebuildExecution.isOffered(try selection(native)))
        #expect(!ExpoPrebuildExecution.isOffered(nil))
    }

    enum Approval: Sendable { case none, planOnly, wrongID, noTrust }

    // Released with this test's suite instance, so no lease directory outlives the test.
    private let scratch = try! FixtureRepo()

    private func leases() -> ResourceLeases { ResourceLeases(directory: scratch.url("leases-\(UUID().uuidString)")) }

    private func logs(_ repo: FixtureRepo) throws -> RunLogs { try RunLogs.temporary(project: repo.root) }

    private func managedExpo() throws -> FixtureRepo {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"main":"index.js","dependencies":{"expo":"~58.1.2","react-native":"0.88.2"}}"#)
        try repo.write("app.json", #"{"expo":{"name":"HelloWorld"}}"#)
        try repo.write("App.js", "export default function App() {}")
        let cli = try repo.write("node_modules/expo/bin/cli", "#!/bin/sh\nexit 0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        try repo.directory("node_modules/.bin")
        try FileManager.default.createSymbolicLink(atPath: repo.url("node_modules/.bin/expo").path, withDestinationPath: "../expo/bin/cli")
        return repo
    }

    /// Every entry under `root`, `.git` and `node_modules` included, with its bytes or link target.
    private func fileTree(_ root: URL) throws -> [String: String] {
        var tree: [String: String] = [:]
        let entries = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
        for case let url as URL in entries {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            tree[url.path] = values.isSymbolicLink == true ? "link:" + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                : values.isDirectory == true ? "dir" : try Data(contentsOf: url).base64EncodedString()
        }
        return tree
    }
}

private func write(_ directory: URL, _ relative: String, _ contents: String) throws {
    let file = directory.appendingPathComponent(relative)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: file)
}

/// Stands in for `expo prebuild`: records each command and applies the given file changes in its working folder.
private final class PrebuildRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ProcessCommand] = []
    private let status: TerminationStatus
    private let effect: @Sendable (URL) throws -> Void

    init(status: TerminationStatus = .exited(0), effect: @escaping @Sendable (URL) throws -> Void = { _ in }) {
        self.status = status
        self.effect = effect
    }

    var commands: [ProcessCommand] { lock.withLock { recorded } }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        lock.withLock { recorded.append(command) }
        if let directory = command.workingDirectory { try effect(directory) }
        return ProcessResult(terminationStatus: status, standardOutput: "", standardError: "")
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        Issue.record("prebuild never spawns a detached process")
        return 0
    }
}
