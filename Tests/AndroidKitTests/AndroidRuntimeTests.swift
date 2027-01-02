import Core
import Foundation
import TestSupport
import Testing

@testable import AndroidKit

private final class ScriptedProcessState: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: [FakeProcessRunner.Response]]
    private var commands: [ProcessCommand] = []

    init(_ responses: [String: [FakeProcessRunner.Response]]) {
        self.responses = responses
    }

    func answer(_ command: ProcessCommand) throws -> FakeProcessRunner.Response {
        try lock.withLock {
            commands.append(command)
            guard var queue = responses[command.description], let answer = queue.first else {
                throw FixtureMiss(command: command.description)
            }
            if queue.count > 1 {
                queue.removeFirst()
                responses[command.description] = queue
            }
            return answer
        }
    }

    func record(_ command: ProcessCommand) {
        lock.withLock { commands.append(command) }
    }

    var all: [ProcessCommand] { lock.withLock { commands } }
}

private struct ScriptedProcessRunner: ProcessRunner {
    let state: ScriptedProcessState
    var spawnedPID: Int32 = 7001
    var timingOut: Set<String> = []
    var onRun: (@Sendable (ProcessCommand) -> Void)? = nil

    func run(
        _ command: ProcessCommand,
        onLine: (@Sendable (String) -> Void)?
    ) async throws -> ProcessResult {
        onRun?(command)
        if timingOut.contains(command.description) {
            state.record(command)
            throw ProcessError.timedOut(command: command.description, timeout: command.timeout ?? .zero)
        }
        let answer = try state.answer(command)
        if case .streamed = command.output {
            for line in answer.standardOutput.split(separator: "\n") { onLine?(String(line)) }
            return ProcessResult(
                terminationStatus: answer.status, standardOutput: "", standardError: ""
            )
        }
        return ProcessResult(
            terminationStatus: answer.status,
            standardOutput: answer.standardOutput,
            standardError: answer.standardError
        )
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        state.record(command)
        return spawnedPID
    }
}

private struct RuntimeScenario {
    let repo: FixtureRepo
    let anchor: ProjectAnchor
    let config: ConfigContext
    let environment: AndroidEnvironment
    let logs: RunLogs
    let product: AndroidBuiltProduct
}

private func runtimeScenario(native: Bool = false, abis: [String] = ["arm64-v8a"]) throws -> RuntimeScenario {
    let repo = try FixtureRepo()
    if native {
        try repo.write("settings.gradle.kts", "include(\":app\")")
        try repo.write("gradlew", "wrapper")
    } else {
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.83.1"}}"#)
        try repo.directory("android")
    }
    let sdk = try repo.directory("sdk")
    try repo.write(native ? "local.properties" : "android/local.properties", "sdk.dir=\(sdk.path)\n")
    try repo.directory("sdk/system-images/android-35/google_apis/arm64-v8a")
    let avdHome = try repo.directory("avds")
    try repo.write(
        "avds/Pixel.avd/config.ini",
        "image.sysdir.1=system-images/android-35/google_apis/arm64-v8a/\n"
            + "abi.type=arm64-v8a\ntarget=android-35\n"
    )
    let anchor = try #require(ProjectAnchor.detect(from: repo.root))
    return RuntimeScenario(
        repo: repo,
        anchor: anchor,
        config: ConfigContext.detect(anchor: anchor, workingDirectory: repo.root),
        environment: AndroidEnvironment(values: [
            "ANDROID_HOME": sdk.path,
            "ANDROID_AVD_HOME": avdHome.path,
            "PATH": "/usr/bin:/bin",
        ]),
        logs: try .temporary(project: repo.root),
        product: AndroidBuiltProduct(
            apkPath: repo.url("app-debug.apk").path,
            module: ":app",
            variant: "debug",
            assembleTask: ":app:assembleDebug",
            applicationId: "dev.mobile.fixture",
            minSdk: "24",
            targetSdk: "35",
            abis: abis,
            launcherActivity: "dev.mobile.fixture.MainActivity"
        )
    )
}

private func command(_ executable: String, _ arguments: [String]) -> String {
    ([executable] + arguments).joined(separator: " ")
}

private let serial = "emulator-5554"
private let reverseSource = "tcp:8081"

@Suite("Android owned runtime")
struct AndroidRuntimeTests {
    @Test("colliding legacy parents keep independent Android records and lifecycle locks")
    func collidingAndroidState() throws {
        let scenario = try runtimeScenario()
        let temporary = try scenario.repo.directory("collision")
        let (first, second) = try RunLogs.collidingProjects(temporary: temporary)
        let oneLogs = RunLogs(project: first, temporaryDirectory: temporary)
        let twoLogs = RunLogs(project: second, temporaryDirectory: temporary)
        try #require(oneLogs.directory == twoLogs.directory)
        let one = AndroidActiveRunStore(project: first, logs: oneLogs)
        let two = AndroidActiveRunStore(project: second, logs: twoLogs)
        var a = AndroidActiveRun(project: first, product: scenario.product)
        var b = AndroidActiveRun(project: second, product: scenario.product)
        a.metro = .init(state: .spawned, startPID: 7001, listenerPID: 7002, logPath: "first.log")
        b.metro = .init(state: .spawned, startPID: 8001, listenerPID: 8002, logPath: "second.log")
        try one.write(a)
        try two.write(b)
        let firstLock = try one.acquire(operation: "up")
        let secondLock = try two.acquire(operation: "up")
        #expect(try one.file != two.file)
        #expect(try one.lockFile != two.lockFile)
        #expect(try one.read() == a)
        #expect(try two.read() == b)
        #expect(!FileManager.default.fileExists(atPath: oneLogs.directory.appendingPathComponent(AndroidActiveRunStore.fileName).path))
        withExtendedLifetime((firstLock, secondLock)) {}
    }

