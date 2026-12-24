import Core
import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("device-home start and stop text")
struct DevicePowerTextTests {
    private let repo = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: repo.url("leases")) }
    private var inventory: DeviceInventory { DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases) }
    private let owner = LeaseOwner(operationId: "op-up", command: "up", project: "/work/shop")

    private func entry(_ state: DeviceRunState, id: String = UUID().uuidString) -> DeviceListEntry {
        inventory.list(observed: [ObservedDevice(platform: .ios, id: id, name: "My phone", os: "iOS 18.2", state: state)],
                       platforms: [PlatformObservation(platform: .ios, status: .observed)]).devices[0]
    }

    @Test("a free device offers the action its state allows, in words and an icon")
    func offered() {
        let start = GUIText.devicePowerButton(entry(.stopped))
        #expect(start.action == .start && start.enabled && start.refusal == nil && start.title == "실행")
        let stop = GUIText.devicePowerButton(entry(.running))
        #expect(stop.action == .stop && stop.enabled && stop.title == "종료")
        #expect(start.symbol != stop.symbol)
        let changing = GUIText.devicePowerButton(entry(.transitioning))
        #expect(!changing.enabled && changing.action == nil && changing.refusal != nil)
    }

    @Test("a held device's button is disabled and the refusal names the owning project and the reason")
    func refused() throws {
        let id = UUID().uuidString
        let lease = try leases.acquire([.device(.ios, id)], owner: owner)
        defer { lease.release() }
        let button = GUIText.devicePowerButton(entry(.running, id: id))
        #expect(!button.enabled)
        #expect(button.action == nil)
        let refusal = try #require(button.refusal)
        #expect(refusal.contains("shop"))
        #expect(refusal.contains("up operation op-up is running"))
        let note = try #require(button.note)
        #expect(note.hasPrefix("사용 중: shop (실행) · ") && note.contains("up operation op-up is running"))
    }

    @Test("only an observed new state reads as done; a refusal names its owner")
    func results() {
        func text(_ outcome: DevicePowerResult.Outcome, owner: LeaseOwner? = nil) -> (text: String, symbol: String) {
            GUIText.devicePowerResult(DevicePowerResult(action: .stop, deviceID: "id", outcome: outcome, owner: owner,
                detail: outcome == .succeeded ? "" : "tool words"), name: "My phone")
        }
        #expect(text(.succeeded).text == "My phone: 종료 완료")
        for outcome: DevicePowerResult.Outcome in [.refused, .failed, .unknown, .cancelled] {
            let result = text(outcome)
            #expect(!result.text.contains("완료") && !result.text.contains("종료했습니다"), "\(outcome)")
            #expect(result.text.contains("tool words"))
            #expect(result.symbol != text(.succeeded).symbol)
        }
        #expect(text(.refused, owner: owner).text.contains("shop의 up 작업이 사용 중입니다"))
    }
}
