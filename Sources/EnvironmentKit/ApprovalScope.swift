import AndroidKit
import Core
import Foundation
import SimulatorKit

/// What one approval in the window covers (ADR-0050 decision 1): the changes of the approved plan, and the later changes
/// that become exact only after one of its installs. A later plan runs without asking again only while it covers every
/// change in it. A change that differs or cannot be compared is not covered.
public struct ApprovalScope: Sendable {
    /// A change the approved plan cannot list yet. The window shows each one beside the approval.
    public enum FollowUp: Equatable, Sendable {
        /// One new iPhone Simulator on the runtime that this plan installs.
        case simulator(IOSRuntimePin)
        /// One new Pixel 7 AVD on the system image that this plan installs.
        case emulator(InstallationMetadata)
        /// A locked dependency command that waits for a tool this plan installs.
        case alignment(Alignment)
    }

    public struct Alignment: Equatable, Sendable {
        public let id: String
        public let command: String
        /// Where the command installs. nil when only Bundler can tell, once its Ruby is active: then a folder below `roots`.
        public let target: String?
        public let roots: [String]
        let environment: [String: String]
        /// The lockfile the command follows, when its folder is not fixed by the approved plan.
        let lockfile: String?
    }

    let plan: PreparationPlan
    /// Repository scripts run only when the person allowed them together with this approval.
    let trustsRepository: Bool
    let followUps: [FollowUp]
    /// Where Android keeps devices, from the window's environment and never from the project.
    let avdHome: String?

    public init(_ plan: PreparationPlan, trustsRepository: Bool, environment: [String: String]) {
        self.plan = plan; self.trustsRepository = trustsRepository
        avdHome = AndroidEnvironment(values: environment).avdHome.flatMap { Self.resolved($0.path) }
        followUps = Self.followUps(of: plan)
    }

    /// `completed`: the steps this approval already finished. An install or a new device is covered once.
    func covers(_ next: PreparationPlan, completed: Set<String>, settled: SettledAlignments = SettledAlignments()) -> Bool {
        guard next.project == plan.project, next.app == plan.app, next.projectKind == plan.projectKind, next.files == plan.files,
              next.androidModule == plan.androidModule, next.androidVariant == plan.androidVariant else { return false }
        return next.changes(after: settled).allSatisfy { covers($0, completed: completed) }
    }

    private func covers(_ step: PreparationStep, completed: Set<String>) -> Bool {
        if step.kind == "align" {
            return trustsRepository && (plan.steps.contains { $0.isSameAlignment(as: step) } || followUps.contains {
                if case .alignment(let alignment) = $0 { alignment.covers(step) } else { false }
            })
        }
        guard step.kind == "install", !completed.contains(step.id), let installation = step.installation else { return false }
        if plan.steps.contains(where: { $0.kind == "install" && $0.id == step.id && $0.installation == installation }) { return true }
        return followUps.contains { followUp in
            switch (followUp, installation.managed) {
            case (.simulator(let pin), .iosSimulator(let request)?): Self.covers(request, on: pin)
            case (.emulator(let image), .androidAVD(let request)?): covers(request, on: image)
            default: false
            }
        }
    }

    private static func covers(_ request: IOSSimulatorRequest, on pin: IOSRuntimePin) -> Bool {
        request.runtimeIdentifier == pin.identifier && request.runtimeVersion == pin.version && request.runtimeBuild == pin.build
            && request.architecture == pin.architecture && request.deviceSet == pin.deviceSet
            && request.developerDirectory == pin.developerDirectory && request.xcodeVersion == pin.xcodeVersion
            && request.xcodeBuild == pin.xcodeBuild
            && request.deviceTypeIdentifier.hasPrefix("com.apple.CoreSimulator.SimDeviceType.iPhone-")
    }

    /// The name and the folder too: a name that `mobile.yml` declares is not on screen, so it is asked about.
    private func covers(_ request: AndroidAVDRequest, on image: InstallationMetadata) -> Bool {
        guard let approved = InstallationExecution.normalizedRevision(image.revision), let avdHome,
              let sdk = Self.resolved(request.sdkRoot.path), let manager = Self.resolved(request.avdManager.path) else { return false }
        return request.imagePackage == image.package && InstallationExecution.normalizedRevision(request.imageRevision) == approved
            && sdk == Self.resolved(image.resourceRoot.path) && manager.hasPrefix(sdk + "/")
            && request.deviceProfile == AndroidEmulatorPreparation.deviceProfile && request.name == AndroidEmulatorPreparation.deviceName
            && Self.resolved(request.avdHome.path) == avdHome
    }

