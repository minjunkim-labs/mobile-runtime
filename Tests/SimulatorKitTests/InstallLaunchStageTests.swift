import Core
import Foundation
import TestSupport
import Testing

@testable import SimulatorKit

private let developerDirectory = "/Applications/Xcode.app/Contents/Developer"
private let udid = "61DECACB-3D94-4748-B5A2-E7A1EB97E6D5"
private let app = "/Users/USER/Library/Developer/Xcode/DerivedData/MyApp-abc/Build/Products/"
    + "Debug-iphonesimulator/MyApp.app"
private let bundleID = "com.example.MyApp"

private let installCommand = "xcrun simctl install \(udid) \(app)"
private let terminateCommand = "xcrun simctl terminate \(udid) \(bundleID)"
private let launchCommand = "xcrun simctl launch \(udid) \(bundleID)"

/// The context as the pipeline hands it over: `device` and `build` have both run.
private func afterBuild() -> UpContext {
    var context = UpContext()
    context.device = SelectedDevice(name: "iPhone 17 Pro", udid: udid, runtime: "26.5")
    context.product = BuiltProduct(path: app, bundleIdentifier: bundleID)
    return context
}

/// Whatever the scenario answers, plus the two commands the located Xcode costs.
private func runner(_ responses: [String: FakeProcessRunner.Response]) -> FakeProcessRunner {
    FakeProcessRunner(
        responses: responses.merging([
            "xcode-select -p": .ok(developerDirectory + "\n"),
            "xcodebuild -version": .ok("Xcode 26.6\nBuild version 17F113\n"),
        ]) { scenario, _ in scenario }
    )
}

private func locator(_ runner: FakeProcessRunner) -> XcodeLocator {
    XcodeLocator(runner: runner, developerDirOverride: nil)
}

private func install(_ runner: FakeProcessRunner, logs: RunLogs? = nil) throws -> InstallStage {
    InstallStage(runner: runner, locator: locator(runner), logs: try logs ?? RunLogs.temporary())
}

@Suite("install stage")
struct InstallStageTests {
    @Test("a missing live input identity blocks install before any tool")
    func missingInstallIdentity() async throws {
        let repo = try FixtureRepo()
        let logs = RunLogs(project: repo.url("missing-input"), temporaryDirectory: try repo.directory("outputs"))
        let runner = runner([installCommand: .ok("")])
        var context = afterBuild()

        await #expect(throws: (any Error).self) { try await install(runner, logs: logs).run(&context) }

        #expect(runner.log.all.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: logs.directory.path))
    }

    /// simctl replaces the bundle in place. Uninstalling first would take the app's
    /// data with it — a logged-in session is not this stage's to throw away.
    @Test("the app is installed straight over whatever is already there")
    func installsOverTheOldOne() async throws {
        let runner = runner([installCommand: .ok("")])
        var context = afterBuild()

        let outcome = try await install(runner).run(&context)

        #expect(outcome.status == .pass)
        let install = try #require(runner.log.first(matching: installCommand))
        #expect(install.environment["DEVELOPER_DIR"] == developerDirectory)
        let sent = runner.log.all.map(\.description)
        #expect(sent.contains { $0.contains("uninstall") || $0.contains("erase") } == false)
    }

    /// The first moment both halves of "which app, on which device" are settled, and
    /// the only path `down` has to them afterwards — a simulator cannot be asked.
    @Test("a finished install leaves the record down reads")
    func writesTheInstallRecord() async throws {
        let runner = runner([installCommand: .ok("")])
        let logs = try RunLogs.temporary()
        var context = afterBuild()

        _ = try await install(runner, logs: logs).run(&context)

        let record = try #require(try InstallRecord.read(from: logs))
        #expect(record.udid == udid)
        #expect(record.bundleId == bundleID)
    }

    @Test("a refused install stops the run with what simctl said and a line to repeat it")
    func refused() async throws {
        let runner = runner([
            installCommand: .failed(2, try Fixture.text("simctl-install-missing.stderr.txt"))
        ])
        var context = afterBuild()

        let error = await #expect(throws: DomainError.self) {
            try await install(runner).run(&context)
        }

        #expect(error?.summary.contains("iPhone 17 Pro") == true)
        #expect(error?.observed?.contains("No such file or directory") == true)
        #expect(error?.remediation.command == installCommand)
    }

    /// The pipeline runs `device` and `build` first. Reaching here without either is
    /// mobile's own bug, so it must not land on the project's exit code.
    @Test("installing before there is anything to install is a tool failure")
    func withoutAProduct() async throws {
        let runner = runner([:])
        var context = UpContext()

        await #expect(throws: ToolUnavailable.self) {
            try await install(runner).run(&context)
        }
    }
}

@Suite("launch stage")
struct LaunchStageTests {
    private let project = URL(fileURLWithPath: "/Users/USER/MyApp")

