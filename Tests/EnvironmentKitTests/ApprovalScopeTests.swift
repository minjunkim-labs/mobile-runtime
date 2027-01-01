import AndroidKit
import Core
@testable import EnvironmentKit
import Foundation
import SimulatorKit
import TestSupport
import Testing

@Suite("one approval covers later plans only within its scope")
struct ApprovalScopeTests {
    private static let environment = ["ANDROID_AVD_HOME": "/avd"]
    private let repo: FixtureRepo
    init() throws {
        repo = try FixtureRepo()
        try repo.directory("ios")
    }

    // MARK: Installs

    @Test("a remaining install is covered only as the exact approved one", arguments: [
        "same", "revision", "url", "checksum", "size", "destination", "unknown", "id",
    ])
    func installs(_ change: String) throws {
        let scope = ApprovalScope(try plan([step("tools.node", "install", tool()), step("tools.ruby", "install", tool("ruby"))]), trustsRepository: true, environment: Self.environment)
        let later: PreparationStep = switch change {
        case "revision": step("tools.node", "install", tool(revision: "22.23.3"))
        case "url": step("tools.node", "install", tool(url: "https://example.com/other.tar.gz"))
        case "checksum": step("tools.node", "install", tool(checksum: String(repeating: "b", count: 64)))
        case "size": step("tools.node", "install", tool(size: 11))
        case "destination": step("tools.node", "install", tool(destination: "/store/elsewhere"))
        case "unknown": step("tools.node", "install")
        case "id": step("tools.java", "install", tool())
        default: step("tools.node", "install", tool())
        }
        #expect(scope.covers(try plan([later]), completed: []) == (change == "same"))
    }

    @Test("an install that is done is not covered again, and one change outside the scope stops the whole plan")
    func onceAndWhole() throws {
        let node = step("tools.node", "install", tool()), ruby = step("tools.ruby", "install", tool("ruby"))
        let scope = ApprovalScope(try plan([node, ruby]), trustsRepository: true, environment: Self.environment)
        #expect(!scope.covers(try plan([node]), completed: ["tools.node"]))
        #expect(scope.covers(try plan([ruby]), completed: ["tools.node"]))
        #expect(!scope.covers(try plan([ruby, step("tools.java", "install", tool("java"))]), completed: ["tools.node"]))
        // Steps for the person change nothing, so they neither stop nor widen the approval.
        #expect(scope.covers(try plan([ruby, step("xcode", "license")]), completed: ["tools.node"]))
    }

    @Test("another folder, app, kind, Android target or declaration is outside", arguments: ["folder", "app", "kind", "module", "file", "new file"])
    func conditions(_ change: String) throws {
        let ruby = step("tools.ruby", "install", tool("ruby"))
        let scope = ApprovalScope(try plan([ruby]), trustsRepository: true, environment: Self.environment)
        #expect(scope.covers(try plan([ruby]), completed: []))
        let other = try FixtureRepo()
        var later = try plan([ruby], folder: change == "folder" ? other.root : nil, app: change == "app" ? "other" : ".",
                             kind: change == "kind" ? "flutter" : "react-native",
                             files: change == "file" ? files(["yarn.lock": "2"]) : change == "new file" ? files(["yarn.lock": "1", "package.json": "1"]) : nil)
        if change == "module" { later.androidModule = ":other" }
        #expect(!scope.covers(later, completed: []))
    }

    // MARK: New devices

    @Test("the runtime's approval covers one iPhone on exactly that runtime", arguments: [
        "same", "build", "version", "runtime", "architecture", "deviceSet", "xcode", "iPad",
    ])
    func simulator(_ change: String) throws {
        let approved = try plan([step("ios.runtime.install", "install", runtime()), step("ios.resources", "provider")])
        let scope = ApprovalScope(approved, trustsRepository: false, environment: Self.environment)
        let create = step("ios.simulator.create", "install", simulator(
            type: change == "iPad" ? "iPad-Pro-11-inch-M5" : "iPhone-17", runtime: change == "runtime" ? "iOS-26-0" : "iOS-27-0",
            version: change == "version" ? "26.0" : "27.0", build: change == "build" ? "24A999" : "24A434",
            architecture: change == "architecture" ? "x86_64" : "arm64", xcodeBuild: change == "xcode" ? "18A999" : "18A100",
            deviceSet: change == "deviceSet" ? "/other/Devices" : "/home/Devices"))
        #expect(scope.covers(try plan([create]), completed: ["ios.runtime.install"]) == (change == "same"))
        #expect(!scope.covers(try plan([create]), completed: ["ios.runtime.install", "ios.simulator.create"]))
        // Without the runtime in the approval, a new device is always asked about.
        #expect(!ApprovalScope(try plan([step("tools.node", "install", tool())]), trustsRepository: true, environment: Self.environment).covers(try plan([create]), completed: []))
    }

