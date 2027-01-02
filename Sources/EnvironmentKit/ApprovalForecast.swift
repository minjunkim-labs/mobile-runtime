import Core
import Foundation
import SimulatorKit

/// What a later plan of the same approval is expected to install, read before that plan can be made (ADR-0050 decisions 1
/// and 2). It is made where a plan stops early: in a folder whose code is not allowed yet, and while the project's tools are
/// missing. It only widens what is shown and approved together. Each later plan is still made and compared, so a forecast
/// that was wrong asks again and installs nothing else.
public struct ApprovalForecast: Sendable, Equatable {
    public let platform: ProjectPlatform
    let app: FolderIdentity
    /// Below these folders the dependencies are aligned.
    let roots: [String]
    /// The plan that it goes on from. nil before the folder is allowed.
    let planID: String?
    let steps: [PreparationStep]

    public static func == (one: Self, other: Self) -> Bool {
        one.platform == other.platform && one.app == other.app && one.planID == other.planID && one.steps.map(\.id) == other.steps.map(\.id)
            && one.steps.map(\.installation) == other.steps.map(\.installation)
    }

    public var installs: [EnvironmentInstallPlan.Install] { steps.map(EnvironmentInstallPlan.Install.init) }
    /// What its installs lead to. The device of a runtime can be named only once the runtime is there.
    public var followUps: [ApprovalScope.FollowUp] {
        steps.compactMap { step in if case .iosRuntime(let pin)? = step.installation?.managed { .simulator(pin) } else { nil } }
    }
    public func isFor(_ plan: PreparationPlan) -> Bool { planID == plan.id }

    /// Before the folder is allowed nothing of it runs: its files are read as text, and every command goes through
    /// `RepositoryCodeGate`. A tool that is there but whose version only its own command tells is left out. nil when nothing
    /// is expected.
    public static func read(input: ProjectInspectionInput, platform: ProjectPlatform, runner supplied: (any ProcessRunner)? = nil) async throws -> Self? {
        try await read(input: input, platform: platform, plan: nil, runner: supplied)
    }

    /// What the plan could not look at while its own tools are missing. nil when the plan is whole or nothing is expected.
    public static func read(after plan: PreparationPlan, input: ProjectInspectionInput, runner supplied: (any ProcessRunner)? = nil) async throws -> Self? {
        guard let platform = plan.platforms.first?.platform, plan.platforms.count == 1,
              plan.steps.contains(where: { $0.id == "\(platform.rawValue).tools.reinspect" }) else { return nil }
        return try await read(input: input, platform: platform, plan: plan, runner: supplied)
    }

    private static func read(input: ProjectInspectionInput, platform: ProjectPlatform, plan: PreparationPlan?, runner supplied: (any ProcessRunner)?) async throws -> Self? {
        guard let selection = try? input.selection(), let app = selection.selected, app.platforms.contains(platform), let anchor = ProjectAnchor.detect(candidate: app) else { return nil }
        let host = supplied ?? SystemProcessRunner(environment: input.environment, workingDirectory: input.directory)
        // The same gate also after the folder is allowed: what it leaves out is not needed here.
        let runner = RepositoryCodeGate(base: host, directory: input.directory, anchor: anchor, path: input.environment["PATH"])
        var steps: [PreparationStep] = []
        if plan == nil { steps += try await tools(anchor: anchor, platform: platform, input: input, runner: runner) }
        if platform == .ios { steps += try await simulator(anchor: anchor, input: input, runner: runner) }
        guard !steps.isEmpty else { return nil }
        // A workspace above the opened folder is not on screen, so what is aligned there is asked about.
        let workspace = (app.workspace.map { [$0.path] } ?? []).filter { ApprovalScope.isInside($0, roots: [input.directory.path]) }
        return Self(platform: platform, app: app.app, roots: [app.app.path] + workspace, planID: plan?.id, steps: steps)
    }