    // MARK: What the approved plan leads to

    static func followUps(of plan: PreparationPlan) -> [FollowUp] {
        let installs = plan.steps.filter { $0.kind == "install" }
        let ids = Set(plan.steps.map(\.id))
        var found: [FollowUp] = []
        for metadata in installs.compactMap(\.installation) {
            if case .iosRuntime(let pin)? = metadata.managed, !ids.contains("ios.simulator.create") { found.append(.simulator(pin)) }
            // The image is planned only for a new AVD. Its own step waits until the image and the tools are there.
            if metadata.package.hasPrefix("system-images;"), ids.contains("android.emulator.preparation") { found.append(.emulator(metadata)) }
        }
        return found + alignments(of: plan, installs: installs).map(FollowUp.alignment)
    }

    /// Dependency steps that only wait for the plan's own tools. One that also lacks its lockfile, or a tool a person must
    /// prepare, would still be manual afterwards, so the approval does not name it.
    private static func alignments(of plan: PreparationPlan, installs: [PreparationStep]) -> [Alignment] {
        if let sdk = installs.first(where: { $0.id == "flutter.sdk" })?.installation {
            let lockfile = plan.project.path + "/pubspec.lock"
            guard has(["pubspec.lock"], in: plan.project.path, plan) else { return [] }
            let cache = FlutterPreparation.cache(in: sdk.resourceRoot).path
            let command = FlutterPreparation.alignment(sdk: sdk.destination, environment: [:], workspace: URL(fileURLWithPath: plan.project.path))
            return [Alignment(id: "dependencies.flutter", command: command.description, target: cache, roots: [],
                              environment: ["FLUTTER_ROOT": sdk.destination.path, "PUB_CACHE": cache], lockfile: lockfile)]
        }
        guard installs.contains(where: { $0.id.hasPrefix("tools.") }) else { return [] }
        func waiting(_ id: String, for tool: String) -> PreparationStep? {
            plan.steps.first { $0.id == id && $0.kind == "migration" && $0.command != nil }
                .flatMap { step in plan.steps.contains { $0.id == tool && $0.kind != "install" } ? nil : step }
        }
        func parent(_ path: String) -> String { URL(fileURLWithPath: path).deletingLastPathComponent().path }
        guard let node = waiting("dependencies.node", for: "tools.node"),
              has(PreparationExecution.nodeLockfiles, in: parent(node.target), plan) else { return [] }
        var found = [Alignment(node, target: node.target)]
        if plan.steps.contains(where: { $0.id == "dependencies.gems" }) {
            guard let gems = waiting("dependencies.gems", for: "tools.ruby"),
                  plan.files.keys.contains(where: { $0.hasSuffix("/Gemfile.lock") }) else { return found }
            if let ruby = installs.first(where: { $0.id == "tools.ruby" })?.installation?.destination.path ?? inactiveRuby(plan) {
                // Bundler will install into this project or that Ruby. Another place is asked about.
                let workspace = parent(node.target)
                found.append(Alignment(gems, target: nil, roots: [plan.project.path] + (workspace == plan.project.path ? [] : [workspace]) + [ruby]))
            } else if gems.target.hasPrefix("/") {
                found.append(Alignment(gems, target: gems.target))
            } else {
                // Its place would be new, which stops the whole later plan. So none is promised.
                return []
            }
        }
        if let pods = waiting("dependencies.pods", for: "tools.ruby"), has(["Podfile.lock"], in: parent(pods.target), plan) {
            found.append(Alignment(pods, target: pods.target))
        }
        return found
    }

    /// The folder of a declared Ruby that is installed but not active yet. What Bundler says before that is about another Ruby.
    private static func inactiveRuby(_ plan: PreparationPlan) -> String? {
        plan.platforms.flatMap(\.checks).first {
            $0.id == "tools.ruby" && $0.kind == "reuse" && $0.observed?.hasPrefix(ToolPreparation.inactiveInstallation) == true
        }.map { URL(fileURLWithPath: $0.target).deletingLastPathComponent().deletingLastPathComponent().path }
    }

