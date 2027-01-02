import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("one approval installs only the approved plan")
struct EnvironmentInstallPlanTests {
    private func step(_ id: String, _ kind: String, installation: InstallationMetadata? = nil) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: "/target/\(id)", observed: nil, required: nil,
                        source: CheckSource(tier: 1, origin: "test"), command: kind == "align" ? "npm ci" : nil,
                        remediation: Remediation(summary: "do \(id)"), installation: installation)
    }

    @Test("installs and alignments are the approval scope; human steps are listed apart, with repository trust when scripts run")
    func grouping() throws {
        let metadata = InstallationMetadata(package: "tools.node", revision: "22.23.2", destination: URL(fileURLWithPath: "/store/node/22.23.2"),
                                            resourceRoot: URL(fileURLWithPath: "/store"), requiredFile: "bin/node")
        let steps = [step("tools.node", "install", installation: metadata), step("dependencies.node", "align"),
                     step("xcode", "license"), step("host.workspace-access", "permission"),
                     step("project.execution-environment", "trust"), step("tools.java", "provider"), step("dependencies.gems", "migration")]
        let plan = EnvironmentInstallPlan(PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:]))
        #expect(plan.approvalScope == ["tools.node", "dependencies.node"])
        #expect(plan.installs.map(\.destinations) == [["/store/node/22.23.2"]])
        #expect(plan.installs.map(\.version) == ["22.23.2"])
        #expect(plan.installs.map(GUIText.plannedVersion) == ["22.23.2"])
        #expect(GUIText.plannedVersion(.init(id: "android.sdk.package.platforms;android-36", package: "platforms;android-36", version: "2",
                                             destinations: [], note: nil)) == "리비전 2")
        let flutter = EnvironmentInstallPlan.Install(id: "flutter.sdk", package: "flutter;3.41.9;stable;arm64", version: "00b0c91f06", destinations: [], note: nil)
        #expect(GUIText.plannedPackage(flutter.package).name == "Flutter" && GUIText.plannedVersion(flutter) == "3.41.9")
        #expect(plan.humanSteps.map(\.kind) == [.license, .adminRights, .executionTrust, .manual, .manual])
        // The person sees where to act, e.g. the folder that needs write access.
        #expect(plan.humanSteps.first { $0.kind == .adminRights }?.target == "/target/host.workspace-access")
        #expect(Set(plan.humanSteps.map(\.id)).isDisjoint(with: plan.approvalScope))
        // Every kind the person must handle has its own guidance.
        #expect(Set(EnvironmentInstallPlan.HumanKind.allCases.map { GUIText.humanStep($0).title }).count == EnvironmentInstallPlan.HumanKind.allCases.count)

        // Both kinds are named and counted; nothing a person does is part of it.
        #expect(GUIText.approvalScope(plan) == "승인하면 도구 1개 설치 · 의존성 정렬 1단계만 합니다.")
        #expect(GUIText.approvalScope(plan, thenRuns: true) == "승인하면 도구 1개 설치 · 의존성 정렬 1단계만 하고 앱을 실행합니다.")
        // Something is left for the person, so this approval cannot lead to the run.
        #expect(plan.isApprovable && !plan.leadsToRun)
        #expect(GUIText.projectText("Install it with care.") == "Install it with care.")

        let manualOnly = EnvironmentInstallPlan(PreparationPlan(id: "m", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory),
            app: ".", projectKind: "react-native", platforms: [], steps: [step("xcode", "license")], files: [:], installed: [:]))
        #expect(!manualOnly.isApprovable)
    }

    @Test("a size is never understated, and an unknown one is said", arguments: [
        (1, "최대 1MB"), (41_200_001, "최대 42MB"), (999_000_001, "최대 1.0GB"), (8_310_000_000, "최대 8.4GB"), (0, nil), (nil, "크기 확인 불가"),
    ] as [(Int64?, String?)])
    func size(_ bytes: Int64?, _ expected: String?) {
        #expect(GUIText.plannedSize(.init(id: "i", package: "p", version: "1", destinations: [], note: nil, download: bytes)) == expected)
    }

    @Test("a manual step is listed only for what the approval does not do, and one that waits for another is no task yet")
    func listedOnce() throws {
        func item(_ id: String, _ kind: String, target: String, origin: String = "test", observed: String? = nil, required: String? = nil, _ summary: String) -> PreparationStep {
            PreparationStep(id: id, platform: nil, kind: kind, target: target, observed: observed, required: required,
                            source: CheckSource(origin: origin), command: nil, remediation: Remediation(summary: summary))
        }
        func plan(_ steps: [PreparationStep]) throws -> PreparationPlan {
            PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".",
                            projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:])
        }
        let sdk = item("android.android.sdk", "provider", target: "host", observed: "missing SDK Platform android-36, Build Tools 36.0.0",
                       required: "all SDK packages required by :app", "Review")
        let platform = item("android.sdk.package.platforms;android-36", "install", target: "/sdk/platforms/android-36", "Install")
        func tools(_ kind: String) -> PreparationStep { item("android.sdk.package.build-tools;36.0.0", kind, target: "/sdk/build-tools/36.0.0", "Accept") }
        let waiting = ["android.android.avd", "android.android.emulator.acceleration"].map {
            item($0, "provider", target: "host", "depends on `android.sdk`, which did not pass")
        }
        // The approval installs every package, so nothing is left to do by hand.
        let installed = try plan([sdk, platform, tools("install")] + waiting)
        #expect(EnvironmentInstallPlan(installed).humanSteps.map(\.id) == waiting.map(\.id))
        #expect(EnvironmentInstallPlan(installed).manualCount == 0)
        #expect(GUIText.waitingLines(EnvironmentInstallPlan(installed).humanSteps.map { ($0.id, $0.waitsFor) })
            == ["Android SDK 뒤에 확인: Android 가상 기기(AVD), 에뮬레이터 가속"])
        // A license stays with its own step only; a package without a step keeps the whole item.
        #expect(EnvironmentInstallPlan(try plan([sdk, platform, tools("license")])).humanSteps.map(\.id) == ["android.sdk.package.build-tools;36.0.0"])
        #expect(EnvironmentInstallPlan(try plan([sdk, platform])).humanSteps.map(\.id) == ["android.android.sdk"])

        // Other packages, however many, do not stand for the missing ones.
        let others = ["emulator", "system-images;android-35;google_apis;arm64-v8a"].map {
            item("android.sdk.package.\($0)", "install", target: "/sdk/\($0)", "Install")
        }
        #expect(EnvironmentInstallPlan(try plan([sdk] + others)).humanSteps.map(\.id) == ["android.android.sdk"])

        // Xcode's first setup is one task: the check has it with its command.
        let xcode = item("ios.xcode", "license", target: "Selected Xcode and CoreSimulator", origin: "iOS preparation", "Open Xcode")
        let ready = item("ios.xcode.ready", "license", target: "host", "Open Xcode")
        #expect(EnvironmentInstallPlan(try plan([ready, xcode])).humanSteps.map(\.id) == ["ios.xcode.ready"])
        #expect(EnvironmentInstallPlan(try plan([xcode])).humanSteps.map(\.id) == ["ios.xcode"])
        #expect(item("e", "provider", target: "Android Emulator", origin: "Android Emulator preparation", "x").place == nil)

        // A tool is one task: the check of each platform only repeats the tool's own step, by hand or by the approval.
        let jdk = item("android.tools.java", "provider", target: "gradle", "Pick a JDK"), reinspect = item("android.tools.reinspect", "provider", target: ".", "Again")
        func java(_ kind: String) -> PreparationStep { item("tools.java", kind, target: "java", "Pick a JDK") }
        #expect(EnvironmentInstallPlan(try plan([jdk, reinspect, java("provider")])).humanSteps.map(\.id) == ["android.tools.reinspect", "tools.java"])
        #expect(EnvironmentInstallPlan(try plan([jdk, java("install")])).humanSteps.isEmpty)
        #expect(EnvironmentInstallPlan(try plan([jdk])).humanSteps.map(\.id) == ["android.tools.java"])

        // The iOS version is read once Flutter's own files are there, so only those are a task (#556).
        let version = item("ios.simulator.runtime", "provider", target: "ios", "The iOS deployment target must be measured from the selected Flutter app scheme.")
        let generated = item("ios.flutter.generated", "provider", target: "/app/ios", "Run this")
        #expect(EnvironmentInstallPlan(try plan([generated, version])).humanSteps.map(\.id) == ["ios.flutter.generated"])
        #expect(EnvironmentInstallPlan(try plan([version])).humanSteps.map(\.id) == ["ios.simulator.runtime"])

        // The missing SDK location is one task; a preparation that lacks something else stays.
        let location = item("android.android.sdk", "provider", target: "local.properties", observed: "no SDK root", required: "one unambiguous Android SDK root", "Set sdk.dir")
        let root = item("android.sdk.root", "provider", target: "Android SDK", origin: "Android SDK preparation", "no SDK root; no Gradle model")
        #expect(EnvironmentInstallPlan(try plan([location, root])).humanSteps.map(\.id) == ["android.android.sdk"])
        #expect(EnvironmentInstallPlan(try plan([sdk, root])).humanSteps.count == 2)

        // Two checks with the same reason and nothing else share a row; a requirement keeps its own.
        let checks = ["ios.simulator.runtime", "ios.xcode.version"].map { item($0, "provider", target: "test", "no row") }
        let other = item("ios.other", "provider", target: "test", required: "27", "no row")
        #expect(GUIText.rows(EnvironmentInstallPlan(try plan(checks + [other])).humanSteps, onlyReason: \.onlyReason).map { $0.map(\.id) }
            == [checks.map(\.id), ["ios.other"]])

        // The result card follows the same list, and what remains does not repeat it.
        var operation = PreparationOperation(id: "op")
        operation.state = "partial"
        operation.manual = [sdk, tools("license"), ready, xcode] + waiting
        operation.remaining = operation.manual.map(\.id) + ["dependencies.node"]
        let summary = try #require(FailureSummary(preparation: PreparationResult(plan: try plan([platform] + operation.manual), selection: nil, operation: operation, exitCode: 1)))
        #expect(summary.manualSteps.map(\.id) == ["android.sdk.package.build-tools;36.0.0", "ios.xcode.ready"])
        #expect(summary.waitingSteps.map(\.id) == waiting.map(\.id))
        #expect(summary.remaining == ["dependencies.node"])
        #expect(summary.headline == "환경 준비: 직접 할 일 2개")

        // The check that the approval repeats itself is no task after a failure either, unless no tool was to be installed.
        operation.state = "failed"
        operation.manual = [reinspect]
        operation.remaining = [reinspect.id, "tools.java"]
        for (kind, left) in [("install", []), ("provider", [reinspect.id])] as [(String, [String])] {
            let failed = try #require(FailureSummary(preparation: PreparationResult(plan: try plan([java(kind), reinspect]), selection: nil, operation: operation, exitCode: 1)))
            #expect(failed.manualSteps.map(\.id) == left)
            #expect(failed.remaining == ["tools.java"])
        }
    }

    @Test("the same project plans the same plan-id and steps, without downloading anything")
    func samePlan() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let first = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let second = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let plan = try #require(first.plan)
        #expect(plan.id == second.plan?.id)
        #expect(EnvironmentInstallPlan(plan) == EnvironmentInstallPlan(try #require(second.plan)))
        #expect(EnvironmentInstallPlan(plan).approvalScope.contains("tools.node"))
        // What the approval says about each install is known in Korean, so a reworded Core sentence shows here.
        let notes = EnvironmentInstallPlan(plan).installs.compactMap(\.note)
        #expect(!notes.isEmpty && notes.allSatisfy { GUIText.projectText($0) != $0 })
        #expect(fixture.runner.downloads == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("store/installs").path))
    }

    @Test("approving a plan-id installs only that plan's steps and leaves everything else as it was")
    func approvedScope() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let planned = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let plan = EnvironmentInstallPlan(try #require(planned.plan))
        let result = await PreparationExecution.run(input: input, approvedPlanID: plan.planID, runner: runner,
            leases: ResourceLeases(directory: fixture.repo.url(".mobile/leases")))
        #expect(!result.operation.completed.isEmpty)
        #expect(Set(result.operation.completed).isSubset(of: plan.approvalScope))
        // One download per approved install, and only the approved versions appear in the store.
        #expect(fixture.runner.downloads == plan.installs.count)
        let installed = try FileManager.default.contentsOfDirectory(atPath: fixture.repo.url("store/installs").path)
        #expect(installed == ["node"])
        #expect(try String(contentsOf: fixture.repo.url(".nvmrc"), encoding: .utf8) == "22.23.2\n")
        #expect(try String(contentsOf: fixture.repo.url("global-selection"), encoding: .utf8) == "old")
        #expect(try String(contentsOf: fixture.repo.url("store/existing/keep"), encoding: .utf8) == "original")
    }

    @Test("a plan that changed after approval needs a new approval and installs nothing")
    func changedPlan() async throws {
        let (fixture, input, runner) = try await nodeProject()
        let approved = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        try fixture.repo.write("package.json", #"{"dependencies":{"react-native":"0.83.11"}}"#)
        let stale = await PreparationExecution.run(input: input, approvedPlanID: approved.id, runner: runner,
            leases: ResourceLeases(directory: fixture.repo.url(".mobile/leases")))
        #expect(stale.operation.state == "needs-approval")
        #expect(stale.operation.completed.isEmpty)
        #expect(fixture.runner.downloads == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("store/installs").path))
        let replanned = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        #expect(replanned.id != approved.id)
    }

    /// A React Native project whose pinned Node is absent and whose tool manager must be bootstrapped.
    private func nodeProject() async throws -> (fixture: (repo: FixtureRepo, runner: ToolPreparationFixtureRunner),
                                                input: ProjectInspectionInput, runner: MissingProjectToolchainRunner) {
        let fixture = try await ToolPreparationTests().fixture(manager: false)
        try fixture.repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try fixture.repo.write(".nvmrc", "22.23.2\n")
        try fixture.repo.directory("ios")
        let input = ProjectInspectionInput(directory: fixture.repo.root, environment: ["MISE_DATA_DIR": fixture.repo.url("store").path])
        return (fixture, input, MissingProjectToolchainRunner(base: fixture.runner))
    }
}
