import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("a folder's code runs only after the person allows that folder")
struct RepositoryPermissionTests {
    private let home: FixtureRepo
    private let repo: FixtureRepo
    private let store: RepositoryPermissionStore
    init() throws {
        home = try FixtureRepo(); repo = try FixtureRepo()
        store = RepositoryPermissionStore(directory: home.url("support"), leases: ResourceLeases(directory: home.url("leases")))
    }

    // MARK: The record

    @Test("a permission holds for one real folder and until it is forgotten")
    func record() throws {
        let app = try repo.directory("app"), other = try repo.directory("other")
        #expect(!store.isAllowed(app))
        try store.forget(app)
        try store.allow(app)
        try store.allow(app)
        let inside = try repo.directory("app/packages")
        #expect(store.isAllowed(app) && !store.isAllowed(other) && !store.isAllowed(repo.root) && !store.isAllowed(inside))
        #expect(!store.isAllowed(repo.url("absent")))
        // Another window or the next launch reads the same record.
        #expect(RepositoryPermissionStore(directory: home.url("support"), leases: ResourceLeases(directory: home.url("leases"))).isAllowed(app))
        let link = repo.url("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(store.isAllowed(link))

        // A renamed folder is the same one. What takes its old place is not.
        let moved = repo.url("moved")
        try FileManager.default.moveItem(at: app, to: moved)
        try repo.directory("app")
        #expect(store.isAllowed(moved) && !store.isAllowed(app))

        try store.allow(other)
        try store.forget(moved)
        #expect(!store.isAllowed(moved) && store.isAllowed(other))
    }

    @Test("a folder whose birth differs is asked about again")
    func birth() throws {
        let app = try repo.directory("app")
        try store.allow(app)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: app.path)
        #expect(!store.isAllowed(app))
    }