    @Test("the system image's approval covers one Pixel 7 on exactly that image", arguments: [
        "same", "image", "revision", "sdk", "profile", "name", "folder", "manager", "no wait",
    ])
    func emulator(_ change: String) throws {
        let image = "system-images;android-35;google_apis;arm64-v8a"
        let metadata = InstallationMetadata(package: image, revision: "9", destination: URL(fileURLWithPath: "/sdk/image"),
                                            resourceRoot: URL(fileURLWithPath: "/sdk"), requiredFile: "system.img")
        let wait = change == "no wait" ? [] : [step("android.emulator.preparation", "provider")]
        let scope = ApprovalScope(try plan([step("android.sdk.package.\(image)", "install", metadata)] + wait), trustsRepository: false, environment: Self.environment)
        let request = AndroidAVDRequest(name: change == "name" ? "Declared" : "Runstir_API_35_google_apis_arm64", sdkRoot: URL(fileURLWithPath: change == "sdk" ? "/other" : "/sdk"),
            avdHome: URL(fileURLWithPath: change == "folder" ? "/elsewhere" : "/avd"), imagePackage: change == "image" ? "system-images;android-36;google_apis;arm64-v8a" : image,
            imageRevision: change == "revision" ? "10" : "9.0.0", imageMetadataSHA256: "", deviceProfile: change == "profile" ? "pixel_9" : "pixel_7",
            profileSHA256: "", avdManager: URL(fileURLWithPath: change == "manager" ? "/other/avdmanager" : "/sdk/avdmanager"), avdManagerRevision: "1", emulatorRevision: "1", repositorySHA256: "")
        let create = step("android.virtual-device.create", "install", InstallationMetadata(package: "android.avd", revision: request.imageRevision,
            destination: request.directory, resourceRoot: request.avdHome, managed: .androidAVD(request), requiredFile: "config.ini"))
        #expect(scope.covers(try plan([create]), completed: []) == (change == "same"))
        // The folder on screen is the one that will be used, whichever variable names it.
        if change == "same" {
            for environment in [Self.environment, ["ANDROID_USER_HOME": "/android-user"]] {
                let shown = ApprovalScope.followUps(of: scope.plan, environment: environment).map { GUIText.followUp($0).facts.map(\.value) }
                #expect(shown == [[request.name, image, environment == Self.environment ? "/avd" : "/android-user/avd"]])
            }
        }
    }

    // MARK: Dependencies

    @Test("a dependency step is covered only as shown, and only with the repository allowed", arguments: ["same", "untrusted", "command", "target", "environment"])
    func alignment(_ change: String) throws {
        let node = align("dependencies.node", "yarn install --frozen-lockfile", repo.url("node_modules").path)
        // Listed by the approved plan, or waiting there for Node.
        let waiting = PreparationStep(id: node.id, platform: nil, kind: "migration", target: node.target, observed: nil, required: nil,
                                      source: node.source, command: node.command, remediation: nil)
        for approved in [[node], [waiting, step("tools.node", "install", tool())]] {
            let scope = ApprovalScope(try plan(approved), trustsRepository: change != "untrusted", environment: Self.environment)
            var later = align(node.id, change == "command" ? "yarn install" : node.command!, change == "target" ? "/elsewhere" : node.target)
            if change == "environment" { later.environment = ["A": "b"] }
            #expect(scope.covers(try plan([later]), completed: []) == (change == "same"))
        }
    }

