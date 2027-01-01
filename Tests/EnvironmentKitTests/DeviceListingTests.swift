import Core
import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("device list shared by the CLI and the GUI")
struct DeviceListingTests {
    private let repo = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: repo.url("leases")) }
    private var inventory: DeviceInventory { DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases) }

    private let udid = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
    private var simctl: FakeProcessRunner {
        FakeProcessRunner(responses: [
            "xcode-select -p": .ok("/Applications/Xcode.app/Contents/Developer\n"),
            "xcodebuild -version": .ok("Xcode 26.6\nBuild version 17F113\n"),
            "xcrun simctl list devices -j": .ok("""
            {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-18-2": [
              {"name": "My phone", "udid": "\(udid)", "state": "Shutdown", "isAvailable": true}]}}
            """),
            "xcrun simctl list devicetypes -j": .ok("{\"devicetypes\": []}"),
        ])
    }

    @Test("one platform filter reads only that platform's tools")
    func platformFilter() async throws {
        let runner = simctl
        let list = try await DeviceListing.run(environment: [:], platform: .ios, runner: runner, inventory: inventory)
        #expect(list.state == .devices)
        #expect(list.platforms.map(\.platform) == [.ios])
        #expect(runner.log.all.allSatisfy { $0.executable != "adb" && !$0.executable.hasSuffix("/adb") })
    }

    @Test("an unreadable platform is reported beside the devices of the readable one")
    func bothPlatforms() async throws {
        let list = try await DeviceListing.run(environment: [:], runner: simctl, inventory: inventory)
        #expect(list.state == .devices)
        #expect(list.devices.map(\.id) == [udid])
        #expect(list.platforms.map(\.status) == [.unavailable, .observed])
    }

    @Test("the window's list frees a simulator once the app that a run left there has ended", arguments: [false, true])
    func settled(_ runs: Bool) async throws {
        let owner = LeaseOwner(operationId: "op", command: "up", project: "/work/a")
        try leases.record(ResourceClaim(device: .device(.ios, udid), platform: .ios, handle: udid, appID: "com.a", owner: owner))
        var runner = simctl
        runner.responses["xcrun simctl spawn \(udid) launchctl list"] = .ok("PID\tStatus\tLabel\n\(runs ? "42" : "-")\t0\tUIKitApplication:com.a[a1b2][rb-legacy]\n")
        #expect(try await DeviceListing.run(environment: [:], runner: runner, inventory: inventory).devices.map(\.usage.status) == [.inUse])
        #expect(try await DeviceListing.settled(environment: [:], runner: runner, inventory: inventory).devices.map(\.usage.status) == [runs ? .inUse : .free])
        #expect(try leases.activeOperations().isEmpty)
    }

    @Test("human output names each device's judgement, flags what could not be read, and escapes tool text")
    func humanOutput() throws {
        let hostile = ObservedDevice(platform: .ios, id: udid, name: "Evil\u{1B}[2J\nname", os: "iOS 18.2", state: .stopped)
        let held = try leases.acquire([.device(.ios, udid)],
            owner: LeaseOwner(operationId: "op", command: "up", project: "/work/a"))
        defer { held.release() }
        let list = inventory.list(observed: [hostile], platforms: [
            PlatformObservation(platform: .ios, status: .observed),
            PlatformObservation(platform: .android, status: .unavailable, reason: "ANDROID_HOME must name the installed Android SDK."),
        ])
        let lines = DeviceListHumanOutput.lines(list)
        #expect(lines.output.count == 2)
        #expect(lines.output[0] == "ios: Evil\\u{001B}[2J\\u{000A}name — iOS 18.2, stopped, 외부 기기, in use by /work/a (up) [\(udid)]")
        #expect(lines.errors == ["android: ANDROID_HOME must name the installed Android SDK."])

        let empty = DeviceListHumanOutput.lines(inventory.list(observed: [], platforms: [PlatformObservation(platform: .ios, status: .observed)]))
        #expect(empty.output == ["no virtual devices on this machine"])
        #expect(empty.errors.isEmpty)
    }
}
