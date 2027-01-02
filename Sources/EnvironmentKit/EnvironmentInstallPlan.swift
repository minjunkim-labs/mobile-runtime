import Core
import Foundation

/// One change plan read as "what one approval installs" and "what a person must do". The GUI shows it; the
/// CLI prints the same `PreparationPlan`. Execution stays in `PreparationExecution`, which runs only the plan's
/// `install` and `align` steps after the exact plan-id is approved; `approvalScope` names exactly those steps. In the window
/// the approval also covers `followUps`, which a later plan makes exact (`ApprovalScope`).
public struct EnvironmentInstallPlan: Equatable, Sendable {
    public struct Install: Equatable, Sendable {
        public let id: String
        public let package: String
        public let version: String
        /// Every place the install writes (an AVD also writes its pointer file); existing versions beside it are kept.
        public let destinations: [String]
        public let note: String?
        /// The bytes it downloads at most. 0 for a new device, nil when unknown.
        public var download: Int64?
        /// Where it comes from and how it is checked, for who wants to see it.
        public var source: String?
        public var checksum: String?
        /// The name of the device that it makes. The project may choose which one.
        public var device: String?
    }

    /// Runs the project's code. The window makes a plan only for a folder whose code is allowed (`RepositoryPermissionStore`).
    public struct Alignment: Equatable, Sendable {
        public let id: String
        public let target: String
        public let command: String?
    }

    /// Steps Runstir never does for the user. Each is finished by hand and followed by 다시 확인.
    public enum HumanKind: String, Equatable, Sendable, CaseIterable {
        case license, adminRights, executionTrust, manual
    }

    public struct HumanStep: Equatable, Sendable {
        public let id: String
        public let kind: HumanKind
        public let summary: String?
        /// Where the person acts (e.g. the folder that needs write access) and what it must reach.
        public let target: String?
        public let required: String?
        public let command: String?
        /// The check this one waits for. Nothing can be done for it until that one passes.
        public var waitsFor: String? { PreparationStep.waitsFor(summary) }
        /// The reason, when the step says nothing else.
        public var onlyReason: String? { required == nil && target == nil && command == nil ? summary : nil }
    }

    public let planID: String
    public let installs: [Install]
    public let alignments: [Alignment]
    /// Installs that a later plan of this approval is expected to list (`ApprovalForecast`).
    public let expected: [Install]
    public let followUps: [ApprovalScope.FollowUp]
    public let humanSteps: [HumanStep]

    /// Step ids an approval of `planID` may change. Nothing else is installed or aligned.
    public var approvalScope: Set<String> { Set(installs.map(\.id) + alignments.map(\.id)) }
    /// The approval runs this command and the plan shows it.
    public func aligns(with command: String) -> Bool { alignments.contains { $0.command == command } }
    public var isApprovable: Bool { !approvalScope.isEmpty }
    /// Steps done by hand. A step that waits has nothing to do yet.
    public var manualCount: Int { humanSteps.filter { $0.waitsFor == nil }.count }
    /// Nothing is left for the person after the approval, so it can go on to the run.
    public var leadsToRun: Bool { isApprovable && manualCount == 0 }