    @Test("dependency steps that ran in this approval are no work to approve again")
    func settled() throws {
        let node = align("dependencies.node", "npm ci", "/p/node_modules"), pods = align("dependencies.pods", "pod install --deployment", "/p/ios/Pods")
        let later = try plan([node, pods]), both = [node.id, pods.id]
        #expect(later.changes(after: SettledAlignments(steps: [node, pods], satisfied: Set(both))).isEmpty)
        // A new one needs the others in its order, and a step that became another one is new.
        #expect(later.changes(after: SettledAlignments(steps: [node])).map(\.id) == both)
        // What a command made is checked again once it is gone.
        let made = align(node.id, node.command!, try repo.directory("node_modules").path), ran = SettledAlignments(steps: [made], satisfied: [node.id])
        #expect(try plan([made], installed: [made.target: true]).changes(after: ran).isEmpty)
        #expect(try plan([made], installed: [made.target: false]).changes(after: ran).map(\.id) == [node.id])
        #expect(later.changes(after: SettledAlignments(steps: [node, align(pods.id, pods.command!, "/other/Pods")])).map(\.id) == both)
    }

    @Test("Bundler may write only into this folder or the Ruby that the approval installs", arguments: [
        ("ruby", true), ("vendor", true), ("home", false), ("sibling", false), ("link", false), ("unknown", false), ("path", false), ("unfrozen", false), ("extra", false),
    ])
    func gems(_ place: String, _ covered: Bool) throws {
        let outside = try FixtureRepo()
        try FileManager.default.createSymbolicLink(at: repo.url("linked"), withDestinationURL: outside.root)
        let ruby = outside.url("store/installs/ruby/3.3.0").path
        let approved = try plan([
            step("tools.ruby", "install", tool("ruby", destination: ruby)),
            waiting("dependencies.node", "yarn install --frozen-lockfile", repo.url("node_modules").path),
            waiting("dependencies.gems", "bundle install", "unknown Bundler destination"),
        ], files: files(["yarn.lock": "1", "Gemfile.lock": "1"]))
        let target = switch place {
        case "vendor": repo.url("vendor/bundle/ruby/3.3.0").path
        case "home": outside.url("gems").path
        case "sibling": repo.root.path + "-other/gems"
        case "link": repo.url("linked/gems").path
        case "unknown": "unknown Bundler destination"
        default: ruby + "/lib/ruby/gems/3.3.0"
        }
        // A Ruby that the mise store already has stands for the one to install.
        let installed = try plan([
            step("tools.node", "install", tool()), approved.steps[1], approved.steps[2],
        ], files: approved.files, checks: [PreparationStep(id: "tools.ruby", platform: nil, kind: "reuse", target: ruby + "/bin/ruby",
            observed: nil, required: "3.3.0", source: CheckSource(origin: ".ruby-version"), command: nil, remediation: nil)])
        var gems = align("dependencies.gems", "bundle install", target)
        gems.environment = ["BUNDLE_FROZEN": place == "unfrozen" ? "false" : "true", "BUNDLE_PATH__SYSTEM": "true"]
        if place == "path" { gems.environment["BUNDLE_PATH"] = outside.root.path }
        if place == "extra" { gems.environment["BUNDLE_WITHOUT"] = "test" }
        for plan in [approved, installed] {
            let scope = ApprovalScope(plan, trustsRepository: true, environment: Self.environment)
            #expect(scope.covers(try self.plan([gems], files: approved.files), completed: ["tools.ruby"]) == covered)
        }
        // Nor is one promised when Bundler's settings already name a place outside.
        for (path, promised) in [(repo.url("vendor/bundle").path, true), (outside.url("gems").path, false)] {
            var steps = installed.steps
            steps[2].environment = ["BUNDLE_FROZEN": "true", "BUNDLE_PATH": path, "BUNDLE_PATH__SYSTEM": "false"]
            let declared = try self.plan(steps, files: approved.files, checks: installed.platforms[0].checks)
            #expect(ApprovalScope.followUps(of: declared, environment: [:]).alignments.map(\.id) == (promised ? ["dependencies.node", "dependencies.gems"] : []))
        }
        // With a Ruby that says nothing about its place, the later plan would stop, so no dependency step is promised.
        #expect(ApprovalScope.followUps(of: try plan(installed.steps, files: approved.files), environment: [:]).isEmpty)
    }