    private static func has(_ names: Set<String>, in folder: String, _ plan: PreparationPlan) -> Bool {
        guard let folder = resolved(folder) else { return false }
        return plan.files.keys.contains { key in
            let file = URL(fileURLWithPath: key)
            return names.contains(file.lastPathComponent) && resolved(file.deletingLastPathComponent().path) == folder
        }
    }

    /// The real location of a path whose last parts may not exist yet. nil when a link in it leads nowhere known.
    static func resolved(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var existing = URL(fileURLWithPath: path).standardizedFileURL, missing: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: existing.path)) == nil else { return nil }
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return missing.reduce(existing.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.path
    }
}

extension ApprovalScope.Alignment {
    /// A dependency step that is listed already but waits for a tool.
    init(_ step: PreparationStep, target: String?, roots: [String] = []) {
        self.init(id: step.id, command: step.command ?? "", target: target, roots: roots, environment: step.environment, lockfile: nil)
    }

    func covers(_ step: PreparationStep) -> Bool {
        guard step.id == id, step.command == command else { return false }
        if let lockfile, ApprovalScope.resolved(step.source.origin) != ApprovalScope.resolved(lockfile) { return false }
        if let target { return step.target == target && step.environment == environment }
        // Bundler's folder is known only now: frozen, and nothing outside the approved places.
        guard step.environment["BUNDLE_FROZEN"] == "true",
              Set(step.environment.keys).isSubset(of: ["BUNDLE_FROZEN", "BUNDLE_PATH", "BUNDLE_PATH__SYSTEM"]) else { return false }
        return isInside(step.target) && step.environment["BUNDLE_PATH"].map(isInside) != false
    }

    private func isInside(_ path: String) -> Bool {
        guard let path = ApprovalScope.resolved(path) else { return false }
        return roots.contains { root in ApprovalScope.resolved(root).map { path == $0 || path.hasPrefix($0 + "/") } == true }
    }
}

extension PreparationPlan {
    /// The dependency steps an approval runs: none once the same approval finished all of them, otherwise all in their order.
    func alignments(after settled: SettledAlignments) -> [PreparationStep] {
        let alignments = steps.filter { $0.kind == "align" }
        return alignments.allSatisfy { settled.contains($0, in: self) } ? [] : alignments
    }

    /// What an approval of this plan would change.
    func changes(after settled: SettledAlignments) -> [PreparationStep] {
        steps.filter { $0.kind == "install" } + alignments(after: settled)
    }
}

extension PreparationStep {
    /// The same command, in the same place, with the same values.
    func isSameAlignment(as step: PreparationStep) -> Bool {
        kind == "align" && step.kind == "align" && id == step.id && command != nil && command == step.command
            && target == step.target && environment == step.environment && source.origin == step.source.origin
    }
}

public extension GUIText {
    /// A later change that the approval covers, in words, with the exact values it is compared by.
    static func followUp(_ change: ApprovalScope.FollowUp) -> (title: String, detail: String?, facts: [(name: String, value: String)]) {
        switch change {
        case .simulator(let pin):
            return ("iOS \(pin.version) 시뮬레이터 만들기", "iPhone 한 대입니다. 모델은 런타임을 설치한 뒤 정합니다.", [])
        case .emulator(let image):
            return ("Android 에뮬레이터 기기 만들기", "Pixel 7 한 대입니다. mobile.yml에 다른 이름이 있으면 다시 승인받습니다.",
                    [(name: "이름", value: AndroidEmulatorPreparation.deviceName), (name: "이미지", value: image.package),
                     (name: "폴더", value: "ANDROID_AVD_HOME, 없으면 ~/.android/avd")])
        case .alignment(let alignment):
            let places = alignment.target.map { [$0] } ?? alignment.roots
            return (projectItem(alignment.id), alignment.target == nil ? "Bundler가 아래 폴더 가운데 한 곳에 설치합니다." : nil,
                    [(name: "명령", value: alignment.command)] + places.map { (name: "폴더", value: $0) })
        }
    }
}
