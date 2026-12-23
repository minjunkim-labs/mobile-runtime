import AndroidKit
@testable import Core
import EnvironmentKit
import Foundation
import TestSupport
import Testing

/// Answers by command line, and a command listed in `effects` changes later answers,
/// the way a boot or a shutdown changes what the tools report next.
private final class MachineRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: FakeProcessRunner.Response]
    private let effects: [String: [String: FakeProcessRunner.Response]]
    private var commands: [String] = []

    init(_ responses: [String: FakeProcessRunner.Response], effects: [String: [String: FakeProcessRunner.Response]] = [:]) {
        self.responses = responses
        self.effects = effects
    }

    var log: [String] { lock.withLock { commands } }

    private func answer(_ command: ProcessCommand) throws -> FakeProcessRunner.Response {
        try lock.withLock {
            commands.append(command.description)
            guard let response = responses[command.description] else { throw FixtureMiss(command: command.description) }
            responses.merge(effects[command.description] ?? [:]) { $1 }
            return response
        }
    }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let response = try answer(command)
        return ProcessResult(terminationStatus: response.status, standardOutput: response.standardOutput, standardError: response.standardError)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        _ = try answer(command)
        return 4242
    }
}

@Suite("device-home start and stop under the shared device lease")
struct DevicePowerTests {
    private let repo = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: repo.url("leases")) }
    private var inventory: DeviceInventory { DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases) }
    private let udid = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
    private let other = LeaseOwner(operationId: "op-up", command: "up", project: "/work/a")

    private func simctl(_ state: String) -> FakeProcessRunner.Response {
        .ok("""
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-18-2": [
          {"name": "My phone", "udid": "\(udid)", "state": "\(state)", "isAvailable": true}]}}
        """)
    }

    private func ios(_ state: String, effects: [String: [String: FakeProcessRunner.Response]] = [:],
                     extra: [String: FakeProcessRunner.Response] = [:]) -> MachineRunner {
        MachineRunner([
            "xcode-select -p": .ok("/Applications/Xcode.app/Contents/Developer\n"),
            "xcodebuild -version": .ok("Xcode 26.6\nBuild version 17F113\n"),
            "xcrun simctl list devices -j": simctl(state),
            "xcrun simctl list devicetypes -j": .ok("{\"devicetypes\": []}"),
        ].merging(extra) { $1 }, effects: effects)
    }

    private func listed(_ runner: MachineRunner) async throws -> DeviceListEntry {
        try #require(try await DeviceListing.run(environment: [:], platform: .ios, runner: runner, inventory: inventory).devices.first)
    }

    private func run(_ action: DevicePowerAction, _ device: DeviceListEntry, _ runner: MachineRunner,
                     environment: [String: String] = [:]) async -> DevicePowerResult {
        await DevicePower.run(action, device: device, environment: environment, runner: runner, inventory: inventory,
                              operationID: "op-home", androidTimeouts: AndroidRuntimeTimeouts(boot: .seconds(30), poll: .milliseconds(1)),
                              androidStopWait: .seconds(30))
    }

    @Test("a free Simulator boots, is observed running, and the lease is released afterwards")
    func bootFree() async throws {
        let boot = "xcrun simctl bootstatus \(udid) -b"
        let runner = ios("Shutdown", effects: [boot: ["xcrun simctl list devices -j": simctl("Booted")]], extra: [boot: .ok("")])
        let result = await run(.start, try await listed(runner), runner)
        #expect(result.outcome == .succeeded)
        #expect(result.state == .running)
        #expect(runner.log.contains(boot))
        // Nothing is left that a later `up` or `down` would meet.
        #expect(leases.hold(on: .device(.ios, udid)) == nil)
    }

    @Test("a stop that returns while the Simulator is still observed running is unknown, not success")
    func stopUnconfirmed() async throws {
        let shutdown = "xcrun simctl shutdown \(udid)"
        let runner = ios("Booted", extra: [shutdown: .ok("")])
        let result = await run(.stop, try await listed(runner), runner)
        #expect(result.outcome == .unknown)
        #expect(result.state == .running)
    }

    @Test("a failing tool is a failure that carries the tool's words")
    func toolFailure() async throws {
        let shutdown = "xcrun simctl shutdown \(udid)"
        let runner = ios("Booted", extra: [shutdown: .failed(149, "Unable to shutdown device in current state")])
        let result = await run(.stop, try await listed(runner), runner)
        #expect(result.outcome == .failed)
        #expect(result.detail.contains("Unable to shutdown device in current state"))
    }

    @Test("a device another operation holds is refused with its owner and nothing is run")
    func liveLease() async throws {
        let runner = ios("Booted")
        let device = try await listed(runner)
        let held = try leases.acquire([.device(.ios, udid)], owner: other)
        defer { held.release() }
        let result = await run(.stop, device, runner)
        #expect(result.outcome == .refused)
        #expect(result.owner == other)
        #expect(!result.detail.isEmpty)
        #expect(!runner.log.contains { $0.contains("shutdown") || $0.contains("bootstatus") })
    }

    @Test("a finished run's app claim refuses the stop and stays in place")
    func claimed() async throws {
        let runner = ios("Booted")
        let device = try await listed(runner)
        let claim = ResourceClaim(device: .device(.ios, udid), platform: .ios, handle: udid, appID: "com.example.app", owner: other)
        try leases.record(claim)
        let before = try Data(contentsOf: leases.file(.device(.ios, udid), "claim"))
        let result = await run(.stop, device, runner)
        #expect(result.outcome == .refused)
        #expect(result.owner == other)
        #expect(!runner.log.contains { $0.contains("shutdown") })
        #expect(try Data(contentsOf: leases.file(.device(.ios, udid), "claim")) == before)
    }

    @Test("a device whose state changed since the list was read is refused without running anything")
    func stale() async throws {
        let runner = ios("Shutdown")
        let stopped = try await listed(runner)
        let now = ios("Booted")
        let result = await run(.start, stopped, now)
        #expect(result.outcome == .refused)
        #expect(result.state == .running)
        #expect(!now.log.contains { $0.contains("bootstatus") })
    }

    // MARK: Android

    private var sdk: URL { repo.url("sdk") }
    private var adb: String { sdk.appendingPathComponent("platform-tools/adb").path }
    private var emulator: String { sdk.appendingPathComponent("emulator/emulator").path }
    private var androidEnvironment: [String: String] {
        ["ANDROID_HOME": sdk.path, "ANDROID_AVD_HOME": repo.url("avd").path, "HOME": repo.root.path]
    }

    private func androidSDK() throws {
        for tool in ["platform-tools/adb", "emulator/emulator"] {
            let file = try repo.write("sdk/" + tool, "#!/bin/sh\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try repo.write("avd/Pixel.ini", "path=\(repo.url("avd/Pixel.avd").path)\n")
        try repo.write("avd/Pixel.avd/config.ini",
            "image.sysdir.1=system-images/android-34/google_apis/arm64-v8a/\nabi.type=arm64-v8a\nhw.device.name=pixel_7\n")
    }

    private var offline: [String: FakeProcessRunner.Response] {
        ["\(adb) devices -l": .ok("List of devices attached\n\n"), "\(adb) devices": .ok("List of devices attached\n\n")]
    }

    private var online: [String: FakeProcessRunner.Response] {
        ["\(adb) devices -l": .ok("List of devices attached\nemulator-5554\tdevice product:sdk\n"),
         "\(adb) devices": .ok("List of devices attached\nemulator-5554\tdevice\n")]
    }

    private func androidRunner(running: Bool, effects: [String: [String: FakeProcessRunner.Response]] = [:]) -> MachineRunner {
        let shell = "\(adb) -s emulator-5554 shell"
        return MachineRunner((running ? online : offline).merging([
            "\(emulator) -list-avds": .ok("Pixel\n"),
            "\(adb) -s emulator-5554 emu avd name": .ok("Pixel\nOK\n"),
            "\(adb) -s emulator-5554 emu kill": .ok("OK: killing emulator, bye bye\n"),
            "\(emulator) -avd Pixel": .ok(""),
            "ps -p 4242 -o pid=": .ok("4242\n"),
            "\(shell) getprop sys.boot_completed": .ok("1\n"),
            "\(shell) getprop ro.build.version.sdk": .ok("34\n"),
            "\(shell) getprop ro.product.cpu.abilist": .ok("arm64-v8a\n"),
            "\(shell) pm path android": .ok("package:/system/framework/framework-res.apk\n"),
        ]) { $1 }, effects: effects)
    }

    private func pixel(_ runner: MachineRunner) async throws -> DeviceListEntry {
        try #require(try await DeviceListing.run(environment: androidEnvironment, platform: .android, runner: runner, inventory: inventory)
            .devices.first { $0.id == "avd:Pixel" })
    }

    @Test("a free AVD starts with the command up uses and counts only once it is ready")
    func androidStart() async throws {
        try androidSDK()
        let runner = androidRunner(running: false, effects: ["\(emulator) -avd Pixel": online])
        let device = try await pixel(runner)
        #expect(device.state == .stopped)
        let result = await run(.start, device, runner, environment: androidEnvironment)
        #expect(result.outcome == .succeeded)
        #expect(result.state == .running)
        #expect(runner.log.contains("\(emulator) -avd Pixel"))
    }

    @Test("an AVD that turns ready after the started launcher exited is not ours: failure, not success")
    func androidStartLauncherGone() async throws {
        try androidSDK()
        let ready = "\(adb) -s emulator-5554 shell getprop sys.boot_completed"
        // The launcher dies while readiness is being read, as when another Emulator already held the AVD.
        let runner = androidRunner(running: false, effects: [
            "\(emulator) -avd Pixel": online, ready: ["ps -p 4242 -o pid=": .failed(1, "")],
        ])
        let result = await run(.start, try await pixel(runner), runner, environment: androidEnvironment)
        #expect(result.outcome == .failed)
        #expect(result.detail.contains("exited before Pixel became ready"))
    }

    @Test("a running AVD is stopped by adb emu kill and counts once adb no longer lists it")
    func androidStop() async throws {
        try androidSDK()
        let runner = androidRunner(running: true, effects: ["\(adb) -s emulator-5554 emu kill": offline])
        let result = await run(.stop, try await pixel(runner), runner, environment: androidEnvironment)
        #expect(result.outcome == .succeeded)
        #expect(result.state == .stopped)
    }

    @Test("an Emulator that never leaves adb after the kill is a failure, not success")
    func androidStopStuck() async throws {
        try androidSDK()
        let runner = androidRunner(running: true)
        let result = await DevicePower.run(.stop, device: try await pixel(runner), environment: androidEnvironment, runner: runner,
            inventory: inventory, androidTimeouts: AndroidRuntimeTimeouts(poll: .milliseconds(1)), androidStopWait: .milliseconds(20))
        #expect(result.outcome == .failed)
        #expect(result.detail.contains("still listed"))
    }

    @Test("an AVD held by another project's up is refused and its Emulator is not killed")
    func androidHeld() async throws {
        try androidSDK()
        let runner = androidRunner(running: true)
        let device = try await pixel(runner)
        let held = try leases.acquire([.device(.android, "avd:Pixel")], owner: other)
        defer { held.release() }
        let result = await run(.stop, device, runner, environment: androidEnvironment)
        #expect(result.outcome == .refused)
        #expect(result.owner?.project == "/work/a")
        #expect(!runner.log.contains { $0.hasSuffix("emu kill") })
    }
}