    /// Only the tools of which this Mac has none. macOS has a `ruby` of its own, which may do, and a `java` that starts an installed JDK.
    private static func tools(anchor: ProjectAnchor, platform: ProjectPlatform, input: ProjectInspectionInput, runner: any ProcessRunner) async throws -> [PreparationStep] {
        let environment = input.environment
        guard ToolPreparationHost.current.architecture == "arm64", let root = ToolPreparation.dataRoot(environment),
              environment["MISE_INSTALLS_DIR"] == nil, environment["MISE_INSTALL_LAYOUT"].map({ $0 == "legacy" }) != false else { return [] }
        var steps: [PreparationStep] = []
        do {
            let manager = try await ToolPreparation.which("mise", directory: anchor.directory, runner: runner)
            let ownManager = root.appendingPathComponent("manager/2026.10.7")
            let hasManager = manager != nil || FileManager.default.fileExists(atPath: ownManager.path)
            for tool in [PreparedTool.node, .ruby, .java] {
                let found = try await ToolPreparation.which(tool.rawValue, directory: anchor.directory, runner: runner)?.path
                if let found, !found.hasPrefix("/usr/bin/") || tool == .java && hasJDK(environment) { continue }
                let observed = found == "/usr/bin/ruby" ? try await ToolRequirements.systemRuby(runner: runner) : nil
                let requirements = try await ToolRequirements.resolve(anchor: anchor, platforms: [platform], runner: runner, only: tool, observed: observed,
                    environment: environment)
                guard let first = requirements.first, requirements.allSatisfy({ $0.blocker == nil }),
                      Set(requirements.map(\.exactVersion)).count == 1, let version = first.exactVersion, version != observed, tool != .java || version.hasPrefix("temurin-") else { continue }
                if !hasManager, try await ToolPreparation.existingManager(tool, directory: anchor.directory, environment: environment, runner: runner) != nil { continue }
                let destination = root.appendingPathComponent("installs/\(tool.rawValue)/\(version)")
                guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
                let release = try await ToolReleaseCatalog.release(ToolPreparationRequirement(tool: tool, version: version, source: first.source), runner: runner)
                steps.append(install("tools.\(tool.rawValue)", ToolPreparation.metadata(release, package: "tools.\(tool.rawValue)", destination: destination, root: root), note: ToolPreparation.installNote))
            }
            if !steps.isEmpty, !hasManager {
                let release = try await ToolReleaseCatalog.mise(runner: runner)
                steps.append(install("tools.00.mise", ToolPreparation.metadata(release, package: "tools.mise", destination: root.appendingPathComponent("manager/\(release.version)"), root: root), note: ToolPreparation.managerNote))
            }
        } catch is CancellationError { throw CancellationError() } catch { return [] }
        return steps
    }

    /// Where macOS's `java` looks. Which JDK it starts, only its own command tells.
    private static func hasJDK(_ environment: [String: String]) -> Bool {
        environment["JAVA_HOME"] != nil || ["", environment["HOME"] ?? ""].contains { home in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Java/JavaVirtualMachines")) ?? []
            return names.contains { !$0.hasPrefix(".") }
        }
    }

    /// The runtime and the device hang on Xcode and on the version that the project's files name, and on no project tool.
    private static func simulator(anchor: ProjectAnchor, input: ProjectInspectionInput, runner: any ProcessRunner) async throws -> [PreparationStep] {
        let context = await WorkflowContext.make(input: input, platform: .ios, anchor: anchor, runner: runner, includeProjectEnvironment: false)
        do {
            return try await IOSPreparation.inspect(context: context, input: input).checks.filter { $0.kind == "install" }
        } catch is CancellationError { throw CancellationError() } catch { return [] }
    }

    private static func install(_ id: String, _ metadata: InstallationMetadata, note: String) -> PreparationStep {
        var step = PreparationStep(id: id, platform: nil, kind: "install", target: metadata.destination.path, observed: nil, required: nil,
                                   source: CheckSource(origin: metadata.repositoryURL?.absoluteString ?? ""), command: nil, remediation: Remediation(summary: note))
        step.installation = metadata
        return step
    }

    /// One made with a plan belongs to that plan only. One made before the folder was allowed belongs to the plan it covers.
    public func applies(to plan: PreparationPlan) -> Bool { planID == nil ? covers(plan) : isFor(plan) }

    /// The plan made once the folder is allowed installs nothing that was not shown, and its dependency commands, also those
    /// that wait for a tool, write only in this folder and in the tools shown with it. It is then approved already.
    public func covers(_ plan: PreparationPlan) -> Bool {
        guard plan.project == app, plan.platforms.map(\.platform) == [platform] else { return false }
        let places = roots + steps.filter { $0.id.hasPrefix("tools.") }.compactMap { $0.installation?.destination.path }
        func isInside(_ path: String) -> Bool { ApprovalScope.isInside(path, roots: places) }
        let waiting = ApprovalScope.followUps(of: plan, environment: [:], forecast: self).alignments
        return waiting.allSatisfy { ($0.target.map { [$0] } ?? $0.roots).allSatisfy(isInside) } && plan.steps.allSatisfy { step in
            switch step.kind {
            case "install": expects(step)
            case "align": isInside(step.target) && step.environment["BUNDLE_PATH"].map(isInside) != false
            default: true
            }
        }
    }

    func expects(_ step: PreparationStep) -> Bool {
        guard let installation = step.installation else { return false }
        return steps.contains { $0.id == step.id && $0.installation == installation }
    }
}

public extension GUIText {
    /// Above the button that allows the folder and approves these together.
    static func forecastTitle(_ forecast: ApprovalForecast) -> String { "함께 승인하는 설치 \(forecast.installs.count)개 · \(forecast.platform == .ios ? "iOS" : "Android")로 실행할 때" }
    static let forecastNote = "허용하면 환경을 다시 확인합니다. 모자란 것이 이 목록에 있는 것뿐이면 다시 묻지 않고 설치하고 앱을 실행합니다. 이 밖의 것이 필요하면 멈추고 먼저 보입니다. 이 폴더의 의존성은 이 폴더와 위에서 설치하는 도구 안에만 설치합니다."
}
