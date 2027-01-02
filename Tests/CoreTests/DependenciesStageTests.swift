import Foundation
import TestSupport
import Testing

@testable import Core

private let packageJSON = #"{"dependencies": {"react-native": "0.81.0"}}"#

/// A React Native app with a yarn lockfile beside it — the single-repo shape, where
/// the workspace root and the anchor are the same directory.
private func app(lockfile: String = "yarn.lock") throws -> FixtureRepo {
    let repo = try FixtureRepo()
    try repo.write("package.json", packageJSON)
    try repo.write(lockfile, "")
    return repo
}

private func anchor(_ repo: FixtureRepo, at relativePath: String? = nil) throws -> ProjectAnchor {
    let directory = relativePath.map { repo.url($0) } ?? repo.root
    return try #require(ProjectAnchor.detect(from: directory))
}

private func temporaryLogs() throws -> RunLogs { try RunLogs.temporary() }

private struct CancellingDependencyRunner: ProcessRunner {
    let lockfile: URL
    let base = FakeProcessRunner(failures: ["yarn install --frozen-lockfile": CancellationError()])

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        if command.description == "yarn install --frozen-lockfile" {
            try Data("changed before cancellation\n".utf8).write(to: lockfile)
        }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

/// The run is cancelled while the stopped Metro's port is asked for the last time.
private struct CancellingMetroRunner: ProcessRunner {
    let base: MetroStatus.StartingRunner

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        if command.description == MetroStatus.command, base.log.all.contains(where: { $0.executable == "kill" }) {
            withUnsafeCurrentTask { $0?.cancel() }
            try Task.checkCancellation()
        }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

@discardableResult
private func run(
    _ anchor: ProjectAnchor,
    _ runner: FakeProcessRunner,
    context: inout UpContext,
    logs: RunLogs? = nil
) async throws -> StageOutcome {
    var runner = runner
    let alignment = anchor.installProcess.description
    if anchor.workspaceRoot != nil,
        runner.responses[alignment] == nil,
        runner.failures[alignment] == nil
    {
        runner.responses[alignment] = .ok("")
    }
    return try await DependenciesStage(anchor: anchor, runner: runner, logs: logs).run(&context)
}

@Suite("dependencies stage")
struct DependenciesStageTests {
    /// The clone-and-go case: nothing installed, so the lockfile's manager installs it.
    @Test("no node_modules is installed with the manager the lockfile named")
    func installsNode() async throws {
        let repo = try app()
        let runner = FakeProcessRunner(responses: ["yarn install --frozen-lockfile": .ok("")])
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        let install = try #require(runner.log.first(matching: "yarn install --frozen-lockfile"))
        #expect(install.workingDirectory?.path == repo.root.path)
        // A cold install is minutes of network, and the default 30s would kill it.
        #expect(install.timeout == nil)
    }

    @Test("a declared Corepack manager aligns dependencies offline")
    func corepackInstall() async throws {
        let repo = try FixtureRepo()
        try repo.write(
            "package.json",
            #"{"dependencies":{"react-native":"0.81.0"},"packageManager":"yarn@4.16.0"}"#
        )
        try repo.write("yarn.lock", "")
        let runner = FakeProcessRunner(
            responses: ["corepack yarn install --frozen-lockfile": .ok("")]
        )
        var context = UpContext()

        _ = try await run(try anchor(repo), runner, context: &context)

        let install = try #require(
            runner.log.first(matching: "corepack yarn install --frozen-lockfile")
        )
        #expect(install.environment["COREPACK_ENABLE_NETWORK"] == "0")
        #expect(install.workingDirectory?.path == repo.root.path)
        #expect(install.timeout == nil)
    }

    @Test("existing node_modules is still aligned to the committed lockfile")
    func alignsExistingNode() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        let runner = FakeProcessRunner()
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        #expect(runner.log.first(matching: "yarn install --frozen-lockfile") != nil)
        // A reinstall tells `metro` to drop the watchman watch first (#149).
        #expect(context.nodeModulesReinstalled)
    }