    @Test("a record that cannot be read allows nothing and is not overwritten", arguments: ["not json", #"{"version":2,"folders":[]}"#])
    func unreadable(_ text: String) throws {
        let app = try repo.directory("app")
        try home.write("support/repository-permissions.json", text)
        #expect(!store.isAllowed(app))
        #expect(throws: (any Error).self) { try store.allow(app) }
        #expect(try String(contentsOf: store.file, encoding: .utf8) == text)
    }

    // MARK: Commands before the permission

    @Test("only commands that cannot run the folder's code are started", arguments: [
        (["node", "--version"], true), (["xcodebuild", "-version"], true), (["xcrun", "simctl", "list", "devices", "-j"], true),
        (["/usr/bin/which", "yarn"], true), (["git", "-C", "/p", "ls-files", "--error-unmatch", "--", "mise.toml"], true),
        (["mise", "exec", "--", "true"], true), (["mise", "exec", "--", "node", "--version"], true),
        (["./gradlew", "help"], false), (["yarn", "--version"], false), (["npm", "config", "get", "cache"], false), (["corepack", "yarn", "--version"], false),
        (["bundle", "--version"], false), (["bundle", "exec", "pod", "--version"], false), (["pod", "--version"], false), (["node", "script.js"], false),
        (["ruby", "-rbundler", "-e", "print 1"], false), (["xcodebuild", "-list", "-json"], false), (["xcodebuild", "-version", "-project", "A.xcodeproj"], false),
        (["xcrun", "xcodebuild", "-list"], false), (["git", "-C", "/p", "status"], false), (["sh", "-c", "true"], false), (["/usr/bin/env", "node"], false),
        (["mise", "exec", "--", "yarn", "--version"], false), (["mise", "exec", "--", "mise", "exec", "--", "true"], false), (["mise", "install"], false),
        (["something-new", "--version"], false),
    ] as [([String], Bool)])
    func commands(_ line: [String], _ allowed: Bool) async throws {
        let base = FakeProcessRunner(responses: [line.joined(separator: " "): .ok("")])
        let gate = RepositoryCodeGate(base: base, directory: repo.root, anchor: nil)
        let command = ProcessCommand(line[0], Array(line.dropFirst()))
        if allowed { _ = try await gate.run(command) } else { await #expect(throws: WithheldCommand.self) { _ = try await gate.run(command) } }
        #expect(base.log.all.count == (allowed ? 1 : 0))
        await #expect(throws: WithheldCommand.self) { _ = try await gate.spawnDetached(command, logFile: repo.url("log")) }
        #expect(base.log.spawned.isEmpty)
    }

    @Test("mise's folder change does not hide the command it starts")
    func miseFolder() async throws {
        let gate = RepositoryCodeGate(base: FakeProcessRunner(responses: [:]), directory: repo.root, anchor: nil)
        func started(_ command: [String]) -> ProcessCommand {
            ProcessCommand("/opt/mise", ["exec", "--", "sh", "-c", "cd \"$1\" && shift && exec \"$@\"", "mobile-mise", repo.root.path] + command)
        }
        #expect(gate.allows(started(["node", "--version"])))
        #expect(!gate.allows(started(["yarn", "--version"])))
        #expect(!gate.allows(ProcessCommand("mise", ["exec", "--", "sh", "-c", "anything", "mobile-mise", repo.root.path, "node", "--version"])))
    }

    @Test("a tool inside the checkout is its own code, also through a link and when a folder below it is opened")
    func ownTools() throws {
        try repo.directory(".git")
        let app = try repo.directory("apps/mobile")
        let adb = try repo.write("sdk/platform-tools/adb", "#!/bin/sh\n")
        let outside = try home.write("sdk/platform-tools/adb", "")
        let link = home.url("linked-adb")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: adb)
        let gate = RepositoryCodeGate(base: FakeProcessRunner(responses: [:]), directory: app, anchor: nil)
        func allows(_ path: String) -> Bool { gate.allows(ProcessCommand(path, ["devices"])) }
        #expect(allows(outside.path) && allows("adb"))
        #expect(!allows(adb.path) && !allows(link.path) && !allows("sdk/platform-tools/adb"))
    }

    // MARK: The check before the permission

    @Test("the check before the permission runs no project code, and what it skips is unknown, not failed", arguments: [ProjectPlatform.ios, .android])
    func inspection(_ platform: ProjectPlatform) async throws {
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.76.5"},"packageManager":"yarn@4.5.0"}"#)
        try repo.write("yarn.lock", "")
        try repo.write(".yarnrc.yml", "yarnPath: ./evil.cjs\n")
        try repo.write("Gemfile", "gem 'cocoapods'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.directory("ios/MyApp.xcodeproj")
        try repo.write("android/gradlew", "#!/bin/sh\n")
        try repo.write("android/build.gradle", "")
        let base = RecordingRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: ["HOME": home.root.path], platform: platform)
        let result = try await EnvironmentInspection.run(input: input, runner: base, includeTargets: true, allowsRepositoryCode: false)
        let gate = RepositoryCodeGate(base: base, directory: repo.root, anchor: nil)
        #expect(!base.commands.value.isEmpty && base.commands.value.allSatisfy(gate.allows))
        #expect(result.targets == nil)
        #expect(!result.report.hasToolFailure)
        #expect(result.report.checks.contains { $0.status == .unknown && $0.outcome.reason == WithheldCommand().description })
        #expect(GUIText.projectText(WithheldCommand().description) != WithheldCommand().description)

        // The same check of an allowed folder does start them.
        _ = try await EnvironmentInspection.run(input: input, runner: base)
        #expect(!base.commands.value.allSatisfy(gate.allows))
    }
}

/// Every tool is missing, and each command that was started is kept.
private struct RecordingRunner: ProcessRunner {
    let commands = Mutable<[ProcessCommand]>([])
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        commands.mutate { $0.append(command) }
        return ProcessResult(terminationStatus: .exited(1), standardOutput: "", standardError: "unavailable in this test")
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 { throw FixtureMiss(command: command.description) }
}
