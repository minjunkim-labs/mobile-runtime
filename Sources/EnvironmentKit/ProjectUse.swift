import AndroidKit
import Core
import Foundation

/// What one project of the list needs on this Mac, read from the same plan that its 실행 would show. The cleanup keeps whatever
/// a project needs, and everything of an area that could not be read (ADR-0050 decision 13).
public struct ProjectUse: Equatable, Sendable {
    /// What a gap in the reading leaves unknown.
    enum Area: CaseIterable, Sendable { case tools, flutter, androidSDK, devices }

    public let name: String
    /// Real paths of the tools and SDK packages it uses or would install.
    var paths: Set<String> = []
    /// Simulator UDIDs and `avd:<name>`.
    var devices: Set<String> = []
    /// Areas that could not be confirmed, with the reason.
    var gaps: [Area: String] = [:]

    init(name: String) { self.name = name }

    private init(name: String, unread reason: String) {
        self.name = name
        for area in Area.allCases { gaps[area] = reason }
    }

    /// Plans only. It runs the project's own build tools, so only for a folder that the person allowed.
    static func read(_ item: ProjectList.Item, isAllowed: Bool, environment: [String: String], runner: (any ProcessRunner)? = nil,
                     lastRuns: LastRunStore = .user) async throws -> Self {
        guard item.isFound else { return Self(name: item.name, unread: "폴더를 찾을 수 없습니다") }
        guard isAllowed else { return Self(name: item.name, unread: "코드 실행을 허용하지 않아 무엇을 쓰는지 읽지 못했습니다") }
        let directory = URL(fileURLWithPath: item.path)
        let unread = Self(name: item.name, unread: "필요한 도구를 읽지 못했습니다")
        guard let selection = try? ProjectInspectionInput(directory: directory, environment: environment).selection(),
              selection.error == nil, !selection.candidates.isEmpty else { return unread }
        var use = Self(name: item.name)
        for candidate in selection.candidates {
            for platform in candidate.platforms {
                let input = ProjectInspectionInput(directory: directory, environment: environment, app: candidate.id, platform: platform)
                let result = await PreparationExecution.run(input: input, planOnly: true, only: platform, runner: runner)
                try Task.checkCancellation()
                guard let plan = result.plan, result.operation.error == nil else { return unread }
                use.add(plan, platform: platform)
                use.devices.formUnion(result.operation.resources.compactMap { $0.kind == .simulator ? $0.identifier : nil })
                use.devices.formUnion((result.operation.androidResources ?? []).map { "avd:" + $0.name })
                if let last = lastRuns.device(of: directory, app: candidate.id, platform: platform) { use.devices.insert(last) }
            }
        }
        return use
    }

    mutating func add(_ plan: PreparationPlan, platform: ProjectPlatform) {
        let checks = plan.platforms.flatMap(\.checks) + plan.steps
        for path in checks.map(\.target) + plan.installed.keys where path.hasPrefix("/") { paths.insert(Self.real(path)) }
        for check in checks where !Self.settled.contains(check.kind) {
            for area in Self.areas(of: check.id) { gaps[area] = gaps[area] ?? "확인하지 못한 항목이 있습니다: " + GUIText.projectItem(check.id) }
        }
        // A shim names no version, so any version of that tool may be the one behind it.
        for check in checks where check.kind == "reuse" && Self.areas(of: check.id) == [.tools] && !check.id.hasSuffix(".mise") {
            let path = Self.real(check.target)
            if path.hasSuffix("/mise") || path.contains("/shims/") { gaps[.tools] = gaps[.tools] ?? "어떤 버전을 쓰는지 확인하지 못했습니다: " + GUIText.projectItem(check.id) }
        }
        if platform == .android, plan.androidRequirements.map({ $0.sdkRoot != nil && $0.blockers.isEmpty }) != true {
            gaps[.androidSDK] = gaps[.androidSDK] ?? "필요한 Android SDK 패키지를 읽지 못했습니다"
        }
    }

    /// Kinds that name exactly what they need, also when it still waits for a consent or for write access.
    private static let settled: Set<String> = ["reuse", "install", "align", "license", "permission"]

    /// What a check that did not pass leaves unknown. A check that is not known here leaves everything unknown.
    static func areas(of id: String) -> [Area] {
        if id.hasPrefix("dependencies.") || ["xcode.ready", "host.storage", "host.device-origins", "cocoapods.version", "package-manager.version"].contains(where: id.hasSuffix) { return [] }
        if id.hasPrefix("tools.") || id.contains(".tools.") || id.contains(".tool.") { return [.tools] }
        if id.hasPrefix("flutter") || id == "provider.flutter" { return [.flutter] }
        if id.hasPrefix("android.sdk.") || id.hasSuffix(".android.sdk") { return [.androidSDK] }
        if id.hasPrefix("android.emulator.") || id.hasPrefix("android.virtual-device") || id.hasSuffix(".android.avd") { return [.androidSDK, .devices] }
        if id.hasPrefix("ios.simulator") || id.hasPrefix("ios.runtime") { return [.devices] }
        return Area.allCases
    }

    static func real(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }

    /// Something of it is at `folder` or inside it.
    func uses(_ folder: String) -> Bool { paths.contains { $0 == folder || $0.hasPrefix(folder + "/") } }
}
