@testable import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("cleanup of unused tools and virtual devices")
struct ToolCleanupTests {
    private let repo = try! FixtureRepo()
    private var leases: ResourceLeases { ResourceLeases(directory: repo.url("leases")) }
    private var store: ToolOriginStore { ToolOriginStore(leases: leases) }
    private var permissions: RepositoryPermissionStore { RepositoryPermissionStore(directory: repo.url("support"), leases: leases) }
    private var lastRuns: LastRunStore { LastRunStore(directory: repo.url("support"), leases: leases) }
    private var environment: [String: String] { ["HOME": repo.url("home").path] }
    private let udid = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"

    private func simctl(_ devices: String = "") -> FakeProcessRunner {
        FakeProcessRunner(responses: [
            "xcode-select -p": .ok("/Applications/Xcode.app/Contents/Developer\n"),
            "xcodebuild -version": .ok("Xcode 26.6\nBuild version 17F113\n"),
            "xcrun simctl list devices -j": .ok("{\"devices\": {\"com.apple.CoreSimulator.SimRuntime.iOS-18-2\": [\(devices)]}}"),
            "xcrun simctl list devicetypes -j": .ok("{\"devicetypes\": []}"),
            "xcrun simctl delete \(udid)": .ok(""),
        ])
    }

    /// Installed by Runstir, as the record of an approved preparation leaves it.
    private func install(_ package: String, _ version: String, at path: String, root: String) throws -> ToolOriginStore.Record {
        try repo.write("\(path)/bin/tool", "tool")
        let artifact = InstallationArtifact(url: URL(string: "https://example.com/tool.tar.gz")!, checksumAlgorithm: "sha256", checksum: "00", size: 1)
        try store.record(InstallationMetadata(package: package, revision: version, destination: repo.url(path), resourceRoot: repo.url(root),
                                              artifact: artifact, requiredFile: "bin/tool"))
        return try #require(try store.installed().first { $0.package == package && $0.version == version })
    }

    private func record(_ package: String, path: String = "/tools/one", root: String = "/tools") throws -> ToolOriginStore.Record {
        try repo.write("any/file", "")
        return ToolOriginStore.Record(package: package, version: "1", path: path, root: root, folder: try RecordedFolder(repo.url("any")))
    }

    private func device(_ state: DeviceRunState = .stopped, usage: DeviceUsage = .free) -> DeviceListEntry {
        DeviceListEntry(id: "avd:Pixel", platform: .android, name: "Pixel", os: "Android 16", model: nil, state: state, origin: .runstir, usage: usage, directory: "/avd/Pixel.avd")
    }

    @Test("a tool stays while a project needs it, and while some project's tools are not known")
    func tools() throws {
        let tool = ToolCleanup.Item.Content.tool(try record("tools.node", path: "/tools/installs/node/22.1.0"))
        func judge(_ uses: [ProjectUse], _ area: ProjectUse.Area = .tools) -> ToolCleanup.Reason? { ToolCleanup.keep(tool, area: area, uses: uses, facts: .init()) }
        var user = ProjectUse(name: "shop")
        #expect(judge([user]) == nil)
        user.paths = ["/tools/installs/node/22.1.0/bin/node"]
        #expect(judge([user]) == .needed(["shop"]))
        // Another version whose name only starts the same.
        user.paths = ["/tools/installs/node/22.1.01/bin/node"]
        #expect(judge([user]) == nil)
        var unread = ProjectUse(name: "old")
        unread.gaps = [.tools: "까닭"]
        #expect(judge([user, unread]) == .unconfirmed(["old: 까닭"]))
        #expect(judge([user, unread], .androidSDK) == nil)
    }