    @Test("the new Flutter SDK's approval covers the locked command of this folder only", arguments: ["same", "workspace", "sdk", "cache", "no lock"])
    func flutter(_ change: String) throws {
        let root = URL(fileURLWithPath: "/home/flutter"), sdk = root.appendingPathComponent("versions/3.41.9")
        let metadata = InstallationMetadata(package: "flutter;3.41.9;stable;arm64", revision: "abc", destination: sdk, resourceRoot: root,
                                            requiredFile: "bin/cache/dart-sdk/bin/dart", executable: true)
        let locks = change == "no lock" ? [:] : files(["pubspec.lock": "1"])
        let scope = ApprovalScope(try plan([step("flutter.sdk", "install", metadata)], kind: "flutter", files: locks), trustsRepository: true, environment: Self.environment)
        let used = change == "sdk" ? root.appendingPathComponent("versions/other") : sdk
        let cache = change == "cache" ? "/home/.pub-cache" : root.appendingPathComponent("pub-cache").path
        let environment = ["FLUTTER_ROOT": used.path, "PUB_CACHE": cache]
        let workspace = change == "workspace" ? repo.root.deletingLastPathComponent() : repo.root
        let command = FlutterPreparation.alignment(sdk: used, environment: environment, workspace: workspace)
        var later = align("dependencies.flutter", command.description, cache, origin: workspace.appendingPathComponent("pubspec.lock").path)
        later.environment = environment
        #expect(scope.covers(try plan([later], kind: "flutter", files: locks), completed: ["flutter.sdk"]) == (change == "same"))
    }

    // MARK: What the window shows

    @Test("the approval names every later change it covers, and none that would still wait for a person")
    func shown() throws {
        let node = waiting("dependencies.node", "yarn install --frozen-lockfile", repo.url("node_modules").path)
        let pods = waiting("dependencies.pods", "pod install --deployment", repo.url("ios/Pods").path)
        let installs = [step("tools.node", "install", tool()), step("ios.runtime.install", "install", runtime())]
        let locked = files(["yarn.lock": "1", "ios/Podfile.lock": "1"])
        // The check after the tools is part of the approval, so it is no task for the person either.
        let shown = EnvironmentInstallPlan(try plan(installs + [node, pods, step("ios.tools.reinspect", "provider")], files: locked))
        #expect(shown.followUps.map { GUIText.followUp($0).title } == ["iOS 27.0 시뮬레이터 만들기", "Node 의존성", "CocoaPods 의존성"])
        #expect(shown.followUps.alignments.map(\.target) == [node.target, pods.target])
        #expect(shown.followUps.map { GUIText.followUp($0).facts.map(\.value) } == [[], [node.command!, node.target], [pods.command!, pods.target]])
        #expect(GUIText.approvalScope(shown) == "승인하면 도구 2개 설치 · 이어서 할 일 3개만 합니다.")
        // They are no task for the person.
        #expect(shown.humanSteps.isEmpty)

        // Without its lockfile, or with a tool that a person must prepare, the step stays with the person.
        #expect(EnvironmentInstallPlan(try plan(installs + [node, pods], files: files(["yarn.lock": "1"]))).followUps.alignments.map(\.id) == ["dependencies.node"])
        #expect(EnvironmentInstallPlan(try plan(installs + [node, pods], files: [:])).followUps.alignments.isEmpty)
        let manualRuby = EnvironmentInstallPlan(try plan(installs + [node, pods, step("tools.ruby", "provider")], files: locked))
        #expect(manualRuby.followUps.alignments.map(\.id) == ["dependencies.node"])
        #expect(manualRuby.humanSteps.map(\.id) == ["dependencies.pods", "tools.ruby"])
        // Nothing is installed, so nothing follows.
        #expect(EnvironmentInstallPlan(try plan([node, pods], files: locked)).followUps.isEmpty)
    }

    // MARK: Fixtures

    // MARK: What a later plan is expected to install

