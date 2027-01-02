import Core
import Foundation
import TestSupport
import Testing

@testable import SimulatorKit

private let developerDirectory = "/Applications/Xcode.app/Contents/Developer"
private let bootedUDID = "61DECACB-3D94-4748-B5A2-E7A1EB97E6D5"
private let builtApp = "/Users/USER/Library/Developer/Xcode/DerivedData/"
    + "MyApp-havbflbgvamctbaxyteuotyyandn/Build/Products/Debug-iphonesimulator/MyApp.app"
private let builtBundleID = "com.example.MyApp"

/// A clone that has already been through an `up`: dependencies installed, and the
/// machine's simulator booted. Everything the second run is supposed to skip.
private func settledProject() throws -> FixtureRepo {
    let repo = try FixtureRepo()
    try repo.write("package.json", #"{"dependencies": {"react-native": "0.81.0"}}"#)
    try repo.write("yarn.lock", "")
    try repo.directory("node_modules")
    try repo.directory("ios/MyApp.xcodeproj")
    return repo
}

private func destination(_ repo: FixtureRepo) throws -> String {
    "-project \(repo.url("ios/MyApp.xcodeproj").path) -scheme MyApp -configuration Debug "
        + "-destination platform=iOS Simulator,id=\(bootedUDID) -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
}

private func buildCommand(_ repo: FixtureRepo) throws -> String { "xcodebuild \(try destination(repo)) build" }
private let installCommand = "xcrun simctl install \(bootedUDID) \(builtApp)"
private let terminateCommand = "xcrun simctl terminate \(bootedUDID) \(builtBundleID)"
private let launchCommand = "xcrun simctl launch \(bootedUDID) \(builtBundleID)"

/// Every command the seven stages send on a clean run, answered with the machine's
/// own captured output wherever there is a fixture for it.
private func runner(_ repo: FixtureRepo) throws -> FakeProcessRunner {
    FakeProcessRunner(responses: [
        // validate
        "xcode-select -p": .ok(developerDirectory + "\n"),
        "xcodebuild -version": .ok(try Fixture.text("xcodebuild-version.stdout.txt")),
        "xcodebuild -checkFirstLaunchStatus": .ok(""),
        "xcrun simctl list runtimes -j": .ok(try Fixture.text("simctl-list-runtimes.stdout.json")),
        "node --version": .ok("v22.14.0\n"),
        "yarn --version": .ok("1.22.22\n"),
        // dependencies — the lockfile is aligned even when node_modules exists
        "yarn install --frozen-lockfile": .ok(""),
        // device — the captured list has this machine's one simulator, booted
        "xcrun simctl list devices -j": .ok(try Fixture.text("simctl-list-devices.stdout.json")),
        // metro — this project's own, named by the header `/status` carries
        MetroStatus.command: .ok(MetroStatus.running(projectRoot: repo.root)),
        // build
        "xcodebuild -list -json -project \(repo.url("ios/MyApp.xcodeproj").path)": .ok(
            #"{"project": {"name": "MyApp", "schemes": ["MyApp"]}}"#
        ),
        try buildCommand(repo): .ok("** BUILD SUCCEEDED **\n"),
        "xcodebuild -showBuildSettings -json \(try destination(repo))": .ok(
            try Fixture.text("xcodebuild-showbuildsettings.stdout.json")
        ),
        // install / launch
        installCommand: .ok(""),
        terminateCommand: .ok(""),
        launchCommand: .ok(try Fixture.text("simctl-launch.stdout.txt")),
    ])
}

private func pipeline(
    _ repo: FixtureRepo,
    _ runner: FakeProcessRunner,
    workflow: IOSWorkflow = .up,
    projectRunner: (any ProcessRunner)? = nil,
    from workingDirectory: URL? = nil
) -> UpPipeline {
    let projectRunner = projectRunner ?? runner
    let workingDirectory = workingDirectory ?? repo.root
    let anchor = ProjectAnchor.detect(from: workingDirectory)!
    let config = ConfigContext.detect(anchor: anchor, workingDirectory: workingDirectory)
    let lookup = MatrixLookup.resolve(anchor: anchor, config: config.configuration)
    let locator = XcodeLocator(runner: runner, developerDirOverride: nil)
    return UpPipeline(
        stages: iOSStages(
            workflow: workflow,
            anchor: anchor,
            doctor: DoctorEngine(
                checks: iOSChecks(lookup: lookup, runner: runner, locator: locator)
                    + configChecks(context: config, lookup: lookup, runner: runner, locator: locator)
                    + anchor.checks(runner: projectRunner, context: config)
            ),
            config: config,
            lookup: lookup,
            hostRunner: runner,
            projectRunner: projectRunner,
            locator: locator,
            // The wait exists for a human watching the screen; a test would only spend
            // three seconds per run on it.
            readinessWait: .zero,
            note: { _ in }
        )
    )
}

/// Everything under the repo, so a stage that wrote into it is caught by name.
private func contents(of repo: FixtureRepo) -> Set<String> {
    let files = FileManager.default.enumerator(atPath: repo.root.path)?.allObjects as? [String] ?? []
    return Set(files)
}

@Suite("up pipeline on iOS")
struct IOSUpStagesTests {
    @Test("unfinished Xcode setup stops build and up before dependency installation", arguments: [IOSWorkflow.build, IOSWorkflow.up])
    func incompleteXcode(workflow: IOSWorkflow) async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        runner.responses["xcodebuild -checkFirstLaunchStatus"] = .failed(1, "additional system content needs installation")
        let report = await pipeline(repo, runner, workflow: workflow).run()
        #expect(report.exitCode == 1)
        #expect(report.stages.map(\.id) == ["validate"])
        #expect(runner.log.spawned.isEmpty)
        #expect(!runner.log.all.contains { $0.arguments.contains("-runFirstLaunch") || $0.description == "yarn install --frozen-lockfile" })
    }

    /// The whole North Star in one assertion: a settled project goes through all
    /// seven stages and the run ends with the app launched and exit 0.
    @Test("the seven stages run in order and the run ends with the app launched")
    func allSeven() async throws {
        let repo = try settledProject()
        let runner = try runner(repo)

        let report = await pipeline(repo, runner).run()

        #expect(
            report.stages.map(\.id) == [
                "validate", "dependencies", "device", "metro", "build", "install", "launch",
            ]
        )
        #expect(report.exitCode == 0)
        #expect(report.context.device?.udid == bootedUDID)
        #expect(report.context.product?.bundleIdentifier == builtBundleID)
        #expect(report.context.metro?.state == .reused)
        #expect(report.context.appPid == 3538)
    }

    @Test("build selects a shutdown destination without boot, Metro, install, or launch")
    func buildStopsAfterCompilation() async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        runner.responses["xcrun simctl list devices -j"] = .ok(
            try Fixture.text("simctl-list-devices.stdout.json").replacingOccurrences(of: "Booted", with: "Shutdown")
        )
        runner.responses["xcrun simctl bootstatus \(bootedUDID) -b"] = .ok("")

        let report = await pipeline(repo, runner, workflow: .build).run()

        #expect(report.exitCode == 0)
        #expect(report.stages.map(\.id) == ["validate", "dependencies", "device", "build"])
        #expect(report.context.buildLog != nil)
        #expect(report.context.product?.bundleIdentifier == builtBundleID)
        #expect(report.context.metro == nil)
        #expect(report.context.appPid == nil)
        let sent = runner.log.all.map(\.description)
        #expect(sent.contains(MetroStatus.command) == false)
        #expect(sent.contains(installCommand) == false)
        #expect(sent.contains(terminateCommand) == false)
        #expect(sent.contains(launchCommand) == false)
        #expect(!runner.log.all.contains { $0.arguments.contains("bootstatus") || $0.arguments.contains("boot") })
        #expect(report.context.device?.udid == bootedUDID)
        #expect(runner.log.spawned.isEmpty)
        #expect(try InstallRecord.read(from: RunLogs(project: repo.root)) == nil)
    }

    @Test("up still boots its selected shutdown destination before installation and launch")
    func upBootsShutdownDevice() async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        runner.responses["xcrun simctl list devices -j"] = .ok(
            try Fixture.text("simctl-list-devices.stdout.json").replacingOccurrences(of: "Booted", with: "Shutdown")
        )
        let boot = "xcrun simctl bootstatus \(bootedUDID) -b"
        runner.responses[boot] = .ok("")

        let report = await pipeline(repo, runner).run()

        #expect(report.exitCode == 0)
        #expect(report.context.device?.udid == bootedUDID)
        #expect(report.context.appPid == 3538)
        let commands = runner.log.all.map(\.description)
        #expect(commands.filter { $0 == boot }.count == 1)
        let bootIndex = try #require(commands.firstIndex(of: boot))
        #expect(bootIndex < (try #require(commands.firstIndex(of: installCommand))))
        #expect(bootIndex < (try #require(commands.firstIndex(of: launchCommand))))
    }

    @Test("Bundler repair runs after validation before Pods on a fresh checkout")
    func bundlerRepairBeforePods() async throws {
        let repo = try settledProject()
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        var runner = try runner(repo)
        runner.responses["bundle exec pod --version"] = .failed(
            1, "Could not find cocoapods-1.16.1 in locally installed gems"
        )
        runner.responses["bundle check"] = .failed(1, "The following gems are missing")
        runner.responses["bundle install"] = .ok("")
        runner.responses["bundle exec pod install"] = .ok("")

        let report = await pipeline(repo, runner).run()

        #expect(report.exitCode == 0)
        let validation = try #require(report.context.validation)
        #expect(validation.checks.first { $0.id == "cocoapods.version" }?.status == .warning)
        let sent = runner.log.all.map(\.description)
        let check = try #require(sent.firstIndex(of: "bundle exec pod --version"))
        let gems = try #require(sent.firstIndex(of: "bundle install"))
        let pods = try #require(sent.firstIndex(of: "bundle exec pod install"))
        #expect(check < gems)
        #expect(gems < pods)
    }

    /// Running again over a Metro that is already up: the app must not be launched against one whose modules were deleted.
    @Test("an npm project run again gets a new Metro after its dependencies are reinstalled")
    func rerunReplacesMetro() async throws {
        let repo = try settledProject()
        try FileManager.default.removeItem(at: repo.url("yarn.lock"))
        try repo.write("package-lock.json", "{}")
        var fixtures = try runner(repo)
        fixtures.responses["npm --version"] = .ok("10.9.2\n")
        fixtures.responses["npm ci"] = .ok("")
        let project = MetroStatus.StartingRunner(fixtures, projectRoot: repo.root, earlierPID: 65260)

        let report = await pipeline(repo, fixtures, projectRunner: project).run()

        #expect(report.exitCode == 0, Comment(rawValue: report.failure?.message ?? ""))
        #expect(report.context.metro?.state == .spawned)
        #expect(report.context.metro?.listenerPid == 70947)
        let sent = fixtures.log.all.map(\.description)
        let order = ["kill -TERM 65260", "npm ci", "npm start", launchCommand].map { sent.firstIndex(of: $0) }
        #expect(!order.contains(nil))
        #expect(order.compactMap { $0 } == order.compactMap { $0 }.sorted())
    }

    @Test("stage composition keeps host and project commands in their own environments")
    func runnerSelection() async throws {
        let repo = try settledProject()
        try FileManager.default.removeItem(at: repo.url("node_modules"))
        let fixtures = try runner(repo)
        let host = FakeProcessRunner(responses: fixtures.responses)
        var project = FakeProcessRunner(responses: fixtures.responses)
        project.responses["yarn install --frozen-lockfile"] = .ok("")
        project.responses[MetroStatus.command] = .failed(7, "")
        let startingProject = MetroStatus.StartingRunner(project, projectRoot: repo.root, listenerPID: 9876)

        let report = await pipeline(repo, host, projectRunner: startingProject).run()

        #expect(report.exitCode == 0)
        let hostCommands = host.log.all.map(\.description)
        let projectCommands = project.log.all.map(\.description)
        #expect(projectCommands.contains("yarn install --frozen-lockfile"))
        #expect(projectCommands.contains(MetroStatus.command))
        #expect(projectCommands.contains(try buildCommand(repo)))
        #expect(!hostCommands.contains("yarn install --frozen-lockfile"))
        #expect(!hostCommands.contains(try buildCommand(repo)))
        #expect(hostCommands.contains(installCommand))
        #expect(hostCommands.contains(launchCommand))
        #expect(!projectCommands.contains { $0.hasPrefix("xcrun simctl") })
        #expect(host.log.spawned.isEmpty)
        #expect(project.log.spawned.first?.command.description == "yarn start")
        #expect(
            project.log.first(matching: try buildCommand(repo))?.environment["DEVELOPER_DIR"]
                == developerDirectory
        )
    }

    @Test("an undecided scheme fails validation before Metro starts")
    func undecidedSchemeStopsAtValidation() async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        let schemeList = "xcodebuild -list -json -project \(repo.url("ios/MyApp.xcodeproj").path)"
        runner.responses[schemeList] = .ok(
            #"{"project": {"name": "MyApp", "schemes": ["MyApp", "MyApp-tvOS"]}}"#
        )
        runner.responses[MetroStatus.command] = .failed(7, "")

        let report = await pipeline(repo, runner).run()

        #expect(report.exitCode == 1)
        #expect(report.stages.map(\.id) == ["validate"])
        #expect(report.context.validation?.checks.first { $0.id == "config.values" }?.status == .error)
        #expect(runner.log.all.map(\.description).contains(MetroStatus.command) == false)
        #expect(runner.log.spawned.isEmpty)
    }

    @Test("a misplaced mobile.yml warning does not stop up")
    func strayConfigWarningPassesValidation() async throws {
        let repo = try settledProject()
        try repo.write("ios/mobile.yml", "ios:\n  scheme: MyApp\n")
        let runner = try runner(repo)

        let report = await pipeline(repo, runner, from: repo.url("ios")).run()

        #expect(report.exitCode == 0)
        #expect(report.context.validation?.checks.first { $0.id == "config.values" }?.status == .warning)
        #expect(report.stages.map(\.id).last == "launch")
    }

    /// "Run it again" revalidates the committed lockfile, but still avoids simulator
    /// boot and a second Metro while relaunching the code it just built.
    @Test("a second run realigns dependencies and launches the app again")
    func rerunRealignsAndRelaunches() async throws {
        let repo = try settledProject()
        let runner = try runner(repo)

        _ = await pipeline(repo, runner).run()
        let second = await pipeline(repo, runner).run()

        #expect(second.exitCode == 0)
        let skipped = second.stages.filter { $0.status == .skipped }.map(\.id)
        #expect(skipped == ["device", "metro"])
        // Dependencies were checked twice; nothing was rebooted and no second Metro started.
        let sent = runner.log.all.map(\.description)
        #expect(sent.contains { $0.contains("bootstatus") } == false)
        #expect(sent.filter { $0 == "yarn install --frozen-lockfile" }.count == 2)
        #expect(runner.log.spawned.isEmpty)
        // Launch, on the other hand, went out on both runs.
        #expect(sent.filter { $0 == launchCommand }.count == 2)
        #expect(sent.filter { $0 == terminateCommand }.count == 2)
        #expect(second.context.appPid == 3538)
    }

    /// No cache, no state file, no lock of mobile's own: each stage is cheap enough to
    /// repeat that none is needed, which is what makes the invalidation bugs
    /// impossible rather than handled.
    ///
    /// The project directory is what this checks, because it is the only place such a
    /// file could be both written and read back per checkout. Run logs go to the
    /// system temporary directory on purpose (`RunLogs`) and are named in the output.
    @Test("a run leaves nothing of mobile's own behind in the project")
    func writesNothingIntoTheProject() async throws {
        let repo = try settledProject()
        let runner = try runner(repo)
        let before = contents(of: repo)

        _ = await pipeline(repo, runner).run()

        #expect(contents(of: repo) == before)
    }

    /// The project's problem exits 1, and the stages behind the failure never ran —
    /// which is the only way "it stopped" can be observed from outside.
    @Test("a failed build stops before install and exits 1")
    func domainFailureExitsOne() async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        runner.responses[try buildCommand(repo)] = .failed(65, "error: no such module 'React'\n")

        let report = await pipeline(repo, runner).run()

        #expect(report.exitCode == 1)
        #expect(report.stages.map(\.id).last == "build")
        let sent = runner.log.all.map(\.description)
        #expect(sent.contains(installCommand) == false)
        #expect(sent.contains(launchCommand) == false)
        // Failure is not rollback: the booted simulator is the next run's head start.
        #expect(sent.contains { $0.contains("shutdown") || $0.contains("uninstall") } == false)
    }

    /// The other axis: a tool that could not be run at all is not the project's
    /// fault, and a script separates the two by exit code alone.
    @Test("a process that cannot be run at all exits 2")
    func toolFailureExitsTwo() async throws {
        let repo = try settledProject()
        var runner = try runner(repo)
        runner.failures[installCommand] = ProcessError.timedOut(
            command: installCommand, timeout: .seconds(120)
        )

        let report = await pipeline(repo, runner).run()

        #expect(report.exitCode == 2)
        #expect(report.failure?.message.contains("install") == true)
        #expect(runner.log.all.map(\.description).contains(launchCommand) == false)
    }
}

@Suite("iOS up gate for managed Expo")
struct ManagedExpoGateTests {
    @Test("up stops on a managed Expo app and names prebuild; an app with ios/ is not stopped")
    func prebuildStopsUp() async throws {
        let managed = try FixtureRepo()
        try managed.write("package.json", #"{"dependencies": {"expo": "~54.0.0", "react-native": "0.81.4"}}"#)
        let prebuilt = try FixtureRepo()
        try prebuilt.write("package.json", #"{"dependencies": {"expo": "~54.0.0", "react-native": "0.81.4"}}"#)
        try prebuilt.directory("ios")
        try prebuilt.directory("node_modules")

        var outcomes: [Bool] = []
        for repo in [managed, prebuilt] {
            let anchor = try #require(ProjectAnchor.detect(from: repo.root))
            let result = CheckResult(
                id: "project.detected", category: "Project", title: "",
                outcome: try await ProjectDetectedCheck(anchor: anchor).run())
            outcomes.append(IOSWorkflowValidation.promotesToError(result))
        }

        #expect(outcomes == [true, false])
    }
}