    @Test("what other things on this Mac depend on stays, whoever made them")
    func dependencies() throws {
        func judge(_ package: String, _ facts: ToolCleanup.Facts) throws -> ToolCleanup.Reason? {
            ToolCleanup.keep(.tool(try record(package)), area: .androidSDK, uses: [], facts: facts)
        }
        var facts = ToolCleanup.Facts()
        #expect(try judge("tools.mise", facts) == nil)
        facts.managed = ["/tools": ["node 22.1.0"]]
        #expect(try judge("tools.mise", facts) == .dependedOn(["node 22.1.0"]))
        #expect(try judge("emulator", facts) == nil)
        facts.images = ["system-images/android-36/google_apis/arm64-v8a": ["Mine"]]
        facts.avds = ["Mine"]
        #expect(try judge("system-images;android-36;google_apis;arm64-v8a", facts) == .dependedOn(["Mine"]))
        #expect(try judge("system-images;android-35;google_apis;arm64-v8a", facts) == nil)
        #expect(try judge("emulator", facts) == .dependedOn(["Mine"]))
        #expect(try judge("platform-tools", facts) == .dependedOn(["Mine"]))
        #expect(try judge("platforms;android-36", facts) == nil)
        facts = ToolCleanup.Facts(readsEveryAVD: false)
        #expect(try judge("system-images;android-35;google_apis;arm64-v8a", facts) != nil)
        #expect(try judge("emulator", facts) != nil)
    }

    @Test("a device stays while it runs, while something holds it, and while a project uses it")
    func devices() {
        func judge(_ entry: DeviceListEntry, _ uses: [ProjectUse] = [], owner: String? = nil) -> ToolCleanup.Reason? {
            ToolCleanup.keep(.device(entry), area: .devices, uses: uses, facts: .init(), owner: owner)
        }
        #expect(judge(device()) == nil)
        #expect(judge(device(.running)) == .running)
        #expect(judge(device(.transitioning)) == .running)
        let held = DeviceUsage(hold: .operation(LeaseOwner(operationId: "1", command: "up", project: "/work/shop")))
        #expect(judge(device(usage: held)) == .held("/work/shop"))
        #expect(judge(device(usage: held), owner: "/work/shop") == nil)
        var user = ProjectUse(name: "shop")
        user.devices = ["avd:Pixel"]
        #expect(judge(device(), [user]) == .needed(["shop"]))
    }