    private func stage(
        _ runner: FakeProcessRunner,
        metroRunner: FakeProcessRunner? = nil,
        readinessWait: Duration = .zero
    ) -> LaunchStage {
        LaunchStage(
            project: project,
            runner: runner,
            metroRunner: metroRunner,
            locator: locator(runner),
            readinessWait: readinessWait
        )
    }

    private func launching(_ output: String = "com.example.MyApp: 3538\n") -> FakeProcessRunner {
        runner([terminateCommand: .ok(""), launchCommand: .ok(output)])
    }

    /// `simctl launch` on an app that is already running hands back the old
    /// instance's pid without restarting it, so the guarantee `up` sells — what is
    /// on screen is the code just built — is bought by the terminate before it.
    @Test("the running instance is terminated before the new one is launched")
    func terminatesFirst() async throws {
        let runner = launching()
        var context = afterBuild()

        let outcome = try await stage(runner).run(&context)

        #expect(outcome.status == .pass)
        let simctl = runner.log.all.map(\.description).filter { $0.contains("simctl") }
        #expect(simctl == [terminateCommand, launchCommand])
    }

    /// "The app was not running" is exit 3 with a paragraph about it, and it is the
    /// ordinary case on a first run — not a reason to stop.
    @Test("a terminate simctl refused does not stop the launch")
    func terminateFailureIsIgnored() async throws {
        let runner = runner([
            terminateCommand: .failed(3, try Fixture.text("simctl-terminate-none.stderr.txt")),
            launchCommand: .ok(try Fixture.text("simctl-launch.stdout.txt")),
        ])
        var context = afterBuild()

        #expect(try await stage(runner).run(&context).status == .pass)
        #expect(context.appPid == 3538)
    }

    /// The other half of ignoring it: a terminate that could not be run at all is
    /// still not news, and it must not become the run's exit 2.
    @Test("a terminate that could not run at all does not stop the launch either")
    func terminateToolFailureIsIgnored() async throws {
        var runner = launching()
        runner.failures[terminateCommand] = ProcessError.timedOut(
            command: terminateCommand, timeout: .seconds(30)
        )
        var context = afterBuild()

        #expect(try await stage(runner).run(&context).status == .pass)
    }

    /// The pid is simctl's own — `com.example.MyApp: 3538` — so a script can go on
    /// from where `up` stopped without looking the app up again.
    @Test("the pid comes off simctl's line and reaches the context")
    func pid() async throws {
        let runner = launching(try Fixture.text("simctl-launch.stdout.txt"))
        var context = afterBuild()

        let outcome = try await stage(runner).run(&context)

        #expect(context.appPid == 3538)
        #expect(outcome.detail?.contains("3538") == true)
        #expect(outcome.detail?.contains(bundleID) == true)
    }

    @Test("a launch simctl refused stops the run")
    func refused() async throws {
        let runner = runner([
            terminateCommand: .ok(""),
            launchCommand: .failed(4, try Fixture.text("simctl-launch-missing.stderr.txt")),
        ])
        var context = afterBuild()

        let error = await #expect(throws: DomainError.self) {
            try await stage(runner).run(&context)
        }

