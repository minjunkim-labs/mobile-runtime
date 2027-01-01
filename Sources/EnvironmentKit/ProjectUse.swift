import AndroidKit
import Core
import Foundation
import SimulatorKit

/// What one project of the list needs on this Mac, read from the same plan that its 실행 would show. What the plan could not
/// tell stays unknown, apart for the tools and for the devices of each platform (ADR-0050 decision 13).
public struct ProjectUse: Equatable, Sendable {
    public let name: String
    /// The project's folder. Apps that its runs left on a device name it.
    var folder: String?
    /// Real paths of the tools and SDK packages it uses or would install.
    var paths: Set<String> = []
    /// Versions as its files write them, by tool: `22` or `22.1.0` of `node`.
    var declared: [String: Set<String>] = [:]
    /// Simulator UDIDs and `avd:<name>`.
    var devices: Set<String> = []
    var platforms: Set<ProjectPlatform> = []
    /// Why it is not known whether it needs more tools.
    var toolGap: String?
    /// Why it is not known which devices it uses.
    var deviceGaps: [ProjectPlatform: String] = [:]

    init(name: String, folder: String? = nil) { self.name = name; self.folder = folder }

    var gap: String? { toolGap ?? deviceGaps[.ios] ?? deviceGaps[.android] }

    /// Nothing more is known of it at all.
    private func unread(_ reason: String) -> Self {
        var all = self
        all.toolGap = reason
        all.deviceGaps = [.ios: reason, .android: reason]
        return all
    }

    /// Plans only. It runs the project's own build tools, so `isAllowed` is asked again before each plan.
    static func read(_ item: ProjectList.Item, isAllowed: () -> Bool, environment: [String: String], runner: (any ProcessRunner)? = nil,
                     lastRuns: LastRunStore = .user) async throws -> Self {
        let directory = URL(fileURLWithPath: item.path)
        var use = Self(name: item.name, folder: real(item.path))
        guard item.isFound else { return use.unread("폴더를 찾을 수 없습니다") }
        // Also of a platform whose folder is gone for now, such as one that a prebuild makes again.
        do { use.devices = try lastRuns.devices(of: directory) } catch { return use.unread("마지막으로 실행한 기기의 기록을 읽지 못했습니다") }
        guard let selection = try? ProjectInspectionInput(directory: directory, environment: environment).selection(),
              selection.error == nil, !selection.candidates.isEmpty else { return use.unread("필요한 도구를 읽지 못했습니다") }
        for candidate in selection.candidates {
            // CocoaPods apps are built from the workspace beside the project, and the plan of the project alone always fails.
            if candidate.iosContainer?.hasSuffix(".xcodeproj") == true,
               selection.candidates.contains(where: { $0.app.path == candidate.app.path && $0.iosContainer?.hasSuffix(".xcworkspace") == true }) { continue }
            // A prebuild makes the other folder again, and then needs that platform's tools too.
            if candidate.platforms.isEmpty || candidate.isExpo && candidate.platforms.count < 2 { use = use.unread("iOS나 Android 폴더가 없어 필요한 도구를 다 읽지 못했습니다") }
            for platform in candidate.platforms {
                guard isAllowed() else { return use.unread("코드 실행을 허용하지 않아 무엇을 쓰는지 읽지 못했습니다") }
                let input = ProjectInspectionInput(directory: directory, environment: environment, app: candidate.id, platform: platform)
                let result = await PreparationExecution.run(input: input, planOnly: true, only: platform, runner: runner)
                try Task.checkCancellation()
                guard let plan = result.plan, result.operation.error == nil else { return use.unread("필요한 도구를 읽지 못했습니다") }
                use.add(plan, platform: platform, warnings: result.warnings)
            }
            let apps = [directory, URL(fileURLWithPath: candidate.app.path)] + (candidate.workspace.map { [URL(fileURLWithPath: $0.path)] } ?? [])
            use.add(declaredIn: apps + parents(of: directory, home: home(environment)))
        }
        return use
    }

