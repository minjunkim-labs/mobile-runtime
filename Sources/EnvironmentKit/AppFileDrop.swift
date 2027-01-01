import Core
import Foundation

/// Dropping an app file on the window approves one thing (ADR-0050 decision 12): a new install on the virtual device that the
/// window named before the drop, starting that device included. Everything else is shown and asked about once.
public struct AppFileDrop: Equatable, Sendable {
    /// A device of each platform that is named on screen. Empty where the window names none.
    public let targets: [ProjectPlatform: Target]

    public struct Target: Equatable, Sendable {
        public let id: String
        public let name: String
        public let os: String
        /// It is shut down, and the install starts it.
        public let boots: Bool
    }

    public init(targets: [ProjectPlatform: Target]) { self.targets = targets }

    /// The device each platform's file goes to: one that runs before one that must be started, never one that another work
    /// uses or may use, or whose state is unknown.
    public static func targets(in list: DeviceList) -> [ProjectPlatform: Target] {
        var found: [ProjectPlatform: Target] = [:]
        for platform in [ProjectPlatform.ios, .android] {
            let free = list.devices.filter { $0.platform == platform && ($0.usage.status == .free || $0.holdsEndedApp) && [.running, .stopped].contains($0.state) }
            let best = free.min { one, other in
                func rank(_ device: DeviceListEntry) -> Int {
                    (device.state == .running ? 0 : 4) + (device.name.hasPrefix("iPad") ? 2 : 0) + (device.origin == .runstir ? 0 : 1)
                }
                if rank(one) != rank(other) { return rank(one) < rank(other) }
                let os = one.os.compare(other.os, options: .numeric)
                return os != .orderedSame ? os == .orderedDescending : (one.name, one.id) < (other.name, other.id)
            }
            if let best { found[platform] = Target(id: best.id, name: best.name, os: best.os, boots: best.state == .stopped) }
        }
        return found
    }

    /// The virtual device to plan for: where this file's app runs already, then the one that was named before the drop, then
    /// one that is only `suggested`. Only the named one can be approved by the drop (`approves`); for another one the plan is
    /// shown and asked about. nil when there is none, and for a physical device: then the person chooses it.
    public func device(for operation: AppFileOperation, suggested: [ProjectPlatform: Target] = [:], leases: ResourceLeases = .user) -> String? {
        guard let artifact = operation.artifact, !Self.isForPhysicalDevice(artifact) else { return nil }
        let platform = artifact.metadata.platform, virtual = operation.devices.filter { $0.pairing == nil }
        let used = Set(((try? leases.claims(project: artifact.project, platform: platform)) ?? []).map(\.device))
        if let again = virtual.first(where: { used.contains(.device(platform, $0.id)) }) { return again.id }
        let named = [targets[platform]?.id, suggested[platform]?.id].compactMap { $0 }
        return named.first { id in virtual.contains { $0.id == id } }
    }

    /// The plan is what the drop approved. An app that is there already, an older or unknown build, a physical device and a
    /// device that is off although it was named as running are not. An app on a device that is off is looked at once it runs,
    /// and one that is found there stops for its own approval.
    public func approves(_ plan: AppFilePlan) -> Bool {
        let device = plan.device, metadata = plan.artifact.metadata
        guard let target = targets[metadata.platform], target.id == device.id, target.name == device.name,
              Self.version(target.os) == Self.version(device.os), device.pairing == nil,
              !Self.isForPhysicalDevice(plan.artifact), !plan.replacement, !plan.requiresRiskApproval else { return false }
        if device.boot == "required" { return target.boots && plan.installed.state == "unobserved" }
        return device.ready && plan.installed.state == "absent"
    }
}

extension AppFileArtifact {
    /// Names the app of this file in the device's claim, so a later run of the same file finds its device again.
    var project: String { ResourceKey.appFile(file).rawValue + ":app:" + metadata.appID }
}

private extension AppFileDrop {
    /// The list names a system `iOS 27.0` or `API 36`, and a plan `27.0` or `36`. An emulator whose system the list does not
    /// know equals none, so it is asked about.
    static func version(_ os: String) -> String { os.filter { $0.isNumber || $0 == "." } }
    static func isForPhysicalDevice(_ artifact: AppFileArtifact) -> Bool { artifact.file.path.lowercased().hasSuffix(".ipa") }
}

/// What was dropped. A folder is only listed; an app bundle is a folder on disk but an app file here.
public enum DroppedItem: Equatable, Sendable {
    case folder(URL), appFile(URL), other(URL)

    public init(_ url: URL) {
        // A web address has a path too, and that path may exist here.
        guard url.isFileURL else { self = .other(url); return }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), kind = url.pathExtension.lowercased()
        self = !exists ? .other(url) : ["app", "apk", "ipa"].contains(kind) ? .appFile(url) : isDirectory.boolValue ? .folder(url) : .other(url)
    }
}

/// Everything of one drop. Only an app file that came alone goes on to its install.
public struct DropContents: Equatable, Sendable {
    public private(set) var folders: [URL] = []
    public private(set) var appFiles: [URL] = []
    public private(set) var unknown: [String] = []
    /// The app file that was dropped alone.
    public let single: URL?

    public init(_ urls: [URL]) {
        for url in urls {
            switch DroppedItem(url) {
            case .folder(let url): folders.append(url)
            case .appFile(let url): appFiles.append(url)
            case .other(let url): unknown.append(url.isFileURL ? url.lastPathComponent : url.absoluteString)
            }
        }
        single = urls.count == 1 ? appFiles.first : nil
    }
}

public extension GUIText {
    /// Names the devices before anything is dropped: that is what makes the drop an approval.
    static func dropTargets(_ targets: [ProjectPlatform: AppFileDrop.Target]) -> [String] {
        [(ProjectPlatform.ios, ".app"), (.android, ".apk")].compactMap { platform, kind in
            targets[platform].map { "\(kind) → \($0.name) (\($0.os))\($0.boots ? " · 꺼져 있어 켬" : "")" }
        }
    }
    static let dropRule = "여기에 놓으면 아래 가상 기기에 새로 설치하고 실행합니다. 같은 앱이 이미 있으면 먼저 묻습니다."
    static let dropWithoutTarget = "앱 파일을 놓으면 설치할 기기를 먼저 묻습니다."
    static func dropUnknown(_ names: [String]) -> String { "폴더, .app, .apk, .ipa만 놓을 수 있습니다: " + names.joined(separator: ", ") }
}
