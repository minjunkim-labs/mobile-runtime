@testable import Core
import Foundation
import TestSupport
import Testing

@Suite("device list judgement")
struct DeviceInventoryTests {
    private let scratch = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: scratch.url("leases")) }
    private var origins: DeviceOriginStore { DeviceOriginStore(leases: leases) }
    private var inventory: DeviceInventory { DeviceInventory(origins: origins, leases: leases) }

    private let observedBoth = [PlatformObservation(platform: .ios, status: .observed),
                                PlatformObservation(platform: .android, status: .observed)]
    private let owner = LeaseOwner(operationId: "op-1", command: "up", project: "/work/a")

    private func simulator(_ name: String, id: String = UUID().uuidString, state: DeviceRunState = .stopped) -> ObservedDevice {
        ObservedDevice(platform: .ios, id: id, name: name, os: "iOS 18.2", model: "iPhone", state: state)
    }

    private func only(_ device: ObservedDevice) -> DeviceListEntry {
        inventory.list(observed: [device], platforms: observedBoth).devices[0]
    }

    @Test("the same observation gives the same list whatever order the tools reported it in")
    func deterministic() {
        let one = simulator("iPhone 16", id: "11111111-1111-1111-1111-111111111111")
        let two = simulator("iPhone 15", id: "22222222-2222-2222-2222-222222222222")
        let pixel = ObservedDevice(platform: .android, id: "avd:Pixel", name: "Pixel", os: "API 34", state: .running)
        let forward = inventory.list(observed: [one, two, pixel], platforms: observedBoth)
        #expect(forward == inventory.list(observed: [pixel, two, one], platforms: Array(observedBoth.reversed())))
        #expect(forward.devices.map(\.id) == [pixel.id, two.id, one.id])
        #expect(forward.platforms.map(\.platform) == [.android, .ios])
    }

    @Test("origin follows the creation record, and a device that is gone is not listed")
    func origin() throws {
        let created = simulator("Made by Runstir")
        try origins.record(platform: .ios, id: created.id)
        let gone = UUID().uuidString
        try origins.record(platform: .ios, id: gone)
        let avd = try scratch.directory("avds/Pixel.avd")
        try origins.record(platform: .android, id: "Pixel", directory: avd)
        let pixel = ObservedDevice(platform: .android, id: "avd:Pixel", name: "Pixel", os: "API 34", state: .stopped, directory: avd)
        let reused = ObservedDevice(platform: .android, id: "avd:Moved", name: "Pixel", os: "API 34", state: .stopped,
            directory: try scratch.directory("elsewhere/Pixel.avd"))

        let list = inventory.list(observed: [created, simulator("By Xcode"), pixel, reused], platforms: observedBoth)
        #expect(list.devices.first { $0.id == created.id }?.origin == .runstir)
        #expect(list.devices.first { $0.name == "By Xcode" }?.origin == .external)
        #expect(list.devices.first { $0.id == pixel.id }?.origin == .runstir)
        #expect(list.devices.first { $0.id == reused.id }?.origin == .unknown)
        #expect(!list.devices.contains { $0.id == gone })
        #expect(list.devices.first { $0.id == pixel.id }?.directory == avd.path)
        #expect(list.devices.first { $0.id == created.id }?.directory == nil)
    }

    @Test("an unreadable origin record marks origins unknown and is reported, never rewritten")
    func unreadableOrigins() throws {
        try FileManager.default.createDirectory(at: leases.directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: origins.file)
        let list = inventory.list(observed: [simulator("A")], platforms: observedBoth)
        #expect(list.devices[0].origin == .unknown)
        #expect(list.warning != nil)
        #expect(try String(contentsOf: origins.file, encoding: .utf8) == "not json")
    }

    @Test("a device nobody holds is free and the listing creates nothing")
    func free() {
        #expect(only(simulator("A")).usage == .free)
        #expect(!FileManager.default.fileExists(atPath: leases.directory.path))
    }

    @Test("a live operation holds the device until its lease ends")
    func liveOperation() throws {
        let device = simulator("A")
        let held = try leases.acquire([.device(.ios, device.id)], owner: owner)
        let usage = only(device).usage
        #expect(usage.status == .inUse)
        #expect(usage.project == "/work/a")
        #expect(usage.command == "up")
        held.release()
        #expect(only(device).usage == .free)
    }

    @Test("an app a finished run left, and an unconfirmed reservation, keep the device in use without being settled")
    func leftBehind() throws {
        let claimed = simulator("Claimed")
        let reserved = simulator("Reserved")
        try leases.record(ResourceClaim(device: .device(.ios, claimed.id), platform: .ios, handle: claimed.id,
            appID: "com.example.app", owner: owner))
        try leases.reserve(device: .device(.ios, reserved.id), owner: owner)
        let before = try Data(contentsOf: leases.file(.device(.ios, claimed.id), "claim"))

        let usage = Dictionary(uniqueKeysWithValues: inventory.list(observed: [claimed, reserved], platforms: observedBoth)
            .devices.map { ($0.name, $0.usage) })
        #expect(usage["Claimed"]?.status == .inUse)
        #expect(usage["Claimed"]?.appID == "com.example.app")
        #expect(usage["Claimed"]?.project == "/work/a")
        #expect(usage["Reserved"]?.status == .inUse)
        #expect(usage["Reserved"]?.appID == nil)
        #expect(try Data(contentsOf: leases.file(.device(.ios, claimed.id), "claim")) == before)
    }

    @Test("an unreadable or redirected claim is unknown, not free", arguments: ["malformed", "symlink"])
    func unreadableClaim(_ mode: String) throws {
        let device = simulator("A")
        try FileManager.default.createDirectory(at: leases.directory, withIntermediateDirectories: true)
        let file = leases.file(.device(.ios, device.id), "claim")
        if mode == "symlink" {
            let target = leases.directory.appendingPathComponent("preserved")
            try Data("keep".utf8).write(to: target)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        } else {
            try Data("{".utf8).write(to: file)
        }
        #expect(only(device).usage.status == .unknown)
    }

    @Test("empty, unreadable and partial platforms stay distinguishable")
    func emptiness() {
        let unavailable = PlatformObservation(platform: .android, status: .unavailable, reason: "no SDK")
        let partial = PlatformObservation(platform: .android, status: .partial, reason: "some AVDs missing")
        let ios = PlatformObservation(platform: .ios, status: .observed)
        #expect(inventory.list(observed: [], platforms: [ios, ios]).state == .empty)
        #expect(inventory.list(observed: [], platforms: [ios, unavailable]).state == .unavailable)
        #expect(inventory.list(observed: [], platforms: [ios, partial]).state == .unavailable)
        let list = inventory.list(observed: [simulator("A")], platforms: [ios, unavailable])
        #expect(list.state == .devices)
        #expect(list.platforms.contains(unavailable))
    }

    @Test("the JSON document carries the shared envelope and every judged field")
    func json() throws {
        let device = simulator("A")
        try origins.record(platform: .ios, id: device.id)
        let held = try leases.acquire([.device(.ios, device.id)], owner: owner)
        defer { held.release() }
        let text = try DeviceListJSONDocument(list: inventory.list(observed: [device], platforms: observedBoth),
            toolVersion: "9.9.9").encoded()
        let root = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(root["schemaVersion"] as? Int == JSONOutput.schemaVersion)
        #expect(root["toolVersion"] as? String == "9.9.9")
        #expect(root["command"] as? String == "devices")
        #expect(root["state"] as? String == "devices")
        let entry = try #require((root["devices"] as? [[String: Any]])?.first)
        #expect(entry["id"] as? String == device.id)
        #expect(entry["platform"] as? String == "ios")
        #expect(entry["os"] as? String == "iOS 18.2")
        #expect(entry["model"] as? String == "iPhone")
        #expect(entry["state"] as? String == "stopped")
        #expect(entry["origin"] as? String == "runstir")
        let usage = try #require(entry["usage"] as? [String: Any])
        #expect(usage["status"] as? String == "in-use")
        #expect(usage["project"] as? String == "/work/a")
    }
}
