@testable import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("the device picker names a device, not its files")
struct DeviceTitleTests {
    /// #559: an AVD row held its ABI and the whole path of its folder.
    @Test("a row has the name and the OS; who made it or its id only tells two apart that read the same")
    func titles() {
        let pixel = RuntimeDeviceCandidate(id: "avd:Pixel_10", name: "Pixel_10", detail: "API 37 / arm64-v8a", origin: .external, avdDirectory: "/Users/me/.android/avd/Pixel_10.avd")
        let old = RuntimeDeviceCandidate(id: "avd:Pixel_9", name: "Pixel_9", detail: "API 35 / arm64-v8a", origin: .runstir, avdDirectory: "/Users/me/.android/avd/Pixel_9.avd")
        #expect(GUIText.deviceTitle(pixel, among: [pixel, old]) == "Pixel_10 · API 37")
        #expect(GUIText.deviceTitle(pixel, among: [pixel, old], running: ["avd:Pixel_10"]) == "Pixel_10 · API 37 · 켜짐")

        func phone(_ id: String, _ origin: DeviceOrigin, os: String = "iOS 27.2") -> RuntimeDeviceCandidate {
            RuntimeDeviceCandidate(id: id, name: "iPhone 17", detail: os, origin: origin)
        }
        let own = phone("11111111-AAAA", .runstir), other = phone("22222222-BBBB", .external), newer = phone("33333333-CCCC", .external, os: "iOS 27.3")
        #expect(GUIText.deviceTitle(newer, among: [own, other, newer]) == "iPhone 17 · iOS 27.3")
        #expect(GUIText.deviceTitle(own, among: [own, other, newer]) == "iPhone 17 · iOS 27.2 · \(DeviceOrigin.runstir.displayName)")
        let twin = phone("44444444-DDDD", .external)
        #expect(Set([other, twin].map { GUIText.deviceTitle($0, among: [own, other, twin]) }).count == 2)
        #expect(GUIText.deviceTitle(twin, among: [other, twin]).hasSuffix(" · 44444444"))
    }

    @Test("several AVDs that fit are no warning where the device is picked")
    func pickedDevice() {
        func report(_ required: String) -> DoctorReport {
            DoctorReport(checks: [CheckResult(id: "android.avd", category: "t", title: "t", outcome: .warning(
                observed: "multiple compatible running AVDs: A, B", required: required,
                remediation: Remediation(summary: "Set android.avd to one compatible AVD in mobile.yml.")))], toolFailures: ["left"])
        }
        let picked = report("android.avd in mobile.yml").whereDeviceIsPicked()
        #expect(picked.checks.map(\.status) == [.pass] && picked.checks[0].outcome.observed == "multiple compatible running AVDs: A, B")
        #expect(picked.toolFailures == ["left"])
        #expect(report("another").whereDeviceIsPicked().checks.map(\.status) == [.warning])
    }
}