    /// `shown`: checks that stand on screen with their cause, so a manual step for one of them is not listed again.
    /// `prebuildOffered`: the window's prebuild makes the native folders, so they are no step for the person.
    /// `environment`: the one the window prepares with.
    /// `forecast`: counts only when it was made for this plan.
    public init(_ plan: PreparationPlan, forecast: ApprovalForecast? = nil, shown: [CheckResult] = [], prebuildOffered: Bool = false,
                environment: [String: String] = ProcessInfo.processInfo.environment) {
        planID = plan.id
        // The same filters `PreparationExecution` runs after approval, so the scope shown is the scope executed.
        installs = plan.steps.filter { $0.kind == "install" }.map(Install.init)
        let forecast = forecast?.isFor(plan) == true ? forecast : nil
        expected = forecast?.installs ?? []
        alignments = plan.steps.filter { $0.kind == "align" }.map { Alignment(id: $0.id, target: $0.target, command: $0.command) }
        let followUps = ApprovalScope.followUps(of: plan, environment: environment, forecast: forecast)
        self.followUps = followUps
        let waiting = Set(followUps.alignments.map(\.id))
        let bringsRuntime = expected.contains { $0.id == "ios.runtime.install" }
        humanSteps = plan.listedSteps.filter { step in
            !["install", "align"].contains(step.kind) && !waiting.contains(step.id) && !(bringsRuntime && step.id == "ios.simulator.runtime") && !shown.contains { $0.isNamed(by: step.id) }
                && !(prebuildOffered && Self.nativeFolders.contains(step.id))
        }.map { step in
            HumanStep(id: step.id, kind: Self.humanKind(step.kind), summary: step.remediation?.summary ?? step.observed,
                      target: step.place, required: step.required, command: step.remediation?.command ?? step.command)
        }
    }

    /// The steps `PreparationExecution` plans for a platform folder that is missing.
    static let nativeFolders: Set<String> = ["ios.host", "android.host"]

    private static func humanKind(_ kind: String) -> HumanKind {
        switch kind {
        case "license": .license
        case "permission": .adminRights
        case "trust": .executionTrust
        default: .manual
        }
    }
}

extension EnvironmentInstallPlan.Install {
    init(_ step: PreparationStep) {
        let installation = step.installation
        id = step.id; package = installation?.package ?? step.id; version = installation?.revision ?? step.required ?? ""
        destinations = installation?.mutationTargets.map(\.path) ?? [step.target]; note = step.remediation?.summary
        download = installation?.downloadSize
        source = installation?.artifact?.url.absoluteString ?? installation?.repositoryURL?.absoluteString
        checksum = installation?.artifact.map { "\($0.checksumAlgorithm) \($0.checksum)" }
        device = switch installation?.managed {
        case .iosSimulator(let request)?: request.name
        case .androidAVD(let request)?: request.name
        default: nil
        }
    }
}

extension PreparationPlan {
    /// A step that only asks to check again after this plan's own tools. The window's approval does that itself.
    func isRecheckedByApproval(_ step: PreparationStep) -> Bool {
        let installs = steps.filter { $0.kind == "install" }.map(\.id)
        return step.id.hasSuffix(".tools.reinspect") && installs.contains { $0.hasPrefix("tools.") }
            || step.id == "flutter.workspace" && installs.contains("flutter.sdk")
    }

    /// The check of the runtime that this plan installs, and the device that can be named only once it is there.
    private func waitsForRuntime(_ step: PreparationStep) -> Bool {
        guard steps.contains(where: { $0.id == "ios.runtime.install" && $0.kind == "install" }) else { return false }
        return step.id == "ios.simulator.runtime"
            || step.id == "ios.resources" && step.observed?.hasPrefix("The runtime's supported device types are unknown") == true
    }

    /// The iOS version is read with Flutter's SDK and generated files, which have steps of their own.
    private func waitsForFlutter(_ step: PreparationStep) -> Bool {
        step.id == "ios.simulator.runtime" && step.remediation?.summary.hasPrefix("The iOS deployment target must be measured") == true
            && steps.contains { ["flutter.sdk", "ios.flutter.generated"].contains($0.id) }
    }

