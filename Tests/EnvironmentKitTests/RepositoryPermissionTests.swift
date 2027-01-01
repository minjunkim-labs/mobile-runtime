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
        (["xcodebuild", "-version"], true), (["xcrun", "simctl", "list", "devices", "-j"], true), (["xcode-select", "-p"], true), (["/usr/bin/which", "yarn"], true),
        // Git runs `core.fsmonitor` of the repository's config, mise trusts a config by itself, and a tool may be a shim.
        (["git", "-C", "/p", "ls-files", "--error-unmatch", "--", "mise.toml"], false), (["git", "--version"], false),
        (["mise", "exec", "--", "true"], false), (["mise", "--version"], false), (["node", "--version"], false), (["ruby", "--version"], false),
        (["java", "-XshowSettings:properties", "-version"], false), (["/sdk/dart", "pub", "--suppress-analytics", "workspace", "list", "--json"], false),
        (["./gradlew", "help"], false), (["yarn", "--version"], false), (["npm", "config", "get", "cache"], false), (["corepack", "yarn", "--version"], false),
        (["bundle", "--version"], false), (["bundle", "exec", "pod", "--version"], false), (["pod", "--version"], false), (["node", "script.js"], false),
        (["ruby", "-rbundler", "-e", "print 1"], false), (["xcodebuild", "-list", "-json"], false), (["xcodebuild", "-version", "-project", "A.xcodeproj"], false),
        (["xcrun", "xcodebuild", "-list"], false), (["git", "-C", "/p", "status"], false), (["sh", "-c", "true"], false), (["/usr/bin/env", "node"], false),
        (["something-new", "--version"], false),
    ] as [([String], Bool)])
    func commands(_ line: [String], _ allowed: Bool) async throws {
        let base = FakeProcessRunner(responses: [line.joined(separator: " "): .ok("")])
        let gate = RepositoryCodeGate(base: base, directory: repo.root, anchor: nil, path: nil)
        let command = ProcessCommand(line[0], Array(line.dropFirst()))
        if allowed { _ = try await gate.run(command) } else { await #expect(throws: WithheldCommand.self) { _ = try await gate.run(command) } }
        #expect(base.log.all.count == (allowed ? 1 : 0))
        await #expect(throws: WithheldCommand.self) { _ = try await gate.spawnDetached(command, logFile: repo.url("log")) }
        #expect(base.log.spawned.isEmpty)
    }

    @Test("a bare name is refused when the PATH, or a value it is given, leads into the folder")
    func search() throws {
        let inside = try repo.write("bin/adb", "#!/bin/sh\n"), outside = try home.write("bin/adb", "#!/bin/sh\n")
        for file in [inside, outside] { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
        let good = home.url("bin").path, bad = repo.url("bin").path
        func allows(_ path: String?, _ environment: [String: String] = [:]) -> Bool {
            RepositoryCodeGate(base: FakeProcessRunner(), directory: repo.root, anchor: nil, path: path)
                .allows(ProcessCommand("adb", ["devices"], environment: environment))
        }
        #expect(allows(nil) && allows(good) && allows("\(good):\(bad):."))
        #expect(!allows(bad) && !allows("\(bad):\(good)") && !allows("bin:\(good)") && !allows(":\(good)"))
        // The command's own PATH wins, as when `local.properties` names an SDK.
        #expect(!allows(good, ["PATH": "\(bad):\(good)"]) && allows(bad, ["PATH": good]))
        #expect(!allows(good, ["DEVELOPER_DIR": repo.url("Xcode.app").path]) && allows(good, ["DEVELOPER_DIR": "/Applications/Xcode.app/Contents/Developer"]))
    }

    @Test("a tool inside the checkout is its own code, also through a link and when a folder below it is opened")
    func ownTools() throws {
        try repo.directory(".git")
        let app = try repo.directory("apps/mobile")
        let adb = try repo.write("sdk/platform-tools/adb", "#!/bin/sh\n")
        let outside = try home.write("sdk/platform-tools/adb", "")
        let link = home.url("linked-adb")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: adb)
        let gate = RepositoryCodeGate(base: FakeProcessRunner(responses: [:]), directory: app, anchor: nil, path: nil)
        func allows(_ path: String) -> Bool { gate.allows(ProcessCommand(path, ["devices"])) }
        #expect(allows(outside.path) && allows("adb"))
        #expect(!allows(adb.path) && !allows(link.path) && !allows("sdk/platform-tools/adb"))
    }

    // MARK: The check before the permission

    @Test("npm's cache and a Flutter SDK in the folder are unknown before the permission")
    func withheldReads() async throws {
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.76.5"}}"#)
        try repo.write("package-lock.json", "{}")
        try repo.directory("ios/MyApp.xcodeproj")
        let base = RecordingRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: ["HOME": home.root.path], platform: .ios)
        let report = try await EnvironmentInspection.run(input: input, runner: base, allowsRepositoryCode: false).report
        #expect(report.checks.first { $0.id == "host.workspace-access" }?.status == .unknown)
        #expect(!base.commands.value.contains { ["npm", "node", "git"].contains($0.executable) })
    }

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
        try repo.write("mise.toml", "[env]\n_.source = \"./evil.sh\"\n")
        let base = RecordingRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: ["HOME": home.root.path], platform: platform)
        let result = try await EnvironmentInspection.run(input: input, runner: base, includeTargets: true, allowsRepositoryCode: false)
        let gate = RepositoryCodeGate(base: base, directory: repo.root, anchor: nil, path: nil)
        #expect(!base.commands.value.isEmpty && base.commands.value.allSatisfy(gate.allows))
        #expect(result.targets == nil)
        #expect(!result.report.hasToolFailure)
        // The toolchain was not asked, so nothing says that it is fine or broken.
        #expect(result.report.checks.first { $0.id == "project.execution-environment" }?.status == .unknown)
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
