import Core
import Foundation
import TestSupport
import Testing

@testable import AndroidKit

@Suite("Android inventory for the device list")
struct AndroidInventoryTests {
    private let repo = try! FixtureRepo()

    private var sdk: URL { repo.url("sdk") }
    private var adb: String { sdk.appendingPathComponent("platform-tools/adb").path }
    private var emulator: String { sdk.appendingPathComponent("emulator/emulator").path }

    private func install(_ relative: String) throws {
        let file = try repo.write("sdk/" + relative, "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func avd(_ name: String, api: Int, profile: String) throws {
        try repo.write("avd/\(name).ini", "path=\(repo.url("avd/\(name).avd").path)\n")
        try repo.write("avd/\(name).avd/config.ini",
            "image.sysdir.1=system-images/android-\(api)/google_apis/arm64-v8a/\nabi.type=arm64-v8a\nhw.device.name=\(profile)\n")
    }

    private var environment: [String: String] {
        ["ANDROID_HOME": sdk.path, "ANDROID_AVD_HOME": repo.url("avd").path, "HOME": repo.root.path]
    }

    private func observe(_ responses: [String: FakeProcessRunner.Response], failures: [String: any Error] = [:],
                         environment overridden: [String: String]? = nil) async throws
        -> (devices: [ObservedDevice], status: PlatformObservation) {
        let runner = FakeProcessRunner(responses: responses, failures: failures)
        return try await AndroidInventory(runner: runner, environment: overridden ?? environment).observe()
    }

    @Test("lists running Emulators and installed AVDs with API level, device profile and run state")
    func lists() async throws {
        try install("platform-tools/adb")
        try install("emulator/emulator")
        try avd("Pixel", api: 34, profile: "pixel_7")
        try avd("Tablet", api: 33, profile: "pixel_tablet")
        let result = try await observe([
            "\(adb) devices -l": .ok("List of devices attached\nemulator-5554\tdevice product:sdk\nemulator-5556\toffline\n"),
            "\(adb) -s emulator-5554 emu avd name": .ok("Pixel\nOK\n"),
            "\(adb) -s emulator-5556 emu avd name": .ok("Tablet\nOK\n"),
            "\(emulator) -list-avds": .ok("INFO    | Storing crashdata in: /tmp/x\nPixel\nTablet\nSpare\n"),
        ])
        #expect(result.status.status == .observed)
        let byName = Dictionary(uniqueKeysWithValues: result.devices.map { ($0.name, $0) })
        #expect(Set(byName.keys) == ["Pixel", "Tablet", "Spare"])
        #expect(byName["Pixel"]?.id == "avd:Pixel")
        #expect(byName["Pixel"]?.os == "API 34")
        #expect(byName["Pixel"]?.model == "pixel_7")
        #expect(byName["Pixel"]?.state == .running)
        #expect(byName["Pixel"]?.directory == repo.url("avd/Pixel.avd").standardizedFileURL.resolvingSymlinksInPath())
        #expect(byName["Tablet"]?.state == .transitioning)
        #expect(byName["Spare"]?.state == .stopped)
        #expect(byName["Spare"]?.os == "unknown")
    }

    @Test("an SDK with no AVD is observed and empty")
    func none() async throws {
        try install("platform-tools/adb")
        try install("emulator/emulator")
        let result = try await observe(["\(adb) devices -l": .ok("List of devices attached\n\n"),
            "\(emulator) -list-avds": .ok("")])
        #expect(result.devices.isEmpty)
        #expect(result.status.status == .observed)
    }

    @Test("an unreadable SDK or adb is unavailable, never an empty list")
    func unavailable() async throws {
        let unset = try await observe([:], environment: ["HOME": repo.root.path])
        #expect(unset.status.status == .unavailable)
        let noAdb = try await observe([:])
        #expect(noAdb.status.status == .unavailable)
        try install("platform-tools/adb")
        let failing = try await observe(["\(adb) devices -l": .failed(1, "daemon not running")])
        #expect(failing.status.status == .unavailable)
        let conflict = try await observe([:], environment: environment.merging(["ANDROID_SDK_ROOT": repo.url("other").path]) { $1 })
        #expect(conflict.status.status == .unavailable)
    }

    @Test("an Emulator that will not name its AVD, or an unlistable AVD inventory, makes the list partial")
    func partial() async throws {
        try install("platform-tools/adb")
        try avd("Pixel", api: 34, profile: "pixel_7")
        let result = try await observe([
            "\(adb) devices -l": .ok("List of devices attached\nemulator-5554\tdevice\nemulator-5556\tdevice\n"),
            "\(adb) -s emulator-5554 emu avd name": .ok("Pixel\n"),
            "\(adb) -s emulator-5556 emu avd name": .failed(1, "console refused"),
        ])
        #expect(result.status.status == .partial)
        #expect(result.devices.map(\.name) == ["Pixel"])
        #expect(result.devices.first?.state == .running)
    }

    @Test("cancellation stays a cancellation")
    func cancellation() async throws {
        try install("platform-tools/adb")
        await #expect(throws: CancellationError.self) {
            try await observe([:], failures: ["\(adb) devices -l": CancellationError()])
        }
    }
}
