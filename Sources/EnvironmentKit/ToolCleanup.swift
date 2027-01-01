import Core
import Foundation
import SimulatorKit

/// What Runstir put on this Mac and no listed project needs (ADR-0050 decision 13). Nothing is removed by itself: the person
/// picks each item and confirms, and right before the removal everything is read again under the item's lease.
public enum ToolCleanup {
    public struct Item: Equatable, Sendable, Identifiable {
        public enum Content: Equatable, Sendable {
            case tool(ToolOriginStore.Record)
            case device(DeviceListEntry)
        }
        public let content: Content
        /// On disk. nil when it could not be measured.
        public var bytes: Int64?
        /// Why it stays. nil: it can be picked.
        public var kept: Reason?

        public var id: String {
            switch content {
            case .tool(let record): "tool:" + record.path
            case .device(let device): "device:\(device.platform.rawValue):" + device.id
            }
        }
        public var path: String? {
            switch content {
            case .tool(let record): record.path
            case .device(let device): device.directory
            }
        }
        /// What its removal holds. A device has a lease of its own.
        var root: String? {
            if case .tool(let record) = content { return record.root }
            return nil
        }
    }

    public enum Reason: Equatable, Sendable {
        /// Listed projects that need it.
        case needed([String])
        /// Another tool or a virtual device depends on it.
        case dependedOn([String])
        case running
        /// An app record or an unfinished reservation is left on the device, or another work uses it.
        case held(String?)
        /// It cannot be shown that nothing needs it. Name by name, why.
        case unconfirmed([String])
    }

