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
        #expect(refusal.contains("이유: 작업 op-up 진행 중."))
        let note = try #require(button.note)
        #expect(note == "사용 중: shop (실행) · 작업 op-up 진행 중")
    }

    @Test("what a finished run left is not said to be observed again, and an unconfirmed result stays unconfirmed")
    func leftBehind() throws {
        func note(_ id: String) -> String? { GUIText.devicePowerButton(entry(.running, id: id)).note }
        try leases.reserve(device: .device(.ios, "A"), owner: owner)
        #expect(note("A") == "사용 중: shop (실행) · 작업 op-up 결과 확인 불가")
        try leases.record(ResourceClaim(device: .device(.ios, "B"), platform: .ios, handle: "B", appID: "com.a.b", owner: owner))
        #expect(note("B") == "사용 중: shop (실행), 앱 com.a.b · 끝난 실행이 남긴 앱입니다. 지금 상태는 다시 확인하지 않았습니다")
        // A record that cannot be read is no free device.
        try FileManager.default.createDirectory(at: leases.directory, withIntermediateDirectories: true)
        let held = try leases.acquire([.device(.ios, "C")], owner: owner)
        defer { held.release() }
        for file in try FileManager.default.contentsOfDirectory(at: leases.directory, includingPropertiesForKeys: nil) where file.pathExtension == "lock" {
            try Data("x".utf8).write(to: file)
        }
        #expect(note("C") == "사용 여부 확인 불가 · 실행 중인 작업이 쓰고 있지만 그 기록을 읽을 수 없습니다")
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
