@testable import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("a drop approves only a new install on the virtual device that was named before it")
struct AppFileDropTests {
    private func entry(_ id: String, _ platform: ProjectPlatform = .ios, name: String = "iPhone 17", os: String = "iOS 27.0", state: DeviceRunState = .stopped,
                       origin: DeviceOrigin = .external, usage: DeviceUsage = .free) -> DeviceListEntry {
        DeviceListEntry(id: id, platform: platform, name: name, os: os, model: nil, state: state, origin: origin, usage: usage, directory: nil)
    }
    private func targets(_ devices: [DeviceListEntry]) -> [ProjectPlatform: AppFileDrop.Target] {
        AppFileDrop.targets(in: DeviceList(state: .devices, platforms: [], devices: devices, warning: nil))
    }

    @Test("a running free phone comes first, then one that Runstir made, then the newest; a used one is never named")
    func named() {
        let used = DeviceUsage(hold: .operation(LeaseOwner(operationId: "op", command: "up", project: "/other")))
        #expect(targets([entry("A"), entry("B", state: .running)])[.ios]?.id == "B")
        #expect(targets([entry("A"), entry("B", state: .running, usage: used)])[.ios]?.id == "A")
        #expect(targets([entry("A"), entry("B", state: .running, usage: DeviceUsage(hold: .unreadable("x")))])[.ios]?.id == "A")
        #expect(targets([entry("A", os: "iOS 27.0"), entry("B", os: "iOS 26.0", origin: .runstir)])[.ios]?.id == "B")
        #expect(targets([entry("A", os: "iOS 9.0"), entry("B", os: "iOS 27.0"), entry("C", name: "iPad Pro", os: "iOS 28.0")])[.ios]?.id == "B")
        #expect(targets([entry("A", state: .transitioning)]).isEmpty && targets([]).isEmpty)
        let both = targets([entry("A"), entry("avd:P", .android, name: "P", os: "API 36", state: .running)])
        #expect(both[.ios]?.boots == true && both[.android]?.boots == false)
        #expect(GUIText.dropTargets(both) == [".app → iPhone 17 (iOS 27.0) · 꺼져 있어 켬", ".apk → P (API 36)"])
    }

    private func plan(_ device: String = "A", name: String = "iPhone 17", ready: Bool = true, boot: String? = nil, pairing: String? = nil,
                      installed: String = "absent", replacement: Bool = false, downgrade: Bool = false, file: String = "App.app") throws -> AppFilePlan {
        let repo = try FixtureRepo()
        try repo.write(file, "x")
        let artifact = AppFileArtifact(file: try AppFileIdentity(url: repo.url(file)), contentIdentity: "hash",
            metadata: AppFileMetadata(platform: .ios, appID: "dev.app", name: "App", version: "1.0", build: "1", architectures: ["arm64"],
                                      minimumOS: "17.0", signatureCondition: "ad hoc"))
        return AppFilePlan(id: "p", artifact: artifact, device: AppFileDevice(id: device, handle: device, name: name, os: "iOS 27.0", architectures: ["arm64"],
            ready: ready, toolIdentity: "t", pairing: pairing, boot: boot), installed: AppFileInstalledState(state: installed), replacement: replacement,
            downgrade: downgrade, warnings: [])
    }

    @Test("only the named device, a new install and a virtual device are approved")
    func approves() throws {
        let running = AppFileDrop(targets: [.ios: .init(id: "A", name: "iPhone 17", os: "iOS 27.0", boots: false)])
        let off = AppFileDrop(targets: [.ios: .init(id: "A", name: "iPhone 17", os: "iOS 27.0", boots: true)])
        #expect(running.approves(try plan()))
        // It was named as off and someone started it since: nothing more than the drop said happens.
        #expect(off.approves(try plan()))
        #expect(off.approves(try plan(ready: false, boot: "required", installed: "unobserved")))
        #expect(!running.approves(try plan(ready: false, boot: "required", installed: "unobserved")))
        #expect(!running.approves(try plan("B")))
        #expect(!running.approves(try plan(name: "renamed")))
        #expect(!running.approves(try plan(pairing: "paired")))
        #expect(!running.approves(try plan(installed: "installed", replacement: true)))
        #expect(!running.approves(try plan(installed: "installed", replacement: true, downgrade: true)))
        #expect(!running.approves(try plan(installed: "unknown")))
        #expect(!running.approves(try plan(file: "App.ipa")))
        #expect(!AppFileDrop(targets: [:]).approves(try plan()))
    }

    @Test("a device is planned for only when it was named for the file's platform and is still there")
    func device() throws {
        var operation = AppFileOperation(id: "o", command: "app run")
        let drop = AppFileDrop(targets: [.ios: .init(id: "A", name: "iPhone 17", os: "iOS 27.0", boots: false)])
        #expect(drop.device(for: operation) == nil)
        let made = try plan()
        operation.artifact = made.artifact
        #expect(drop.device(for: operation) == nil)
        operation.devices = [made.device]
        #expect(drop.device(for: operation) == "A")
        #expect(AppFileDrop(targets: [.android: .init(id: "A", name: "P", os: "API 36", boots: false)]).device(for: operation) == nil)
        operation.artifact = try plan(file: "App.ipa").artifact
        #expect(drop.device(for: operation) == nil)
    }

    @Test("an app bundle is an app file, and a folder is only listed")
    func items() throws {
        let repo = try FixtureRepo()
        let folder = try repo.directory("project"), app = try repo.directory("My.app")
        try repo.write("a.APK", "x"); try repo.write("b.ipa", "x"); try repo.write("notes.txt", "x")
        #expect(DroppedItem(folder) == .folder(folder) && DroppedItem(app) == .appFile(app))
        #expect(DroppedItem(repo.url("a.APK")) == .appFile(repo.url("a.APK")) && DroppedItem(repo.url("b.ipa")) == .appFile(repo.url("b.ipa")))
        #expect(DroppedItem(repo.url("notes.txt")) == .other(repo.url("notes.txt")) && DroppedItem(repo.url("gone.apk")) == .other(repo.url("gone.apk")))
    }
}