    @Test("only the kinds of things that a check could not tell are unknown", arguments: [
        ("tools.node", [ProjectUse.Area.tools]), ("android.tools.java", [.tools]), ("dependencies.node", []), ("ios.xcode.ready", []),
        ("android.sdk.package.emulator", [.androidSDK]), ("ios.simulator", [.devices]), ("flutter.sdk", [.flutter]), ("something.new", ProjectUse.Area.allCases),
    ])
    func areas(_ id: String, _ expected: [ProjectUse.Area]) { #expect(ProjectUse.areas(of: id) == expected) }

    @Test("every AVD folder is read for the image it uses; one that cannot be read leaves the images unknown")
    func avds() throws {
        try repo.write("home/.android/avd/One.ini", "path=\(repo.url("avds/One.avd").path)\n")
        try repo.write("avds/One.avd/config.ini", "hw.ramSize = 2048\nimage.sysdir.1 = system-images/android-36/google_apis/arm64-v8a/\n")
        var facts = ToolCleanup.facts(records: [], environment: environment)
        #expect(facts.readsEveryAVD)
        #expect(facts.avds == ["One"])
        #expect(facts.images == ["system-images/android-36/google_apis/arm64-v8a": ["One"]])
        try repo.write("home/.android/avd/Two.ini", "path=\(repo.url("avds/Two.avd").path)\n")
        facts = ToolCleanup.facts(records: [], environment: environment)
        #expect(!facts.readsEveryAVD)
        #expect(facts.avds == ["One", "Two"])
    }

    private func look(_ projects: [ProjectList.Item] = [], runner: FakeProcessRunner) async throws -> ToolCleanup.Survey {
        try await ToolCleanup.survey(projects: projects, environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns)
    }

    private func remove(_ items: [ToolCleanup.Item], runner: FakeProcessRunner) async throws -> [ToolCleanup.Outcome] {
        try await ToolCleanup.remove(items, projects: [], environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns)
    }

    @Test("a picked tool is removed with its record; what Runstir did not install is only named")
    func removesTool() async throws {
        let node = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        try repo.write("mise/installs/node/20.0.0/bin/node", "other")
        let runner = simctl()
        let survey = try await look(runner: runner)
        #expect(survey.items.map(\.content) == [.tool(node)])
        #expect(survey.items.allSatisfy { $0.kept == nil && ($0.bytes ?? 0) > 0 })
        #expect(survey.others.map(\.name) == ["node 20.0.0"])
        let outcomes = try await remove(survey.items, runner: runner)
        #expect(outcomes.map(\.state) == [.removed])
        #expect(!FileManager.default.fileExists(atPath: node.path))
        #expect(try store.installed().isEmpty)
        #expect(FileManager.default.fileExists(atPath: repo.url("mise/installs/node/20.0.0/bin/node").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: repo.url("mise/installs/node").path) == ["20.0.0"])
    }

    @Test("a folder that took the tool's place after the check is not removed")
    func replaced() async throws {
        let node = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        let runner = simctl()
        let items = try await look(runner: runner).items
        try FileManager.default.moveItem(atPath: node.path, toPath: repo.url("moved").path)
        try repo.write("mise/installs/node/22.1.0/bin/tool", "theirs")
        let outcomes = try await remove(items, runner: runner)
        #expect(outcomes.count == 1)
        #expect(outcomes.first?.state != .removed)
        #expect(FileManager.default.fileExists(atPath: node.path + "/bin/tool"))
    }

    @Test("nothing is removed while another work runs")
    func busy() async throws {
        let node = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        let runner = simctl()
        let items = try await look(runner: runner).items
        let lease = try leases.acquire([.device(.ios, "elsewhere")], owner: LeaseOwner(operationId: "1", command: "up", project: "/work/a"))
        #expect(try leases.activeOperations().map { $0?.command } == ["up"])
        #expect(try await remove(items, runner: runner).map(\.state) == [.busy])
        #expect(FileManager.default.fileExists(atPath: node.path))
        lease.release()
        #expect(try leases.activeOperations().isEmpty)
    }

    @Test("a folder whose code may not run keeps everything")
    func notAllowed() async throws {
        _ = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        try repo.write("shop/package.json", "{}")
        let list = ProjectList(directory: repo.url("support"), leases: leases)
        try list.add(repo.url("shop"))
        let survey = try await look(try list.items(), runner: simctl())
        #expect(survey.items.allSatisfy { if case .unconfirmed? = $0.kept { true } else { false } })
        #expect(survey.unread.count == 1)
    }

    @Test("a simulator that is still listed after the deletion is a failure")
    func simulator() async throws {
        let listed = simctl("{\"name\": \"Runstir\", \"udid\": \"\(udid)\", \"state\": \"Shutdown\", \"isAvailable\": true}")
        try DeviceOriginStore(leases: leases).record(platform: .ios, id: udid)
        let items = try await look(runner: listed).items
        #expect(items.map(\.id) == ["device:ios:\(udid)"])
        #expect(items.allSatisfy { $0.kept == nil })
        let outcomes = try await remove(items, runner: listed)
        #expect(listed.log.all.contains { $0.arguments == ["simctl", "delete", udid] })
        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { if case .failed = $0.state { true } else { false } })
    }

    @Test("the confirmation names every item, its size and what cannot be undone")
    func confirmation() throws {
        let items = [ToolCleanup.Item(content: .tool(try record("tools.node")), bytes: 2_000_000, kept: nil), ToolCleanup.Item(content: .device(device()), bytes: nil, kept: nil)]
        let text = GUIText.cleanupConfirmation(items)
        for part in ["Node.js 1 (2MB)", "Pixel · Android 16 (크기 확인 불가)", "크기를 모르는 것 1개", "되돌릴 수 없습니다", "앱과 데이터도", "목록에 없는 프로젝트"] { #expect(text.contains(part)) }
    }
}