    @Test("a base-main owned Android Metro uses its original down path and preserves legacy logs")
    func legacyAndroidMetroDown() async throws {
        let scenario = try runtimeScenario()
        let legacy = scenario.logs.directory.appendingPathComponent(AndroidActiveRunStore.fileName)
        let legacyLock = scenario.logs.directory.appendingPathComponent(AndroidActiveRunStore.lockName)
        let legacyLog = scenario.logs.directory.appendingPathComponent("metro.log")
        try FileManager.default.createDirectory(at: scenario.logs.directory, withIntermediateDirectories: true)
        try Data("preserved log".utf8).write(to: legacyLog)
        try Data("preserved lock".utf8).write(to: legacyLock)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.metro = .init(state: .spawned, startPID: 7002, listenerPID: 7002, logPath: legacyLog.path)
        let bytes = try JSONEncoder().encode(record)
        try bytes.write(to: legacy)
        let rejected = FakeProcessRunner()
        let up = await runAndroidUp(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config, hostRunner: rejected, projectRunner: rejected,
            environment: scenario.environment, logs: scenario.logs, note: { _ in })
        #expect(up.exitCode != 0)
        #expect(rejected.log.all.isEmpty)
        #expect(try Data(contentsOf: legacy) == bytes)
        let state = ScriptedProcessState([
            "kill -0 7002": [.ok(""), .failed(1, "")],
            command("lsof", MetroVerdict.listenerArguments + ["-t"]): [.ok("7002\n"), .failed(1, "")],
            MetroStatus.command: [.ok(MetroStatus.running(projectRoot: scenario.repo.root))],
            "lsof -a -p 7002 -d cwd -Fn": [.ok("p7002\nfcwd\nn\(scenario.repo.root.path)\n")],
            "kill -TERM 7002": [.ok("")],
        ])
        let runner = ScriptedProcessRunner(state: state)

        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: scenario.environment,
            logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero))

        #expect(report.exitCode == 0)
        #expect(report.items.first { $0.id == "metro" }?.status == .stopped)
        #expect(state.all.filter { $0.executable == "kill" && $0.arguments.first == "-TERM" }.map(\.description) == ["kill -TERM 7002"])
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(try String(contentsOf: legacyLog, encoding: .utf8) == "preserved log")
        #expect(try String(contentsOf: legacyLock, encoding: .utf8) == "preserved lock")
        #expect(!FileManager.default.fileExists(atPath: (try scenario.logs.url(AndroidActiveRunStore.fileName)).path))
        #expect(try scenario.logs.metroPort(platform: .android) == nil)
    }

    @Test("unknown legacy Android ownership blocks before commands and preserves every record",
        arguments: ["foreign", "malformed", "symlink", "permission"])
    func legacyAndroidUnknown(_ mode: String) async throws {
        let scenario = try runtimeScenario()
        let legacy = scenario.logs.directory.appendingPathComponent(AndroidActiveRunStore.fileName)
        try FileManager.default.createDirectory(at: scenario.logs.directory, withIntermediateDirectories: true)
        let project = mode == "foreign" ? URL(fileURLWithPath: "/another/project") : scenario.repo.root
        let bytes = mode == "malformed" ? Data("not JSON".utf8)
            : try JSONEncoder().encode(AndroidActiveRun(project: project, product: scenario.product))
        let target = mode == "symlink" ? scenario.repo.url("preserved-record") : legacy
        try bytes.write(to: target)
        if mode == "symlink" { try FileManager.default.createSymbolicLink(at: legacy, withDestinationURL: target) }
        if mode == "permission" { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: legacy.path) }
        defer { if mode == "permission" { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacy.path) } }
        let runner = FakeProcessRunner()

        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: scenario.environment, logs: scenario.logs)

        #expect(report.exitCode != 0)
        #expect(runner.log.all.isEmpty)
        if mode == "permission" { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacy.path) }
        #expect(try Data(contentsOf: target) == bytes)
        #expect(!FileManager.default.fileExists(atPath: (try scenario.logs.url(AndroidActiveRunStore.fileName)).path))
    }

    @Test("teardown derives the same AVD lease key and preserves unknown records")
    func teardownDeviceKey() throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        #expect(try androidTeardownDeviceKey(anchor: scenario.anchor, logs: scenario.logs) == nil)
        #expect(try !androidRunIsRecorded(anchor: scenario.anchor, logs: scenario.logs))
        var active = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        active.device = .init(avd: "Pixel", launcherPID: nil, serial: serial, api: 35, abi: "arm64-v8a", state: .reused)
        try store.write(active)
        #expect(try androidTeardownDeviceKey(anchor: scenario.anchor, logs: scenario.logs) == .device(.android, "avd:Pixel"))
        // A record that holds no device any more, only the Metro server that stayed, is still a run to stop.
        active.device = nil
        active.metro = .init(state: .reused)
        try store.write(active)
        #expect(try androidTeardownResourceKeys(anchor: scenario.anchor, logs: scenario.logs).isEmpty)
        #expect(try androidRunIsRecorded(anchor: scenario.anchor, logs: scenario.logs))
        try Data("unreadable active run".utf8).write(to: try store.file)
        #expect(throws: AndroidStateError.self) {
            try androidTeardownDeviceKey(anchor: scenario.anchor, logs: scenario.logs)
        }
        #expect(try String(contentsOf: try store.file, encoding: .utf8) == "unreadable active run")
    }

    @Test("another requested AVD preserves the existing active run before any subprocess")
    func requestedAVDDoesNotRollbackExistingRun() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var active = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        active.device = .init(avd: "Pixel", launcherPID: 7001, serial: serial, api: 35, abi: "arm64-v8a", state: .started)
        try store.write(active)
        let runner = FakeProcessRunner()
        let report = await runAndroidUp(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config.selecting(avd: "AnotherPixel"), hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs, note: { _ in })
        #expect(report.exitCode == 1)
        #expect(report.stages.isEmpty)
        #expect(try store.read()?.device?.avd == "Pixel")
        #expect(try store.read()?.device?.launcherPID == 7001)
        #expect(runner.log.all.isEmpty)
    }
    @Test("lifecycle lock rejects a concurrent command and releases with its lease")
    func lifecycleLock() throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var lease: AndroidLifecycleLease? = try store.acquire(operation: "up")

        let error = #expect(throws: DomainError.self) {
            _ = try store.acquire(operation: "down")
        }
        #expect(error?.summary.contains("already running") == true)
        lease = nil
        lease = try store.acquire(operation: "down")
        #expect(lease != nil)
    }

    @Test("up stage order keeps build as the side-effect-free prefix")
    func stageOrder() throws {
        let scenario = try runtimeScenario()
        let runner = ScriptedProcessRunner(state: ScriptedProcessState([:]))
        let stages = androidUpStages(
            anchor: scenario.anchor,
            doctor: DoctorEngine(checks: []),
            config: scenario.config,
            hostRunner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(poll: .zero),
            note: { _ in }
        )

        #expect(stages.map(\.id) == [
            "validate", "dependencies", "android.build", "android.device",
            "android.install", "metro", "android.reverse", "android.launch",
        ])
        #expect(AndroidUpValidation.checkIDs.contains("android.avd"))
    }

    @Test("records reused Metro or retries an owned startup status timeout before recording readiness", arguments: [8081, 8097], [false, true])
    func runsAndroidRuntimeStages(port: Int, startMetro: Bool) async throws {
        let scenario = try runtimeScenario()
        let reverseSource = "tcp:\(port)"
        var responses: [String: [FakeProcessRunner.Response]] = [
            command("emulator", ["-list-avds"]): [.ok("Pixel\n")],
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "shell", "getprop", "sys.boot_completed"]): [.ok("1\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.build.version.sdk"]): [.ok("35\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.product.cpu.abilist"]): [.ok("arm64-v8a\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", "android"]): [.ok("package:/system/framework/framework-res.apk\n")],
            command("adb", ["-s", serial, "install", "-r", scenario.product.apkPath]): [.ok("Success\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", scenario.product.applicationId]): [.ok("package:/data/app/base.apk\n")],
            command(
                "adb",
                [
                    "-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief",
                    "-a", "android.intent.action.MAIN",
                    "-c", "android.intent.category.LAUNCHER",
                    scenario.product.applicationId,
                ]
            ): [.ok("dev.mobile.fixture/.MainActivity\n")],
            "curl -s -i -m 2 http://localhost:\(port)/status": [.ok(MetroStatus.running(projectRoot: scenario.repo.root))],
            command("adb", ["-s", serial, "reverse", "--list"]): [
                .ok(""),
                .ok("\(serial) \(reverseSource) \(reverseSource)\n"),
                .ok("\(serial) \(reverseSource) \(reverseSource)\n"),
            ],
            command("adb", ["-s", serial, "reverse", reverseSource, reverseSource]): [.ok("")],
            command("adb", ["-s", serial, "shell", "am", "force-stop", scenario.product.applicationId]): [.ok("")],
            command(
                "adb",
                [
                    "-s", serial, "shell", "am", "start", "-W", "-n",
                    "dev.mobile.fixture/dev.mobile.fixture.MainActivity",
                ]
            ): [.ok("Status: ok\n")],
            command("adb", ["-s", serial, "shell", "pidof", scenario.product.applicationId]): [.ok("8123\n")],
            command("adb", ["-s", serial, "shell", "dumpsys", "activity", "activities"]): [.ok("mResumedActivity dev.mobile.fixture/dev.mobile.fixture.MainActivity\n")],
        ]
        if startMetro {
            responses["curl -s -i -m 2 http://localhost:\(port)/status"] = [
                .failed(7, ""), .failed(28, ""), .ok(MetroStatus.running(projectRoot: scenario.repo.root)),
            ]
            responses["kill -0 7001"] = [.ok("")]
            for (command, response) in MetroStatus.startupResponses(
                projectRoot: scenario.repo.root, startPID: 7001, listenerPID: 7003, port: port
            ) { responses[command] = [response] }
        }
        let state = ScriptedProcessState(responses)
        let runner = ScriptedProcessRunner(state: state)
        let runtime = AndroidRuntime(
            anchor: scenario.anchor,
            config: scenario.config,
            hostRunner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(poll: .zero),
            metroPort: port
        )

        let device = try await runtime.device(for: scenario.product)
        try await runtime.install(scenario.product, on: device)
        let metro = try await runtime.metro()
        if startMetro { #expect(state.all.filter { $0.executable == "curl" }.count == 3) }
        let reverse = try await runtime.reverse(on: device)
        let pid = try await runtime.launch(scenario.product, on: device)

        #expect(device.state == .reused)
        #expect(device.avd == "Pixel")
        #expect(metro.state == (startMetro ? .spawned : .reused))
        #expect(metro.port == port)
        #expect(try scenario.logs.metroPort(platform: .android) == port)
        #expect(reverse.state == .created)
        #expect(pid == 8123)
        let saved = try AndroidActiveRunStore(
            project: scenario.repo.root, logs: scenario.logs
        ).read()
        let record = try #require(saved)
        #expect(record.device?.state == .reused)
        #expect(record.metro?.state == (startMetro ? .spawned : .reused))
        if startMetro {
            #expect(record.metro?.startPID == 7001)
            #expect(record.metro?.listenerPID == 7003)
            #expect(!state.all.contains { $0.description == "lsof -nP -iTCP:\(port) -sTCP:LISTEN -t" })
        }
        #expect(record.reverse?.state == .created)
        #expect(record.app?.launched == true)
        #expect(record.app?.pid == 8123)
        #expect(state.all.contains { ["avdmanager", "sdkmanager"].contains($0.executable) } == false)
    }

    private final class LogPath: @unchecked Sendable { var path: String? }

    enum BundleCase: String, CaseIterable { case expoBundled, metroBundled, stillBundling, expoBundling, metroFailed, expoFailed, noRequest, permissionDialog, activityUnread, appExited, reusedMetro }

    /// #473: a launched pid alone passed while the app never asked Metro for its bundle.
    @Test("android.launch passes only when Metro sees the app's bundle request", arguments: BundleCase.allCases)
    func launchWaitsForBundleRequest(_ bundleCase: BundleCase) async throws {
        let scenario = try runtimeScenario()
        let start = command("adb", ["-s", serial, "shell", "am", "start", "-W", "-n",
                                    "dev.mobile.fixture/dev.mobile.fixture.MainActivity"])
        let pidof = command("adb", ["-s", serial, "shell", "pidof", scenario.product.applicationId])
        // At launch the app's own activity is the resumed one; the permission dialog comes over it.
        let resumed = FakeProcessRunner.Response.ok("mResumedActivity dev.mobile.fixture/dev.mobile.fixture.MainActivity\n")
        let activities: [FakeProcessRunner.Response] = switch bundleCase {
        case .permissionDialog: [resumed, .ok("  * Hist #0: ActivityRecord{1a2 u0 dev.mobile.fixture/.MainActivity t9}\n  topResumedActivity=ActivityRecord{3dc u0 "
            + "com.google.android.permissioncontroller/com.android.permissioncontroller.permission.ui.GrantPermissionsActivity t9}\n")]
        case .activityUnread: [resumed, .failed(1, "error: closed")]
        default: [resumed]
        }
        var responses: [String: [FakeProcessRunner.Response]] = [
            command("emulator", ["-list-avds"]): [.ok("Pixel\n")],
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "install", "-r", scenario.product.apkPath]): [.ok("Success\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", scenario.product.applicationId]): [.ok("package:/data/app/base.apk\n")],
            command("adb", ["-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief",
                            "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
                            scenario.product.applicationId]): [.ok("dev.mobile.fixture/.MainActivity\n")],
            "curl -s -i -m 2 http://localhost:8081/status": bundleCase == .reusedMetro
                ? [.ok(MetroStatus.running(projectRoot: scenario.repo.root))]
                : [.failed(7, ""), .ok(MetroStatus.running(projectRoot: scenario.repo.root))],
            "kill -0 7001": [.ok("")],
            command("adb", ["-s", serial, "reverse", "--list"]): [.ok(""), .ok("\(serial) \(reverseSource) \(reverseSource)\n")],
            command("adb", ["-s", serial, "reverse", reverseSource, reverseSource]): [.ok("")],
            command("adb", ["-s", serial, "shell", "am", "force-stop", scenario.product.applicationId]): [.ok("")],
            start: [.ok("Status: ok\n")],
            pidof: bundleCase == .appExited ? [.ok("8123\n"), .failed(1, "")] : [.ok("8123\n")],
            command("adb", ["-s", serial, "shell", "dumpsys", "activity", "activities"]): activities,
        ].merging(readyResponses(serial)) { $1 }
        for (command, response) in MetroStatus.startupResponses(
            projectRoot: scenario.repo.root, startPID: 7001, listenerPID: 7003
        ) { responses[command] = [response] }
        let metroLog = LogPath()
        // A finished bundle from before this launch must not count for it.
        let earlier = " BUNDLE ./index.js 100.0% (4050/4050)\n"
        let written: String = switch bundleCase {
        case .expoBundled: "\u{1b}[32mAndroid Bundled 2807ms index.js (715 modules)\u{1b}[39m\n"
        case .metroBundled: "\u{1b}[32m\u{1b}[7m\u{1b}[1m BUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js\n"
        case .stillBundling: " BUNDLE ./index.js 84.7% (3728/4050)\n"
        case .expoBundling: "\u{1b}[1mAndroid \u{1b}[22m./index.js \u{1b}[1m 36.6% \u{1b}[22m\u{1b}[2m( 790/7922)\u{1b}[22m\n"
        case .metroFailed: "\u{1b}[31m\u{1b}[7m\u{1b}[1m BUNDLE \u{1b}[22m\u{1b}[27m\u{1b}[39m ./index.js\n"
        case .expoFailed: "\u{1b}[31m\u{1b}[1mAndroid \u{1b}[22mBundling failed \u{1b}[39m2807ms index.js (715 modules)\n"
        case .noRequest, .permissionDialog, .activityUnread, .appExited, .reusedMetro: ""
        }
        let state = ScriptedProcessState(responses)
        var runner = ScriptedProcessRunner(state: state)
        runner.onRun = { command in
            guard command.description == start, let path = metroLog.path else { return }
            try? (earlier + written).write(toFile: path, atomically: false, encoding: .utf8)
        }
        let stages = androidUpStages(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(bundle: .zero, poll: .zero), note: { _ in })
        var context = UpContext()
        context.androidProduct = scenario.product
        for stage in stages.drop(while: { $0.id != "android.device" }) where stage.id != "android.launch" {
            _ = try await stage.run(&context)
        }
        if let path = context.metro?.logPath {
            metroLog.path = path
            try earlier.write(toFile: path, atomically: false, encoding: .utf8)
        }
        #expect(context.metro?.state == (bundleCase == .reusedMetro ? .reused : .spawned))
        let launch = try #require(stages.first { $0.id == "android.launch" })

        switch bundleCase {
        case .expoBundled, .metroBundled:
            let outcome = try await launch.run(&context)
            #expect(outcome == .pass("dev.mobile.fixture — pid 8123"))
        case .stillBundling, .expoBundling:
            let outcome = try await launch.run(&context)
            #expect(outcome == .pass("dev.mobile.fixture — pid 8123 — Metro still bundling; log at \(metroLog.path ?? "")"))
        case .reusedMetro:
            let outcome = try await launch.run(&context)
            #expect(outcome == .pass("dev.mobile.fixture — pid 8123 — bundle request not observed: no readable Metro log for port 8081"))
        case .metroFailed, .expoFailed:
            let error = await #expect(throws: DomainError.self) { try await launch.run(&context) }
            #expect(error?.summary.contains("Metro failed to bundle dev.mobile.fixture") == true)
            #expect(error?.observed?.contains("shows a failed bundle") == true)
        case .noRequest, .permissionDialog, .activityUnread, .appExited:
            let error = await #expect(throws: DomainError.self) { try await launch.run(&context) }
            let observed = error?.observed ?? ""
            #expect(observed.contains("No bundle request appeared in the Metro log at \(metroLog.path ?? "")"))
            if bundleCase != .appExited {
                #expect(error?.summary.contains("no bundle request") == true && error?.summary.contains("Metro on 8081") == true)
                // #554: the dialog is named only when it was seen; what could not be read leaves the same failure.
                #expect((error?.summary.hasPrefix("A permission dialog was open on \(serial), and dev.mobile.fixture (pid 8123) ") == true) == (bundleCase == .permissionDialog))
                #expect((error?.remediation.summary.hasPrefix("Run mobile up again and answer the permission dialog") == true) == (bundleCase == .permissionDialog))
                #expect(observed.contains("App process pid 8123: still running."))
            } else {
                #expect(error?.summary.contains("exited before it loaded its bundle") == true)
                #expect(observed.contains("no longer lists pid 8123"))
            }
            #expect(context.androidProduct?.appPid == 8123)
        }
    }

    @Test("changing a recorded Android endpoint preserves its active run before any subprocess")
    func changedPortPreservesActiveRun() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var active = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        active.metro = .init(state: .reused, startPID: nil, listenerPID: nil, logPath: nil)
        try store.write(active)
        try scenario.logs.recordMetroPort(8097, platform: .android)
        let runner = FakeProcessRunner()
        let report = await runAndroidUp(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs, metroPort: 8098, note: { _ in })
        #expect(report.exitCode == 1)
        #expect(report.stages.isEmpty)
        #expect(runner.log.all.isEmpty)
        #expect(try store.read() == active)
        #expect(try scenario.logs.metroPort(platform: .android) == 8097)
    }

    /// `dependencies` stops the recorded Metro before npm deletes `node_modules`, or it ended by itself.
    @Test("a run again starts a new Metro in place of the recorded one that ended, and keeps one it cannot confirm", arguments: [true, false])
    func rerunReplacesEndedMetro(ended: Bool) async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var active = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        active.metro = .init(state: .spawned, startPID: 6001, listenerPID: 6003, logPath: nil)
        try store.write(active)
        let running = FakeProcessRunner.Response.ok(MetroStatus.running(projectRoot: scenario.repo.root))
        var responses = readyResponses(serial).merging([
            command("emulator", ["-list-avds"]): [.ok("Pixel\n")],
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            MetroStatus.command: ended ? [.failed(7, ""), .failed(7, ""), running] : [running],
            command("lsof", MetroVerdict.listenerArguments + ["-t"]): [.ok("9001\n")],
        ]) { $1 }
        for (command, response) in MetroStatus.startupResponses(
            projectRoot: scenario.repo.root, startPID: 7001, listenerPID: 7003
        ) { responses[command] = [response] }
        let runner = ScriptedProcessRunner(state: ScriptedProcessState(responses))
        let runtime = AndroidRuntime(anchor: scenario.anchor, config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(poll: .zero))
        _ = try await runtime.device(for: scenario.product)

        if ended {
            let metro = try await runtime.metro()
            #expect(metro.state == .spawned)
            #expect(metro.listenerPid == 7003)
            #expect(try store.read()?.metro?.startPID == 7001)
            #expect(try store.read()?.metro?.listenerPID == 7003)
        } else {
            let error = await #expect(throws: DomainError.self) { try await runtime.metro() }
            #expect(error?.summary.contains("can no longer be confirmed") == true)
            #expect(try store.read()?.metro == active.metro)
        }
    }

    @Test("only up stops this project's Metro before npm reinstalls the dependencies", arguments: [false, true])
    func stopsMetroOnlyInUp(up: Bool) async throws {
        let scenario = try runtimeScenario()
        try scenario.repo.write("package-lock.json", "{}")
        try scenario.repo.directory("node_modules")
        let runner = MetroStatus.StartingRunner(FakeProcessRunner(responses: ["npm ci": .ok("")]),
            projectRoot: scenario.repo.root, port: 8097, earlierPID: 6003)
        let anchor = try #require(ProjectAnchor.detect(from: scenario.repo.root))
        let stages = up
            ? androidUpStages(anchor: anchor, doctor: DoctorEngine(checks: []), config: scenario.config, hostRunner: runner,
                projectRunner: runner, environment: scenario.environment, logs: scenario.logs, metroPort: 8097, note: { _ in })
            : androidBuildStages(anchor: anchor, doctor: DoctorEngine(checks: []), config: scenario.config, hostRunner: runner,
                projectRunner: runner, environment: scenario.environment, metroPort: 8097, note: { _ in })
        var context = UpContext()

        _ = try await #require(stages.first { $0.id == "dependencies" }).run(&context)

        #expect(runner.log.all.contains { $0.description == "kill -TERM 6003" } == up)
        #expect(runner.log.all.last?.description == "npm ci")
    }

    @Test("native Android universal APK uses the owned lifecycle without Metro or reverse")
    func nativeRuntimeStages() async throws {
        let scenario = try runtimeScenario(native: true, abis: [])
        let responses: [String: [FakeProcessRunner.Response]] = [
            command("emulator", ["-list-avds"]): [.ok("Pixel\n")],
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "shell", "getprop", "sys.boot_completed"]): [.ok("1\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.build.version.sdk"]): [.ok("35\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.product.cpu.abilist"]): [.ok("arm64-v8a\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", "android"]): [.ok("package:/system/framework/framework-res.apk\n")],
            command("adb", ["-s", serial, "install", "-r", scenario.product.apkPath]): [.ok("Success\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", scenario.product.applicationId]): [.ok("package:/data/app/base.apk\n")],
            command(
                "adb",
                [
                    "-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief",
                    "-a", "android.intent.action.MAIN",
                    "-c", "android.intent.category.LAUNCHER",
                    scenario.product.applicationId,
                ]
            ): [.ok("dev.mobile.fixture/.MainActivity\n")],
            command("adb", ["-s", serial, "shell", "am", "force-stop", scenario.product.applicationId]): [.ok("")],
            command(
                "adb",
                [
                    "-s", serial, "shell", "am", "start", "-W", "-n",
                    "dev.mobile.fixture/dev.mobile.fixture.MainActivity",
                ]
            ): [.ok("Status: ok\n")],
            command("adb", ["-s", serial, "shell", "pidof", scenario.product.applicationId]): [.ok("8123\n")],
            command("adb", ["-s", serial, "shell", "dumpsys", "activity", "activities"]): [.ok("mResumedActivity dev.mobile.fixture/dev.mobile.fixture.MainActivity\n")],
        ]
        let state = ScriptedProcessState(responses)
        let runner = ScriptedProcessRunner(state: state)
        let stages = androidUpStages(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(poll: .zero), note: { _ in })
        var context = UpContext()
        context.androidProduct = scenario.product
        for stage in stages.drop(while: { $0.id != "android.device" }) {
            _ = try await stage.run(&context)
        }
        let device = try #require(context.androidProduct?.device)
        let pid = context.androidProduct?.appPid
        #expect(device.state == .reused)
        #expect(device.avd == "Pixel")
        #expect(pid == 8123)
        #expect(context.metro == nil)
        #expect(!state.all.contains { $0.arguments.contains("reverse") || ["node", "npm", "lsof"].contains($0.executable) })
        let saved = try AndroidActiveRunStore(
            project: scenario.repo.root, logs: scenario.logs
        ).read()
        let record = try #require(saved)
        #expect(record.device?.state == .reused)
        #expect(record.metro == nil)
        #expect(record.reverse == nil)
        #expect(record.app?.launched == true)
        #expect(record.app?.pid == 8123)
        #expect(state.all.contains { ["avdmanager", "sdkmanager"].contains($0.executable) } == false)
    }

    private func readyResponses(_ serial: String) -> [String: [FakeProcessRunner.Response]] {
        [
            command("adb", ["-s", serial, "shell", "getprop", "sys.boot_completed"]): [.ok("1\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.build.version.sdk"]): [.ok("35\n")],
            command("adb", ["-s", serial, "shell", "getprop", "ro.product.cpu.abilist"]): [.ok("arm64-v8a\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", "android"]): [.ok("package:/system/framework/framework-res.apk\n")],
        ]
    }

    private func runDeviceStage(
        _ scenario: RuntimeScenario, _ responses: [String: [FakeProcessRunner.Response]],
        timingOut: Set<String> = []
    ) async throws -> (AndroidDevice, ScriptedProcessState) {
        let state = ScriptedProcessState(responses)
        let runner = ScriptedProcessRunner(state: state, timingOut: timingOut)
        let stages = androidUpStages(anchor: scenario.anchor, doctor: DoctorEngine(checks: []),
            config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: scenario.environment, logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(poll: .zero), note: { _ in })
        var context = UpContext()
        context.androidProduct = scenario.product
        let stage = try #require(stages.first { $0.id == "android.device" })
        _ = try await stage.run(&context)
        return (try #require(context.androidProduct?.device), state)
    }

    @Test("an Emulator whose AVD name cannot be read does not block reusing the target AVD")
    func unreadableOtherEmulatorKeepsReuse() async throws {
        let scenario = try runtimeScenario(native: true, abis: [])
        var responses = readyResponses(serial)
        responses[command("emulator", ["-list-avds"])] = [.ok("Pixel\n")]
        responses[command("adb", ["devices"])] = [.ok("List of devices attached\nemulator-5556 device\n\(serial) device\n")]
        responses[command("adb", ["-s", "emulator-5556", "emu", "avd", "name"])] = [.failed(1, "KO: authentication\n")]
        responses[command("adb", ["-s", serial, "emu", "avd", "name"])] = [.ok("Pixel\nOK\n")]
        let (device, _) = try await runDeviceStage(scenario, responses)
        #expect(device.state == .reused)
        #expect(device.serial == serial)
    }

    @Test("an Emulator whose console times out does not block reusing the target AVD")
    func timedOutOtherEmulatorKeepsReuse() async throws {
        let scenario = try runtimeScenario(native: true, abis: [])
        var responses = readyResponses(serial)
        responses[command("emulator", ["-list-avds"])] = [.ok("Pixel\n")]
        responses[command("adb", ["devices"])] = [.ok("List of devices attached\nemulator-5556 device\n\(serial) device\n")]
        responses[command("adb", ["-s", serial, "emu", "avd", "name"])] = [.ok("Pixel\nOK\n")]
        let (device, _) = try await runDeviceStage(
            scenario, responses, timingOut: [command("adb", ["-s", "emulator-5556", "emu", "avd", "name"])]
        )
        #expect(device.state == .reused)
        #expect(device.serial == serial)
    }

    @Test("an Emulator unreadable before the launch is not recorded as started once its name reads")
    func preexistingEmulatorIsNeverStarted() async throws {
        let scenario = try runtimeScenario(native: true, abis: [])
        let foreign = "List of devices attached\nemulator-5556 device\n"
        var responses = readyResponses(serial).merging(readyResponses("emulator-5556")) { a, _ in a }
        responses[command("emulator", ["-list-avds"])] = [.ok("Pixel\n")]
        responses[command("adb", ["devices"])] = [.ok(foreign), .ok(foreign), .ok(foreign + "\(serial) device\n")]
        responses[command("adb", ["-s", "emulator-5556", "emu", "avd", "name"])] = [
            .failed(1, "error: device offline\n"), .ok("Pixel\nOK\n"),
        ]
        responses[command("adb", ["-s", serial, "emu", "avd", "name"])] = [.ok("Pixel\nOK\n")]
        responses[command("ps", ["-p", "7001", "-o", "pid="])] = [.ok("7001\n")]
        let (device, _) = try await runDeviceStage(scenario, responses)
        #expect(device.state == .started)
        #expect(device.serial == serial)
    }

    @Test("a started Emulator is accepted only while its launcher lives beside an unreadable Emulator",
          arguments: ["alive", "exited", "unknown"])
    func unreadableOtherEmulatorNeedsLiveLauncher(launcher: String) async throws {
        let launcherAlive = launcher == "alive"
        let scenario = try runtimeScenario(native: true, abis: [])
        let foreign = "List of devices attached\nemulator-5556 device\n"
        var responses = readyResponses(serial)
        responses[command("emulator", ["-list-avds"])] = [.ok("Pixel\n")]
        responses[command("adb", ["devices"])] = [.ok(foreign), .ok(foreign + "\(serial) device\n")]
        responses[command("adb", ["-s", "emulator-5556", "emu", "avd", "name"])] = [.failed(1, "KO: authentication\n")]
        responses[command("adb", ["-s", serial, "emu", "avd", "name"])] = [.ok("Pixel\nOK\n")]
        responses[command("ps", ["-p", "7001", "-o", "pid="])] = [
            ["alive": .ok("7001\n"), "exited": .failed(1, "")][launcher] ?? .failed(1, "ps: Operation not permitted\n"),
        ]
        if launcherAlive {
            let (device, state) = try await runDeviceStage(scenario, responses)
            #expect(device.state == .started)
            #expect(device.serial == serial)
            #expect(state.all.contains { $0.executable == "emulator" && $0.arguments == ["-avd", "Pixel"] })
        } else {
            let error = await #expect(throws: DomainError.self) { try await runDeviceStage(scenario, responses) }
            #expect(error?.summary.contains(launcher == "exited" ? "exited" : "could not be confirmed") == true)
            #expect(error?.observed?.contains("emulator-5556") == true)
        }
    }

    @Test("ADB CRLF does not become part of the Emulator AVD identity")
    func trimsAVDIdentity() {
        #expect(androidAVDName(from: "Pixel\r\nOK\r\n") == "Pixel")
    }

    @Test("down stops owned app and reverse but preserves reused Metro and Emulator")
    func cleanupPreservesReusedResources() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(
            avd: "Pixel", launcherPID: nil, serial: serial, api: 35, abi: "arm64-v8a", state: .reused
        )
        record.metro = .init(state: .reused, startPID: nil, listenerPID: nil, logPath: nil)
        record.reverse = .init(serial: serial, state: .created)
        record.app = .init(
            serial: serial, applicationId: scenario.product.applicationId, launched: true, pid: 8123
        )
        try store.write(record)
        let responses: [String: [FakeProcessRunner.Response]] = [
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "shell", "pm", "path", scenario.product.applicationId]): [.ok("package:/data/app/base.apk\n")],
            command("adb", ["-s", serial, "shell", "am", "force-stop", scenario.product.applicationId]): [.ok("")],
            command("adb", ["-s", serial, "shell", "pidof", scenario.product.applicationId]): [.failed(1, "")],
            command("adb", ["-s", serial, "reverse", "--list"]): [
                .ok("\(serial) \(reverseSource) \(reverseSource)\n"),
                .ok(""),
            ],
            command("adb", ["-s", serial, "reverse", "--remove", reverseSource]): [.ok("")],
        ]
        let state = ScriptedProcessState(responses)
        let runner = ScriptedProcessRunner(state: state)

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        #expect(cleanup.report.items.map(\.id) == [
            "android.app", "android.adb.reverse", "metro", "android.emulator",
        ])
        #expect(cleanup.report.items.map(\.status) == [.stopped, .stopped, .skipped, .skipped])
        #expect(cleanup.report.exitCode == 0)
        #expect(cleanup.hasRemainingRecord == false)
        #expect(state.all.contains { $0.arguments.contains("uninstall") } == false)
        #expect(state.all.contains { $0.arguments.contains("clear") } == false)
        #expect(state.all.contains { $0.arguments == ["-s", serial, "emu", "kill"] } == false)
    }

    @Test("down with no active run infers nothing and exits zero")
    func cleanupWithoutRecord() async throws {
        let scenario = try runtimeScenario()
        let state = ScriptedProcessState([:])
        let runner = ScriptedProcessRunner(state: state)

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        #expect(cleanup.report.items.allSatisfy { $0.status == .skipped })
        #expect(cleanup.report.exitCode == 0)
        #expect(cleanup.hasRemainingRecord == false)
        #expect(state.all.isEmpty)
    }

    @Test("down stops an Emulator started by the active run")
    func cleanupStopsOwnedEmulator() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(
            avd: "Pixel", launcherPID: 7001, serial: serial, api: 35,
            abi: "arm64-v8a", state: .started
        )
        try store.write(record)
        let responses: [String: [FakeProcessRunner.Response]] = [
            command("adb", ["devices"]): [
                .ok("List of devices attached\n\(serial) device\n"),
                .ok("List of devices attached\n\(serial) device\n"),
                .ok("List of devices attached\n\(serial) device\n"),
                .ok("List of devices attached\n"),
            ],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "emu", "kill"]): [.ok("OK\n")],
        ]
        let runner = ScriptedProcessRunner(state: ScriptedProcessState(responses))

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        #expect(cleanup.report.items.last?.status == .stopped)
        #expect(cleanup.report.items.last?.detail?.contains("Pixel") == true)
        #expect(cleanup.hasRemainingRecord == false)
    }

    @Test("down settles a launcher that ended before its Emulator had a serial and keeps one that is alive",
          arguments: ["exited", "alive", "unknown"])
    func cleanupAfterLauncherEndedBeforeSerial(launcher: String) async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(
            avd: "Pixel", launcherPID: 7001, serial: nil, api: nil, abi: nil, state: .started
        )
        try store.write(record)
        let presence: FakeProcessRunner.Response = switch launcher {
        case "exited": .failed(1, "")
        case "alive": .ok("7001\n")
        default: .failed(1, "ps: Operation not permitted\n")
        }
        let state = ScriptedProcessState([command("ps", ["-p", "7001", "-o", "pid="]): [presence]])
        let runner = ScriptedProcessRunner(state: state)

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        let emulator = try #require(cleanup.report.items.first { $0.id == "android.emulator" })
        if launcher == "exited" {
            #expect(emulator.status == .skipped)
            #expect(emulator.ownedRuntimeStopped == true)
            #expect(cleanup.hasRemainingRecord == false)
            #expect(try store.read() == nil)
        } else {
            #expect(emulator.status == .unknown)
            #expect(emulator.ownedRuntimeStopped == nil)
            #expect(cleanup.hasRemainingRecord == true)
            #expect(try store.read()?.device?.launcherPID == 7001)
        }
        // Presence is observed, never acted on: nothing is stopped or killed.
        #expect(state.all.map(\.description) == [command("ps", ["-p", "7001", "-o", "pid="])])
    }

    @Test("down settles a Metro whose processes ended though another server has its port, and keeps one that is alive", arguments: [false, true])
    func cleanupAfterMetroEnded(alive: Bool) async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.metro = .init(state: .spawned, startPID: 7001, listenerPID: 7002, logPath: nil)
        try store.write(record)
        let state = ScriptedProcessState([
            "kill -0 7001": [.failed(1, "")],
            "kill -0 7002": [alive ? .ok("") : .failed(1, "")],
            command("lsof", MetroVerdict.listenerArguments + ["-t"]): [.ok("9001\n")],
        ])
        let runner = ScriptedProcessRunner(state: state)
        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: scenario.environment,
            logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero))

        #expect(report.items.first { $0.id == "metro" }?.status == (alive ? .blocked : .skipped))
        #expect(try store.read() == (alive ? record : nil))
        #expect(!state.all.contains { $0.arguments.first == "-TERM" })
    }

    @Test("down leaves a recorded Metro that does not answer in time, and does not call it another one")
    func cleanupOfSilentMetro() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.metro = .init(state: .spawned, startPID: 7001, listenerPID: 7002, logPath: nil)
        try store.write(record)
        let state = ScriptedProcessState([
            "kill -0 7001": [.ok("")],
            "kill -0 7002": [.ok("")],
            command("lsof", MetroVerdict.listenerArguments + ["-t"]): [.ok("7002\n")],
            MetroStatus.command: [.failed(28, "")],
            MetroStatus.patientCommand: [.failed(28, "")],
        ])
        let runner = ScriptedProcessRunner(state: state)
        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: scenario.environment,
            logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero))

        let metro = report.items.first { $0.id == "metro" }
        #expect(metro?.status == .blocked)
        #expect(metro?.detail?.contains("did not answer in time") == true)
        #expect(try store.read() == record)
        #expect(!state.all.contains { $0.arguments.first == "-TERM" })
    }

    @Test("down settles a Metro that ended before its server was recorded only when the server on its port is from another folder", arguments: [false, true])
    func cleanupAfterMetroStartEnded(outside: Bool) async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.metro = .init(state: .spawned, startPID: 7001, listenerPID: nil, logPath: nil)
        try store.write(record)
        let listeners = command("lsof", MetroVerdict.listenerArguments + ["-t"])
        let state = ScriptedProcessState([
            "kill -0 7001": [.failed(1, "")],
            listeners: [.ok("9001\n"), .ok("9001\n")],
            "lsof -a -p 9001 -d cwd -Fn": [.ok("p9001\nfcwd\nn\(outside ? "/elsewhere" : scenario.repo.root.path)\n")],
        ])
        let runner = ScriptedProcessRunner(state: state)
        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: scenario.environment,
            logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero))

        #expect(report.items.first { $0.id == "metro" }?.status == (outside ? .skipped : .blocked))
        #expect(try store.read() == (outside ? nil : record))
        #expect(!state.all.contains { $0.arguments.first == "-TERM" })
    }

    @Test("a replaced reverse mapping is blocked, retained and exits one")
    func replacedReverseIsBlocked() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(
            avd: "Pixel", launcherPID: nil, serial: serial, api: 35,
            abi: "arm64-v8a", state: .reused
        )
        record.reverse = .init(serial: serial, state: .created)
        try store.write(record)
        let runner = ScriptedProcessRunner(state: ScriptedProcessState([
            command("adb", ["devices"]): [.ok("List of devices attached\n\(serial) device\n")],
            command("adb", ["-s", serial, "emu", "avd", "name"]): [.ok("Pixel\n")],
            command("adb", ["-s", serial, "reverse", "--list"]): [
                .ok("\(serial) \(reverseSource) tcp:9000\n")
            ]
        ]))

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        #expect(cleanup.report.items[1].status == .blocked)
        #expect(cleanup.report.exitCode == 1)
        #expect(cleanup.hasRemainingRecord)
        #expect(try store.read()?.reverse?.state == .created)
    }

    @Test("an unreadable active-run record is preserved and exits two")
    func corruptedRecordIsUnknown() async throws {
        let scenario = try runtimeScenario()
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        try FileManager.default.createDirectory(
            at: (try store.file).deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("not json".utf8).write(to: try store.file)
        let runner = ScriptedProcessRunner(state: ScriptedProcessState([:]))

        let cleanup = await AndroidCleanup(
            anchor: scenario.anchor,
            config: scenario.config,
            runner: runner,
            projectRunner: runner,
            environment: scenario.environment,
            logs: scenario.logs,
            timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero)
        ).run()

        #expect(cleanup.report.items.allSatisfy { $0.status == .unknown })
        #expect(cleanup.report.exitCode == 2)
        #expect(cleanup.hasRemainingRecord)
        #expect(FileManager.default.fileExists(atPath: try store.file.path))
    }

    @Test("SDK root failures keep unobserved ownership unknown and exit one", arguments: [true, false])
    func sdkRootFailurePreservesOwnership(conflicting: Bool) async throws {
        let scenario = try runtimeScenario()
        try scenario.repo.write("android/local.properties", conflicting ? "sdk.dir=/different-sdk\n" : "")
        let environment = conflicting ? scenario.environment : AndroidEnvironment(values: [:])
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(avd: "Pixel", launcherPID: 7001, serial: serial, api: 35,
                              abi: "arm64-v8a", state: .started)
        record.reverse = .init(serial: serial, state: .created)
        record.app = .init(serial: serial, applicationId: scenario.product.applicationId,
                           launched: true, pid: 8123)
        try store.write(record)
        let runner = FakeProcessRunner()

        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: environment, logs: scenario.logs)

        #expect(report.exitCode == 1)
        #expect(report.status == .error)
        #expect(report.toolFailures.isEmpty)
        let failure = try #require(report.failure)
        #expect(failure.remediation.summary == "Make android/local.properties sdk.dir and ANDROID_HOME name one installed SDK.")
        let checks = androidChecks(anchor: scenario.anchor, config: scenario.config,
            hostRunner: runner, projectRunner: runner, environment: environment).filter { $0.id == "android.sdk" }
        let up = await runAndroidUp(anchor: scenario.anchor, doctor: DoctorEngine(checks: checks),
            config: scenario.config, hostRunner: runner, projectRunner: runner,
            environment: environment, logs: scenario.logs, note: { _ in })
        #expect(up.exitCode == report.exitCode)
        #expect(up.stages.last?.id == "validate")
        #expect(up.failure?.remediation == failure.remediation)
        #expect(report.items.map(\.status) == [.unknown, .unknown, .skipped, .unknown])
        for item in report.items where item.status == .unknown {
            #expect(item.detail == failure.message)
            #expect(item.remediation == failure.remediation)
        }
        let document = DownJSONDocument(report: report, toolVersion: "test", platform: "android")
        #expect(document.error?.message == failure.message)
        #expect(document.error?.remediation == failure.remediation)
        #expect(document.items.map(\.status) == report.items.map(\.status))
        #expect(try store.read() == record)
        #expect(runner.log.all.isEmpty)
        #expect(runner.log.spawned.isEmpty)
    }

    @Test("cleanup process failures still exit two alongside SDK domain failures", arguments: [true, false])
    func cleanupToolFailureKeepsExitTwo(missingSDK: Bool) async throws {
        let scenario = try runtimeScenario()
        if missingSDK { try scenario.repo.write("android/local.properties", "") }
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(avd: "Pixel", launcherPID: 7001, serial: serial, api: 35,
                              abi: "arm64-v8a", state: .started)
        record.metro = .init(state: .spawned, startPID: 7002, listenerPID: nil, logPath: nil)
        try store.write(record)
        let failure = ProcessError.spawnFailed(command: "fixture probe", underlying: FixtureMiss(command: "fixture probe"))
        let runner = FakeProcessRunner(failures: ["adb devices": failure, "kill -0 7002": failure])
        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner,
            environment: missingSDK ? AndroidEnvironment(values: [:]) : scenario.environment, logs: scenario.logs)

        #expect(report.exitCode == 2)
        #expect(!report.toolFailures.isEmpty)
        let document = DownJSONDocument(report: report, toolVersion: "test", platform: "android")
        #expect(document.error?.message.contains("fixture probe") == true)
        #expect(report.items.map(\.status) == [.skipped, .skipped, .unknown, .unknown])
        #expect(try store.read() == record)
        #expect(runner.log.all.allSatisfy { $0.description == "adb devices" || $0.description == "kill -0 7002" })
    }

    @Test("SDK root failure still cleans an independently verified owned Metro")
    func sdkRootFailureKeepsBestEffortCleanup() async throws {
        let scenario = try runtimeScenario()
        try scenario.repo.write("android/local.properties", "")
        let store = AndroidActiveRunStore(project: scenario.repo.root, logs: scenario.logs)
        var record = AndroidActiveRun(project: scenario.repo.root, product: scenario.product)
        record.device = .init(avd: "Pixel", launcherPID: 7001, serial: serial, api: 35,
                              abi: "arm64-v8a", state: .started)
        record.app = .init(serial: serial, applicationId: scenario.product.applicationId,
                           launched: true, pid: 8123)
        record.metro = .init(state: .spawned, startPID: 7002, listenerPID: 7002, logPath: nil)
        try store.write(record)
        let state = ScriptedProcessState([
            "kill -0 7002": [.ok(""), .failed(1, "")],
            command("lsof", MetroVerdict.listenerArguments + ["-t"]): [.ok("7002\n"), .failed(1, "")],
            MetroStatus.command: [.ok(MetroStatus.running(projectRoot: scenario.repo.root))],
            "lsof -a -p 7002 -d cwd -Fn": [.ok("p7002\nfcwd\nn\(scenario.repo.root.path)\n")],
            "kill -TERM 7002": [.ok("")],
        ])
        let runner = ScriptedProcessRunner(state: state)
        let report = await androidTeardown(anchor: scenario.anchor, config: scenario.config,
            runner: runner, projectRunner: runner, environment: AndroidEnvironment(values: [:]),
            logs: scenario.logs, timeouts: AndroidRuntimeTimeouts(cleanupGrace: .zero))

        #expect(report.exitCode == 1)
        #expect(report.toolFailures.isEmpty)
        #expect(report.items.map(\.status) == [.unknown, .skipped, .stopped, .unknown])
        record.metro = nil
        #expect(try store.read() == record)
        #expect(state.all.contains { $0.description == "kill -TERM 7002" })
        #expect(!state.all.contains { $0.executable == "adb" })
    }
}