        #expect(error?.observed?.contains("failed to launch") == true)
        #expect(error?.remediation.command == launchCommand)
        #expect(context.appPid == nil)
    }

    /// Not a project problem: simctl said it started the app, and the pid `up`
    /// promises to report is missing from its answer.
    @Test("a launch that prints no pid is a tool failure")
    func noPID() async throws {
        let runner = launching("")
        var context = afterBuild()

        await #expect(throws: ToolUnavailable.self) {
            try await stage(runner).run(&context)
        }
    }

    @Test("launching before there is anything to launch is a tool failure")
    func withoutAProduct() async throws {
        let runner = launching()
        var context = UpContext()

        await #expect(throws: ToolUnavailable.self) {
            try await stage(runner).run(&context)
        }
    }

    @Test("a completed Metro bundle marker lets launch finish without a wall-clock wait")
    func completedBundleIsReady() async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        _ = logs.write(" BUNDLE ./index.js 100.0% (4050/4050)\n", to: "metro.log")
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: try logs.url("metro.log").path)

        let outcome = try await stage(runner).run(&context)

        #expect(outcome.detail?.contains("still bundling") == false)
    }

    @Test("an app connection marker lets launch finish without a wall-clock wait")
    func appConnectionIsReady() async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        _ = logs.write(
            " LOG  Running \"MyApp\" with {\"rootTag\":1,\"initialProps\":{}}\n",
            to: "metro.log"
        )
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: try logs.url("metro.log").path)

        let outcome = try await stage(runner).run(&context)

        #expect(outcome.detail?.contains("still bundling") == false)
    }

    @Test("a forced-color Metro success marker finishes launch without the readiness timeout")
    func coloredBundleCompletion() async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        // Metro 0.84.3 TerminalReporter uses green/inverse/bold for bundle_build_done.
        // Unlike its progress updates, the completed frame has no percentage.
        let logFile = try #require(logs.write(
            "\u{1b}[32m\u{1b}[7m\u{1b}[1m BUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js\n",
            to: "metro.log"
        ))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let started = ContinuousClock.now
        let outcome = try await stage(runner, readinessWait: .seconds(1)).run(&context)
        let elapsed = started.duration(to: .now)

        #expect(outcome.status == .pass)
        #expect(outcome.detail?.contains("still bundling") == false)
        #expect(elapsed < .milliseconds(500))
    }

    /// Expo's reporter never prints a BUNDLE label, so a loaded app waited out the whole timeout.
    @Test("Expo's finished iOS bundle finishes launch without the readiness timeout", arguments: [
        "iOS Bundled 256ms index.js (715 modules)\n",
        "\u{1b}[32m\u{1b}[1miOS \u{1b}[22mBundled \u{1b}[39m256ms\u{1b}[0m\u{1b}[2m index.js (715 modules)\u{1b}[22m\u{1b}[0m\n",
        "iOS Bundling failed 90ms index.js (12 modules)\niOS Bundled 256ms index.js (715 modules)\n",
    ])
    func expoBundleIsReady(_ text: String) async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        let logFile = try #require(logs.write(text, to: "metro.log"))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let outcome = try await stage(runner, readinessWait: .milliseconds(10)).run(&context)

        #expect(outcome.status == .pass)
        #expect(outcome.detail?.contains("still bundling") == false)
    }

    @Test("Expo output that is not the app's finished iOS bundle keeps the readiness hint", arguments: [
        "iOS ./index.js ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓ 100.0% (715/715)\n",
        "\u{1b}[31m\u{1b}[1miOS \u{1b}[22mBundling failed \u{1b}[39m90ms\u{1b}[0m\u{1b}[2m index.js (12 modules)\u{1b}[22m\u{1b}[0m\n",
        "Android Bundled 2807ms index.js (715 modules)\n",
        "RSC(iOS) Bundled 120ms index.js (40 modules)\n",
        "λ Bundled 120ms index.js (40 modules)\n",
    ])
    func expoOtherOutputIsNotReady(_ text: String) async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        let logFile = try #require(logs.write(text, to: "metro.log"))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let outcome = try await stage(runner, readinessWait: .milliseconds(10)).run(&context)

        #expect(outcome.status == .pass)
        #expect(outcome.detail?.contains("still bundling") == true)
    }

    @Test("a progress-free failed bundle keeps the readiness hint")
    func failedBundleIsReported() async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        let logFile = try #require(logs.write(" BUNDLE  ./index.js\n ERROR  transform failed\n", to: "metro.log"))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let outcome = try await stage(runner, readinessWait: .milliseconds(10)).run(&context)

        #expect(outcome.status == .pass)
        #expect(outcome.detail?.contains("still bundling") == true)
        #expect(outcome.detail?.contains(logFile.path) == true)
    }

    @Test("colored failures, partial progress, and prebundles are not bundle success", arguments: [
        "\u{1b}[31m\u{1b}[7m\u{1b}[1m BUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js\n ERROR transform failed\n",
        "\u{1b}[33m\u{1b}[7m\u{1b}[1m BUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js \u{1b}[32m▓▓▓▓░░░░\u{1b}[39m 80% (8/10)\n",
        "\u{1b}[32m\u{1b}[7m\u{1b}[1m PREBUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js\n",
        "\u{1b}[32m\u{1b}[39m BUNDLE ./index.js\n",
    ])
    func coloredIncompleteBundle(_ text: String) async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        let logFile = try #require(logs.write(text, to: "metro.log"))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let outcome = try await stage(runner, readinessWait: .milliseconds(10)).run(&context)

        #expect(outcome.detail?.contains("still bundling") == true)
    }

    @Test("an incomplete Metro bundle returns success with a visible readiness hint")
    func incompleteBundleIsReported() async throws {
        let runner = launching()
        let logs = try RunLogs.temporary()
        let logFile = try #require(logs.write(" BUNDLE ./index.js 84.7% (3728/4050)\n", to: "metro.log"))
        var context = afterBuild()
        context.metro = MetroProcess(state: .spawned, logPath: logFile.path)

        let outcome = try await stage(runner, readinessWait: .milliseconds(10)).run(&context)

        #expect(outcome.status == .pass)
        #expect(outcome.detail?.contains("still bundling") == true)
        #expect(outcome.detail?.contains(logFile.path) == true)
    }

    @Test("a reused Metro is checked through its status endpoint")
    func reusedMetroIsReadyFromStatus() async throws {
        let runner = launching()
        let metroRunner = FakeProcessRunner(
            responses: [MetroStatus.command: .ok(MetroStatus.running(projectRoot: project))]
        )
        var context = afterBuild()
        context.metro = MetroProcess(state: .reused)

        let outcome = try await stage(runner, metroRunner: metroRunner).run(&context)

        #expect(outcome.status == .pass)
        #expect(runner.log.first(matching: MetroStatus.command) == nil)
        #expect(metroRunner.log.first(matching: MetroStatus.command) != nil)
        #expect(outcome.detail?.contains("still bundling") == false)
    }
}
