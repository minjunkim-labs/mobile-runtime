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
        func judge(_ uses: [ProjectUse], _ facts: ToolCleanup.Facts = .init()) -> ToolCleanup.Reason? { ToolCleanup.keep(tool, uses: uses, facts: facts) }
        var user = ProjectUse(name: "shop")
        #expect(judge([user]) == nil)
        user.paths = ["/tools/installs/node/22.1.0/bin/node"]
        #expect(judge([user]) == .needed(["shop"]))
        // Another version whose name only starts the same.
        user.paths = ["/tools/installs/node/22.1.01/bin/node"]
        #expect(judge([user]) == nil)
        var old = ProjectUse(name: "old")
        old.deviceGaps = [.ios: "까닭"]
        #expect(judge([user, old]) == nil)
        old.toolGap = "까닭"
        #expect(judge([user, old]) == .unconfirmed(["old: 까닭"]))
    }

    @Test("a version that a file declares is in use, as exactly as it is written", arguments: [("22.1.0", true), ("v22.1.0", true), ("22", true), ("22.1", true), ("2", false), ("20.1.0", false)])
    func declared(_ version: String, _ used: Bool) throws {
        try repo.write("app/.nvmrc", version)
        try repo.write("any/file", "")
        var use = ProjectUse(name: "app")
        use.add(declaredIn: [repo.url("app")])
        let node = ToolOriginStore.Record(package: "tools.node", version: "22.1.0", path: "/tools/node", root: "/tools", folder: try RecordedFolder(repo.url("any")))
        #expect(use.declares(node) == used)
        #expect(use.toolGap == nil)
    }

    @Test("a declaration that names no version, or a mise file that Runstir does not read, leaves the tools unknown")
    func undeclared() throws {
        try repo.write("lts/.nvmrc", "lts/*")
        try repo.write("local/mise.local.toml", "[tools]\nnode = \"22\"\n")
        try repo.write("home/.config/mise/conf.d/tools.toml", "[tools]\nnode = \"22\"\n")
        try repo.write("range/.nvmrc", "20.x")
        for (folder, file) in [("one", "mise.test.toml"), ("two", ".config/mise.local.toml"), ("three", ".mise/config.local.toml"), ("four", "mise/conf.d/a.toml"), ("five", ".config/mise/mise.toml")] {
            try repo.write("\(folder)/\(file)", "[tools]\nnode = \"22\"\n")
        }
        for folder in ["lts", "local", "home", "range", "one", "two", "three", "four", "five"] {
            var use = ProjectUse(name: folder)
            use.add(declaredIn: [repo.url(folder)])
            #expect(use.toolGap != nil)
        }
    }

    @Test("a tool that a generated file of the app names is in use, also after the project declares another")
    func generated() throws {
        try repo.write("app/ios/.xcode.env", "export NODE_BINARY=$(command -v node)\n")
        var use = ProjectUse(name: "app")
        use.add(generatedIn: repo.url("app"))
        #expect(use.paths.isEmpty)
        try repo.write("app/ios/.xcode.env.local", "export NODE_BINARY=\"/tools/installs/node/22.1.0/bin/node\"\n")
        try repo.write("app/ios/Flutter/Generated.xcconfig", "// made by Flutter\nFLUTTER_ROOT=/tools/versions/one\n")
        try repo.write("app/android/local.properties", "sdk.dir=/sdk\nflutter.sdk=/tools/versions/two\n")
        use.add(generatedIn: repo.url("app"))
        for folder in ["/tools/installs/node/22.1.0", "/tools/versions/one", "/tools/versions/two"] { #expect(use.uses(folder)) }
        try repo.write("app/ios/Flutter/flutter_export_environment.sh", "#!/bin/sh\nexport \"FLUTTER_ROOT=/tools/versions/three\"\n")
        use.add(generatedIn: repo.url("app"))
        #expect(use.uses("/tools/versions/three"))
        #expect(use.toolGap == nil)
        // A place that only a shell knows.
        try repo.write("shell/ios/.xcode.env.local", "export NODE_BINARY=\"$HOME/node/bin/node\"\n")
        var shell = ProjectUse(name: "shell")
        shell.add(generatedIn: repo.url("shell"))
        #expect(shell.toolGap != nil)
        try repo.directory("other/android/local.properties")
        use.add(generatedIn: repo.url("other"))
        #expect(use.toolGap != nil)
    }

    @Test("what other things on this Mac depend on stays, whoever made them")
    func dependencies() throws {
        var uses: [ProjectUse] = []
        func judge(_ package: String, _ facts: ToolCleanup.Facts) throws -> ToolCleanup.Reason? {
            ToolCleanup.keep(.tool(try record(package)), uses: uses, facts: facts)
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
        // The plan does not read what the libraries of an Android app compile with.
        uses = [ProjectUse(name: "shop")]
        uses[0].platforms = [.android]
        for package in ["platforms;android-34", "ndk;27.1.12297006", "tools.java"] { #expect(try judge(package, .init()) != nil) }
        for package in ["system-images;android-35;google_apis;arm64-v8a", "tools.node", "flutter;3.41.0;stable;arm64"] { #expect(try judge(package, .init()) == nil) }
        // It would make a device from an image, and which one is not known.
        uses[0].deviceGaps = [.android: "까닭"]
        #expect(try judge("system-images;android-35;google_apis;arm64-v8a", .init()) == .unconfirmed(["shop: 까닭"]))
        #expect(try judge("tools.node", .init()) == nil)
        uses[0].toolGap = "까닭"
        #expect(try judge("system-images;android-35;google_apis;arm64-v8a", .init()) == .unconfirmed(["shop: 까닭"]))
    }

    @Test("a device stays while it runs, while something holds it, and while a project uses it")
    func devices() {
        func judge(_ entry: DeviceListEntry, _ uses: [ProjectUse] = [], facts: ToolCleanup.Facts = .init(), owner: String? = nil) -> ToolCleanup.Reason? {
            ToolCleanup.keep(.device(entry), uses: uses, facts: facts, owner: owner)
        }
        #expect(judge(device()) == nil)
        #expect(judge(device(.running)) == .running)
        #expect(judge(device(.transitioning)) == .running)
        let owner = LeaseOwner(operationId: "1", command: "up", project: "/work/shop")
        let held = DeviceUsage(hold: .operation(owner))
        #expect(judge(device(usage: held)) == .held("/work/shop"))
        #expect(judge(device(usage: held), owner: "/work/shop") == nil)
        var user = ProjectUse(name: "shop")
        user.devices = ["avd:Pixel"]
        #expect(judge(device(), [user]) == .needed(["shop"]))
        // The window would take it for this project when nobody picks one.
        user.devices = []
        user.platforms = [.android]
        #expect(judge(device(), [user]) == nil)
        #expect(judge(device(), [user], facts: .init(defaults: [.android: "avd:Pixel"])) == .needed(["shop"]))
        // A finished run left its app. It shows which project used the device.
        let left = DeviceUsage(hold: .claim(ResourceClaim(device: .device(.android, "avd:Pixel"), platform: .android, handle: "emulator-5554", appID: "dev.shop", owner: owner)))
        #expect(judge(device(usage: left)) == .held("/work/shop"))
        #expect(judge(device(usage: left), [ProjectUse(name: "shop", folder: "/work")]) == .needed(["shop"]))
        #expect(judge(device(usage: left), [ProjectUse(name: "shop", folder: "/work/sho")]) == .held("/work/shop"))
        #expect(judge(device(usage: DeviceUsage(hold: .unconfirmed(owner)))) == .held("/work/shop"))
        var unread = ProjectUse(name: "shop")
        unread.toolGap = "까닭"
        unread.deviceGaps = [.ios: "까닭"]
        #expect(judge(device(), [unread]) == nil)
        let phone = DeviceListEntry(id: "A", platform: .ios, name: "iPhone", os: "iOS 27.0", model: nil, state: .stopped, origin: .runstir,
            usage: DeviceUsage(hold: .claim(ResourceClaim(device: .device(.ios, "A"), platform: .ios, handle: "A", appID: "dev.shop", owner: owner))), directory: nil)
        #expect(judge(phone) == nil)
        #expect(judge(phone, [ProjectUse(name: "shop", folder: "/work/shop")]) == .needed(["shop"]))
        // A run in a workspace names the workspace, whichever of the two is listed.
        #expect(judge(phone, [ProjectUse(name: "shop", folder: "/work/shop/apps/a")]) == .needed(["shop"]))
        #expect(ProjectUse.overlaps("/work/shop/apps/a", "/work/shop"))
        #expect(!ProjectUse.overlaps("/work/shopping", "/work/shop"))
        unread.deviceGaps = [.android: "까닭"]
        #expect(judge(device(), [unread]) == .unconfirmed(["shop: 까닭"]))
        #expect(judge(device(), facts: .init(locked: ["avd:Pixel"])) != nil)
        // Another AVD keeps its data in the same folder.
        #expect(judge(device(), facts: .init(folders: ["/avd/Pixel.avd": ["Mine", "Pixel"]])) == .dependedOn(["Mine"]))
        #expect(judge(device(), facts: .init(folders: ["/avd/Pixel.avd": ["Pixel"], "/avd/Mine.avd": ["Mine"]])) == nil)
        // An emulator that does not answer is listed as stopped.
        #expect(judge(device(), facts: .init(unreadPlatforms: [.android])) != nil)
        #expect(judge(device(), facts: .init(unreadPlatforms: [.ios])) == nil)
    }

    private func step(_ id: String, _ kind: String, target: String = "") -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: target, observed: nil, required: nil, source: CheckSource(origin: "test"), command: nil, remediation: nil)
    }

    private func read(_ checks: [PreparationStep], warnings: Set<String> = []) throws -> ProjectUse {
        let platform = PreparationPlatform(platform: .ios, state: "", checks: checks)
        let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: repo.root), app: ".", projectKind: "react-native", platforms: [platform], steps: [], files: [:], installed: [:])
        var use = ProjectUse(name: "shop")
        use.add(plan, platform: .ios, warnings: warnings)
        return use
    }

    @Test("what a plan could not tell stays unknown, apart for the tools and for the devices")
    func plans() throws {
        let device = step("ios.simulator.create", "install"), node = step("tools.node", "reuse", target: "/tools/installs/node/22.1.0/bin/node")
        let whole = try read([node, device, step("dependencies.node", "align"), step("ios.host.storage", "provider")])
        #expect(whole.gap == nil)
        #expect(whole.uses("/tools/installs/node/22.1.0"))
        // No device and no word about one: the plan ended before them. It knows its tools.
        let early = try read([node, step("ios.tools.reinspect", "provider")])
        #expect(early.toolGap == nil)
        #expect(early.deviceGaps.keys.sorted { $0.rawValue < $1.rawValue } == [.ios])
        for id in ["tools.ruby", "flutter.declarations", "provider.flutter"] {
            #expect(try read([node, device, step(id, "provider")]).toolGap != nil)
            #expect(try read([node, device, step(id, "provider")], warnings: [id]).toolGap == nil)
        }
        // Only mise's own shims may hide a tool of Runstir. They are links to mise.
        #expect(try read([step("tools.node", "reuse", target: "/me/.rbenv/shims/node"), device]).toolGap == nil)
        try repo.write("bin/mise", "")
        try FileManager.default.createDirectory(at: repo.url("shims"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: repo.url("shims/node"), withDestinationURL: repo.url("bin/mise"))
        #expect(try read([step("tools.node", "reuse", target: repo.url("shims/node").path), device]).toolGap != nil)
    }

    @Test("a prepared Android app's SDK packages are in use, and only the JDK that could not be located stays unknown")
    func prepared() async throws {
        let fixture = try await SDKFixture()
        let list = ProjectList(directory: repo.url("support"), leases: leases)
        let item = try list.add(fixture.input.directory)
        let use = try await ProjectUse.read(item, isAllowed: { true }, environment: fixture.input.environment, runner: fixture.runner(), lastRuns: lastRuns)
        #expect(use.platforms == [.android])
        #expect(use.toolGap?.hasSuffix(": JDK") == true)
        #expect(use.paths.contains { $0.hasSuffix("/platforms/android-36") })
    }

    @Test("an allowed Expo app without native folders is not taken for one that needs nothing")
    func noPlatforms() async throws {
        try repo.write("expo/package.json", "{\"name\": \"expo-app\", \"dependencies\": {\"expo\": \"54.0.0\", \"react-native\": \"0.81.0\"}}")
        try repo.write("expo/app.json", "{\"expo\": {\"name\": \"expo-app\"}}")
        let list = ProjectList(directory: repo.url("support"), leases: leases)
        try permissions.allow(try list.add(repo.url("expo")))
        try lastRuns.record(.ios, device: udid, of: repo.url("expo"), app: ".")
        let item = try #require(try list.items().first)
        var use = try await ProjectUse.read(item, isAllowed: { true }, environment: environment, runner: simctl(), lastRuns: lastRuns)
        #expect(use.toolGap != nil)
        #expect(use.deviceGaps.count == 2)
        // The other folder comes back with the next prebuild.
        try repo.directory("expo/ios")
        use = try await ProjectUse.read(item, isAllowed: { true }, environment: environment, runner: simctl(), lastRuns: lastRuns)
        #expect(use.toolGap != nil)
        #expect(use.devices == [udid])
    }

    @Test("every AVD folder is read for the image it uses; one that cannot be read leaves the images unknown")
    func avds() throws {
        try repo.write("home/.android/avd/One.ini", "path=\(repo.url("avds/One.avd").path)\n")
        try repo.write("avds/One.avd/config.ini", "hw.ramSize = 2048\nimage.sysdir.1 = system-images/android-36/google_apis/arm64-v8a/\n")
        var facts = ToolCleanup.facts(records: [], environment: environment)
        #expect(facts.readsEveryAVD)
        #expect(facts.avds == ["One"])
        #expect(facts.folders.values.map { $0 } == [["One"]])
        #expect(facts.images == ["system-images/android-36/google_apis/arm64-v8a": ["One"]])
        try repo.write("home/.android/avd/Two.ini", "path=\(repo.url("avds/Two.avd").path)\n")
        facts = ToolCleanup.facts(records: [], environment: environment)
        #expect(!facts.readsEveryAVD)
        #expect(facts.avds == ["One", "Two"])
    }

    @Test("a named AVD place that is not there may be on a volume that is not mounted")
    func missingAVDHome() {
        #expect(ToolCleanup.facts(records: [], environment: environment).readsEveryAVD)
        let named = environment.merging(["ANDROID_AVD_HOME": repo.url("unmounted/avd").path]) { _, new in new }
        #expect(!ToolCleanup.facts(records: [], environment: named).readsEveryAVD)
    }

    private var list: ProjectList { ProjectList(directory: repo.url("support"), leases: leases) }

    private func look(runner: any ProcessRunner) async throws -> ToolCleanup.Survey {
        try await ToolCleanup.survey(of: list, environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns)
    }

    private func remove(_ items: [ToolCleanup.Item], runner: any ProcessRunner, note: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [ToolCleanup.Outcome] {
        try await ToolCleanup.remove(items, of: list, environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns, note: note)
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
        try list.add(repo.url("shop"))
        let survey = try await look(runner: simctl())
        #expect(survey.items.allSatisfy { if case .unconfirmed? = $0.kept { true } else { false } })
        #expect(survey.unread.count == 1)
        #expect(!survey.warnings.isEmpty)
    }

    @Test("without the list of projects nothing is looked for")
    func unreadableList() async throws {
        _ = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        let items = try await look(runner: simctl()).items
        #expect(items.count == 1)
        try repo.write("support/projects.json", "not json")
        await #expect(throws: DomainError.self) { try await look(runner: simctl()) }
        await #expect(throws: DomainError.self) { try await remove(items, runner: simctl()) }
        #expect(try store.installed().count == 1)
    }

    @Test("work that begins, or a project that is added, while the cleanup judges again keeps the item", arguments: ["work", "project"])
    func meanwhile(_ change: String) async throws {
        _ = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        let items = try await look(runner: simctl()).items
        let held = Mutable<[ResourceLease]>([]), leases = leases, list = list, added = try repo.directory("added")
        let outcomes = try await remove(items, runner: simctl()) { text in
            guard text.hasSuffix("지우는 중") else { return }
            if change == "project" { _ = try? list.add(added); return }
            let lease = try? leases.acquire([.device(.ios, "elsewhere")], owner: LeaseOwner(operationId: "1", command: "up", project: "/work/a"))
            held.mutate { $0 += [lease].compactMap { $0 } }
        }
        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { $0.state != .removed })
        #expect(try store.installed().count == 1)
    }

    @Test("a cancellation finishes the item that has begun and leaves the next one")
    func cancelled() async throws {
        _ = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        _ = try install("tools.node", "20.1.0", at: "mise/installs/node/20.1.0", root: "mise")
        let items = try await look(runner: simctl()).items
        #expect(items.count == 2)
        let task = Task {
            try await remove(items, runner: simctl()) { text in
                if text.hasSuffix("지우는 중") { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        #expect(try await task.value.map(\.state) == [.removed, .cancelled])
        #expect(try store.installed().count == 1)
    }

    @Test("a virtual device is removed with its pointer, unless it was started meanwhile", arguments: [false, true])
    func androidDevice(_ starts: Bool) async throws {
        for tool in ["platform-tools/adb", "emulator/emulator"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: try repo.write("sdk/" + tool, "#!/bin/sh\n").path)
        }
        let folder = try repo.directory("home/.android/avd/Made.avd")
        try repo.write("home/.android/avd/Made.ini", "path=\(folder.path)\n")
        try repo.write("home/.android/avd/Made.avd/config.ini", "image.sysdir.1=system-images/android-36/google_apis/arm64-v8a/\nabi.type=arm64-v8a\n")
        try DeviceOriginStore(leases: leases).record(platform: .android, id: "Made", directory: folder)
        let adb = repo.url("sdk/platform-tools/adb").path, emulator = repo.url("sdk/emulator/emulator").path
        let runner = FakeProcessRunner(responses: ["\(adb) devices -l": .ok("List of devices attached\n\n"), "\(emulator) -list-avds": .ok("Made\n")])
        let environment = environment.merging(["ANDROID_HOME": repo.url("sdk").path]) { _, new in new }
        let items = try await ToolCleanup.survey(of: list, environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns).items
        #expect(items.map(\.id) == ["device:android:avd:Made"])
        #expect(items.allSatisfy { $0.kept == nil })
        let lock = folder.appendingPathComponent("hardware-qemu.ini.lock")
        let outcomes = try await ToolCleanup.remove(items, of: list, environment: environment, runner: runner, leases: leases, permissions: permissions, lastRuns: lastRuns) { text in
            if starts, text.hasSuffix("지우는 중") { try? FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true) }
        }
        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { ($0.state == .removed) != starts })
        #expect(FileManager.default.fileExists(atPath: folder.path) == starts)
        #expect(FileManager.default.fileExists(atPath: repo.url("home/.android/avd/Made.ini").path) == starts)
    }

    @Test("a simulator that is still listed after the deletion is a failure; an app that a finished run left on it holds nothing", arguments: [false, true])
    func simulator(_ hadRun: Bool) async throws {
        var listed = simctl("{\"name\": \"Runstir\", \"udid\": \"\(udid)\", \"state\": \"Shutdown\", \"isAvailable\": true}")
        listed.responses["xcrun simctl spawn \(udid) launchctl list"] = .failed(149, "Process spawn via launchd failed because device is not booted.")
        try DeviceOriginStore(leases: leases).record(platform: .ios, id: udid)
        let run = LeaseOwner(operationId: "1", command: "up", project: "/work/gone")
        if hadRun { try leases.record(ResourceClaim(device: .device(.ios, udid), platform: .ios, handle: udid, appID: "dev.gone", owner: run)) }
        let items = try await look(runner: listed).items
        #expect(items.map(\.id) == ["device:ios:\(udid)"])
        #expect(items.allSatisfy { $0.kept == nil })
        let outcomes = try await remove(items, runner: listed)
        #expect(listed.log.all.contains { $0.arguments.contains("spawn") } == hadRun)
        #expect(listed.log.all.contains { $0.arguments == ["simctl", "delete", udid] })
        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { if case .failed = $0.state { true } else { false } })
    }

    @Test("a simulator stays when its app may still run, and when a project that was added since used it", arguments: ["runs", "unknown", "listed"])
    func simulatorInUse(_ reason: String) async throws {
        var runner = simctl("{\"name\": \"Runstir\", \"udid\": \"\(udid)\", \"state\": \"Shutdown\", \"isAvailable\": true}")
        runner.responses["xcrun simctl spawn \(udid) launchctl list"] = reason == "runs" ? .ok("PID\tStatus\tLabel\n42\t0\tUIKitApplication:dev.shop[a1b2][rb-legacy]\n")
            : .failed(reason == "listed" ? 149 : 1, reason == "listed" ? "device is not booted" : "no answer")
        try DeviceOriginStore(leases: leases).record(platform: .ios, id: udid)
        // Once it is listed its needs are not known, and the record names it too.
        try repo.write("shop/package.json", "{\"dependencies\": {\"react-native\": \"0.81.0\"}}")
        let claim = ResourceClaim(device: .device(.ios, udid), platform: .ios, handle: udid, appID: "dev.shop",
                                  owner: LeaseOwner(operationId: "1", command: "up", project: repo.url("shop").path))
        try leases.record(claim)
        let items = try await look(runner: runner).items
        #expect(items.allSatisfy { $0.kept == nil })
        if reason == "listed" { try list.add(repo.url("shop")) }
        let outcomes = try await remove(items, runner: runner)
        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { if case .kept = $0.state { true } else { false } })
        #expect(!runner.log.all.contains { $0.arguments.contains("delete") })
        #expect(try leases.claim(device: claim.device, project: claim.owner.project) == claim)
    }

    @Test("an ended app holds its simulator only while the list has its project, or an app of its workspace")
    func endedApp() async throws {
        let runner = FakeProcessRunner(responses: ["xcrun simctl spawn A launchctl list": .failed(149, "device is not booted")])
        try repo.write("mono/apps/a/package.json", "{}")
        let claim = ResourceClaim(device: .device(.ios, "A"), platform: .ios, handle: "A", appID: "dev.shop",
                                  owner: LeaseOwner(operationId: "1", command: "up", project: repo.url("mono").path))
        let free = try await ToolCleanup.observe(claim, list: list, environment: [:], runner: runner)
        #expect(free == .stopped)
        try list.add(repo.url("mono/apps/a"))
        let used = try await ToolCleanup.observe(claim, list: list, environment: [:], runner: runner)
        #expect(used != .stopped)
    }

    @Test("a record that points outside its installation folder names no tool")
    func outside() throws {
        _ = try install("tools.node", "22.1.0", at: "mise/installs/node/22.1.0", root: "mise")
        try repo.write("documents/bin/tool", "mine")
        let artifact = InstallationArtifact(url: URL(string: "https://example.com/tool.tar.gz")!, checksumAlgorithm: "sha256", checksum: "00", size: 1)
        try store.record(InstallationMetadata(package: "tools.ruby", revision: "3", destination: repo.url("documents"), resourceRoot: repo.url("mise"), artifact: artifact, requiredFile: "bin/tool"))
        // A root that holds more than tools does not make the folder one.
        try store.record(InstallationMetadata(package: "tools.java", revision: "17", destination: repo.url("documents"), resourceRoot: repo.root, artifact: artifact, requiredFile: "bin/tool"))
        // Nor does a name that no installation has.
        try store.record(InstallationMetadata(package: "documents", revision: "1", destination: repo.url("documents"), resourceRoot: repo.root, artifact: artifact, requiredFile: "bin/tool"))
        #expect(try store.installed().map(\.package) == ["tools.node"])
    }

    @Test("the confirmation names every item, its size and what cannot be undone")
    func confirmation() throws {
        let items = [ToolCleanup.Item(content: .tool(try record("tools.node")), bytes: 2_000_000, kept: nil), ToolCleanup.Item(content: .device(device()), bytes: nil, kept: nil)]
        let text = GUIText.cleanupConfirmation(items)
        for part in ["Node.js 1 (2MB)", "Pixel · Android 16 (크기 확인 불가)", "크기를 모르는 것 1개", "되돌릴 수 없습니다", "앱과 데이터도", "목록에 없는 프로젝트"] { #expect(text.contains(part)) }
    }
}
