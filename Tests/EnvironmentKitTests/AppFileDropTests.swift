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
        // An app that a finished run left holds a simulator only while it runs.
        let left = DeviceUsage(hold: .claim(ResourceClaim(device: .device(.ios, "B"), platform: .ios, handle: "B", appID: "dev.shop",
                                                          owner: LeaseOwner(operationId: "op", command: "up", project: "/other"))))
        #expect(targets([entry("B", usage: left)])[.ios]?.id == "B")
        #expect(targets([entry("B", state: .running, usage: left)]).isEmpty)
        #expect(targets([entry("A", os: "iOS 27.0"), entry("B", os: "iOS 26.0", origin: .runstir)])[.ios]?.id == "B")
        #expect(targets([entry("A", os: "iOS 9.0"), entry("B", os: "iOS 27.0"), entry("C", name: "iPad Pro", os: "iOS 28.0")])[.ios]?.id == "B")
        #expect(targets([entry("A", state: .transitioning)]).isEmpty && targets([]).isEmpty)
        let both = targets([entry("A"), entry("avd:P", .android, name: "P", os: "API 36", state: .running)])
        #expect(both[.ios]?.boots == true && both[.android]?.boots == false)
        #expect(GUIText.dropTargets(both) == [".app → iPhone 17 (iOS 27.0) · 꺼져 있어 켬", ".apk → P (API 36)"])
    }

    private func plan(_ device: String = "A", name: String = "iPhone 17", platform: ProjectPlatform = .ios, os: String = "27.0", ready: Bool = true, boot: String? = nil, pairing: String? = nil,
                      installed: String = "absent", replacement: Bool = false, downgrade: Bool = false, file: String = "App.app") throws -> AppFilePlan {
        let repo = try FixtureRepo()
        try repo.write(file, "x")
        let artifact = AppFileArtifact(file: try AppFileIdentity(url: repo.url(file)), contentIdentity: "hash",
            metadata: AppFileMetadata(platform: platform, appID: "dev.app", name: "App", version: "1.0", build: "1", architectures: ["arm64"],
                                      minimumOS: "17.0", signatureCondition: "ad hoc"))
        return AppFilePlan(id: "p", artifact: artifact, device: AppFileDevice(id: device, handle: device, name: name, os: os, architectures: ["arm64"],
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
        // Made again under the same id and name with another system.
        #expect(!AppFileDrop(targets: [.ios: .init(id: "A", name: "iPhone 17", os: "iOS 26.0", boots: false)]).approves(try plan()))
        // The list says `API 36` where the plan says `36`.
        for (listed, approved) in [("API 36", true), ("API 35", false), ("unknown", false)] {
            let drop = AppFileDrop(targets: [.android: .init(id: "avd:P", name: "P", os: listed, boots: false)])
            #expect(drop.approves(try plan("avd:P", name: "P", platform: .android, os: "36", file: "App.apk")) == approved)
        }
        #expect(!running.approves(try plan(pairing: "paired")))
        #expect(!running.approves(try plan(installed: "installed", replacement: true)))
        #expect(!running.approves(try plan(installed: "installed", replacement: true, downgrade: true)))
        #expect(!running.approves(try plan(installed: "unknown")))
        #expect(!running.approves(try plan(file: "App.ipa")))
        #expect(!AppFileDrop(targets: [:]).approves(try plan()))
    }

    @Test("the named device is planned for, then a suggested one that is asked about, and never a physical one")
    func device() throws {
        let home = try FixtureRepo(), leases = ResourceLeases(directory: home.url("leases"))
        var operation = AppFileOperation(id: "o", command: "app run")
        let a = AppFileDrop.Target(id: "A", name: "iPhone 17", os: "iOS 27.0", boots: false)
        let named = AppFileDrop(targets: [.ios: a]), unnamed = AppFileDrop(targets: [:])
        #expect(named.device(for: operation, leases: leases) == nil)
        let made = try plan()
        operation.artifact = made.artifact
        #expect(named.device(for: operation, leases: leases) == nil)
        operation.devices = [made.device]
        #expect(named.device(for: operation, leases: leases) == "A")
        #expect(AppFileDrop(targets: [.android: a]).device(for: operation, leases: leases) == nil)
        // Nothing was named on screen: the suggested device is shown with its plan, and that plan is not approved yet.
        #expect(unnamed.device(for: operation, leases: leases) == nil)
        #expect(unnamed.device(for: operation, suggested: [.ios: a], leases: leases) == "A" && !unnamed.approves(made))
        operation.devices = [try plan(pairing: "paired").device]
        #expect(named.device(for: operation, suggested: [.ios: a], leases: leases) == nil)
        operation.devices = [made.device]
        operation.artifact = try plan(file: "App.ipa").artifact
        #expect(named.device(for: operation, suggested: [.ios: a], leases: leases) == nil)
    }

    @Test("a file that was installed before goes back to its device and is asked about, instead of starting another one")
    func again() throws {
        let home = try FixtureRepo(), leases = ResourceLeases(directory: home.url("leases"))
        var operation = AppFileOperation(id: "o", command: "app run")
        let first = try plan("B"), other = try plan("A")
        operation.artifact = first.artifact
        operation.devices = [other.device, first.device]
        let drop = AppFileDrop(targets: [.ios: .init(id: "A", name: "iPhone 17", os: "iOS 27.0", boots: true)])
        #expect(drop.device(for: operation, leases: leases) == "A")
        let device = ResourceKey.device(.ios, "B")
        let owner = LeaseOwner(operationId: "op", command: "app run", project: first.artifact.project)
        let lease = try leases.acquire([device], owner: owner)
        try leases.record(ResourceClaim(device: device, platform: .ios, handle: "B", appID: "dev.app", owner: owner))
        lease.release()
        #expect(drop.device(for: operation, leases: leases) == "B" && !drop.approves(first))
        // Another file has nothing there.
        operation.artifact = other.artifact
        #expect(drop.device(for: operation, leases: leases) == "A")
    }

    @Test("only an app file that came alone goes on, and a web address is no file here")
    func contents() throws {
        let repo = try FixtureRepo()
        let app = try repo.directory("My.app"), symbols = try repo.directory("My.app.dSYM")
        try repo.write("a.apk", "x"); try repo.write("notes.txt", "x")
        #expect(DropContents([app]).single == app)
        #expect(DropContents([app, symbols]).single == nil && DropContents([app, symbols]).folders == [symbols])
        #expect(DropContents([repo.url("a.apk"), repo.url("notes.txt")]).single == nil)
        #expect(DropContents([app, repo.url("a.apk")]).single == nil && DropContents([app, repo.url("a.apk")]).appFiles.count == 2)
        let web = try #require(URL(string: "https://example.com\(repo.url("a.apk").path)"))
        #expect(DropContents([web]).appFiles.isEmpty && DropContents([web]).unknown == [web.absoluteString])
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