@Suite("Android live app observation")
struct AndroidAppObservationTests {
    @Test("a recycled serial preserves the recorded AVD claim before pidof")
    func recycledSerial() async throws {
        let scenario = try runtimeScenario()
        let device = ResourceKey.device(.android, "avd:Pixel")
        let owner = LeaseOwner(operationId: "first-up", command: "up", project: "/work/first")
        let leases = ResourceLeases(directory: scenario.repo.url("leases"))
        try leases.record(ResourceClaim(device: device, platform: .android, handle: serial,
            appID: "dev.other", owner: owner))
        let pidof = command("adb", ["-s", serial, "shell", "pidof", "dev.other"])
        let runner = FakeProcessRunner(responses: [
            command("adb", ["-s", serial, "emu", "avd", "name"]): .ok("Other\nOK\n"),
            pidof: .failed(1, ""),
        ])
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await leases.check(device: device, project: "/work/second") { claim in
                try await androidAppObservation(serial: claim.handle, applicationId: claim.appID, expectedDevice: claim.device,
                    anchor: scenario.anchor, config: scenario.config, runner: runner, environment: scenario.environment)
            }
        }
        #expect(conflict.owner == owner)
        #expect(!runner.log.all.contains { $0.description == pidof })
        try await #require(throws: ResourceConflict.self) {
            try await leases.check(device: device, project: "/work/second") { _ in .unknown("still reserved") }
        }
    }

    @Test("pidof separates a running app, a stopped app, and a disconnected or unobservable device")
    func observation() async throws {
        let scenario = try runtimeScenario()
        let identity = command("adb", ["-s", serial, "emu", "avd", "name"])
        let pidof = command("adb", ["-s", serial, "shell", "pidof", "dev.other"])
        func observe(_ response: FakeProcessRunner.Response) async -> ClaimObservation {
            try! await androidAppObservation(serial: serial, applicationId: "dev.other", expectedDevice: .device(.android, "avd:Pixel"), anchor: scenario.anchor,
                config: scenario.config, runner: FakeProcessRunner(responses: [identity: .ok("Pixel\nOK\n"), pidof: response]), environment: scenario.environment)
        }
        #expect(await observe(.ok("4242\n")) == .running("dev.other pid 4242 on \(serial)"))
        #expect(await observe(.failed(1, "")) == .stopped)
        #expect(await observe(.failed(1, "adb: device '\(serial)' not found")) == .unknown("adb: device '\(serial)' not found"))
        #expect(await observe(.failed(1, "error: device offline")) == .unknown("error: device offline"))
    }

    @Test("an unreadable AVD identity remains unknown without probing the app", arguments: [true, false])
    func unreadableIdentity(commandFailed: Bool) async throws {
        let scenario = try runtimeScenario()
        let identity = command("adb", ["-s", serial, "emu", "avd", "name"])
        let runner = FakeProcessRunner(responses: [identity: commandFailed ? .failed(1, "device offline") : .ok("")])
        let observation = try await androidAppObservation(serial: serial, applicationId: "dev.other",
            expectedDevice: .device(.android, "avd:Pixel"), anchor: scenario.anchor, config: scenario.config,
            runner: runner, environment: scenario.environment)
        guard case .unknown = observation else { Issue.record("An unverified AVD must remain unknown"); return }
        #expect(runner.log.all.map(\.description) == [identity])
    }

    @Test("cancellation from AVD or app observation is preserved", arguments: [true, false])
    func cancellation(duringIdentity: Bool) async throws {
        let scenario = try runtimeScenario()
        let identity = command("adb", ["-s", serial, "emu", "avd", "name"])
        let pidof = command("adb", ["-s", serial, "shell", "pidof", "dev.other"])
        var runner = FakeProcessRunner(responses: [identity: .ok("Pixel\nOK\n")])
        runner.failures[duringIdentity ? identity : pidof] = CancellationError()
        try await #require(throws: CancellationError.self) {
            try await androidAppObservation(serial: serial, applicationId: "dev.other",
                expectedDevice: .device(.android, "avd:Pixel"), anchor: scenario.anchor, config: scenario.config,
                runner: runner, environment: scenario.environment)
        }
    }
}