    private func forecast(after plan: String? = nil) throws -> ApprovalForecast {
        let app = try FolderIdentity(directory: repo.root)
        // With a plan the tools are in that plan, so only what it could not look at is expected.
        let node = plan == nil ? [step("tools.node", "install", tool())] : []
        return ApprovalForecast(platform: .ios, app: app, roots: [app.path], planID: plan, steps: node + [step("ios.runtime.install", "install", runtime())])
    }

    @Test("allowing a folder approves only the installs that were shown with it and this folder's dependencies")
    func allowedAhead() throws {
        let forecast = try forecast(), folder = try FolderIdentity(directory: repo.root).path
        let node = step("tools.node", "install", tool())
        #expect(forecast.covers(try plan([node])))
        #expect(forecast.covers(try plan([node, align("dependencies.node", "yarn install", folder + "/node_modules"), step("xcode", "license")])))
        #expect(!forecast.covers(try plan([step("tools.node", "install", tool(revision: "22.23.3"))])))
        #expect(!forecast.covers(try plan([node, step("tools.ruby", "install", tool("ruby"))])))
        #expect(!forecast.covers(try plan([align("dependencies.node", "yarn install", "/elsewhere/node_modules")])))
        // A command that waits for Node is in the same approval, so its place counts as well, also behind a link.
        let locked = files(["yarn.lock": "1", "Gemfile.lock": "1"]), outside = try FixtureRepo()
        try FileManager.default.createSymbolicLink(at: repo.url("linked"), withDestinationURL: outside.root)
        let modules = waiting("dependencies.node", "yarn install --frozen-lockfile", folder + "/node_modules")
        for (place, isCovered) in [(folder + "/vendor/bundle", true), (outside.root.path, false), (folder + "/linked/gems", false), ("/store/node/22.23.2/gems", true)] {
            let gems = waiting("dependencies.gems", "bundle install", place)
            #expect(forecast.covers(try plan([node, modules, gems], files: locked)) == isCovered, Comment(rawValue: place))
            #expect(forecast.covers(try plan([align(gems.id, "bundle install", place)])) == isCovered, Comment(rawValue: place))
        }
        #expect(!forecast.covers(try plan([node], folder: outside.root)))
        #expect(forecast.applies(to: try plan([node])))
        #expect(try !self.forecast(after: "other").applies(to: try plan([node])))
    }

    @Test("a runtime that the approval installs leaves no task for the person", arguments: [false, true])
    func runtimeLeadsOn(_ isExpected: Bool) throws {
        func resources(_ reason: String) -> PreparationStep {
            PreparationStep(id: "ios.resources", platform: .ios, kind: "provider", target: "CoreSimulator", observed: reason, required: nil,
                            source: CheckSource(origin: "iOS preparation"), command: nil, remediation: Remediation(summary: reason))
        }
        let device = resources("The runtime's supported device types are unknown or do not match its observed identity")
        let check = step("ios.simulator.runtime", "provider"), node = step("tools.node", "install", tool())
        let made = try plan(isExpected ? [node, check] : [step("ios.runtime.install", "install", runtime()), check, device])
        let shown = EnvironmentInstallPlan(made, forecast: isExpected ? try forecast(after: "p") : nil)
        #expect(shown.humanSteps.isEmpty)
        #expect(shown.leadsToRun)
        // Without the runtime in it both stay, and so does another reason.
        #expect(EnvironmentInstallPlan(try plan([node, check, device])).manualCount == 2)
        let taken = resources("A Simulator already uses the planned name.")
        #expect(EnvironmentInstallPlan(try plan([step("ios.runtime.install", "install", runtime()), taken])).manualCount == 1)
    }

    @Test("an install that was shown beside the plan needs no second approval, and its device follows")
    func expectedInstall() throws {
        let node = step("tools.node", "install", tool()), runtime = step("ios.runtime.install", "install", runtime())
        let approved = try plan([node]), later = try plan([runtime])
        #expect(!ApprovalScope(approved, trustsRepository: true, environment: Self.environment).covers(later, completed: ["tools.node"]))
        let scope = ApprovalScope(approved, trustsRepository: true, environment: Self.environment, forecast: try forecast(after: "p"))
        #expect(scope.covers(later, completed: ["tools.node"]))
        #expect(!scope.covers(later, completed: ["tools.node", "ios.runtime.install"]))
        #expect(scope.followUps.count == 1)
        let shown = EnvironmentInstallPlan(approved, forecast: try forecast(after: "p"))
        #expect(shown.installs.map(\.id) == ["tools.node"] && shown.expected.map(\.id) == ["ios.runtime.install"])
        #expect(GUIText.approvalScope(shown) == "승인하면 도구 1개 설치 · 이어서 설치 1개 · 이어서 할 일 1개만 합니다.")
        // One that was made for another plan says nothing about this one.
        #expect(EnvironmentInstallPlan(approved, forecast: try forecast(after: "other")).expected.isEmpty)
    }

