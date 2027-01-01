import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("approved environment preparation")
struct PreparationExecutionTests {
    @Test("native Android preparation does not plan JavaScript dependency alignment")
    func nativeAndroidPreparationScope() async throws {
        let repo = try FixtureRepo()
        try repo.write("settings.gradle.kts", "include(\":app\")")
        try repo.write("build.gradle.kts", "plugins {}")
        try repo.write("app/build.gradle.kts", "plugins { id(\"com.android.application\") }")
        try repo.write("gradlew", "fixture")
        let result = await PreparationExecution.run(
            input: ProjectInspectionInput(directory: repo.root, environment: [:]),
            planOnly: true, runner: FakeProcessRunner())
        #expect(result.plan != nil)
        #expect(result.plan?.steps.contains { $0.id == "dependencies.node" } == false)
        #expect(result.plan?.platforms.map(\.platform) == [.android])
    }

    @Test("plan includes both RN platforms without changing dependencies")
    func planOnly() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try repo.write("yarn.lock", "")
        let runner = FakeProcessRunner()
        let result = await PreparationExecution.run(input: ProjectInspectionInput(directory: repo.root, environment: [:], platform: .ios), planOnly: true, runner: runner)
        #expect(result.exitCode == 0)
        #expect(result.operation.state == "needs-approval")
        #expect(result.plan?.platforms.map(\.platform) == [.ios, .android])
        #expect(!runner.log.all.contains { $0.arguments.contains("install") })
        #expect(!FileManager.default.fileExists(atPath: repo.url("node_modules").path))
    }

    @Test("the window plans only the platform it will run; the other one is neither listed nor reported ready", arguments: [ProjectPlatform.ios, .android])
    func onePlatform(_ only: ProjectPlatform) async throws {
        let repo = try project(), runner = try tools(repo)
        try repo.write("ios/Podfile", "platform :ios, '17.0'")
        try repo.write("ios/Podfile.lock", "PODS:")
        try repo.write("android/build.gradle", "")
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let both = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        #expect(both.platforms.map(\.platform) == [.ios, .android])
        let plan = try #require(await PreparationExecution.run(input: input, planOnly: true, only: only, runner: runner).plan)
        #expect(plan.platforms.map(\.platform) == [only])
        #expect(plan.id != both.id)
        #expect(plan.steps.allSatisfy { $0.platform == nil || $0.platform == only })
        #expect(plan.steps.contains { $0.id == "dependencies.node" })
        #expect(plan.steps.contains { $0.id == "dependencies.pods" } == (only == .ios))
        #expect(plan.platforms[0].checks.contains { $0.id == "\(only.rawValue).tool.pod.path" } == (only == .ios))
        // An approval of one platform is not one of both.
        let scope = ApprovalScope(plan, trustsRepository: true, environment: [:])
        #expect(scope.covers(plan, completed: []) == plan.steps.allSatisfy { $0.kind != "install" })
        #expect(!scope.covers(both, completed: []))
        #expect(!runner.log.all.contains { $0.arguments.contains("install") })
    }

    @Test("the platform is chosen from plans of one platform each, and only where the app has both")
    func platformChoice() async throws {
        let repo = try project(), runner = try tools(repo), records = try FixtureRepo()
        let store = LastRunStore(directory: records.root, leases: ResourceLeases(directory: records.url("leases")))
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        #expect(try await PlatformSelection.run(input: input, lastRuns: store, runner: runner) == nil)
        try repo.write("android/build.gradle", "")
        #expect(try await PlatformSelection.run(input: ProjectInspectionInput(directory: repo.root, environment: [:], platform: .ios), lastRuns: store, runner: runner) == nil)
        for last in [ProjectPlatform.android, .ios] {
            try store.record(last, device: "D", of: repo.root, app: ".")
            let choice = try #require(try await PlatformSelection.run(input: input, lastRuns: store, runner: runner))
            // Only iOS has its tools here, so the last run does not count.
            #expect(choice.platform == .ios && choice.reason == .prepared)
            #expect(choice.preparation?.plan?.platforms.map(\.platform) == choice.platform.map { [$0] })
        }
        #expect(!runner.log.all.contains { $0.arguments.contains("install") || $0.arguments.contains("boot") })
    }

    @Test("the dependency input read for a run equals the plan's until a lockfile changes")
    func dependencyInput() async throws {
        let repo = try project()
        try repo.write("index.js", "source")
        let result = await PreparationExecution.run(
            input: ProjectInspectionInput(directory: repo.root, environment: [:]), planOnly: true, runner: try tools(repo))
        let planned = try #require(result.plan?.dependencyInput), selected = try #require(result.selection?.selected)
        #expect(planned.files.keys.contains { $0.hasSuffix("/yarn.lock") })
        try repo.write("index.js", "changed source")
        #expect(await PreparationExecution.dependencyInput(of: selected) == planned)
        try repo.write("yarn.lock", "changed lock")
        #expect(await PreparationExecution.dependencyInput(of: selected) != planned)
    }

    @Test("RN preparation preserves its declared custom Pod installer")
    func declaredRNPodInstaller() async throws {
        let repo = try project()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"},"scripts":{"pod-install":"cd ios && pod install"}}"#)
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "locked pods")
        var runner = try tools(repo)
        runner.responses["pod --version"] = .ok("1.16.1")
        let result = await PreparationExecution.run(
            input: ProjectInspectionInput(directory: repo.root, environment: [:]), planOnly: true, runner: runner)
        let pods = try #require(result.plan?.steps.first { $0.id == "dependencies.pods" })
        #expect(pods.kind == "align")
        #expect(pods.command == "yarn run pod-install")
        #expect(!runner.log.all.contains { $0.description == "yarn run pod-install" })
    }

    @Test("approval does not grant repository trust and changed declarations invalidate approval")
    func approvalBoundary() async throws {
        let repo = try project()
        let runner = try tools(repo)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let id = try #require(plan.plan?.id)
        let untrusted = await PreparationExecution.run(input: input, approvedPlanID: id, runner: runner)
        #expect(untrusted.operation.state == "waiting-manual")
        let diagnostic = try plan.encoded(toolVersion: "test")
        #expect(untrusted.operation.requiredInput == ["--trust-repository"], Comment(rawValue: diagnostic))
        #expect(untrusted.operation.failedStep == nil)
        #expect(FailureSummary(preparation: untrusted)?.kind == .manual)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        var selectedTool = try tools(repo)
        selectedTool.responses["/usr/bin/which node"] = .ok("/another/bin/node")
        let changedPath = await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: selectedTool)
        #expect(changedPath.operation.state == "needs-approval")
        #expect(!selectedTool.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        var unknownTool = try tools(repo)
        unknownTool.responses["/usr/bin/which node"] = .failed(1, "no known node executable")
        let unknownPlan = await PreparationExecution.run(input: input, planOnly: true, runner: unknownTool)
        #expect(unknownPlan.plan?.steps.first { $0.id == "dependencies.node" }?.kind == "migration")
        let unknownApproved = await PreparationExecution.run(input: input, approvedPlanID: try #require(unknownPlan.plan?.id),
            trustRepository: true, runner: unknownTool)
        #expect(unknownApproved.operation.state == "waiting-manual")
        #expect(!unknownTool.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        try repo.write("yarn.lock", "changed lock")
        let changed = await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner)
        #expect(changed.operation.state == "needs-approval")
        #expect(changed.plan?.id != id)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
    }

    @Test("completed Node alignment is preserved while the other platform waits manually")
    func partialPreparation() async throws {
        let repo = try project()
        let runner = try tools(repo)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let id = try #require(plan.plan?.id)
        let prepared = await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner)
        #expect(prepared.exitCode == 1)
        #expect(prepared.operation.state == "partial")
        #expect(prepared.operation.completed == ["dependencies.node"])
        #expect(prepared.plan?.platforms.first { $0.platform == .ios }?.state == "succeeded")
        #expect(prepared.plan?.platforms.first { $0.platform == .android }?.state == "waiting-manual")
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules").path))
        #expect(try Data(contentsOf: repo.url("yarn.lock")) == Data())
    }

    @Test("approved RN materialization may change provenance but not resolved requirements or tools", arguments: [
        "same", "same-tier1", "same-tier3", "version", "requirement", "executable", "tool-version", "symlink-declaration",
    ])
    func rnOwnMaterialization(_ change: String) async throws {
        let repo = try project()
        try FileManager.default.removeItem(at: repo.url("yarn.lock"))
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.87.1"}}"#)
        try repo.write("package-lock.json", #"{"lockfileVersion":3,"packages":{"node_modules/react-native":{"version":"0.87.1"}}}"#)
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "locked pods\n")
        if change == "same-tier1" { try repo.write(".xcode-version", "27.0\n") }
        if change == "same-tier3" { try repo.write("mobile.yml", "overrides:\n  xcode: '27.0'\n") }
        if change == "symlink-declaration" {
            try repo.write(".mobile/xcode-version-target", "14.0\n")
            try FileManager.default.createSymbolicLink(atPath: repo.url(".xcode-version").path,
                withDestinationPath: ".mobile/xcode-version-target")
        }
        let alternateNode = try repo.write(".mobile/tool-fixtures/alternate-node", "another fixture node")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: alternateNode.path)
        var base = try tools(repo)
        base.responses["/usr/bin/which npm"] = .ok("/test/bin/npm")
        base.responses["npm --version"] = .ok("10.9.8")
        base.responses["npm ci"] = .ok("")
        base.responses["pod --version"] = .ok("1.16.1")
        base.responses["pod install --deployment"] = .ok("")
        base.responses["\(alternateNode.path) --version"] = .ok("v22.14.0")
        let runner = RNMaterializingRunner(base: base, repo: repo, change: change, alternateNode: alternateNode)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let planned = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let approved = try #require(planned.plan)
        let beforeChecks = try #require(approved.platforms.first { $0.platform == .ios }?.checks)
        let before = try #require(beforeChecks.first { $0.id == "ios.xcode.version" })
        let beforeNodePath = try #require(beforeChecks.first { $0.id == "ios.tool.node.path" })
        let beforeNodeVersion = try #require(beforeChecks.first { $0.id == "ios.node.version" })
        let expectedTier = change == "same-tier1" ? 1 : change == "same-tier3" ? 3 : 2
        try #require(before.source.tier == expectedTier)
        if change == "same-tier1" || change == "same-tier3" {
            #expect(before.required == "Xcode 27.0 or newer")
            #expect(before.source.origin.hasPrefix(change == "same-tier1" ? ".xcode-version" : "mobile.yml overrides.xcode"))
            #expect(before.source.origin.contains("says 26.0"))
        }
        #expect(before.source.origin.contains("package-lock.json"))
        if change == "symlink-declaration" {
            #expect(before.source.origin.contains(".xcode-version declares 14.0"))
        }
        try #require(approved.steps.filter { $0.kind == "align" }.map(\.id) == ["dependencies.node", "dependencies.pods"])
        #expect(!FileManager.default.fileExists(atPath: repo.url("node_modules/react-native/package.json").path))
        let lock = try Data(contentsOf: repo.url("package-lock.json"))
        let sourceFiles = try PreparationExecution.sourceFiles(repo.root)

        let prepared = await PreparationExecution.run(input: input, approvedPlanID: approved.id,
            trustRepository: true, runner: runner, leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(runner.base.log.all.filter { $0.description == "npm ci" }.count == 1)
        let installed = try #require(ProjectAnchor.detect(from: repo.root)?.reactNativeVersion)
        #expect(installed.origin == "node_modules/react-native")
        let fresh = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let afterChecks = try #require(fresh.plan?.platforms.first { $0.platform == .ios }?.checks)
        let after = try #require(afterChecks.first { $0.id == "ios.xcode.version" })
        let afterNodePath = try #require(afterChecks.first { $0.id == "ios.tool.node.path" })
        let afterNodeVersion = try #require(afterChecks.first { $0.id == "ios.node.version" })
        #expect(after.source.origin.contains("node_modules/react-native"))
        #expect(after.source.origin != before.source.origin)
        #expect(after.source.tier == before.source.tier)
        #expect(try Data(contentsOf: repo.url("package-lock.json")) == lock)
        if change.hasPrefix("same") {
            #expect(installed.value == "0.87.1")
            #expect(after.required == before.required)
            #expect(after.observed == before.observed)
            #expect(after.kind == before.kind)
            #expect(afterNodePath.target == beforeNodePath.target)
            #expect(afterNodeVersion.observed == beforeNodeVersion.observed)
            #expect(prepared.operation.error == nil, Comment(rawValue: prepared.operation.error ?? ""))
            #expect(prepared.operation.completed == ["dependencies.node", "dependencies.pods"])
            #expect(runner.base.log.all.contains { $0.description == "pod install --deployment" })
        } else {
            #expect(prepared.operation.state == "failed")
            #expect(prepared.operation.completed == ["dependencies.node"])
            #expect(prepared.operation.error?.contains("conditions changed") == true)
            #expect(!runner.base.log.all.contains { $0.description == "pod install --deployment" })
            if change == "version" {
                #expect(installed.value == "0.87.2")
                #expect(after.required == before.required)
            }
            if change == "requirement" {
                #expect(installed.value == "0.80.0")
                #expect(after.required != before.required)
            }
            if change == "executable" {
                #expect(afterNodePath.target == alternateNode.path)
                #expect(afterNodePath.target != beforeNodePath.target)
            }
            if change == "tool-version" {
                #expect(afterNodeVersion.observed != beforeNodeVersion.observed)
            }
            if change == "symlink-declaration" {
                #expect(installed.value == "0.87.1")
                #expect(after.required == before.required)
                #expect(after.observed == before.observed)
                #expect(after.kind == before.kind)
                #expect(after.source.origin.contains(".xcode-version declares 15.0"))
                #expect(try FileManager.default.destinationOfSymbolicLink(atPath: repo.url(".xcode-version").path)
                    == ".mobile/xcode-version-target")
                #expect(try String(contentsOf: repo.url(".mobile/xcode-version-target"), encoding: .utf8) == "15.0\n")
                #expect(try PreparationExecution.sourceFiles(repo.root) == sourceFiles)
                #expect(fresh.plan?.files == approved.files)
            }
        }
    }

    @Test("tool-only approval preserves newly available dependency alignment for a new approval", arguments: [false, true])
    func newlyAvailableAlignment(trustRepository: Bool) async throws {
        let fixture = try await ToolPreparationTests().fixture()
        let repo = fixture.repo
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try repo.write(".nvmrc", "22.23.2\n")
        try repo.write("yarn.lock", "")
        try repo.directory("ios/MyApp.xcodeproj")
        let projectTools = try tools(repo)
        let runner = NewlyAvailableNodeRunner(base: fixture.runner, projectTools: projectTools,
            node: repo.url("store/installs/node/22.23.2/bin/node"))
        let input = ProjectInspectionInput(directory: repo.root,
            environment: ["MISE_DATA_DIR": repo.url("store").path])
        let initial = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let plan = try #require(initial.plan)
        let diagnostic = try initial.encoded(toolVersion: "test")
        try #require(plan.steps.contains { $0.id == "tools.node" && $0.kind == "install" },
            Comment(rawValue: diagnostic))
        #expect(!plan.steps.contains { $0.kind == "align" })

        let result = await PreparationExecution.run(input: input, approvedPlanID: plan.id,
            trustRepository: trustRepository, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(result.operation.completed == ["tools.node"], Comment(rawValue: result.operation.error ?? ""))
        #expect(result.plan?.steps.contains { $0.id == "dependencies.node" && $0.kind == "align" } == true)
        #expect(result.operation.remaining.contains("dependencies.node"))
        #expect(result.plan?.platforms.first { $0.platform == .ios }?.state == "needs-approval")
        #expect(result.operation.state == "partial")
        #expect(result.exitCode == 1)
        #expect(!projectTools.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        #expect(!FileManager.default.fileExists(atPath: repo.url("node_modules").path))

        let stale = await PreparationExecution.run(input: input, approvedPlanID: plan.id,
            trustRepository: true, runner: runner)
        #expect(stale.operation.state == "needs-approval")
        #expect(stale.plan?.id != plan.id)
        let nextID = try #require(stale.plan?.id)
        let aligned = await PreparationExecution.run(input: input, approvedPlanID: nextID,
            trustRepository: true, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(aligned.operation.completed == ["dependencies.node"], Comment(rawValue: aligned.operation.error ?? ""))
        #expect(!aligned.operation.remaining.contains("dependencies.node"))
        #expect(aligned.plan?.platforms.first { $0.platform == .ios }?.state == "succeeded")
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules").path))
    }

    @Test("one approval in the window goes on to the dependencies that waited for its tool, once the repository is allowed", arguments: [false, true])
    func approvedContinuation(trustRepository: Bool) async throws {
        let fixture = try await ToolPreparationTests().fixture()
        let repo = fixture.repo
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try repo.write(".nvmrc", "22.23.2\n")
        try repo.write("yarn.lock", "")
        try repo.directory("ios/MyApp.xcodeproj")
        let projectTools = try tools(repo)
        let runner = NewlyAvailableNodeRunner(base: fixture.runner, projectTools: projectTools,
            node: repo.url("store/installs/node/22.23.2/bin/node"))
        let input = ProjectInspectionInput(directory: repo.root, environment: ["MISE_DATA_DIR": repo.url("store").path])
        let plan = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        #expect(EnvironmentInstallPlan(plan).followUps.alignments.map(\.id) == ["dependencies.node"])
        let events = Mutable<[WorkflowEvent]>([])
        let result = await PreparationExecution.runApproved(plan, input: input, trustRepository: trustRepository, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases"))) { event in events.mutate { $0.append(event) } }

        #expect(projectTools.log.all.filter { $0.description == "yarn install --frozen-lockfile" }.count == (trustRepository ? 1 : 0))
        #expect(fixture.runner.downloads == 1)
        if trustRepository {
            #expect(result.operation.completed == ["tools.node", "dependencies.node"], Comment(rawValue: result.operation.error ?? ""))
            #expect(result.operation.error == nil)
            #expect(!result.operation.remaining.contains("dependencies.node"))
            #expect(result.plan?.platforms.first { $0.platform == .ios }?.state == "succeeded")
            #expect(result.startedPlanIDs.count == 2)
        } else {
            // Nothing that the person did not allow runs. The new plan waits with what is done kept.
            #expect(result.operation.state == "needs-approval")
            #expect(result.operation.completed == ["tools.node"])
            #expect(result.plan?.steps.contains { $0.id == "dependencies.node" && $0.kind == "align" } == true)
            #expect(result.startedPlanIDs == [plan.id])
            let next = await PreparationExecution.runApproved(try #require(result.plan), input: input, trustRepository: true, runner: runner,
                leases: ResourceLeases(directory: repo.url(".mobile/leases")))
            #expect(next.operation.completed == ["dependencies.node"], Comment(rawValue: next.operation.error ?? ""))
        }
        // The window numbers its lines by sequence and shows one end.
        let seen = events.value
        #expect(seen.map(\.sequence) == Array(1...seen.count))
        #expect(seen.filter { $0.kind == "finished" }.map(\.state) == [result.operation.state])

        // The approval was for that run only.
        let again = await PreparationExecution.runApproved(plan, input: input, trustRepository: true, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(again.operation.state == "needs-approval" && again.operation.completed.isEmpty)
    }

    @Test("a declaration that changes while the approved tool installs stops the approval before any dependency command")
    func approvedContinuationAfterEdit() async throws {
        let fixture = try await ToolPreparationTests().fixture()
        let repo = fixture.repo
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try repo.write(".nvmrc", "22.23.2\n")
        try repo.write("yarn.lock", "")
        try repo.directory("ios/MyApp.xcodeproj")
        let projectTools = try tools(repo)
        let node = repo.url("store/installs/node/22.23.2/bin/node")
        let runner = EditAfterInstallRunner(base: NewlyAvailableNodeRunner(base: fixture.runner, projectTools: projectTools, node: node),
                                            node: node, file: repo.url("yarn.lock"))
        let input = ProjectInspectionInput(directory: repo.root, environment: ["MISE_DATA_DIR": repo.url("store").path])
        let plan = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        let result = await PreparationExecution.runApproved(plan, input: input, trustRepository: true, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(try String(contentsOf: repo.url("yarn.lock"), encoding: .utf8) == "edited")
        #expect(result.operation.completed == ["tools.node"])
        #expect(result.operation.state != "succeeded" && result.operation.error != nil)
        #expect(!projectTools.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
    }

    @Test("a failure or a cancellation in the plan that follows keeps what the approval finished", arguments: [false, true])
    func approvedContinuationStops(cancelled: Bool) async throws {
        let fixture = try await ToolPreparationTests().fixture()
        let repo = fixture.repo
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.83.10"}}"#)
        try repo.write(".nvmrc", "22.23.2\n")
        try repo.write("yarn.lock", "")
        try repo.directory("ios/MyApp.xcodeproj")
        var projectTools = try tools(repo)
        if !cancelled { projectTools.responses["yarn install --frozen-lockfile"] = .failed(1, "controlled failure") }
        let base = NewlyAvailableNodeRunner(base: fixture.runner, projectTools: projectTools, node: repo.url("store/installs/node/22.23.2/bin/node"))
        let runner: any ProcessRunner = cancelled ? CancellingRunner(base: base) : base
        let input = ProjectInspectionInput(directory: repo.root, environment: ["MISE_DATA_DIR": repo.url("store").path])
        let plan = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        let events = Mutable<[WorkflowEvent]>([])
        let result = await Task {
            await PreparationExecution.runApproved(plan, input: input, trustRepository: true, runner: runner,
                leases: ResourceLeases(directory: repo.url(".mobile/leases"))) { event in events.mutate { $0.append(event) } }
        }.value
        #expect(result.operation.state == (cancelled ? "cancelled" : "failed"))
        #expect(result.exitCode == (cancelled ? 130 : 1))
        #expect(result.operation.completed == (cancelled ? ["tools.node", "dependencies.node"] : ["tools.node"]))
        #expect(result.operation.failedStep == (cancelled ? nil : "dependencies.node"))
        #expect(result.startedPlanIDs.count == 2)
        #expect(events.value.filter { $0.kind == "finished" || $0.kind == "cancelled" }.map(\.state) == [result.operation.state])
        #expect(projectTools.log.all.filter { $0.description == "yarn install --frozen-lockfile" }.count == 1)
    }

    @Test("one approval runs each dependency command once, also when Bundler has nothing to install")
    func approvedDependenciesOnce() async throws {
        let repo = try project()
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("Gemfile.lock", "GEM\n  specs:\n    cocoapods (1.16.1)\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "locked pods")
        var runner = try tools(repo)
        runner.responses["bundle exec pod --version"] = .ok("1.16.1")
        runner.responses["bundle --version"] = .ok("Bundler version 2.6.9")
        runner.responses["bundle config get path --parseable"] = .ok("path=vendor/bundle")
        runner.responses["\(repo.url(".mobile/tool-fixtures/ruby").path) -rbundler -e print Bundler.bundle_path"] = .ok(repo.url("vendor/bundle/ruby/3.3.0").path)
        runner.responses["bundle check"] = .ok("The Gemfile's dependencies are satisfied")
        runner.responses["bundle exec pod install --deployment"] = .ok("")
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = try #require(await PreparationExecution.run(input: input, planOnly: true, runner: runner).plan)
        try #require(plan.steps.filter { $0.kind == "align" }.map(\.id) == ["dependencies.gems", "dependencies.node", "dependencies.pods"])
        let result = await PreparationExecution.runApproved(plan, input: input, trustRepository: true, runner: runner,
            leases: ResourceLeases(directory: repo.url(".mobile/leases")))
        #expect(result.operation.error == nil)
        #expect(result.operation.completed == ["dependencies.node", "dependencies.pods"])
        #expect(!result.operation.remaining.contains { $0.hasPrefix("dependencies.") })
        #expect(result.startedPlanIDs == [plan.id])
        for command in ["yarn install --frozen-lockfile", "bundle check", "bundle exec pod install --deployment"] {
            #expect(runner.log.all.filter { $0.description == command }.count == 1)
        }
    }

    @Test("a dependency script's source change stops later commands and is never restored")
    func sourceMutation() async throws {
        let repo = try project()
        let runner = MutatingRunner(base: try tools(repo), file: repo.url("package.json"))
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let prepared = await PreparationExecution.run(input: input, approvedPlanID: try #require(plan.plan?.id), trustRepository: true, runner: runner)
        #expect(prepared.exitCode == 1)
        #expect(prepared.operation.state == "failed")
        #expect(prepared.operation.changedFiles.count == 1)
        let changed = URL(fileURLWithPath: try #require(prepared.operation.changedFiles.first))
        let changedFolder = try FolderIdentity(directory: changed.deletingLastPathComponent())
        let projectFolder = try FolderIdentity(directory: repo.root)
        #expect(changed.lastPathComponent == "package.json")
        #expect(changedFolder == projectFolder)
        #expect(prepared.operation.completed == ["dependencies.node"])
        #expect(try String(contentsOf: repo.url("package.json"), encoding: .utf8) == "unexpected source change")
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules").path))
    }

    @Test("Flutter plans express both platforms as provider work without fake installation")
    func flutterPlan() async throws {
        let repo = try FixtureRepo()
        try repo.write("pubspec.yaml", "name: example\n")
        let runner = FakeProcessRunner()
        let input = ProjectInspectionInput(directory: repo.root, environment: [:], platform: .android)
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        #expect(plan.plan?.projectKind == "flutter")
        #expect(plan.plan?.platforms.map(\.platform) == [.ios, .android])
        let result = await PreparationExecution.run(input: input, approvedPlanID: try #require(plan.plan?.id), runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "waiting-manual")
        #expect(result.operation.completed.isEmpty)
        #expect(runner.log.all.isEmpty)
    }

    @Test("cancellation preserves a completed install and prevents further preparation commands")
    func cancelledAfterInstall() async throws {
        let repo = try project()
        let base = try tools(repo)
        let runner = CancellingRunner(base: base)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let approvedID = try #require(plan.plan?.id)
        let task = Task { await PreparationExecution.run(input: input, approvedPlanID: approvedID, trustRepository: true, runner: runner) }
        let result = await task.value
        #expect(result.exitCode == 130)
        #expect(result.operation.state == "cancelled")
        #expect(result.operation.completed == ["dependencies.node"])
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules").path))
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
        #expect(base.log.all.last?.description == "yarn install --frozen-lockfile")
    }

    @Test("failed installer reports domain failure and retains its partial dependency marker for retry")
    func installFailure() async throws {
        let repo = try project()
        var runner = try tools(repo)
        runner.responses["yarn install --frozen-lockfile"] = .failed(1, "fixture installer failed")
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let plan = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let result = await PreparationExecution.run(input: input, approvedPlanID: try #require(plan.plan?.id), trustRepository: true, runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "failed")
        #expect(result.operation.completed.isEmpty)
        #expect(result.operation.remaining.contains("dependencies.node"))
        // The command that did not succeed is the failed step; a window and the CLI both name it.
        #expect(result.operation.failedStep == "dependencies.node")
        #expect(FailureSummary(preparation: result)?.stage == "dependencies.node")
        #expect(FileManager.default.fileExists(atPath: repo.url("node_modules/.mobile-install.incomplete").path))
        let retry = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        #expect(retry.plan?.id != plan.plan?.id)
    }

    @Test("private environment values and logs never enter the public plan or invalidate approval")
    func privateValues() async throws {
        let repo = try project()
        try repo.write(".env", "API_KEY=first-private-value")
        try repo.write("debug.log", "one")
        let runner = try tools(repo)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let initial = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        try repo.write(".env", "API_KEY=second-private-value")
        try repo.write("debug.log", "two")
        let changed = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        #expect(initial.plan?.id == changed.plan?.id)
        #expect(changed.plan?.files.keys.contains { $0.hasSuffix("/.env") || $0.hasSuffix("/debug.log") } == false)
        let publicJSON = try changed.encoded(toolVersion: "test")
        #expect(!publicJSON.contains("private-value"))
        #expect(!publicJSON.contains("/.env"))
    }

    @Test("same dependency target rejects a second approved setup while the first owns it")
    func overlappingSetup() async throws {
        let repo = try project()
        let gate = InstallGate()
        let runner = WaitingRunner(base: try tools(repo), gate: gate)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let initial = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let id = try #require(initial.plan?.id)
        let first = Task { await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner) }
        await gate.waitUntilStarted()
        #expect(await gate.started)
        let current = await PreparationExecution.run(input: input, planOnly: true, runner: try tools(repo))
        let second = await PreparationExecution.run(input: input, approvedPlanID: try #require(current.plan?.id), trustRepository: true, runner: try tools(repo))
        #expect(second.exitCode == 1)
        #expect(second.operation.conflict?.owner?.command == "setup")
        #expect(second.operation.conflict?.owner?.operationId != second.operation.id)
        #expect(second.operation.error?.contains("held by setup operation") == true)
        #expect(second.operation.completed.isEmpty)
        await gate.release()
        let completed = await first.value
        #expect(completed.operation.completed == ["dependencies.node"])
    }

    @Test("Bundle destination changes invalidate approval and execution preserves the frozen effective path")
    func bundleDestination() async throws {
        let repo = try project()
        try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
        try repo.write("Gemfile.lock", "GEM\n  specs:\n    cocoapods (1.16.1)\n")
        try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
        try repo.write("ios/Podfile.lock", "locked pods")
        var runner = try tools(repo)
        runner.responses["bundle exec pod --version"] = .ok("1.16.1")
        runner.responses["bundle --version"] = .ok("Bundler version 2.6.9")
        runner.responses["bundle config get path --parseable"] = .ok("path=vendor/bundle")
        runner.responses["\(repo.url(".mobile/tool-fixtures/ruby").path) -rbundler -e print Bundler.bundle_path"] = .ok(repo.url("vendor/bundle/ruby/3.3.0").path)
        runner.responses["bundle check"] = .failed(1, "missing locked gems")
        runner.responses["bundle install"] = .ok("")
        runner.responses["bundle exec pod install --deployment"] = .ok("")
        try repo.directory("node_modules")
        try repo.write("ios/Pods/Manifest.lock", "locked pods")
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let initial = await PreparationExecution.run(input: input, planOnly: true, runner: runner)
        let id = try #require(initial.plan?.id)
        #expect(initial.plan?.steps.first { $0.id == "dependencies.gems" }?.target == repo.url("vendor/bundle/ruby/3.3.0").path)
        var moved = runner
        moved.responses["bundle config get path --parseable"] = .ok("path=other-bundle")
        moved.responses["\(repo.url(".mobile/tool-fixtures/ruby").path) -rbundler -e print Bundler.bundle_path"] = .ok(repo.url("other-bundle/ruby/3.3.0").path)
        let stale = await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: moved)
        #expect(stale.operation.state == "needs-approval")
        #expect(!moved.log.all.contains { $0.description == "bundle install" })
        let prepared = await PreparationExecution.run(input: input, approvedPlanID: id, trustRepository: true, runner: runner)
        #expect(prepared.operation.completed == ["dependencies.node", "dependencies.gems", "dependencies.pods"])
        let install = try #require(runner.log.first(matching: "bundle install"))
        #expect(install.environment["BUNDLE_FROZEN"] == "true")
        #expect(install.environment["BUNDLE_PATH"]?.hasSuffix("/vendor/bundle") == true)
        #expect(install.environment["BUNDLE_PATH"]?.hasSuffix("/ruby/3.3.0") == false)
        #expect(runner.log.all.contains { $0.description == "bundle exec pod install --deployment" })
        #expect(try String(contentsOf: repo.url("ios/Podfile.lock"), encoding: .utf8) == "locked pods")
        var tilde = runner
        tilde.responses["bundle config get path --parseable"] = .ok("path=~/runstir-202-probe")
        let expanded = ("~/runstir-202-probe" as NSString).expandingTildeInPath
        tilde.responses["\(repo.url(".mobile/tool-fixtures/ruby").path) -rbundler -e print Bundler.bundle_path"] = .ok(expanded + "/ruby/3.3.0")
        let tildePlan = await PreparationExecution.run(input: input, planOnly: true, runner: tilde)
        #expect(tildePlan.plan?.steps.first { $0.id == "dependencies.gems" }?.environment["BUNDLE_PATH"] == expanded)
        #expect(tildePlan.plan?.steps.first { $0.id == "dependencies.gems" }?.target == expanded + "/ruby/3.3.0")
        let mismatch = await PreparationExecution.run(input: input, planOnly: true,
            runner: ChangedBundleDestinationRunner(base: tilde))
        #expect(mismatch.plan?.steps.first { $0.id == "dependencies.gems" }?.kind == "migration")
        #expect(mismatch.plan?.steps.first { $0.id == "dependencies.pods" }?.kind == "migration")
        let changing = ChangedNodeVersionRunner(base: FakeProcessRunner(responses: runner.responses))
        let beforeChange = await PreparationExecution.run(input: input, planOnly: true, runner: changing)
        let changedTools = await PreparationExecution.run(input: input, approvedPlanID: try #require(beforeChange.plan?.id),
            trustRepository: true, runner: changing)
        #expect(changedTools.operation.state == "failed")
        #expect(changedTools.operation.completed == ["dependencies.node"])
        #expect(changedTools.operation.error?.contains("conditions changed") == true)
        #expect(!changing.base.log.all.contains { $0.description == "bundle install" })
        let movedDuringRun = ChangedEffectiveBundleRunner(base: FakeProcessRunner(responses: runner.responses))
        let stableBundlePlan = await PreparationExecution.run(input: input, planOnly: true, runner: movedDuringRun)
        let prevented = await PreparationExecution.run(input: input, approvedPlanID: try #require(stableBundlePlan.plan?.id),
            trustRepository: true, runner: movedDuringRun)
        #expect(prevented.operation.state == "failed")
        #expect(prevented.operation.completed == ["dependencies.node"])
        #expect(!movedDuringRun.base.log.all.contains { $0.description == "bundle install" })
    }

    @Test("different projects cannot prepare one shared Bundle destination concurrently")
    func sharedBundleTarget() async throws {
        let firstRepo = try project()
        let secondRepo = try project()
        let shared = try FixtureRepo()
        func bundled(_ repo: FixtureRepo) throws -> FakeProcessRunner {
            try repo.write("Gemfile", "gem 'cocoapods', '1.16.1'\n")
            try repo.write("Gemfile.lock", "GEM\n  specs:\n    cocoapods (1.16.1)\n")
            try repo.write("ios/Podfile", "platform :ios, '15.1'\n")
            try repo.write("ios/Podfile.lock", "locked pods")
            var runner = try tools(repo)
            runner.responses["bundle exec pod --version"] = .ok("1.16.1")
            runner.responses["bundle --version"] = .ok("Bundler version 2.6.9")
            runner.responses["bundle config get path --parseable"] = .ok("path=\(shared.url("bundle").path)")
            runner.responses["\(repo.url(".mobile/tool-fixtures/ruby").path) -rbundler -e print Bundler.bundle_path"] = .ok(shared.url("bundle/ruby/3.3.0").path)
            runner.responses["bundle check"] = .failed(1, "missing gems")
            runner.responses["bundle install"] = .ok("")
            runner.responses["bundle exec pod install --deployment"] = .ok("")
            return runner
        }
        let firstTools = try bundled(firstRepo)
        let secondTools = try bundled(secondRepo)
        let gate = InstallGate()
        let firstInput = ProjectInspectionInput(directory: firstRepo.root, environment: [:])
        let secondInput = ProjectInspectionInput(directory: secondRepo.root, environment: [:])
        let firstPlan = await PreparationExecution.run(input: firstInput, planOnly: true, runner: firstTools)
        let secondPlan = await PreparationExecution.run(input: secondInput, planOnly: true, runner: secondTools)
        let id = try #require(firstPlan.plan?.id)
        let task = Task { await PreparationExecution.run(input: firstInput, approvedPlanID: id,
            trustRepository: true, runner: WaitingRunner(base: firstTools, gate: gate)) }
        await gate.waitUntilStarted()
        #expect(await gate.started)
        let denied = await PreparationExecution.run(input: secondInput, approvedPlanID: try #require(secondPlan.plan?.id),
            trustRepository: true, runner: secondTools)
        #expect(denied.exitCode == 1)
        #expect(denied.operation.conflict?.key.rawValue.hasPrefix("destination:") == true)
        #expect(denied.operation.conflict?.owner?.project == firstRepo.root.path)
        #expect(!secondTools.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        await gate.release()
        _ = await task.value
        let retry = await PreparationExecution.run(input: secondInput, approvedPlanID: try #require(secondPlan.plan?.id),
            trustRepository: true, runner: secondTools)
        #expect(retry.operation.completed == ["dependencies.node", "dependencies.gems", "dependencies.pods"])
    }

    private func project() throws -> FixtureRepo {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try repo.write("yarn.lock", "")
        try repo.directory("ios/MyApp.xcodeproj")
        return repo
    }

    private func tools(_ repo: FixtureRepo) throws -> FakeProcessRunner {
        let node = try repo.write(".mobile/tool-fixtures/node", "fixture node")
        let ruby = try repo.write(".mobile/tool-fixtures/ruby", "fixture ruby")
        for file in [node, ruby] { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
        return FakeProcessRunner(responses: [
            "xcode-select -p": .ok("/test/Xcode"),
            "xcodebuild -version": .ok("Xcode 27.0\nBuild version 18A100"),
            "xcodebuild -checkFirstLaunchStatus": .ok(""),
            "xcrun simctl list runtimes -j": .ok(#"{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","name":"iOS 27.0","version":"27.0","buildversion":"24A434","supportedArchitectures":["arm64"],"isAvailable":true}]}"#),
            "xcrun simctl --set \(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/CoreSimulator/Devices").path) list devices -j": .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"udid":"B38C3447-963B-42CB-959F-F5234F5A1092","name":"iPhone 17","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17","isAvailable":true,"state":"Shutdown"}]}}"#),
            "xcrun simctl list devicetypes -j": .ok(#"{"devicetypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17","name":"iPhone 17","productFamily":"iPhone","minRuntimeVersionString":"26.0.0","maxRuntimeVersionString":"65535.255.255"}]}"#),
            "node --version": .ok("v22.14.0"),
            "/usr/bin/which node": .ok(node.path),
            "\(node.path) --version": .ok("v22.14.0"),
            "ruby --version": .ok("ruby 3.3.0"),
            "\(ruby.path) --version": .ok("ruby 3.3.0"),
            "/usr/bin/which yarn": .ok("/test/bin/yarn"),
            "/usr/bin/which ruby": .ok(ruby.path),
            "/usr/bin/which bundle": .ok("/test/bin/bundle"),
            "/usr/bin/which pod": .ok("/test/bin/pod"),
            "yarn --version": .ok("1.22.22"),
            "yarn install --frozen-lockfile": .ok(""),
            "xcodebuild -list -json -project \(repo.url("ios/MyApp.xcodeproj").path)": .ok(#"{"project":{"schemes":["MyApp"]}}"#),
        ])
    }
}

private struct NewlyAvailableNodeRunner: ProcessRunner {
    let base: ToolPreparationFixtureRunner
    let projectTools: FakeProcessRunner
    let node: URL

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        if command.executable == "/usr/bin/which", command.arguments == ["node"] {
            return ProcessResult(terminationStatus: .exited(FileManager.default.isExecutableFile(atPath: node.path) ? 0 : 1),
                standardOutput: node.path, standardError: "")
        }
        if command.executable == "node", command.arguments == ["--version"] {
            return ProcessResult(terminationStatus: .exited(FileManager.default.isExecutableFile(atPath: node.path) ? 0 : 127),
                standardOutput: "v22.23.2", standardError: "")
        }
        if projectTools.responses[command.description] != nil {
            return try await projectTools.run(command, onLine: onLine)
        }
        do { return try await base.run(command, onLine: onLine) }
        catch is FixtureMiss { return ProcessResult(terminationStatus: .exited(127), standardOutput: "", standardError: "fixture tool unavailable") }
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        throw FixtureMiss(command: command.description)
    }
}

/// A person edits a lockfile as soon as the approved Node is in place.
private struct EditAfterInstallRunner: ProcessRunner {
    let base: NewlyAvailableNodeRunner
    let node: URL
    let file: URL
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        if FileManager.default.isExecutableFile(atPath: node.path) { try Data("edited".utf8).write(to: file) }
        return try await base.run(command, onLine: onLine)
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct ChangedBundleDestinationRunner: ProcessRunner {
    let base: FakeProcessRunner
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if (command.executable == "ruby" || command.executable.hasSuffix("/tool-fixtures/ruby")) && command.arguments == ["-rbundler", "-e", "print Bundler.bundle_path"], command.environment["BUNDLE_PATH"] != nil {
            return ProcessResult(terminationStatus: .exited(0), standardOutput: "/different/destination", standardError: "")
        }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct ChangedNodeVersionRunner: ProcessRunner {
    let base: FakeProcessRunner
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if (command.executable == "node" || command.executable.hasSuffix("/tool-fixtures/node")) && command.arguments == ["--version"], base.log.all.contains(where: { $0.description == "yarn install --frozen-lockfile" }) {
            return ProcessResult(terminationStatus: .exited(0), standardOutput: "v22.15.0", standardError: "")
        }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct RNMaterializingRunner: ProcessRunner {
    let base: FakeProcessRunner
    let repo: FixtureRepo
    let change: String
    let alternateNode: URL

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        var selected = base
        let installed = FileManager.default.fileExists(atPath: repo.url("node_modules/react-native/package.json").path)
        if installed, change == "executable", command.description == "/usr/bin/which node" {
            selected.responses[command.description] = .ok(alternateNode.path)
        }
        if installed, change == "tool-version", command.arguments == ["--version"],
            command.executable == "node" || command.executable.hasSuffix("/tool-fixtures/node") {
            selected.responses[command.description] = .ok("v22.15.0")
        }
        let result = try await selected.run(command, onLine: onLine)
        if command.description == "npm ci" {
            let version = change == "version" ? "0.87.2" : change == "requirement" ? "0.80.0" : "0.87.1"
            try repo.write("node_modules/react-native/package.json", "{\"name\":\"react-native\",\"version\":\"\(version)\"}\n")
            if change == "symlink-declaration" { try repo.write(".mobile/xcode-version-target", "15.0\n") }
        }
        return result
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct ChangedEffectiveBundleRunner: ProcessRunner {
    let base: FakeProcessRunner
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if (command.executable == "ruby" || command.executable.hasSuffix("/tool-fixtures/ruby")) && command.arguments == ["-rbundler", "-e", "print Bundler.bundle_path"], command.environment["BUNDLE_PATH"] != nil,
           base.log.all.contains(where: { $0.description == "yarn install --frozen-lockfile" }) {
            return ProcessResult(terminationStatus: .exited(0), standardOutput: "/different/effective/destination", standardError: "")
        }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct MutatingRunner: ProcessRunner {
    let base: FakeProcessRunner
    let file: URL
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if command.description == "yarn install --frozen-lockfile" {
            try Data("unexpected source change".utf8).write(to: file)
        }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private struct CancellingRunner: ProcessRunner {
    let base: any ProcessRunner
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if command.description == "yarn install --frozen-lockfile" { withUnsafeCurrentTask { $0?.cancel() } }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}

private actor InstallGate {
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() { continuation?.resume(); continuation = nil }
}

private struct WaitingRunner: ProcessRunner {
    let base: FakeProcessRunner
    let gate: InstallGate
    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        let result = try await base.run(command, onLine: onLine)
        if command.description == "yarn install --frozen-lockfile" { await gate.wait() }
        return result
    }
    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}