    /// The steps without those that another step already stands for: the SDK check once every package it misses has a step
    /// of its own (installed by the approval, or left to the person with its reason), the check of a tool that has a step
    /// of its own (`android.tools.java` beside `tools.java`), the SDK preparation while the check asks for the SDK's
    /// location, what only waits for the runtime that the plan installs or for Flutter's own files, the check that the approval repeats itself, and a preparation that only repeats what a check tells the
    /// person to do.
    var listedSteps: [PreparationStep] {
        let packages = Set(steps.filter { $0.target.hasPrefix("/") }.compactMap(\.sdkPackage))
        return steps.filter { step in
            if step.id == "android.android.sdk", step.required?.hasPrefix("all SDK packages required by ") == true {
                return !step.missingSDKPackages.allSatisfy { name in name.map { packages.contains($0) } == true }
            }
            // The SDK check repeats the licenses of installed packages. What else it misses is listed once those are settled.
            if step.id == "android.android.sdk", step.required == "accepted licenses for the selected SDK packages",
               steps.contains(where: { AndroidLicenseConsent.isWaiting($0) && $0.installation == nil }) { return false }
            if step.id == "android.sdk.root", steps.contains(where: { $0.id == "android.android.sdk" && $0.required == "one unambiguous Android SDK root" }) { return false }
            if step.id.contains(".tools."), steps.contains(where: { $0.id.hasPrefix("tools.") && step.id.hasSuffix("." + $0.id) }) { return false }
            if isRecheckedByApproval(step) || waitsForRuntime(step) || waitsForFlutter(step) { return false }
            return step.source.origin != "iOS preparation"
                || !steps.contains { $0.id != step.id && $0.remediation?.summary == step.remediation?.summary }
        }
    }
}

extension PreparationStep {
    /// Where the person acts. A step made from a check only repeats what the check read (`host`, a build file), which the
    /// technical details carry, and a preparation may only repeat its own name (`Android Emulator`).
    var place: String? {
        (target == source.origin && !target.hasPrefix("/")) || source.origin == "\(target) preparation" ? nil : target
    }

    /// The SDK package this step prepares, e.g. `platforms;android-36`.
    var sdkPackage: String? {
        guard id.hasPrefix("android.sdk.") else { return nil }
        let name = id.dropFirst("android.sdk.".count)
        return String(name.hasPrefix("package.") ? name.dropFirst("package.".count) : name)
    }

    /// The packages the SDK check names as missing. nil for a name this list does not know, so its step stays.
    var missingSDKPackages: [String?] {
        guard let observed, observed.hasPrefix("missing ") else { return [nil] }
        return observed.dropFirst("missing ".count).components(separatedBy: ", ").map { label -> String? in
            switch label {
            case "Platform-Tools/adb": return "platform-tools"
            case "Android Emulator": return "emulator"
            default:
                return [("SDK Platform ", "platforms;"), ("Build Tools ", "build-tools;"), ("NDK ", "ndk;"), ("CMake ", "cmake;")]
                    .first { label.hasPrefix($0.0) }.map { $0.1 + label.dropFirst($0.0.count) }
            }
        }
    }

    /// The id in the sentence `DoctorEngine` gives a check whose dependency did not pass.
    static func waitsFor(_ summary: String?) -> String? {
        guard let summary, summary.hasPrefix("depends on `"), summary.hasSuffix("`, which did not pass") else { return nil }
        return String(summary.dropFirst("depends on `".count).dropLast("`, which did not pass".count))
    }
}

public extension GUIText {
    /// A planned package in words. The raw id stays in the technical details; an unknown one keeps it here too.
    static func plannedPackage(_ id: String) -> (name: String, purpose: String?) {
        switch id {
        case "tools.mise": ("mise", "도구 버전 관리")
        case "tools.node": ("Node.js", "JavaScript 실행")
        case "tools.ruby": ("Ruby", "CocoaPods 실행")
        case "tools.java": ("JDK", "Android 빌드")
        case "ios.runtime": ("iOS 시뮬레이터 런타임", nil)
        case "ios.simulator": ("iOS 시뮬레이터 기기", nil)
        case "android.avd": ("Android 에뮬레이터 기기", nil)
        case _ where id.hasPrefix("flutter;"): ("Flutter", nil)
        default: (id, nil)
        }
    }

    /// An SDK package has a revision of its own beside the version in its name (`platforms;android-36`, revision 2).
    static func plannedVersion(_ install: EnvironmentInstallPlan.Install) -> String {
        install.id.hasPrefix("android.sdk.package.") ? "리비전 \(install.version)" : plannedVersion(package: install.package, revision: install.version)
    }

