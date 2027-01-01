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
                let hasRun = (try? lastRuns.devices(of: directory, app: candidate.id))?.contains { $0.hasPrefix("avd:") } == true
                use.add(plan, platform: platform, warnings: result.warnings, hasRun: hasRun)
            }
            let apps = [directory, URL(fileURLWithPath: candidate.app.path)] + (candidate.workspace.map { [URL(fileURLWithPath: $0.path)] } ?? [])
            use.add(declaredIn: apps + parents(of: directory, home: home(environment)))
            use.add(generatedIn: URL(fileURLWithPath: candidate.app.path))
        }
        return use
    }

    /// A check that only warns was made whole, so it hides nothing. `hasRun`: an AVD is recorded for a run of this app.
    mutating func add(_ plan: PreparationPlan, platform: ProjectPlatform, warnings: Set<String> = [], hasRun: Bool = false) {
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
        // Without a record of a run, which of the several it took is not known.
        if !makes, !(hasSeveral && hasRun), (platform == .ios ? simulators : emulators).isEmpty { deviceGaps[platform] = deviceGaps[platform] ?? "쓰는 기기를 확인하지 못했습니다" }
    }

    /// Files that an earlier preparation wrote with the whole path of a tool. Builds go on with that one after the project declares another.
    mutating func add(generatedIn app: URL) {
        for (name, key) in [("ios/.xcode.env", "NODE_BINARY"), ("ios/.xcode.env.local", "NODE_BINARY"), ("ios/Flutter/Generated.xcconfig", "FLUTTER_ROOT"),
                            ("ios/Flutter/flutter_export_environment.sh", "FLUTTER_ROOT"), ("android/local.properties", "flutter.sdk")] {
            let file = app.appendingPathComponent(name)
            guard (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil else { continue }
            guard let text = Self.text(of: file) else {
                toolGap = toolGap ?? "도구의 위치가 적힌 파일을 읽지 못했습니다: \(name)"
                continue
            }
            for line in text.split(whereSeparator: \.isNewline) {
                // Also `export "KEY=value"`, as Flutter writes it.
                let parts = line.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "").split(separator: "=", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, parts[0].split(separator: " ").last.map(String.init) == key else { continue }
                let path = parts[1].replacingOccurrences(of: "\\", with: "")
                // The first two are the one that the plan found.
                if path.hasPrefix("/") { paths.insert(Self.real(path)) } else if !["$(command -v node)", "$(which node)", ""].contains(path) {
                    toolGap = toolGap ?? "도구의 위치를 읽지 못했습니다: \(name)"
                }
            }
        }
    }

    /// Nothing but a plain file of a usual size, so a pipe or a device never holds the look.
    static func text(of file: URL) -> String? {
        let real = file.resolvingSymlinksInPath()
        guard let found = try? FileManager.default.attributesOfItem(atPath: real.path), found[.type] as? FileAttributeType == .typeRegular,
              let size = found[.size] as? NSNumber, size.intValue <= 1_000_000 else { return nil }
        return try? String(contentsOf: real, encoding: .utf8)
    }

    /// What the files declare, also for other work than the app's build, such as Node beside a Flutter app.
    mutating func add(declaredIn roots: [URL]) {
        for tool in [ToolDeclaration.Tool.node, .ruby, .java] {
            for declaration in ToolDeclaration.read(tool, roots: roots) {
                let value = declaration.value.hasPrefix("ruby-") ? String(declaration.value.dropFirst("ruby-".count)) : declaration.value.hasPrefix("v") ? String(declaration.value.dropFirst()) : declaration.value
                // `lts` or a range may mean any version.
                let isRange = value.split(separator: ".").contains { ["x", "X", "*"].contains($0) }
                if declaration.isSupported, !isRange, value.contains(where: \.isNumber) { declared[tool.rawValue, default: []].insert(value) } else {
                    toolGap = toolGap ?? "\(declaration.origin)에 적힌 버전을 읽지 못했습니다"
                }
            }
        }
        for root in roots {
            if let name = Self.otherMiseFile(in: root) {
                toolGap = toolGap ?? "Runstir가 읽지 않는 mise 설정이 있습니다: \(name)"
            }
        }
    }

    /// mise reads it too, and `ToolDeclaration` does not: a local one, one for an environment, or one in mise's own folders.
    private static func otherMiseFile(in root: URL) -> String? {
        func files(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []).filter { $0.hasSuffix(".toml") }.sorted()
                .map { folder.isEmpty ? $0 : folder + "/" + $0 }
        }
        let beside = files("").filter { $0.hasPrefix("mise.") || $0.hasPrefix(".mise.") } + files(".config").filter { $0.hasPrefix(".config/mise.") }
        let inside = ["mise", ".mise", ".config/mise"].flatMap { files($0) + files($0 + "/conf.d") }
        return (beside + inside).first { !["mise.toml", ".mise.toml", ".config/mise/config.toml"].contains($0) }
    }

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
        guard let folder, let project = device.usage.project else { return false }
        return Self.overlaps(project, folder)
    }

    /// A run of `project` was one of `folder`, once links are followed. A run in a workspace names the workspace's own folder,
    /// which may be above the listed one.
    static func overlaps(_ project: String, _ folder: String) -> Bool {
        let project = real(project), folder = real(folder)
        return project == folder || project.hasPrefix(folder + "/") || folder.hasPrefix(project + "/")
    }
}
