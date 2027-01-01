import AndroidKit
import Core
import Foundation
import SimulatorKit

/// What one project of the list needs on this Mac, read from the same plan that its 실행 would show. One thing that could not be
/// told leaves the whole project unknown: a plan that stops early leaves out what it did not reach (ADR-0050 decision 13).
public struct ProjectUse: Equatable, Sendable {
    public let name: String
    /// Real paths of the tools and SDK packages it uses or would install.
    var paths: Set<String> = []
    /// Simulator UDIDs and `avd:<name>`.
    var devices: Set<String> = []
    var platforms: Set<ProjectPlatform> = []
    /// Why it is not known whether it needs more.
    var gap: String?

    init(name: String, gap: String? = nil) { self.name = name; self.gap = gap }

    /// Plans only. It runs the project's own build tools, so `isAllowed` is asked again before each plan.
    static func read(_ item: ProjectList.Item, isAllowed: () -> Bool, environment: [String: String], runner: (any ProcessRunner)? = nil,
                     lastRuns: LastRunStore = .user) async throws -> Self {
        guard item.isFound else { return Self(name: item.name, gap: "폴더를 찾을 수 없습니다") }
        let directory = URL(fileURLWithPath: item.path)
        var use = Self(name: item.name)
        // Also of a platform whose folder is gone for now, such as one that a prebuild makes again.
        do { use.devices = try lastRuns.devices(of: directory) } catch { use.gap = "마지막으로 실행한 기기의 기록을 읽지 못했습니다" }
        guard let selection = try? ProjectInspectionInput(directory: directory, environment: environment).selection(),
              selection.error == nil, !selection.candidates.isEmpty else {
            use.gap = "필요한 도구를 읽지 못했습니다"
            return use
        }
        for candidate in selection.candidates {
            if candidate.platforms.isEmpty { use.gap = use.gap ?? "iOS와 Android 폴더가 없어 필요한 도구를 다 읽지 못했습니다" }
            var planned: Set<String> = []
            for platform in candidate.platforms {
                guard isAllowed() else {
                    use.gap = "코드 실행을 허용하지 않아 무엇을 쓰는지 읽지 못했습니다"
                    return use
                }
                let input = ProjectInspectionInput(directory: directory, environment: environment, app: candidate.id, platform: platform)
                let result = await PreparationExecution.run(input: input, planOnly: true, only: platform, runner: runner)
                try Task.checkCancellation()
                guard let plan = result.plan, result.operation.error == nil else {
                    use.gap = "필요한 도구를 읽지 못했습니다"
                    return use
                }
                use.add(plan, platform: platform, warnings: result.warnings)
                planned.formUnion((plan.platforms.flatMap(\.checks) + plan.steps).map(\.id))
            }
            let roots = [directory, URL(fileURLWithPath: candidate.app.path)] + (candidate.workspace.map { [URL(fileURLWithPath: $0.path)] } ?? [])
            use.add(declaredIn: roots, planned: planned)
        }
        return use
    }

    /// A check that only warns was made whole, so it hides nothing.
    mutating func add(_ plan: PreparationPlan, platform: ProjectPlatform, warnings: Set<String> = []) {
        platforms.insert(platform)
        let checks = plan.platforms.flatMap(\.checks) + plan.steps
        for path in checks.map(\.target) + Array(plan.installed.keys) where path.hasPrefix("/") { paths.insert(Self.real(path)) }
        let simulators = (plan.resources ?? []).filter { $0.kind == .simulator }.compactMap(\.identifier)
        let emulators = (plan.androidResources ?? []).map { "avd:" + $0.name }
        devices.formUnion(simulators + emulators)
        for check in checks where !Self.settled.contains(check.kind) && !warnings.contains(check.id) && !Self.isAboutNothingInstalled(check.id) {
            gap = gap ?? "확인하지 못한 항목이 있습니다: " + GUIText.projectItem(check.id)
        }
        // A shim names no version, so any version of that tool may be the one behind it.
        for check in checks where check.kind == "reuse" && check.target.hasPrefix("/") && !check.id.hasSuffix(".mise") {
            let path = Self.real(check.target)
            if path.hasSuffix("/mise") || path.contains("/shims/") { gap = gap ?? "어떤 버전을 쓰는지 확인하지 못했습니다: " + GUIText.projectItem(check.id) }
        }
        // The plan says which device the run would take, or that it makes one. Without either it stopped before the devices.
        let makes = checks.contains { $0.id == (platform == .ios ? "ios.simulator.create" : "android.virtual-device.create") && $0.kind == "install" }
        if !makes, (platform == .ios ? simulators : emulators).isEmpty { gap = gap ?? "쓰는 기기를 확인하지 못했습니다" }
        if platform == .android, plan.androidRequirements.map({ $0.sdkRoot != nil && $0.blockers.isEmpty }) != true {
            gap = gap ?? "필요한 Android SDK 패키지를 읽지 못했습니다"
        }
    }

    /// A tool that the folder declares for other work than the app's build, such as Node beside a Flutter app, is in no plan.
    mutating func add(declaredIn roots: [URL], planned: Set<String>) {
        for tool in [ToolDeclaration.Tool.node, .ruby, .java] where !planned.contains("tools.\(tool.rawValue)") && !ToolDeclaration.read(tool, roots: roots).isEmpty {
            gap = gap ?? "폴더가 정한 \(tool.rawValue)의 버전을 확인하지 못했습니다"
        }
    }

    /// Kinds that name exactly what they need, also when it still waits for a consent or for write access.
    private static let settled: Set<String> = ["reuse", "install", "align", "license", "permission"]

    /// Checks of this Mac and of the project's own dependencies. They name nothing that the cleanup offers.
    static func isAboutNothingInstalled(_ id: String) -> Bool {
        id.hasPrefix("dependencies.") || ["host.storage", "host.device-origins", ".cocoapods.version", ".package-manager.version"].contains { id.hasSuffix($0) }
    }

    static func real(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }

    /// Something of it is at `folder` or inside it.
    func uses(_ folder: String) -> Bool { paths.contains { $0 == folder || $0.hasPrefix(folder + "/") } }
}