    /// Flutter's revision is a commit; its version stands in the package, `flutter;3.41.9;stable;arm64`.
    static func plannedVersion(package: String, revision: String) -> String {
        let parts = package.components(separatedBy: ";")
        return parts.count > 1 && parts[0] == "flutter" ? parts[1] : revision
    }

    /// The most that is downloaded, rounded up so it is never understated.
    static func downloadSize(_ bytes: Int64) -> String {
        let megabytes = (bytes + 999_999) / 1_000_000
        guard megabytes >= 1000 else { return "\(megabytes)MB" }
        let tenths = (megabytes + 99) / 100
        return "\(tenths / 10).\(tenths % 10)GB"
    }

    /// The size beside a planned install. A new device downloads nothing, so it has none.
    static func plannedSize(_ install: EnvironmentInstallPlan.Install) -> String? {
        guard let download = install.download else { return "크기 확인 불가" }
        return download > 0 ? "최대 \(downloadSize(download))" : nil
    }

    /// What one approval downloads in all. nil when it downloads nothing.
    static func plannedTotal(_ installs: [EnvironmentInstallPlan.Install]) -> String? {
        let known = installs.compactMap(\.download).reduce(0, +), unknown = installs.filter { $0.download == nil }.count
        let parts = [known > 0 ? "최대 \(downloadSize(known))" : nil, unknown > 0 ? "크기를 확인하지 못한 것 \(unknown)개" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : "내려받는 크기: " + parts.joined(separator: ", ")
    }

    /// What the person does for each kind of human step. Runstir never accepts, grants or trusts on their behalf.
    static func humanStep(_ kind: EnvironmentInstallPlan.HumanKind) -> (title: String, guidance: String) {
        switch kind {
        case .license: ("라이선스 동의", "직접 읽고 동의하세요.")
        case .adminRights: ("관리자 권한·쓰기 권한", "아래 위치의 권한을 직접 확인하세요.")
        case .executionTrust: ("프로젝트 실행 환경 신뢰", "설정을 확인하고 직접 신뢰하세요.")
        case .manual: ("직접 준비", "Runstir가 설치하지 않습니다.")
        }
    }

    /// Steps that give the same reason and nothing else share one row.
    static func rows<Step>(_ steps: [Step], onlyReason: (Step) -> String?) -> [[Step]] {
        steps.reduce(into: [[Step]]()) { rows, step in
            if let reason = onlyReason(step), let row = rows.firstIndex(where: { onlyReason($0[0]) == reason }) {
                rows[row].append(step)
            } else {
                rows.append([step])
            }
        }
    }

    /// One line for each check that others wait for, in the order they are listed.
    static func waitingLines(_ steps: [(id: String, waitsFor: String?)]) -> [String] {
        var order: [String] = []
        for case let blocker? in steps.map(\.waitsFor) where !order.contains(blocker) { order.append(blocker) }
        return order.map { blocker in "\(projectItem(blocker)) 뒤에 확인: " + projectItems(steps.filter { $0.waitsFor == blocker }.map(\.id)) }
    }

    /// Exactly what one approval does. The plan-id stands in the technical details.
    /// `thenRuns`: the same approval goes on to the run.
    static func approvalScope(_ plan: EnvironmentInstallPlan, thenRuns: Bool = false) -> String {
        var parts: [String] = []
        if !plan.installs.isEmpty { parts.append("도구 \(plan.installs.count)개 설치") }
        if !plan.alignments.isEmpty { parts.append("의존성 정렬 \(plan.alignments.count)단계") }
        if !plan.expected.isEmpty { parts.append("이어서 설치 \(plan.expected.count)개") }
        if !plan.followUps.isEmpty { parts.append("이어서 할 일 \(plan.followUps.count)개") }
        return "승인하면 \(parts.joined(separator: " · "))만 \(thenRuns ? "하고 앱을 실행합니다" : "합니다")."
    }

    static let approvalLimits = "목록 밖 파일이 바뀌면 멈춥니다. 여기 없는 변경이 필요하면 다시 승인받습니다."
}