    @Test("each lockfile is aligned natively without rewriting project declarations")
    func nativeLockfileAlignmentPreservesDeclarations() async throws {
        let cases = [
            ("package-lock.json", "npm ci"),
            ("yarn.lock", "yarn install --frozen-lockfile"),
            ("pnpm-lock.yaml", "pnpm install --frozen-lockfile"),
            ("bun.lock", "bun install --frozen-lockfile"),
            ("bun.lockb", "bun install --frozen-lockfile"),
        ]

        for (lockfile, command) in cases {
            let repo = try FixtureRepo()
            let manifest = packageJSON + "\n"
            let lock = "locked by \(lockfile)\n"
            try repo.write("package.json", manifest)
            try repo.write(lockfile, lock)
            try repo.directory("node_modules")
            let runner = FakeProcessRunner(responses: [command: .ok("")])
            var context = UpContext()

            let outcome = try await run(try anchor(repo), runner, context: &context)

            #expect(outcome.status == .pass)
            #expect(runner.log.first(matching: command) != nil)
            #expect(try String(contentsOf: repo.url("package.json"), encoding: .utf8) == manifest)
            #expect(try String(contentsOf: repo.url(lockfile), encoding: .utf8) == lock)
        }
    }

    @Test("a dependency hook that rewrites the Pod lock stops before the next installer", arguments: [0, 7])
    func hookChangesPodLock(_ exitCode: Int) async throws {
        let repo = try app()
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "original lock\n")
        let tools = try repo.directory("tools")
        let yarn = try repo.write("tools/yarn", """
            #!/bin/sh
            printf 'changed by lifecycle\\n' > ios/Podfile.lock
            exit \(exitCode)
            """)
        let pod = try repo.write("tools/pod", "#!/bin/sh\nprintf touched > pod-ran\n")
        for executable in [yarn, pod] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        let runner = SystemProcessRunner(environment: ["PATH": "\(tools.path):/usr/bin:/bin"])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await DependenciesStage(anchor: try anchor(repo), runner: runner).run(&context)
        }

        #expect(error?.summary.contains("lockfiles changed") == true)
        #expect(error?.observed?.contains("Podfile.lock") == true)
        #expect(try String(contentsOf: repo.url("ios/Podfile.lock"), encoding: .utf8) == "changed by lifecycle\n")
        #expect(!FileManager.default.fileExists(atPath: repo.url("ios/pod-ran").path))
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
    }

    @Test("cancellation after a dependency hook changes a lock keeps exit 130 and the changed file")
    func cancelledHookPreservesCancellation() async throws {
        let repo = try app()
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let lockfile = try repo.write("ios/Podfile.lock", "original lock\n")
        let runner = CancellingDependencyRunner(lockfile: lockfile)
        let report = await UpPipeline(stages: [
            DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs())
        ]).run()

        #expect(report.exitCode == 130)
        #expect(report.stages.last?.detail == "cancelled")
        #expect(runner.base.log.all.map(\.description) == ["yarn install --frozen-lockfile"])
        #expect(try String(contentsOf: lockfile, encoding: .utf8) == "changed before cancellation\n")
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
    }

    /// `npm ci` deletes `node_modules`, and a Metro left running over it answers `/status` but no longer bundles.
    @Test("this project's Metro is stopped before npm deletes node_modules", arguments: [8081, 8097])
    func stopsMetroBeforeReplacing(port: Int) async throws {
        let repo = try app(lockfile: "package-lock.json")
        try repo.directory("node_modules")
        let runner = MetroStatus.StartingRunner(
            FakeProcessRunner(responses: ["npm ci": .ok("")]), projectRoot: repo.root, port: port, earlierPID: 65260)
        var context = UpContext()

        let outcome = try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(),
            metroPort: port, metroGrace: .zero).run(&context)

        let sent = runner.log.all.map(\.description)
        #expect(try #require(sent.firstIndex(of: "kill -TERM 65260")) < #require(sent.firstIndex(of: "npm ci")))
        #expect(outcome.detail == "installed node_modules (stopped this project's Metro first: pid 65260)")
        #expect(context.nodeModulesReinstalled)
    }

    @Test("a Metro is also stopped before a missing or half-installed node_modules is installed", arguments: [false, true])
    func stopsMetroBeforeFirstInstall(incomplete: Bool) async throws {
        let repo = try app()
        if incomplete { try repo.write("node_modules/.mobile-install.incomplete", "") }
        let runner = MetroStatus.StartingRunner(
            FakeProcessRunner(responses: ["yarn install --frozen-lockfile": .ok("")]), projectRoot: repo.root, earlierPID: 65260)
        var context = UpContext()

        _ = try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(),
            metroPort: 8081, metroGrace: .zero).run(&context)

        let sent = runner.log.all.map(\.description)
        #expect(try #require(sent.firstIndex(of: "kill -TERM 65260")) < #require(sent.firstIndex(of: "yarn install --frozen-lockfile")))
    }

    @Test("a manager that changes node_modules in place leaves Metro running")
    func keepsMetroForInPlaceInstall() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        let runner = FakeProcessRunner(responses: ["yarn install --frozen-lockfile": .ok("")])
        var context = UpContext()

        _ = try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(), metroPort: 8081).run(&context)

        #expect(runner.log.all.map(\.description) == ["yarn install --frozen-lockfile"])
    }

    @Test("setup and build stop no server")
    func keepsMetroWithoutPort() async throws {
        let repo = try app(lockfile: "package-lock.json")
        try repo.directory("node_modules")
        let runner = FakeProcessRunner(responses: ["npm ci": .ok("")])
        var context = UpContext()

        _ = try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs()).run(&context)

        #expect(runner.log.all.map(\.description) == ["npm ci"])
    }

    /// curl 28: it answers too slowly to say whose it is. It may be this project's, so the folder under it stays.
    @Test("a server that is not known to be this project's alone is not stopped, and node_modules stays", arguments: ["another", "slow", "shared"])
    func keepsOtherServers(_ server: String) async throws {
        let repo = try app(lockfile: "package-lock.json")
        try repo.directory("node_modules")
        let runner = FakeProcessRunner(responses: [
            MetroStatus.command: server == "slow" ? .failed(28, "")
                : .ok(MetroStatus.running(projectRoot: server == "another" ? URL(fileURLWithPath: "/elsewhere") : repo.root)),
            "lsof -nP -iTCP:8081 -sTCP:LISTEN -t": .ok("65260\n65261\n"),
            "npm ci": .ok(""),
        ])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(),
                metroPort: 8081, metroGrace: .zero).run(&context)
        }

        #expect(error?.summary.contains("port 8081") == true)
        #expect(!runner.log.all.contains { $0.executable == "kill" || $0.executable == "npm" })
        #expect(!FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
    }

    @Test("a Metro that ignores SIGTERM stops the run before node_modules is touched")
    func keepsNodeModulesUnderSurvivingMetro() async throws {
        let repo = try app(lockfile: "package-lock.json")
        try repo.directory("node_modules")
        let runner = MetroStatus.StartingRunner(
            FakeProcessRunner(responses: ["npm ci": .ok("")]), projectRoot: repo.root, earlierPID: 65260, ignoresTermination: true)
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(),
                metroPort: 8081, metroGrace: .zero).run(&context)
        }

        #expect(error?.summary.contains("still on 8081 after SIGTERM") == true)
        #expect(runner.log.first(matching: "npm ci") == nil)
        #expect(!FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
    }

    @Test("a run cancelled while Metro stops ends as cancelled, before node_modules is touched")
    func cancelledWhileStoppingMetro() async throws {
        let repo = try app(lockfile: "package-lock.json")
        try repo.directory("node_modules")
        let runner = CancellingMetroRunner(base: MetroStatus.StartingRunner(
            FakeProcessRunner(responses: ["npm ci": .ok("")]), projectRoot: repo.root, earlierPID: 65260))
        let stage = DependenciesStage(anchor: try anchor(repo), runner: runner, logs: try temporaryLogs(), metroPort: 8081, metroGrace: .zero)

        let report = await Task { await UpPipeline(stages: [stage]).run() }.value

        #expect(report.exitCode == 130)
        #expect(runner.base.log.first(matching: "npm ci") == nil)
    }

    @Test("without a lockfile an existing install keeps the presence fast path")
    func noLockfileKeepsPresenceFastPath() async throws {
        let repo = try FixtureRepo()
        try repo.write(
            "package.json",
            #"{"dependencies": {"react-native": "0.81.0"}, "packageManager": "yarn@4.0.0"}"#
        )
        try repo.directory("node_modules")
        let runner = FakeProcessRunner()
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .skipped)
        #expect(runner.log.all.isEmpty)
        #expect(!context.nodeModulesReinstalled)
    }

    /// Installing from a sub-package is how a workspace gets broken, so the lockfile's
    /// directory — not the anchor's — is where the install runs.
    @Test("in a monorepo the install runs at the workspace root")
    func monorepoRunsAtRoot() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"private": true}"#)
        try repo.write("pnpm-lock.yaml", "")
        try repo.write("packages/app/package.json", packageJSON)
        let runner = FakeProcessRunner(responses: ["pnpm install --frozen-lockfile": .ok("")])
        var context = UpContext()

        try await run(try anchor(repo, at: "packages/app"), runner, context: &context)

        let install = try #require(runner.log.first(matching: "pnpm install --frozen-lockfile"))
        #expect(install.workingDirectory?.path == repo.root.path)
    }

    /// A hoisted workspace is aligned once at its lockfile root, never from the
    /// member that may have no `node_modules` of its own.
    @Test("an installed monorepo is aligned at its workspace root")
    func monorepoAlignsAtRoot() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"private": true}"#)
        try repo.write("pnpm-lock.yaml", "")
        try repo.directory("node_modules")
        try repo.write("packages/app/package.json", packageJSON)
        let runner = FakeProcessRunner()
        var context = UpContext()

        let outcome = try await run(try anchor(repo, at: "packages/app"), runner, context: &context)

        #expect(outcome.status == .pass)
        let install = try #require(runner.log.first(matching: "pnpm install --frozen-lockfile"))
        #expect(install.workingDirectory?.path == repo.root.path)
    }

    @Test("no Pods directory means pod install runs in ios/")
    func installsPods() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "PODS:\n")
        let runner = FakeProcessRunner(responses: ["pod install": .ok("")])
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        let install = try #require(runner.log.first(matching: "pod install"))
        #expect(install.workingDirectory?.path == repo.url("ios").path)
    }

    @Test("Android dependency preparation never installs Pods or gems")
    func androidSkipsAppleDependencies() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: ["yarn install --frozen-lockfile": .ok("")])
        var context = UpContext()

        let outcome = try await DependenciesStage(
            anchor: try anchor(repo), runner: runner, includePods: false
        ).run(&context)

        #expect(outcome.status == .pass)
        #expect(runner.log.all.map(\.description) == ["yarn install --frozen-lockfile"])
    }

    /// The repo that made this a ticket: rainbow declares `bundle exec pod install`,
    /// and bundler refuses to run anything at all while a gem in the lock is missing
    /// — so on a fresh clone the pod install never starts (#59).
    @Test("gems the project declared are installed before the Pods that need them")
    func installsGemsBeforePods() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: [
            "bundle check": .failed(1, "The following gems are missing"),
            "bundle install": .ok(""),
            "bundle exec pod install": .ok(""),
        ])
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        #expect(outcome.detail == "installed node_modules and gems and Pods")
        let sent = runner.log.all.map(\.description)
        let gems = try #require(sent.firstIndex(of: "bundle install"))
        let pods = try #require(sent.firstIndex(of: "bundle exec pod install"))
        #expect(gems < pods)
        #expect(runner.log.first(matching: "bundle install")?.workingDirectory?.path == repo.root.path)
    }

    /// `bundle check` is bundler's own question about bundler's own files. When it
    /// says the gems are there, a `bundle install` would be tens of seconds spent to
    /// be told the same thing.
    @Test("gems already installed are not reinstalled")
    func skipsInstalledGems() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: [
            "bundle check": .ok("The Gemfile's dependencies are satisfied"),
            "bundle exec pod install": .ok(""),
        ])
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.detail == "installed node_modules and Pods")
        #expect(runner.log.all.map(\.description).contains("bundle install") == false)
    }

    /// A project that declared no gems is never asked about them.
    @Test("no Gemfile means bundler is never called")
    func noGemfile() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: ["pod install": .ok("")])
        var context = UpContext()

        _ = try await run(try anchor(repo), runner, context: &context)

        #expect(runner.log.all.map(\.description).contains { $0.hasPrefix("bundle") } == false)
    }

    @Test("a Gemfile without CocoaPods keeps the valid bare pod path")
    func unconfirmedGemfileUsesBarePod() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'fastlane'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: ["pod install": .ok("")])
        var context = UpContext()

        _ = try await run(try anchor(repo), runner, context: &context)

        #expect(runner.log.first(matching: "pod install") != nil)
        #expect(runner.log.all.map(\.description).contains { $0.hasPrefix("bundle") } == false)
    }

    /// The failure that started the ticket handed over a command that reproduced it.
    /// This one hands over the command that fixes it.
    @Test("a failed gem install stops the run with a line that actually installs them")
    func failedGemInstall() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let cause = "/bundler/definition.rb:599:in `materialize': "
            + "Could not find fastlane-2.232.1 in locally installed gems (Bundler::GemNotFound)"
        let backtrace = (1...13)
            .map { "from /bundler/setup.rb:\($0):in `setup'" }
            .joined(separator: "\n")
        let runner = FakeProcessRunner(responses: [
            "bundle check": .failed(1, "missing"),
            "bundle install": .failed(17, cause + "\n" + backtrace + "\n"),
        ])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context)
        }

        #expect(error?.summary == "installing gems failed")
        #expect(error?.observed == cause)
        #expect(error?.remediation.command == "cd \(repo.root.path) && bundle install")
        #expect(runner.log.all.map(\.description).contains("bundle exec pod install") == false)
    }

    /// A `bundle` that cannot run at all is not this stage's news: the pod install is
    /// about to run and says what it needs in its own words.
    @Test("a bundler that cannot be run leaves the pod install to speak")
    func bundlerMissing() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        var runner = FakeProcessRunner(responses: ["bundle exec pod install": .ok("")])
        runner.failures["bundle check"] = ProcessError.spawnFailed(
            command: "bundle check", underlying: FixtureMiss(command: "bundle")
        )
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.detail == "installed node_modules and Pods")
        #expect(runner.log.all.map(\.description).contains("bundle install") == false)
    }

    /// The repo that made this a ticket: mattermost-mobile's bare `pod install` dies
    /// on the New Architecture flag its own script sets, so a bare one here means the
    /// Pods never install at all (#48).
    @Test("a project that declares its pod install has that run instead of the bare one")
    func installsPodsWithTheDeclaredScript() async throws {
        let repo = try FixtureRepo()
        try repo.write(
            "package.json",
            #"""
            {
              "dependencies": {"react-native": "0.81.0"},
              "scripts": {"pod-install": "cd ios && RCT_NEW_ARCH_ENABLED=1 pod install"}
            }
            """#
        )
        try repo.write("yarn.lock", "")
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: ["yarn run pod-install": .ok("")])
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        let install = try #require(runner.log.first(matching: "yarn run pod-install"))
        // The script does its own `cd ios`; the manager runs where the manifest is.
        #expect(install.workingDirectory?.path == repo.root.path)
        #expect(runner.log.first(matching: "pod install") == nil)
    }

    /// The command a failure hands a human has to be the one that works. The old line
    /// (`cd ios && pod install`) hit the same wall `up` did, so following the screen
    /// led nowhere.
    @Test("a failed declared pod install hands back the declared command")
    func declaredPodInstallFailureRepeatsTheScript() async throws {
        let repo = try FixtureRepo()
        try repo.write(
            "package.json",
            #"""
            {
              "dependencies": {"react-native": "0.81.0"},
              "scripts": {"install-pods": "bundle exec pod install --repo-update"}
            }
            """#
        )
        try repo.write("yarn.lock", "")
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: [
            "yarn run install-pods": .failed(1, "[!] Invalid `Podfile` file\n")
        ])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context)
        }

        #expect(error?.remediation.command == "cd \(repo.root.path) && yarn run install-pods")
        // And what chose it: `yarn run install-pods` says less about itself than the
        // `pod install` it replaced, so the declaration comes with it (ADR-0003).
        #expect(error?.remediation.summary.contains("scripts.install-pods") == true)
    }

    /// CocoaPods' own rule, byte for byte: the manifest it wrote next to `Pods/` has
    /// to be the lock it was built from.
    @Test("a manifest that matches the lock skips pod install")
    func skipsPods() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "PODS:\n  - React (0.81.0)\n")
        try repo.write("ios/Pods/Manifest.lock", "PODS:\n  - React (0.81.0)\n")
        let runner = FakeProcessRunner()
        var context = UpContext()

        let outcome = try await run(try anchor(repo), runner, context: &context)

        #expect(outcome.status == .pass)
        #expect(runner.log.first(matching: "yarn install --frozen-lockfile") != nil)
        #expect(runner.log.first(matching: "pod install") == nil)
    }

    @Test("a manifest that disagrees with the lock reinstalls the Pods")
    func staleManifest() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "PODS:\n  - React (0.81.0)\n")
        try repo.write("ios/Pods/Manifest.lock", "PODS:\n  - React (0.80.0)\n")
        let runner = FakeProcessRunner(responses: ["pod install": .ok("")])
        var context = UpContext()

        #expect(try await run(try anchor(repo), runner, context: &context).status == .pass)
        #expect(runner.log.first(matching: "pod install") != nil)
    }

    /// A project that does not use CocoaPods is not punished for it.
    @Test("no Podfile means CocoaPods is never touched")
    func noPodfile() async throws {
        let repo = try app()
        try repo.directory("node_modules")
        try repo.directory("ios")
        let runner = FakeProcessRunner()
        var context = UpContext()

        #expect(try await run(try anchor(repo), runner, context: &context).status == .pass)
        #expect(runner.log.first(matching: "yarn install --frozen-lockfile") != nil)
        #expect(runner.log.all.map(\.description).contains { $0.contains("pod") } == false)
    }

    /// Both halves in one run, which is exactly what a fresh clone looks like.
    @Test("a fresh clone installs node_modules and Pods in that order")
    func installsBoth() async throws {
        let repo = try app()
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: [
            "yarn install --frozen-lockfile": .ok(""),
            "pod install": .ok(""),
        ])
        var context = UpContext()

        #expect(try await run(try anchor(repo), runner, context: &context).status == .pass)
        #expect(runner.log.all.map(\.description) == ["yarn install --frozen-lockfile", "pod install"])
    }

    /// exit 1, not exit 2: a project whose dependencies will not install is the
    /// project's problem, and it comes with the line to run by hand.
    @Test("an install that fails is a domain failure with the command to repeat")
    func installFailure() async throws {
        let repo = try app()
        let cause = "➤ YN0000: Error: Couldn't find package"
        let status = (1...13).map { "➤ YN0000: Completed step \($0)" }.joined(separator: "\n")
        let runner = FakeProcessRunner(responses: [
            "yarn install --frozen-lockfile": .failed(1, cause + "\n" + status + "\n")
        ])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context)
        }

        #expect(error?.summary.contains("node_modules") == true)
        #expect(error?.observed == cause)
        #expect(error?.remediation.command == "yarn install --frozen-lockfile")
    }

    @Test("partial node_modules from a failed install is retried on the next run")
    func retriesAfterPartialNodeInstall() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"private": true}"#)
        try repo.write("yarn.lock", "")
        try repo.write("packages/one/package.json", packageJSON)
        try repo.write("packages/two/package.json", packageJSON)
        let first = try anchor(repo, at: "packages/one")
        let sibling = try anchor(repo, at: "packages/two")
        let failed = FakeProcessRunner(responses: [
            "yarn install --frozen-lockfile": .failed(2, "preinstall failed")
        ])
        var context = UpContext()

        await #expect(throws: DomainError.self) {
            try await run(first, failed, context: &context)
        }
        try repo.directory("node_modules")

        let retry = FakeProcessRunner(responses: ["yarn install --frozen-lockfile": .ok("")])
        let outcome = try await run(sibling, retry, context: &context)

        #expect(outcome.status == .pass)
        #expect(retry.log.first(matching: "yarn install --frozen-lockfile") != nil)

        let settled = FakeProcessRunner()
        #expect(try await run(first, settled, context: &context).status == .pass)
        #expect(settled.log.first(matching: "yarn install --frozen-lockfile") != nil)
    }

    @Test("an npm failure shows its error rather than later warnings")
    func observedPrefersNPMError() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", packageJSON)
        try repo.write("package-lock.json", "")
        let cause = "npm error code ENOTFOUND"
        let warnings = (1...13).map { "npm warn deprecated thing@\($0)" }.joined(separator: "\n")
        let runner = FakeProcessRunner(responses: [
            "npm ci": .failed(1, cause + "\n" + warnings + "\n")
        ])
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context)
        }

        #expect(error?.observed == cause)
    }

    /// The ten lines that fit are not the fix — the file is. Both measured failures
    /// put the reason above a page of the installer's own noise: npm's `[failed]` line
    /// under twenty deprecation warnings, and pod's under mise installing a node (#49).
    @Test("a failed install names the log file its whole output was streamed to")
    func failureNamesLog() async throws {
        let repo = try app()
        let warnings = (1...20).map { "npm warn deprecated thing@\($0)" }.joined(separator: "\n")
        let runner = FakeProcessRunner(responses: [
            "yarn install --frozen-lockfile": FakeProcessRunner.Response(
                status: .exited(1),
                standardOutput: "'pod' binary 1.16.1 [failed]\n" + warnings + "\n"
            )
        ])
        let logs = try temporaryLogs()
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context, logs: logs)
        }

        let file = try logs.url("node_modules-install.log")
        #expect(error?.remediation.summary.contains(file.path) == true)
        #expect(
            try #require(runner.log.first(matching: "yarn install --frozen-lockfile")).output
                == .streamed(to: file)
        )
        // Still the last ten — and they are still the warnings, which is exactly why
        // the path above them has to be there.
        let observed = try #require(error?.observed)
        #expect(observed.split(separator: "\n").count == 10)
        #expect(observed.contains("[failed]") == false)
    }

    /// The log is named after what is being installed, not after the installer, so a
    /// run that does both leaves two files rather than the second overwriting the
    /// first. A declared pod install makes that the only naming that works: both
    /// halves of this stage then run through the same `yarn`.
    @Test("a failed pod install names the Pods log, not the node one")
    func podFailureNamesItsOwnLog() async throws {
        let repo = try FixtureRepo()
        try repo.write(
            "package.json",
            #"""
            {
              "dependencies": {"react-native": "0.81.0"},
              "scripts": {"pod-install": "cd ios && pod install"}
            }
            """#
        )
        try repo.write("yarn.lock", "")
        try repo.directory("node_modules")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        let runner = FakeProcessRunner(responses: [
            "yarn run pod-install": .failed(
                1, "[!] CocoaPods could not find compatible versions for pod \"React\"\n"
            )
        ])
        let logs = try temporaryLogs()
        var context = UpContext()

        let error = await #expect(throws: DomainError.self) {
            try await run(try anchor(repo), runner, context: &context, logs: logs)
        }

        #expect(error?.remediation.summary.contains(try logs.url("Pods-install.log").path) == true)
        #expect(error?.remediation.summary.contains("node_modules-install.log") == false)
        #expect(error?.observed?.contains("could not find compatible versions") == true)
    }

    /// The other exit code: a runner that could not start the install at all is the
    /// machine's problem, and it must not be dressed up as the project's.
    @Test("an install that could not be started stays an infrastructure failure")
    func toolFailure() async throws {
        let repo = try app()
        let runner = FakeProcessRunner(failures: [
            "yarn install --frozen-lockfile": ProcessError.timedOut(
                command: "yarn install --frozen-lockfile", timeout: .seconds(30)
            )
        ])
        var context = UpContext()

        await #expect(throws: ProcessError.self) {
            try await run(try anchor(repo), runner, context: &context)
        }
    }
}
