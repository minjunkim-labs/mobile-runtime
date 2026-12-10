import Core
import Foundation
import TestSupport
import Testing

@testable import SimulatorKit

@Suite("Simulator inventory for the device list")
struct SimulatorInventoryTests {
    private let devices = """
    {"devices": {
      "com.apple.CoreSimulator.SimRuntime.iOS-18-2": [
        {"name": "My phone", "udid": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", "state": "Booted", "isAvailable": true,
         "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro"},
        {"name": "Shut", "udid": "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB", "state": "Shutdown", "isAvailable": true,
         "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M2"},
        {"name": "Starting", "udid": "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC", "state": "Booting", "isAvailable": true},
        {"name": "Orphan", "udid": "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD", "state": "Shutdown", "isAvailable": false}
      ],
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4": [
        {"name": "iPhone Duo", "udid": "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF", "state": "Shutdown", "isAvailable": true}
      ],
      "com.apple.CoreSimulator.SimRuntime.watchOS-11-2": [
        {"name": "Watch", "udid": "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE", "state": "Shutdown", "isAvailable": true}
      ]
    }}
    """
    private let types = """
    {"devicetypes": [{"name": "iPhone 16 Pro", "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro"}]}
    """

    private func observe(_ responses: [String: FakeProcessRunner.Response], failures: [String: any Error] = [:]) async throws
        -> (devices: [ObservedDevice], status: PlatformObservation) {
        var all: [String: FakeProcessRunner.Response] = [
            "xcode-select -p": .ok("/Applications/Xcode.app/Contents/Developer\n"),
            "xcodebuild -version": .ok("Xcode 26.6\nBuild version 17F113\n"),
        ]
        all.merge(responses) { _, new in new }
        let runner = FakeProcessRunner(responses: all, failures: failures)
        return try await SimulatorInventory(runner: runner, environment: [:]).observe()
    }

    @Test("lists available iOS Simulators with OS, model and run state, and omits what cannot run")
    func lists() async throws {
        let result = try await observe(["xcrun simctl list devices -j": .ok(devices), "xcrun simctl list devicetypes -j": .ok(types)])
        #expect(result.status == PlatformObservation(platform: .ios, status: .observed))
        let byName = Dictionary(uniqueKeysWithValues: result.devices.map { ($0.name, $0) })
        #expect(Set(byName.keys) == ["My phone", "Shut", "Starting", "iPhone Duo"])
        // A variant runtime such as iOS-27-2-iPhone19-4 is listed, not silently dropped.
        #expect(byName["iPhone Duo"]?.os == "iOS 27.2 (iPhone19-4)")
        #expect(byName["My phone"]?.os == "iOS 18.2")
        #expect(byName["My phone"]?.model == "iPhone 16 Pro")
        #expect(byName["My phone"]?.state == .running)
        #expect(byName["My phone"]?.id == "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")
        // A type simctl does not name falls back to the identifier; a device with none has no model.
        #expect(byName["Shut"]?.model == "iPad Air 11 inch M2")
        #expect(byName["Shut"]?.state == .stopped)
        #expect(byName["Starting"]?.model == nil)
        #expect(byName["Starting"]?.state == .transitioning)
    }

    @Test("an iOS runtime identifier the reader cannot parse makes the list partial instead of shorter")
    func unparsableRuntime() async throws {
        let odd = """
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-beta": [
          {"name": "Hidden", "udid": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", "state": "Shutdown", "isAvailable": true}]}}
        """
        let result = try await observe(["xcrun simctl list devices -j": .ok(odd), "xcrun simctl list devicetypes -j": .ok(types)])
        #expect(result.devices.isEmpty)
        #expect(result.status.status == .partial)
        #expect(result.status.reason?.contains("iOS-beta") == true)
    }

    @Test("a machine with Xcode and no Simulator is observed and empty, not unavailable")
    func none() async throws {
        let result = try await observe(["xcrun simctl list devices -j": .ok("{\"devices\": {}}"),
            "xcrun simctl list devicetypes -j": .ok(types)])
        #expect(result.devices.isEmpty)
        #expect(result.status.status == .observed)
    }

    @Test("missing Xcode, a failing simctl or unreadable output is unavailable with a reason")
    func unavailable() async throws {
        let noXcode = try await observe(["xcode-select -p": .failed(2, "xcode-select: error: no developer tools were found")])
        #expect(noXcode.status.status == .unavailable)
        #expect(noXcode.status.reason?.isEmpty == false)
        #expect(noXcode.devices.isEmpty)
        let failing = try await observe(["xcrun simctl list devices -j": .failed(1, "boom")])
        #expect(failing.status.status == .unavailable)
        let garbage = try await observe(["xcrun simctl list devices -j": .ok("not json")])
        #expect(garbage.status.status == .unavailable)
    }

    @Test("a failing device-type list only costs the model name")
    func typesMissing() async throws {
        let result = try await observe(["xcrun simctl list devices -j": .ok(devices),
            "xcrun simctl list devicetypes -j": .failed(1, "boom")])
        #expect(result.status.status == .observed)
        #expect(result.devices.first { $0.name == "My phone" }?.model == "iPhone 16 Pro")
    }

    @Test("cancellation stays a cancellation")
    func cancellation() async {
        await #expect(throws: CancellationError.self) {
            try await observe([:], failures: ["xcrun simctl list devices -j": CancellationError()])
        }
    }
}
