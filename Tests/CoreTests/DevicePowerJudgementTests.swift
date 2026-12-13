@testable import Core
import Foundation
import TestSupport
import Testing

@Suite("device-home start and stop judgement")
struct DevicePowerJudgementTests {
    private let scratch = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: scratch.url("leases")) }
    private var inventory: DeviceInventory { DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases) }
    private let owner = LeaseOwner(operationId: "op-1", command: "up", project: "/work/a")

    private func entry(_ state: DeviceRunState, id: String = UUID().uuidString) -> DeviceListEntry {
        inventory.list(observed: [ObservedDevice(platform: .ios, id: id, name: "A", os: "iOS 18.2", state: state)],
                       platforms: [PlatformObservation(platform: .ios, status: .observed)]).devices[0]
    }

    @Test("a free device may be started when stopped and stopped when running; a changing one may not")
    func free() {
        #expect(DevicePowerJudgement(entry(.stopped)) == .allowed(.start))
        #expect(DevicePowerJudgement(entry(.running)) == .allowed(.stop))
        #expect(DevicePowerJudgement(entry(.transitioning)) == .transitioning)
    }

    @Test("a device a live operation, a finished run's app or an unconfirmed reservation holds is never offered")
    func held() throws {
        let live = UUID().uuidString, claimed = UUID().uuidString, reserved = UUID().uuidString
        let lease = try leases.acquire([.device(.ios, live)], owner: owner)
        defer { lease.release() }
        try leases.record(ResourceClaim(device: .device(.ios, claimed), platform: .ios, handle: claimed, appID: "com.example.app", owner: owner))
        try leases.reserve(device: .device(.ios, reserved), owner: owner)
        for id in [live, claimed, reserved] {
            guard case .held(let usage) = DevicePowerJudgement(entry(.running, id: id)) else {
                Issue.record("\(id) was offered"); continue
            }
            #expect(usage.status == .inUse)
            #expect(usage.project == "/work/a")
            #expect(usage.detail != nil)
        }
    }

    @Test("a hold whose owner cannot be read is not free")
    func unreadable() throws {
        let id = UUID().uuidString
        try FileManager.default.createDirectory(at: leases.directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: leases.file(.device(.ios, id), "claim"))
        guard case .held(let usage) = DevicePowerJudgement(entry(.stopped, id: id)) else {
            Issue.record("an unreadable claim was offered"); return
        }
        #expect(usage.status == .unknown)
    }
}