    /// A check that only warns was made whole, so it hides nothing.
    mutating func add(_ plan: PreparationPlan, platform: ProjectPlatform, warnings: Set<String> = []) {
        platforms.insert(platform)
        let checks = plan.platforms.flatMap(\.checks) + plan.steps
        for path in checks.map(\.target) + Array(plan.installed.keys) where path.hasPrefix("/") { paths.insert(Self.real(path)) }
        // The tools are read first, so what a later check could not tell leaves them known.
        for check in checks where !Self.settled.contains(check.kind) && !warnings.contains(check.id) && Self.isAboutTools(check.id) {
            toolGap = toolGap ?? "확인하지 못한 항목이 있습니다: " + GUIText.projectItem(check.id)
        }
        // mise's shims are links to mise itself. They name no version, so any version of that tool may be the one behind it.
        for check in checks where check.kind == "reuse" && check.target.hasPrefix("/") && !check.id.hasSuffix(".mise") && Self.real(check.target).hasSuffix("/mise") {
            toolGap = toolGap ?? "어떤 버전을 쓰는지 확인하지 못했습니다: " + GUIText.projectItem(check.id)
        }
        // The plan says which device a run would take, or that it makes one. Without either it stopped before the devices.
        let simulators = (plan.resources ?? []).filter { $0.kind == .simulator }.compactMap(\.identifier)
        let emulators = (plan.androidResources ?? []).map { "avd:" + $0.name }
        devices.formUnion(simulators + emulators)
        let makes = checks.contains { $0.id == (platform == .ios ? "ios.simulator.create" : "android.virtual-device.create") && $0.kind == "install" }
        // With several that fit, the run takes the last one or the window's default. Both are kept apart from the plan.
        let hasSeveral = checks.contains { $0.id == "android.emulator.preparation" && $0.observed?.hasPrefix("Multiple compatible AVDs exist.") == true }
        if !makes, !hasSeveral, (platform == .ios ? simulators : emulators).isEmpty { deviceGaps[platform] = deviceGaps[platform] ?? "쓰는 기기를 확인하지 못했습니다" }
    }

    /// What the files declare, also for other work than the app's build, such as Node beside a Flutter app.
    mutating func add(declaredIn roots: [URL]) {
        for tool in [ToolDeclaration.Tool.node, .ruby, .java] {
            for declaration in ToolDeclaration.read(tool, roots: roots) {
                let value = declaration.value.hasPrefix("ruby-") ? String(declaration.value.dropFirst("ruby-".count)) : declaration.value.hasPrefix("v") ? String(declaration.value.dropFirst()) : declaration.value
                // `lts` or a range may mean any version.
                if declaration.isSupported, value.contains(where: \.isNumber) { declared[tool.rawValue, default: []].insert(value) } else {
                    toolGap = toolGap ?? "\(declaration.origin)에 적힌 버전을 읽지 못했습니다"
                }
            }
        }
        for root in roots {
            let more = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".config/mise/conf.d").path)) ?? []
            let names = Self.otherMiseFiles + more.map { ".config/mise/conf.d/" + $0 }
            if let name = names.first(where: { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }) {
                toolGap = toolGap ?? "Runstir가 읽지 않는 mise 설정이 있습니다: \(name)"
            }
        }
    }

    /// mise reads them too, and `ToolDeclaration` does not.
    private static let otherMiseFiles = ["mise.local.toml", ".mise.local.toml", "mise/config.toml", ".mise/config.toml", ".config/mise.toml", ".config/mise/config.local.toml"]

    /// mise and asdf look in every folder above. The home folder is read once, for all projects.
    private static func parents(of directory: URL, home: URL) -> [URL] {
        var found: [URL] = [], next = directory.deletingLastPathComponent()
        while next.path != "/", next.path != home.path, found.count < 32 { found.append(next); next.deleteLastPathComponent() }
        return found
    }

    static func home(_ environment: [String: String]) -> URL { environment["HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser }

    /// Kinds that name exactly what they need, also when it still waits for a consent or for write access.
    private static let settled: Set<String> = ["reuse", "install", "align", "license", "permission"]

    static func isAboutTools(_ id: String) -> Bool { ["tools.", "flutter.", "provider.flutter"].contains { id.hasPrefix($0) } }

    static func real(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }

    /// Something of it is at `folder` or inside it.
    func uses(_ folder: String) -> Bool { paths.contains { $0 == folder || $0.hasPrefix(folder + "/") } }

    func declares(_ record: ToolOriginStore.Record) -> Bool {
        guard record.package.hasPrefix("tools.") else { return false }
        return declared[String(record.package.dropFirst("tools.".count))]?.contains { record.version == $0 || record.version.hasPrefix($0 + ".") } == true
    }

    func uses(_ device: DeviceListEntry, isDefault: Bool) -> Bool {
        if devices.contains(device.id) || isDefault && platforms.contains(device.platform) { return true }
        // A run from the terminal leaves no record of the device but its app.
        guard let folder, let project = device.usage.project.map(Self.real) else { return false }
        return project == folder || project.hasPrefix(folder + "/")
    }
}