    private func files(_ values: [String: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: values.map { (repo.url($0.key).path, $0.value) })
    }

    private func plan(_ steps: [PreparationStep], folder: URL? = nil, app: String = ".", kind: String = "react-native",
                      files: [String: String]? = nil, checks: [PreparationStep] = [], installed: [String: Bool] = [:]) throws -> PreparationPlan {
        PreparationPlan(id: "p", project: try FolderIdentity(directory: folder ?? repo.root), app: app, projectKind: kind, platforms: [PreparationPlatform(platform: .ios, state: "waiting-manual", checks: checks)],
                        steps: steps, files: files ?? self.files(["yarn.lock": "1"]), installed: installed)
    }

    private func step(_ id: String, _ kind: String, _ installation: InstallationMetadata? = nil) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: kind, target: "/target/\(id)", observed: nil, required: nil,
                        source: CheckSource(origin: "test"), command: nil, remediation: nil, installation: installation)
    }

    private func align(_ id: String, _ command: String, _ target: String, origin: String = "lock") -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: "align", target: target, observed: nil, required: nil,
                        source: CheckSource(origin: origin), command: command, remediation: nil)
    }

    private func waiting(_ id: String, _ command: String, _ target: String) -> PreparationStep {
        PreparationStep(id: id, platform: nil, kind: "migration", target: target, observed: nil, required: nil,
                        source: CheckSource(origin: "lock"), command: command, remediation: nil)
    }

    private func tool(_ name: String = "node", revision: String = "22.23.2", url: String = "https://example.com/tool.tar.gz",
                      checksum: String = String(repeating: "a", count: 64), size: Int64 = 10, destination: String? = nil) -> InstallationMetadata {
        InstallationMetadata(package: "tools.\(name)", revision: revision, destination: URL(fileURLWithPath: destination ?? "/store/\(name)/\(revision)"),
            resourceRoot: URL(fileURLWithPath: "/store"),
            artifact: InstallationArtifact(url: URL(string: url)!, checksumAlgorithm: "sha256", checksum: checksum, size: size),
            requiredFile: "bin/\(name)", executable: true)
    }

    private func runtime() -> InstallationMetadata {
        let root = URL(fileURLWithPath: "/Library/Developer/CoreSimulator")
        let pin = IOSRuntimePin(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-0", version: "27.0", build: "24A434", architecture: "arm64",
            assetIdentifier: "asset", downloadSize: 12, catalogURL: URL(string: "https://example.com/index")!, catalogSHA256: "",
            developerDirectory: "/test/Xcode", xcodeVersion: "27.0", xcodeBuild: "18A100", existingDeviceIDs: [], deviceSet: URL(fileURLWithPath: "/home/Devices"))
        return InstallationMetadata(package: "ios.runtime", revision: pin.build, destination: root, resourceRoot: root, managed: .iosRuntime(pin), requiredFile: "")
    }

    private func simulator(type: String, runtime: String, version: String, build: String, architecture: String, xcodeBuild: String, deviceSet: String) -> InstallationMetadata {
        let request = IOSSimulatorRequest(name: "iPhone 17 - Runstir - iOS \(version)", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.\(type)",
            runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.\(runtime)", runtimeVersion: version, runtimeBuild: build, architecture: architecture,
            developerDirectory: "/test/Xcode", xcodeVersion: "27.0", xcodeBuild: xcodeBuild, deviceSet: URL(fileURLWithPath: deviceSet))
        return InstallationMetadata(package: "ios.simulator", revision: build, destination: request.deviceSet, resourceRoot: request.deviceSet,
                                    managed: .iosSimulator(request), requiredFile: "")
    }
}