    /// Something that Runstir did not install. Only its name and size are shown.
    public struct Other: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public var bytes: Int64?
    }

    public struct Survey: Equatable, Sendable {
        public var items: [Item]
        public var others: [Other]
        /// Projects whose needs could not be read whole, each with its reason.
        public var unread: [String]
        /// What else of this Mac could not be read, such as the devices of one platform.
        public var warnings: [String]
    }

    /// What the judgement rests on besides the projects.
    struct Facts: Sendable {
        /// System images that an AVD of this Mac names, `system-images/android-36/google_apis/arm64-v8a`, with the AVD's name.
        var images: [String: [String]] = [:]
        /// False when an AVD could not be read: its image is not known.
        var readsEveryAVD = true
        var avds: [String] = []
        /// The AVDs whose pointer names this real folder. Two may share one.
        var folders: [String: [String]] = [:]
        /// Versions that are installed in the same mise folder, by that folder.
        var managed: [String: [String]] = [:]
        /// The devices of these platforms were not all read, so one that runs may look stopped.
        var unreadPlatforms: Set<ProjectPlatform> = []
        /// Android devices whose emulator has its lock in the folder, also when adb does not see it.
        var locked: Set<String> = []
        /// The device that the window takes when nobody picked one.
        var defaults: [ProjectPlatform: String] = [:]
    }

    // MARK: Judgement

    static func keep(_ content: Item.Content, uses: [ProjectUse], facts: Facts, owner: String? = nil) -> Reason? {
        switch content {
        case .tool(let record):
            let path = ProjectUse.real(record.path)
            let users = uses.filter { $0.uses(path) || $0.declares(record) }.map(\.name)
            if !users.isEmpty { return .needed(users) }
            if record.package == "tools.mise", let others = facts.managed[record.root], !others.isEmpty { return .dependedOn(others) }
            if record.package.hasPrefix("system-images;") {
                if let avds = facts.images[record.package.replacingOccurrences(of: ";", with: "/")] { return .dependedOn(avds) }
                if !facts.readsEveryAVD { return .unconfirmed(["읽지 못한 가상 기기가 있습니다"]) }
            }
            // Every AVD starts with them, whoever made it.
            if ["emulator", "platform-tools"].contains(record.package) {
                if !facts.avds.isEmpty { return .dependedOn(facts.avds) }
                if !facts.readsEveryAVD { return .unconfirmed(["읽지 못한 가상 기기가 있습니다"]) }
            }
            // The plan reads the app's own module. What its libraries compile with, and the JDK that Gradle picks for them, is not in it.
            let isForBuilds = record.package == "tools.java" || !["tools.", "flutter;", "system-images;"].contains { record.package.hasPrefix($0) }
            let android = uses.filter { $0.platforms.contains(.android) }.map { "\($0.name): Android 빌드가 쓸 수 있습니다" }
            if isForBuilds, !android.isEmpty { return .unconfirmed(android) }
            let gaps = uses.compactMap { use in use.toolGap.map { "\(use.name): \($0)" } }
            // A project without a fitting device names the image that it would make one from.
            let devices: [String] = record.package.hasPrefix("system-images;") ? uses.compactMap { use in use.deviceGaps[.android].map { "\(use.name): \($0)" } } : []
            return (gaps + devices).isEmpty ? nil : .unconfirmed((gaps + devices).reduce(into: []) { all, gap in if !all.contains(gap) { all.append(gap) } })
        case .device(let device):
            if device.state != .stopped { return .running }
            if let folder = device.directory.map(ProjectUse.real), let sharing = facts.folders[folder], sharing.count > 1 {
                let others = sharing.filter { $0 != device.name }
                return .dependedOn(others.isEmpty ? sharing : others)
            }
            if facts.locked.contains(device.id) { return .unconfirmed(["Emulator의 잠금 파일이 있어 켜져 있을 수 있습니다"]) }
            if facts.unreadPlatforms.contains(device.platform) { return .unconfirmed(["켜져 있는지 확인하지 못했습니다"]) }
            let users = uses.filter { $0.uses(device, isDefault: facts.defaults[device.platform] == device.id) }.map(\.name)
            if !users.isEmpty { return .needed(users) }
            // The cleanup's own lease is no use by someone else. An app that a finished run left counts on Android, also while the device is off.
            if device.usage.status != .free, !device.holdsEndedApp, owner == nil || device.usage.project != owner { return .held(device.usage.project) }
            let gaps = uses.compactMap { use in use.deviceGaps[device.platform].map { "\(use.name): \($0)" } }
            return gaps.isEmpty ? nil : .unconfirmed(gaps)
        }
    }

    // MARK: Reading

    /// Changes nothing. `note` names the project that is read now. It throws when the list of projects cannot be read: an empty
    /// one would leave everything unused.
    public static func survey(of list: ProjectList = .user, environment: [String: String], runner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user,
                              permissions: RepositoryPermissionStore = .user, lastRuns: LastRunStore = .user,
                              note: @Sendable (String) -> Void = { _ in }) async throws -> Survey {
        try await survey(projects: list.items(), environment: environment, runner: runner, leases: leases, permissions: permissions,
                         lastRuns: lastRuns, owner: nil, measures: true, note: note)
    }

    private static func survey(projects: [ProjectList.Item], environment: [String: String], runner: (any ProcessRunner)?, leases: ResourceLeases,
                               permissions: RepositoryPermissionStore, lastRuns: LastRunStore, owner: String?, measures: Bool,
                               note: @Sendable (String) -> Void) async throws -> Survey {
        var uses: [ProjectUse] = []
        for project in projects {
            try Task.checkCancellation()
            note("\(project.name) 프로젝트가 쓰는 도구 확인 중")
            uses.append(try await ProjectUse.read(project, isAllowed: { permissions.isAllowed(URL(fileURLWithPath: project.path)) }, environment: environment,
                                                  runner: runner, lastRuns: lastRuns))
        }
        // What it sets holds in every folder.
        var home = ProjectUse(name: "홈 폴더의 설정")
        home.add(declaredIn: [ProjectUse.home(environment)])
        uses.append(home)
        note("설치한 도구와 가상 기기 확인 중")
        let records = try ToolOriginStore(leases: leases).installed()
        let inventory = DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases)
        let list = try await DeviceListing.run(environment: environment, runner: runner, inventory: inventory)
        let facts = facts(records: records, list: list, environment: environment)
        let contents = records.map(Item.Content.tool) + list.devices.filter { $0.origin == .runstir }.map(Item.Content.device)
        var items = contents.map { content in
            var item = Item(content: content)
            item.kept = keep(content, uses: uses, facts: facts, owner: owner)
            return item
        }
        var others = list.devices.filter { $0.origin != .runstir }.map { Other(id: $0.id, name: "\($0.name) · \($0.os)" + ($0.origin == .unknown ? " · 만든 곳 확인 불가" : ""), bytes: nil) }
        others += installedByOthers(records: records)
        if measures {
            note("크기 확인 중")
            for index in items.indices {
                try Task.checkCancellation()
                items[index].bytes = folder(of: items[index].content, environment: environment).flatMap(size)
            }
            for index in others.indices {
                try Task.checkCancellation()
                let device = list.devices.first { $0.id == others[index].id }
                others[index].bytes = (device.map { folder(of: .device($0), environment: environment) } ?? URL(fileURLWithPath: others[index].id)).flatMap(size)
            }
        }
        var warnings: [String] = []
        for platform in list.platforms where platform.status != .observed {
            let name = platform.platform == .ios ? "iOS 시뮬레이터" : "Android 가상 기기"
            warnings.append("\(name)를 다 읽지 못했습니다" + (platform.reason.map { ": " + GUIText.projectText($0) } ?? ""))
        }
        if let warning = list.warning { warnings.append(GUIText.projectText(warning)) }
        return Survey(items: items, others: others, unread: uses.compactMap { use in use.gap.map { "\(use.name): \($0)" } }, warnings: warnings)
    }

    static func facts(records: [ToolOriginStore.Record], list: DeviceList? = nil, environment: [String: String]) -> Facts {
        var facts = Facts()
        let manager = FileManager.default
        // iOS names every device also when one runtime cannot be read. An Android one that does not answer looks stopped.
        facts.unreadPlatforms = Set((list?.platforms ?? []).filter { $0.platform == .android ? $0.status != .observed : $0.status == .unavailable }.map(\.platform))
        let listed = list?.devices ?? []
        for platform in [ProjectPlatform.ios, .android] {
            let candidates = listed.filter { $0.platform == platform }.map { RuntimeDeviceCandidate(id: $0.id, name: $0.name, detail: $0.os, origin: $0.origin) }
            facts.defaults[platform] = DeviceSelection.choose(candidates, last: nil, declared: nil) { _ in .free }.device
        }
        facts.locked = Set(listed.filter { device in
            device.platform == .android && device.directory.map { manager.fileExists(atPath: $0 + "/hardware-qemu.ini.lock") } == true
        }.map(\.id))
        let standard = ProjectUse.home(environment).appendingPathComponent(".android/avd")
        var seen: Set<String> = []
        for home in avdHomes(environment) {
            guard manager.fileExists(atPath: home.path) else {
                // A place that someone names, or that a link names, may be on a volume that is not mounted.
                let isLink = (try? manager.destinationOfSymbolicLink(atPath: home.path)) != nil || (try? manager.destinationOfSymbolicLink(atPath: home.deletingLastPathComponent().path)) != nil
                if home.path != standard.path || isLink { facts.readsEveryAVD = false }
                continue
            }
            guard let names = try? manager.contentsOfDirectory(atPath: home.path) else { facts.readsEveryAVD = false; continue }
            // Gradle keeps the devices that it manages itself in a folder of their own.
            let managed = home.appendingPathComponent("gradle-managed")
            let pointers = (names.map { home.appendingPathComponent($0) } + ((try? manager.contentsOfDirectory(atPath: managed.path)) ?? []).map { managed.appendingPathComponent($0) })
                .filter { $0.pathExtension == "ini" }.sorted { $0.path < $1.path }
            for pointer in pointers where seen.insert(ProjectUse.real(pointer.path)).inserted {
                let name = pointer.deletingPathExtension().lastPathComponent
                facts.avds.append(name)
                if let folder = value("path", in: pointer) { facts.folders[ProjectUse.real(folder), default: []].append(name) }
                guard let folder = value("path", in: pointer),
                      let image = value("image.sysdir.1", in: URL(fileURLWithPath: folder).appendingPathComponent("config.ini")) else { facts.readsEveryAVD = false; continue }
                // Relative to the SDK, or whole when it was made elsewhere. Either way it ends with the package's own path.
                guard let start = image.range(of: "system-images/") else { facts.readsEveryAVD = false; continue }
                facts.images[String(image[start.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/")), default: []].append(name)
            }
        }
        for root in Set(records.filter { $0.package == "tools.mise" }.map(\.root)) {
            let installs = URL(fileURLWithPath: root).appendingPathComponent("installs")
            facts.managed[root] = versions(in: installs).map { "\($0.deletingLastPathComponent().lastPathComponent) \($0.lastPathComponent)" }
        }
        return facts
    }

    /// Every place the Android tools look for AVDs. A device in any of them keeps its image.
    static func avdHomes(_ environment: [String: String]) -> [URL] {
        let named = [environment["ANDROID_AVD_HOME"].map { URL(fileURLWithPath: $0) },
                     environment["ANDROID_USER_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("avd") },
                     environment["ANDROID_EMULATOR_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("avd") },
                     environment["ANDROID_SDK_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent(".android/avd") }].compactMap { $0 }
        return (named + [ProjectUse.home(environment).appendingPathComponent(".android/avd")]).reduce(into: []) { all, url in
            if !all.contains(where: { $0.path == url.path }) { all.append(url) }
        }
    }

    private static func value(_ key: String, in file: URL) -> String? {
        guard let text = ProjectUse.text(of: file) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == key, !parts[1].isEmpty { return parts[1] }
        }
        return nil
    }

    /// `<installs>/<tool>/<version>`. A link such as `22` only names a version that stands beside it.
    private static func versions(in installs: URL) -> [URL] {
        func folders(_ url: URL) -> [URL] {
            let all = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
            return all.filter { item in
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true
            }.sorted { $0.path < $1.path }
        }
        return folders(installs).flatMap(folders)
    }

    /// What stands beside Runstir's own tools, in the same mise folder or the same Android SDK.
    private static func installedByOthers(records: [ToolOriginStore.Record]) -> [Other] {
        let own = Set(records.map { ProjectUse.real($0.path) })
        var found: [URL] = []
        for root in Set(records.map(\.root)) {
            let folder = URL(fileURLWithPath: root)
            found += versions(in: folder.appendingPathComponent("installs"))
            found += ["platforms", "build-tools", "ndk", "cmake"].flatMap { kind in versions(in: folder).filter { $0.deletingLastPathComponent().lastPathComponent == kind } }
        }
        return found.filter { !own.contains(ProjectUse.real($0.path)) }.map { url in
            Other(id: url.path, name: "\(url.deletingLastPathComponent().lastPathComponent) \(url.lastPathComponent)")
        }
    }

    private static func folder(of content: Item.Content, environment: [String: String]) -> URL? {
        switch content {
        case .tool(let record): return URL(fileURLWithPath: record.path)
        case .device(let device) where device.platform == .android: return device.directory.map { URL(fileURLWithPath: $0) }
        case .device(let device):
            return ProjectUse.home(environment).appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(device.id)")
        }
    }

    /// What its files take on disk. Links are not followed.
    static func size(_ folder: URL) -> Int64? {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        var failed = false
        guard FileManager.default.fileExists(atPath: folder.path),
              let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, errorHandler: { _, _ in failed = true; return true }) else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { failed = true; continue }
            if values.isRegularFile == true { total += Int64(values.totalFileAllocatedSize ?? 0) }
        }
        return failed ? nil : total
    }

    // MARK: Removal

    public struct Outcome: Equatable, Sendable, Identifiable {
        public enum State: Equatable, Sendable {
            case removed
            /// It was not touched.
            case kept(Reason)
            case busy
            /// The person cancelled before it.
            case cancelled
            /// The removal did not finish, or its end could not be seen. `left` is what may remain.
            case failed(String, left: String?)
        }
        public let id: String
        public let name: String
        public let state: State
    }

    /// Removes only the items that were picked and confirmed, one by one. Each is judged again while its lease is held, so what
    /// another work took meanwhile stays.
    public static func remove(_ picked: [Item], of list: ProjectList = .user, environment: [String: String], runner suppliedRunner: (any ProcessRunner)? = nil,
                              leases: ResourceLeases = .user, permissions: RepositoryPermissionStore = .user, lastRuns: LastRunStore = .user,
                              note: @Sendable (String) -> Void = { _ in }) async throws -> [Outcome] {
        let runner = suppliedRunner ?? SystemProcessRunner(environment: environment)
        let owner = LeaseOwner(operationId: UUID().uuidString, command: "cleanup", project: "runstir-cleanup:" + UUID().uuidString)
        func outcome(_ item: Item, _ state: Outcome.State) -> Outcome { Outcome(id: item.id, name: GUIText.cleanupName(item), state: state) }
        // A build or a preparation may use any tool without naming it in a lease of its own.
        guard try leases.activeOperations().isEmpty else { return picked.map { outcome($0, .busy) } }
        var held: [ResourceLease] = [], ready: [Item] = [], outcomes: [Outcome] = []
        defer { held.forEach { $0.release() } }
        for root in Set(picked.compactMap(\.root)).sorted() {
            do { held.append(try leases.acquire([.destination(URL(fileURLWithPath: root))], owner: owner)) } catch is ResourceConflict { return picked.map { outcome($0, .busy) } }
        }
        for item in picked {
            do {
                switch item.content {
                case .tool: break
                case .device(let device):
                    held.append(try leases.acquire([.device(device.platform, device.id)], owner: owner))
                }
                ready.append(item)
            } catch let conflict as ResourceConflict { outcomes.append(outcome(item, .kept(.held(conflict.owner?.project)))) }
        }
        guard !ready.isEmpty else { return outcomes }
        let projects = try list.items()
        let now = try await survey(projects: projects, environment: environment, runner: suppliedRunner, leases: leases, permissions: permissions,
                                   lastRuns: lastRuns, owner: owner.project, measures: false, note: note)
        for item in ready {
            // What is done stays done. A cancellation stops before the next one.
            if Task.isCancelled { outcomes.append(outcome(item, .cancelled)); continue }
            guard let current = now.items.first(where: { $0.id == item.id && $0.content.isSame(as: item.content) }) else {
                outcomes.append(outcome(item, .kept(.unconfirmed(["확인한 뒤에 바뀌었습니다"]))))
                continue
            }
            if let reason = current.kept { outcomes.append(outcome(item, .kept(reason))); continue }
            note("\(GUIText.cleanupName(item)) 지우는 중")
            do {
                // Not a child of this task: one that has begun is finished and looked at, also when the person cancels.
                let content = current.content
                let state = try await Task { () async throws -> Outcome.State in
                    // A build names no tool in a lease of its own, and the survey took a while.
                    guard try leases.activeOperations().allSatisfy({ $0?.operationId == owner.operationId }) else { return .busy }
                    guard try list.items().allSatisfy({ projects.contains($0) }) else { return .kept(.unconfirmed(["그사이 목록에 프로젝트가 더해졌습니다"])) }
                    switch content {
                    case .tool(let record):
                        // Android Studio may have made a device since the survey.
                        let store = ToolOriginStore(leases: leases)
                        if let reason = keep(content, uses: [], facts: facts(records: try store.installed(), environment: environment)) { return .kept(reason) }
                        try remove(record, store: store)
                    case .device(let device):
                        // The folder whose origin is checked next is the one that may go.
                        let folder = device.directory.flatMap { try? RecordedFolder(URL(fileURLWithPath: $0)) }
                        if let reason = try await change(of: device, owner: owner.project, environment: environment, runner: runner, leases: leases) { return .kept(reason) }
                        // The lease hides what an earlier run left: its app, or a result that is not known.
                        do { try await leases.check(device: .device(device.platform, device.id), project: owner.project) {
                            try await observe($0, list: list, environment: environment, runner: runner)
                        } } catch let conflict as ResourceConflict {
                            return .kept(.held(conflict.owner?.project))
                        }
                        try await remove(device, folder: folder, environment: environment, runner: runner)
                    }
                    return .removed
                }.value
                outcomes.append(outcome(item, state))
            } catch let error as Unfinished {
                outcomes.append(outcome(item, .failed(error.reason, left: error.left)))
            } catch {
                outcomes.append(outcome(item, .failed(GUIText.projectText((error as? DomainError)?.message ?? error.localizedDescription), left: item.path)))
            }
        }
        return outcomes
    }

    /// Whether the app that an earlier run left on a device is gone, right before that device is removed.
    static func observe(_ claim: ResourceClaim, list: ProjectList, environment: [String: String], runner: any ProcessRunner) async throws -> ClaimObservation {
        guard claim.platform == .ios else { return .unknown("the cleanup observes no Android app") }
        // The cleanup's own lease hid whose app it is from the judgement.
        guard try !list.items().contains(where: { ProjectUse.overlaps(claim.owner.project, $0.path) }) else { return .unknown("a listed project used it") }
        return try await simulatorAppObservation(udid: claim.handle, bundleID: claim.appID, runner: runner,
                                                 locator: XcodeLocator(runner: runner, developerDirOverride: environment["DEVELOPER_DIR"]))
    }

    private struct Unfinished: Error { let reason: String; let left: String? }

    /// The device as it is now: started, taken or made anew since the survey.
    private static func change(of device: DeviceListEntry, owner: String, environment: [String: String], runner: any ProcessRunner, leases: ResourceLeases) async throws -> Reason? {
        let list = try await DeviceListing.run(environment: environment, platform: device.platform, runner: runner,
                                               inventory: DeviceInventory(origins: DeviceOriginStore(leases: leases), leases: leases))
        guard let now = list.devices.first(where: { $0.id == device.id }), now.origin == .runstir, Item.Content.device(now).isSame(as: .device(device)) else {
            return .unconfirmed(["확인한 뒤에 바뀌었습니다"])
        }
        return keep(.device(now), uses: [], facts: facts(records: [], list: list, environment: environment), owner: owner)
    }

    private static func remove(_ record: ToolOriginStore.Record, store: ToolOriginStore) throws {
        try remove(folder: URL(fileURLWithPath: record.path)) { (try? RecordedFolder($0)) == record.folder }
        try? store.forget(record)
    }

    /// Takes the folder aside first, so a removal that stops halfway never leaves a tool that looks whole. `isExpected` is asked
    /// after the move: nothing else can take its place any more.
    private static func remove(folder: URL, isExpected: (URL) -> Bool) throws {
        let aside = folder.deletingLastPathComponent().appendingPathComponent(".runstir-removed-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: folder, to: aside)
        guard isExpected(aside) else {
            do { try FileManager.default.moveItem(at: aside, to: folder) } catch { throw Unfinished(reason: "지우기 직전에 다른 폴더로 바뀌었고 제자리로 돌려놓지 못했습니다", left: aside.path) }
            throw Unfinished(reason: "지우기 직전에 다른 폴더로 바뀌어 그대로 두었습니다", left: nil)
        }
        do { try FileManager.default.removeItem(at: aside) } catch { throw Unfinished(reason: "일부를 지우지 못했습니다: \(error.localizedDescription)", left: aside.path) }
    }

    private static func remove(_ device: DeviceListEntry, folder: RecordedFolder?, environment: [String: String], runner: any ProcessRunner) async throws {
        switch device.platform {
        case .ios:
            let result = try await runner.run(ProcessCommand("xcrun", ["simctl", "delete", device.id], timeout: .seconds(120)))
            let after = try await DeviceListing.run(environment: environment, platform: .ios, runner: runner)
            guard after.platforms.allSatisfy({ $0.status != .unavailable }) else { throw Unfinished(reason: "지워졌는지 확인하지 못했습니다", left: nil) }
            guard !after.devices.contains(where: { $0.id == device.id }) else {
                throw Unfinished(reason: "simctl이 기기를 지우지 못했습니다" + (result.terminationStatus.isSuccess ? "" : ": " + result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)), left: nil)
            }
        case .android:
            guard let directory = device.directory.map({ URL(fileURLWithPath: $0) }) else { throw Unfinished(reason: "가상 기기의 폴더를 모릅니다", left: nil) }
            // The pointer that names exactly this folder. Another arrangement is left to the Android tools.
            let pointer = avdHomes(environment).map { $0.appendingPathComponent(device.name + ".ini") }.first { file in
                value("path", in: file).map(ProjectUse.real) == ProjectUse.real(directory.path)
            }
            guard let pointer, let folder else { throw Unfinished(reason: "가상 기기의 설정 파일을 찾지 못해 그대로 두었습니다", left: nil) }
            try remove(folder: directory) { (try? RecordedFolder($0)) == folder }
            do { try FileManager.default.removeItem(at: pointer) } catch { throw Unfinished(reason: "가상 기기의 설정 파일이 남았습니다: \(error.localizedDescription)", left: pointer.path) }
        }
    }
}

extension DeviceListEntry {
    /// A finished run left its app on a Simulator that is shut down now, which runs nothing. The record itself is settled only by
    /// the next work on the device, which looks at the app again.
    var holdsEndedApp: Bool { platform == .ios && state == .stopped && usage.appID != nil }
}

extension ToolCleanup.Item.Content {
    /// The same real thing as when it was picked. What may change by itself, such as who uses it, is judged apart.
    func isSame(as other: Self) -> Bool {
        switch (self, other) {
        case (.tool(let one), .tool(let other)): one == other
        case (.device(let one), .device(let other)): one.id == other.id && one.platform == other.platform && one.name == other.name && one.os == other.os && one.directory == other.directory
        default: false
        }
    }
}

public extension GUIText {
    static func cleanupName(_ item: ToolCleanup.Item) -> String {
        switch item.content {
        case .tool(let record):
            let parts = record.package.split(separator: ";")
            if parts.count > 1, parts[0] == "flutter" { return "Flutter SDK \(parts[1])" }
            let name = plannedPackage(record.package).name
            return record.package.hasPrefix("tools.") ? "\(name) \(record.version)" : name
        case .device(let device): return "\(device.name) · \(device.os)"
        }
    }

    static func cleanupSize(_ bytes: Int64?) -> String { bytes.map(downloadSize) ?? "크기 확인 불가" }

    static func cleanupReason(_ reason: ToolCleanup.Reason) -> String {
        switch reason {
        case .needed(let projects): "쓰는 프로젝트: " + projects.joined(separator: ", ")
        case .dependedOn(let others): "이것을 쓰는 항목: " + others.joined(separator: ", ")
        case .running: "켜져 있습니다. 먼저 종료하세요."
        case .held(let project?) where project.hasPrefix("app-file:"): "놓거나 연 앱 파일로 실행한 기록이 남아 있습니다."
        case .held(let project): "다른 작업이 쓰거나 실행한 앱의 기록이 남아 있습니다" + (project.map { ": \($0). 그 프로젝트에서 종료하면 풀립니다." } ?? "")
        case .unconfirmed(let reasons): "쓰는지 확인하지 못했습니다. " + reasons.joined(separator: " / ")
        }
    }

    static func cleanupOutcome(_ outcome: ToolCleanup.Outcome) -> String {
        switch outcome.state {
        case .removed: "\(outcome.name): 지웠습니다."
        case .kept(let reason): "\(outcome.name): 지우지 않았습니다. \(cleanupReason(reason))"
        case .busy: "\(outcome.name): 지우지 않았습니다. 진행 중인 작업을 마친 뒤 다시 하세요."
        case .cancelled: "\(outcome.name): 취소해서 지우지 않았습니다."
        case .failed(let reason, let left): "\(outcome.name): 실패. \(reason)" + (left.map { " 남은 위치: \($0)" } ?? "")
        }
    }

    /// What the confirmation says before anything is removed.
    static func cleanupConfirmation(_ items: [ToolCleanup.Item]) -> String {
        let known = items.compactMap(\.bytes).reduce(0, +), unknown = items.filter { $0.bytes == nil }.count
        var lines = items.map { "• \(cleanupName($0)) (\(cleanupSize($0.bytes)))" + ($0.path.map { "\n  \($0)" } ?? "") }
        lines.append("모두 \(downloadSize(known))" + (unknown > 0 ? ", 크기를 모르는 것 \(unknown)개" : "") + "입니다. 되돌릴 수 없습니다.")
        if items.contains(where: { $0.root == nil }) { lines.append("가상 기기 안의 앱과 데이터도 지워집니다. 터미널의 mobile 명령으로만 쓴 기기인지는 확인하지 못했습니다.") }
        lines.append("목록에 없는 프로젝트가 쓰는지는 확인하지 못했습니다.")
        return lines.joined(separator: "\n")
    }
}
