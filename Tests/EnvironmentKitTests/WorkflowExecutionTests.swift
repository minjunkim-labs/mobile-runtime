import Core
import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("shared CLI and GUI RN workflows")
struct WorkflowExecutionTests {
    @Test("GUI inspection exposes iOS choices before any build or runtime change")
    func inspectTargets() async throws {
        let repo = try iosProject()
        let runner = try iosUpRunner(repo)
        let input = ProjectInspectionInput(directory: repo.root, environment: [:])
        let result = try await EnvironmentInspection.run(input: input, runner: runner, includeTargets: true)
        let targets = try #require(result.targets)
        #expect(targets.schemes == ["MyApp"])
        #expect(targets.configurations == ["Debug", "Release"])
        #expect(targets.devices.map(\.id) == ["A"])
        #expect(targets.scheme == "MyApp")
        #expect(targets.configuration == "Debug")
        #expect(runner.log.spawned.isEmpty)
        #expect(!runner.log.all.contains { command in
            command.arguments.contains { ["build", "install", "launch", "boot", "bootstatus"].contains($0) }
        })
        let document = try #require(JSONSerialization.jsonObject(with: Data(try result.document(toolVersion: "test").encoded().utf8)) as? [String: Any])
        #expect(document["targets"] == nil)
    }

    @Test("RN manual build/up preserves selection and execution while skipping installers", arguments: [WorkflowKind.build, .up])
    func manuallyPreparedDependencies(_ kind: WorkflowKind) async throws {
        let repo = try iosProject()
        var runner = kind == .build ? try iosRunner(repo) : try iosUpRunner(repo)
        runner.responses.removeValue(forKey: "yarn install --frozen-lockfile")
        let result = await WorkflowExecution.run(kind, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:]), preparedDependencies: true), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == 0, Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(result.up?.stages.first { $0.id == "dependencies" }?.status == .skipped)
        #expect(result.operation.preparedDependencies == true)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        let document = try #require(JSONSerialization.jsonObject(with: Data(try result.encoded(toolVersion: "test").utf8)) as? [String: Any])
        #expect((document["operation"] as? [String: Any])?["preparedDependencies"] as? Bool == true)
    }

    @Test("manual dependencies never apply to down or native frameworks", arguments: ["down", "flutter-down", "native-ios", "native-android"])
    func manualModeScope(_ target: String) async throws {
        let repo = try FixtureRepo()
        if target == "flutter-down" {
            try repo.write("pubspec.yaml", "name: fixture\ndependencies:\n  flutter:\n    sdk: flutter\n")
            try repo.directory("ios")
        } else if target == "native-ios" {
            try repo.write("App.xcodeproj/project.pbxproj", "// native project fixture")
        } else if target == "native-android" {
            try repo.write("settings.gradle.kts", "include(\":app\")")
            try repo.write("gradlew", "#!/bin/sh\n")
        } else {
            try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
            try repo.directory("ios")
        }
        let runner = FakeProcessRunner()
        let result = await WorkflowExecution.run(target.hasSuffix("down") ? .down : .build,
            input: WorkflowInput(project: ProjectInspectionInput(directory: repo.root, environment: [:]),
                preparedDependencies: true), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == 1)
        #expect((result.up?.failure?.message ?? result.down?.failure?.message)?.contains("--prepared-dependencies는 React Native·Flutter build/up에서만 사용할 수 있습니다") == true)
        #expect(runner.log.all.isEmpty)
    }

    @Test("an unmet exact tool declaration blocks build and up before dependency or build changes", arguments: [WorkflowKind.build, .up])
    func unmetToolDeclaration(_ kind: WorkflowKind) async throws {
        let repo = try iosProject()
        try repo.write(".tool-versions", "nodejs 24.14.0\n")
        let runner = kind == .build ? try iosRunner(repo) : try iosUpRunner(repo)
        let result = await WorkflowExecution.run(kind, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == 1)
        #expect(result.up?.context.validation?.checks.contains { $0.id == "tools.node" && $0.status == .error } == true)
        #expect(!runner.log.all.contains { $0.arguments.contains("install") || $0.arguments.contains("build") || $0.executable == "curl" })
    }
    @Test("dual-platform app needs selection before any subprocess or mutation")
    func missingPlatform() async throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.76.5"}}"#)
        try repo.directory("ios")
        try repo.directory("android")
        let runner = FakeProcessRunner()
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "needs-selection")
        #expect(result.operation.requiredInput == ["--platform"])
        #expect(result.operation.selection?.selected?.id == ".")
        #expect(runner.log.all.isEmpty)
    }

    @Test("one iOS app builds a generic Simulator artifact without boot, install or launch")
    func genericBuild() async throws {
        let repo = try iosProject()
        let runner = try iosRunner(repo)
        let events = EventLog()
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner, onEvent: { events.append($0) })
        #expect(result.exitCode == 0, Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(result.operation.state == "succeeded")
        #expect(result.operation.scheme == "MyApp")
        #expect(result.operation.device == nil)
        #expect(result.up?.stages.map(\.id) == ["validate", "dependencies", "build"])
        #expect(!runner.log.all.contains { $0.arguments.contains("bootstatus") || ($0.executable == "xcrun" && ($0.arguments.contains("install") || $0.arguments.contains("launch"))) })
        #expect(runner.log.spawned.isEmpty)
        #expect(events.all.map(\.sequence) == Array(1...events.all.count))
        #expect(Set(events.all.map(\.operationId)) == [result.operation.id])
        let data = Data(try result.encoded(toolVersion: "test").utf8)
        let document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(document["command"] as? String == "build")
        #expect(document["schemaVersion"] as? Int == 1)
        #expect(document["result"] != nil)
        #expect(document["stages"] != nil)
        #expect(document["operation"] != nil)
    }

    @Test("an explicit RN build destination does not boot or take an app runtime lease")
    func selectedBuild() async throws {
        let repo = try iosProject()
        var runner = try iosUpRunner(repo)
        runner.responses["xcrun simctl list devices -j"] = .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone A","udid":"A","state":"Shutdown","isAvailable":true}]}}"#)
        runner.responses["xcrun simctl bootstatus A -b"] = .ok("")
        let leases = temporaryLeases()
        let device = try leases.acquire([.device(.ios, "A")], owner: LeaseOwner(
            operationId: "other-app", command: "up", project: "/other-app"))
        defer { device.release() }
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: leases)
        #expect(result.exitCode == 0, Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(result.operation.device == "A")
        let build = try #require(runner.log.all.first { $0.arguments.last == "build" })
        #expect(build.arguments.contains("platform=iOS Simulator,id=A"))
        #expect(!build.arguments.contains("ONLY_ACTIVE_ARCH=YES"))
        #expect(!runner.log.all.contains { $0.executable == "xcrun" && ($0.arguments.contains("bootstatus") || $0.arguments.contains("boot") || $0.arguments.contains("install") || $0.arguments.contains("launch")) })
        #expect(runner.log.spawned.isEmpty)
    }

    @Test("several Simulator identities need an explicit device before dependencies")
    func missingDevice() async throws {
        let repo = try iosProject()
        var runner = try iosRunner(repo)
        runner.responses["xcrun simctl list devices -j"] = .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone A","udid":"A","state":"Booted","isAvailable":true},{"name":"iPhone B","udid":"B","state":"Shutdown","isAvailable":true}]}}"#)
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "needs-selection")
        #expect(result.operation.requiredInput == ["--device"])
        #expect(result.operation.devices.map(\.id) == ["A", "B"])
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        #expect(runner.log.spawned.isEmpty)
    }

    @Test("workspace-only apps confirm Debug from effective Xcode settings")
    func workspaceOnlyBuild() async throws {
        let repo = try iosProject(workspaceOnly: true)
        let runner = try iosRunner(repo, workspaceOnly: true)
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner)
        #expect(result.exitCode == 0)
        #expect(result.operation.configuration == "Debug")
        #expect(result.up?.stages.map(\.id) == ["validate", "dependencies", "build"])
    }

    @Test("a workspace cannot accept an invalid configuration that Xcode silently resolves to Release")
    func workspaceInvalidConfiguration() async throws {
        let repo = try iosProject(workspaceOnly: true)
        var runner = try iosRunner(repo, workspaceOnly: true)
        let command = "xcodebuild -showBuildSettings -json -workspace \(repo.url("ios/MyApp.xcworkspace").path) -scheme MyApp -configuration Missing -destination generic/platform=iOS Simulator -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        runner.responses[command] = .ok(#"[{"target":"MyApp","buildSettings":{"CONFIGURATION":"Release"}}]"#)
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:]), configuration: "Missing"), runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.configurations == ["Release"])
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
    }

    @Test("invalid scheme and cross-platform selectors stop before dependency changes")
    func invalidSelectors() async throws {
        let repo = try iosProject()
        let runner = try iosRunner(repo)
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), scheme: "Wrong"), runner: runner)
        #expect(result.exitCode == 1)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        let unused = FakeProcessRunner()
        let wrongPlatform = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:]), module: ":app"), runner: unused)
        #expect(wrongPlatform.exitCode == 1)
        #expect(unused.log.all.isEmpty)
    }

    @Test("invalid and unsupported port inputs stop before any subprocess")
    func unsupportedPort() async throws {
        let repo = try iosProject()
        for port in [-1, 0, 65536, 8081, 8097] {
            let runner = FakeProcessRunner()
            let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
                directory: repo.root, environment: [:]), port: port), runner: runner, leases: temporaryLeases())
            #expect(result.exitCode == 1)
            #expect(result.operation.nextAction?.contains("port") == true)
            #expect(runner.log.all.isEmpty)
        }
    }

    @Test("omitting the port preserves legacy native inputs without requiring explicit forwarding support")
    func omittedPort() async throws {
        let repo = try iosProject()
        let runner = try iosUpRunner(repo)
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: ["RCT_METRO_PORT": "8097"])), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == 0)
        #expect(result.operation.port == 8081)
        #expect(!runner.log.all.contains { $0.arguments.contains(where: { $0.hasPrefix("RCT_METRO_PORT=") }) })
        #expect(runner.log.all.contains { $0.description == "xcrun simctl launch A com.test.MyApp" })
        #expect(!runner.log.all.contains { $0.arguments.contains("-RCT_jsLocation") })
    }

    @Test("another project's server on an earlier port holds back a typed port, not one that the window chose", arguments: [false, true])
    func earlierPort(chosen: Bool) async throws {
        let repo = try iosProject(), logs = RunLogs(project: repo.root)
        try logs.recordMetroPort(8097)
        var runner = try iosUpRunner(repo)
        runner.responses["curl -s -i -m 2 http://localhost:8097/status"] = .ok(MetroStatus.running(projectRoot: URL(fileURLWithPath: "/another-project")))
        var input = WorkflowInput(project: ProjectInspectionInput(directory: repo.root, environment: [:]))
        input.choosesPort = chosen
        let result = await WorkflowExecution.run(.up, input: input, runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == (chosen ? 0 : 1), Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(try logs.metroPort() == (chosen ? 8081 : 8097))
        #expect(!runner.log.all.contains { $0.executable == "kill" })
    }

    @Test("a window's port replaces one that a server of another folder uses, and not one that may be this project's", arguments: [
        ("/elsewhere", true), ("/", true), ("", false), (nil, false), (#"/\xea\xb0\x9c/app"#, false),
    ] as [(String?, Bool)])
    func otherServerOnEarlierPort(folder: String?, replaced: Bool) async throws {
        let repo = try iosProject(), logs = RunLogs(project: repo.root)
        try logs.recordMetroPort(8097)
        var runner = try iosUpRunner(repo)
        runner.responses["curl -s -i -m 2 http://localhost:8097/status"] = .ok("HTTP/1.1 404 Not Found\r\n\r\n")
        runner.responses["lsof -nP -iTCP:8097 -sTCP:LISTEN -t"] = .ok("9001\n")
        // An empty name stands for the project's own folder, nil for a process that cannot be read.
        let place = folder.map { $0.isEmpty ? repo.root.path : $0 }
        runner.responses["lsof -a -p 9001 -d cwd -Fn"] = if let place { .ok("p9001\nfcwd\nn\(place)\n") } else { .failed(1, "") }
        var input = WorkflowInput(project: ProjectInspectionInput(directory: repo.root, environment: [:]))
        input.choosesPort = true
        let result = await WorkflowExecution.run(.up, input: input, runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == (replaced ? 0 : 1), Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(try logs.metroPort() == (replaced ? 8081 : 8097))
        #expect(!runner.log.all.contains { $0.executable == "kill" })
    }

    @Test("a window's port does not replace one whose user is unknown")
    func unknownEarlierPort() async throws {
        let repo = try iosProject(), logs = RunLogs(project: repo.root)
        try logs.recordMetroPort(8097)
        var runner = try iosUpRunner(repo)
        runner.responses["curl -s -i -m 2 http://localhost:8097/status"] = .failed(28, "timed out")
        runner.responses["curl -s -i -m 8 http://localhost:8097/status"] = .failed(28, "timed out")
        runner.responses["lsof -nP -iTCP:8097 -sTCP:LISTEN -t"] = .failed(1, "")
        var input = WorkflowInput(project: ProjectInspectionInput(directory: repo.root, environment: [:]))
        input.choosesPort = true
        let result = await WorkflowExecution.run(.up, input: input, runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == 1)
        #expect(try logs.metroPort() == 8097)
    }

    @Test("the shared input forwards every explicit RN endpoint and preserves it after build failure", arguments: [false, true], [8081, 8097])
    func selectedPort(buildFails: Bool, port: Int) async throws {
        let repo = try iosProject()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"},"scripts":{"start":"react-native start"}}"#)
        try repo.write("node_modules/react-native/React-Core.podspec", "RCT_METRO_PORT=${RCT_METRO_PORT}")
        try repo.write("node_modules/react-native/React/Base/RCTBundleURLProvider.mm", "RCT_jsLocation stringForKey:kRCTJsLocationKey")
        let base = try iosUpRunner(repo)
        let settings = "-project \(repo.url("ios/MyApp.xcodeproj").path) -scheme MyApp -configuration Debug -destination platform=iOS Simulator,id=A -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        var runner = base
        runner.responses["xcodebuild \(settings) RCT_METRO_PORT=\(port) build"] = buildFails
            ? .failed(1, "error: controlled build failure") : base.responses["xcodebuild \(settings) build"]
        runner.responses["xcodebuild -showBuildSettings -json \(settings) RCT_METRO_PORT=\(port)"] = base.responses["xcodebuild -showBuildSettings -json \(settings)"]
        runner.responses["curl -s -i -m 2 http://localhost:\(port)/status"] = .ok(MetroStatus.running(projectRoot: repo.root))
        runner.responses["xcrun simctl launch A com.test.MyApp -RCT_jsLocation localhost:\(port)"] = .ok("com.test.MyApp: 3538")
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: ["RCT_METRO_PORT": "8097"]), port: port), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == (buildFails ? 1 : 0), Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(result.operation.port == port)
        #expect(result.deviceApp == (buildFails ? nil : "com.test.MyApp"))
        #expect(result.up?.context.metro?.port == port)
        #expect(try RunLogs(project: repo.root).metroPort() == port)
        #expect(runner.log.all.contains { $0.arguments.contains("RCT_METRO_PORT=\(port)") && $0.arguments.last == "build" })
        #expect(runner.log.all.filter { $0.executable == "curl" }.allSatisfy { $0.arguments.last == "http://localhost:\(port)/status" })
        #expect(runner.log.all.contains { $0.arguments.suffix(2) == ["-RCT_jsLocation", "localhost:\(port)"] } == !buildFails)
        let json = try #require(JSONSerialization.jsonObject(with: Data(result.encoded(toolVersion: "test").utf8)) as? [String: Any])
        #expect((json["operation"] as? [String: Any])?["port"] as? Int == port)
        if buildFails {
            let downRunner = FakeProcessRunner(responses: [
                "curl -s -i -m 2 http://localhost:\(port)/status": .ok(MetroStatus.running(projectRoot: URL(fileURLWithPath: "/another-project"))),
            ])
            let down = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
                directory: repo.root, environment: [:])), runner: downRunner, leases: temporaryLeases())
            #expect(down.exitCode == 0) // ADR-0007 keeps another project's server as a non-error blocked item.
            #expect(down.down?.items.first(where: { $0.id == "metro" })?.status == .blocked)
            #expect(down.operation.port == port)
            #expect(downRunner.log.all.map(\.description) == ["curl -s -i -m 2 http://localhost:\(port)/status"])
            #expect(try RunLogs(project: repo.root).metroPort() == port)
        }
    }

    // What the start script is given is `MetroStageTests`' to see: it is the same `--port` for every script.
    @Test("a chosen port is let through to an app with Expo whose start script is Expo's or React Native's own (#547)", arguments: [
        ("expo start", true), (" expo start\n", true), ("react-native start", true), ("expo start --dev-client", false), ("node server.js", false),
    ] as [(String, Bool)])
    func expoPort(start: String, forwards: Bool) async throws {
        let repo = try iosProject(), port = 8097
        let manifest: [String: Any] = ["dependencies": ["expo": "~54.0.0", "react-native": "0.81.0"], "scripts": ["start": start]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: repo.url("package.json"))
        try repo.write("node_modules/react-native/React-Core.podspec", "RCT_METRO_PORT=${RCT_METRO_PORT}")
        try repo.write("node_modules/react-native/React/Base/RCTBundleURLProvider.mm", "RCT_jsLocation stringForKey:kRCTJsLocationKey")
        let base = try iosUpRunner(repo)
        let settings = "-project \(repo.url("ios/MyApp.xcodeproj").path) -scheme MyApp -configuration Debug -destination platform=iOS Simulator,id=A -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        var runner = forwards ? base : FakeProcessRunner()
        if forwards {
            runner.responses["xcodebuild \(settings) RCT_METRO_PORT=\(port) build"] = base.responses["xcodebuild \(settings) build"]
            runner.responses["xcodebuild -showBuildSettings -json \(settings) RCT_METRO_PORT=\(port)"] = base.responses["xcodebuild -showBuildSettings -json \(settings)"]
            runner.responses["curl -s -i -m 2 http://localhost:\(port)/status"] = .ok(MetroStatus.running(projectRoot: repo.root))
            runner.responses["xcrun simctl launch A com.test.MyApp -RCT_jsLocation localhost:\(port)"] = .ok("com.test.MyApp: 3538")
        }
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:]), port: port), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode == (forwards ? 0 : 1), Comment(rawValue: result.up?.failure?.message ?? result.operation.nextAction ?? ""))
        if forwards {
            #expect(result.up?.context.metro?.port == port)
            #expect(runner.log.all.contains { $0.arguments.contains("RCT_METRO_PORT=\(port)") && $0.arguments.last == "build" })
            #expect(runner.log.all.contains { $0.arguments.suffix(2) == ["-RCT_jsLocation", "localhost:\(port)"] })
        } else {
            // The way out that is named is one that this project can take.
            #expect(result.operation.nextAction?.contains("standard expo start or react-native start script") == true)
            #expect(GUIText.projectText(result.operation.nextAction ?? "").contains("expo start나 react-native start를 쓰거나"))
            #expect(runner.log.all.isEmpty)
        }
    }

    @Test("down acquires the recorded selected endpoint and preserves another client's lease")
    func recordedPortConflict() async throws {
        let repo = try iosProject()
        try RunLogs(project: repo.root).recordMetroPort(8097)
        let leases = temporaryLeases()
        let other = LeaseOwner(operationId: "other-window", command: "up", project: "/other")
        let held = try leases.acquire([.port(8097)], owner: other)
        defer { held.release() }
        let runner = FakeProcessRunner()
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.conflict?.key == .port(8097))
        #expect(result.operation.conflict?.owner == other)
        #expect(runner.log.all.isEmpty)
    }

    @Test("an invalid recorded endpoint blocks down without falling back to the legacy server")
    func unreadablePortPreservesResources() async throws {
        let repo = try iosProject()
        let logs = RunLogs(project: repo.root)
        _ = logs.write("not a port", to: "metro-port-ios")
        let runner = FakeProcessRunner()
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner, leases: temporaryLeases())
        #expect(result.exitCode != 0)
        #expect(runner.log.all.isEmpty)
        #expect(try String(contentsOf: try logs.url("metro-port-ios"), encoding: .utf8) == "not a port")
    }

    @Test("a project without Debug requires configuration before dependency changes")
    func missingDebugConfiguration() async throws {
        let repo = try iosProject()
        var runner = try iosRunner(repo)
        runner.responses["xcodebuild -list -json -project \(repo.url("ios/MyApp.xcodeproj").path)"] = .ok(#"{"project":{"schemes":["MyApp"],"configurations":["Release","Development"]}}"#)
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "needs-selection")
        #expect(result.operation.requiredInput == ["--configuration"])
        #expect(result.operation.configuration == nil)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
    }

    @Test("cancelled operation produces exit 130 and one correlated final event")
    func cancellation() async throws {
        let repo = try iosProject()
        let runner = FakeProcessRunner()
        let events = EventLog()
        let task = Task {
            await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
                directory: repo.root, environment: [:])), runner: runner, onEvent: { events.append($0) })
        }
        task.cancel()
        let result = await task.value
        #expect(result.exitCode == 130)
        #expect(result.operation.state == "cancelled")
        #expect(events.all.last?.kind == "cancelled")
        #expect(events.all.last?.operationId == result.operation.id)
        #expect(runner.log.spawned.isEmpty)
    }

    @Test("infrastructure failure keeps exit 2 and command-specific public fields")
    func infrastructureFailure() async throws {
        let repo = try iosProject()
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: FakeProcessRunner())
        #expect(result.exitCode == 2)
        #expect(result.operation.state == "failed")
        #expect(result.up?.failure != nil)
        #expect(result.up?.stages.isEmpty == true)
    }

    @Test("a folder held by another client stops build before changes and names the owner")
    func folderConflict() async throws {
        let repo = try iosProject()
        let runner = try iosRunner(repo)
        let leases = temporaryLeases()
        let gui = LeaseOwner(operationId: "gui-1", command: "up", project: repo.root.path)
        let held = try leases.acquire([.folder(try FolderIdentity(directory: repo.root))], owner: gui)
        let result = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "failed")
        #expect(result.operation.conflict?.owner == gui)
        #expect(result.up?.failure?.message.contains("held by up operation gui-1") == true)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        held.release()
        let retry = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:])), runner: try iosRunner(repo), leases: leases)
        #expect(retry.exitCode == 0)
        _ = try leases.acquire([.folder(try FolderIdentity(directory: repo.root))], owner: gui)
    }

    @Test("separate working folders build concurrently while their aliases share one mutation lease")
    func independentWorkingFolders() async throws {
        let first = try iosProject()
        let second = try iosProject()
        // Both worktree markers refer to the same repository; identity remains the working folder.
        let common = first.url("common.git")
        try FileManager.default.moveItem(at: first.url(".git"), to: common)
        try FileManager.default.moveItem(at: second.url(".git"), to: second.url("original.git"))
        try first.write(".git", "gitdir: \(common.path)/worktrees/first\n")
        try second.write(".git", "gitdir: \(common.path)/worktrees/second\n")
        let alias = first.root.deletingLastPathComponent().appendingPathComponent("alias-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: first.root)
        defer { try? FileManager.default.removeItem(at: alias) }
        let leases = temporaryLeases()
        let firstEvents = EventLog()
        let secondEvents = EventLog()
        let gate = BuildGate()
        let firstRunner = PausedBuildRunner(base: try iosRunner(first), gate: gate)
        let firstInput = WorkflowInput(project: ProjectInspectionInput(directory: first.root, environment: [:]))
        let running = Task {
            await WorkflowExecution.run(.build, input: firstInput, runner: firstRunner, leases: leases,
                onEvent: { firstEvents.append($0) })
        }
        await gate.waitForEntry()
        let aliasRunner = try iosRunner(first)
        let duplicate = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: alias, environment: [:])), runner: aliasRunner, leases: leases)
        #expect(duplicate.operation.conflict?.key == .folder(try FolderIdentity(directory: first.root)))
        #expect(!aliasRunner.log.all.contains { $0.arguments.contains("build") || $0.arguments.contains("install") })
        let independent = await WorkflowExecution.run(.build, input: WorkflowInput(project: ProjectInspectionInput(
            directory: second.root, environment: [:])), runner: try iosRunner(second), leases: leases,
            onEvent: { secondEvents.append($0) })
        #expect(independent.exitCode == 0)
        #expect(await !gate.timedOut)
        await gate.release()
        let completed = await running.value
        #expect(completed.exitCode == 0)
        #expect(completed.operation.id != independent.operation.id)
        #expect(Set(firstEvents.all.map(\.operationId)) == [completed.operation.id])
        #expect(Set(secondEvents.all.map(\.operationId)) == [independent.operation.id])
        #expect(completed.up?.context.buildLog != independent.up?.context.buildLog)
        #expect(completed.operation.selection?.selected?.app != independent.operation.selection?.selected?.app)
    }

    @Test("an app another project left running blocks up on that device; no automatic switch")
    func liveAppConflict() async throws {
        let repo = try iosProject()
        var runner = try iosRunner(repo)
        runner.responses["xcrun simctl list devices -j"] = .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone A","udid":"A","state":"Booted","isAvailable":true},{"name":"iPhone B","udid":"B","state":"Shutdown","isAvailable":true}]}}"#)
        runner.responses["xcrun simctl spawn A launchctl list"] = .ok("PID\tStatus\tLabel\n4242\t0\tUIKitApplication:com.other.App[a1b2][rb-legacy]\n")
        let leases = temporaryLeases()
        let other = LeaseOwner(operationId: "cli-1", command: "up", project: "/work/other")
        try leases.record(ResourceClaim(device: .device(.ios, "A"), platform: .ios, handle: "A", appID: "com.other.App", owner: other))
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.device == "A")
        #expect(result.operation.conflict?.owner == other)
        #expect(result.operation.conflict?.reason.contains("still running") == true)
        #expect(!runner.log.all.contains { $0.description == "yarn install --frozen-lockfile" })
        #expect(runner.log.spawned.isEmpty)
        // The failed up released its own keys; the other project's claim is preserved.
        _ = try leases.acquire([.device(.ios, "A"), .port(8081)], owner: other)
        await #expect(throws: ResourceConflict.self) {
            try await leases.check(device: .device(.ios, "A"), project: repo.root.path) { _ in .running("") }
        }
    }

    @Test("a finished up leaves a device claim that another project's up observes again")
    func upLeavesClaim() async throws {
        let repo = try iosProject()
        var runner = try iosRunner(repo)
        let destination = "-project \(repo.url("ios/MyApp.xcodeproj").path) -scheme MyApp -configuration Debug -destination platform=iOS Simulator,id=A -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        runner.responses["xcrun simctl list devices -j"] = .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone A","udid":"A","state":"Booted","isAvailable":true}]}}"#)
        runner.responses[MetroStatus.command] = .ok(MetroStatus.running(projectRoot: repo.root))
        runner.responses["xcodebuild \(destination) build"] = .ok("** BUILD SUCCEEDED **")
        runner.responses["xcodebuild -showBuildSettings -json \(destination)"] = .ok(#"[{"target":"MyApp","buildSettings":{"CONFIGURATION":"Debug","BUILT_PRODUCTS_DIR":"/test/build","FULL_PRODUCT_NAME":"MyApp.app","PRODUCT_BUNDLE_IDENTIFIER":"com.test.MyApp"}}]"#)
        runner.responses["xcrun simctl install A /test/build/MyApp.app"] = .ok("")
        runner.responses["xcrun simctl terminate A com.test.MyApp"] = .ok("")
        runner.responses["xcrun simctl launch A com.test.MyApp"] = .ok("com.test.MyApp: 3538")
        let leases = temporaryLeases()
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: leases)
        #expect(result.exitCode == 0, Comment(rawValue: result.up?.failure?.message ?? ""))
        #expect(result.operation.port == 8081)
        #expect(runner.log.all.contains { $0.description == MetroStatus.command })
        // The lease ended with the command; the app it launched still holds the device.
        let other = LeaseOwner(operationId: "other-up", command: "up", project: "/work/other")
        let lease = try leases.acquire([.device(.ios, "A"), .port(8081)], owner: other)
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await leases.check(device: .device(.ios, "A"), project: other.project) { claim in
                #expect(claim.handle == "A")
                return .running("pid 3538")
            }
        }
        #expect(conflict.key == .app(.ios, device: "A", appID: "com.test.MyApp"))
        #expect(conflict.owner?.operationId == result.operation.id)
        lease.release()
    }

    @Test("down respects another operation's device and port leases before teardown", arguments: [ResourceKey.device(.ios, "A"), .port(8081)])
    func downResourceConflict(key: ResourceKey) async throws {
        let repo = try iosProject()
        let logs = RunLogs(project: repo.root)
        defer { try? FileManager.default.removeItem(at: logs.directory) }
        #expect(InstallRecord(udid: "A", bundleId: "com.test.MyApp").write(to: logs) != nil)
        let leases = temporaryLeases()
        let other = LeaseOwner(operationId: "other-up", command: "up", project: "/work/other")
        let held = try leases.acquire([key], owner: other)
        defer { held.release() }
        let runner = try iosRunner(repo)
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.conflict?.owner == other)
        #expect(!runner.log.all.contains { $0.arguments.contains("terminate") || $0.executable == "kill" })
        #expect(result.down?.items.isEmpty == true)
    }

    @Test("stale down preserves another project's running or unobservable app", arguments: [true, false])
    func downClaimConflict(running: Bool) async throws {
        let repo = try iosProject()
        let logs = RunLogs(project: repo.root)
        defer { try? FileManager.default.removeItem(at: logs.directory) }
        #expect(InstallRecord(udid: "A", bundleId: "com.test.MyApp").write(to: logs) != nil)
        let leases = temporaryLeases()
        let other = LeaseOwner(operationId: "finished-up", command: "up", project: "/work/other")
        try leases.record(ResourceClaim(device: .device(.ios, "A"), platform: .ios,
            handle: "A", appID: "com.test.MyApp", owner: other))
        var runner = try iosRunner(repo)
        runner.responses["xcrun simctl spawn A launchctl list"] = running
            ? .ok("PID\tStatus\tLabel\n4242\t0\tUIKitApplication:com.test.MyApp[a1b2][rb-legacy]\n")
            : .failed(1, "Simulator observation failed")
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.conflict?.owner == other)
        #expect(!runner.log.all.contains { $0.arguments.contains("terminate") || $0.executable == "kill" })
        #expect(result.down?.items.isEmpty == true)
    }

    @Test("an up that fails before install leaves the device as it found it", arguments: [false, true])
    func failedUpRestoresReservation(earlierClaim: Bool) async throws {
        let repo = try iosProject()
        var runner = try iosUpRunner(repo)
        let build = runner.responses.keys.first { $0.hasPrefix("xcodebuild ") && $0.hasSuffix(" build") && $0.contains("id=A") }!
        runner.responses[build] = .failed(65, "compile failed")
        let leases = temporaryLeases()
        let device = ResourceKey.device(.ios, "A"), project = try FolderIdentity(directory: repo.root).path
        if earlierClaim {
            try leases.record(ResourceClaim(device: device, platform: .ios, handle: "A", appID: "com.test.MyApp",
                owner: LeaseOwner(operationId: "earlier-up", command: "up", project: project)))
        }
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: leases)
        #expect(result.exitCode == 1)
        #expect(result.operation.completed.contains("dependencies"))
        #expect(!runner.log.all.contains { $0.executable == "xcrun" && $0.arguments.contains("install") })
        // The app of an earlier run still holds the device. Without one another project can use it at once.
        #expect(try leases.claim(device: device, project: project)?.owner.operationId == (earlierClaim ? "earlier-up" : nil))
        var observed = 0
        try await leases.check(device: device, project: "/work/other") { _ in observed += 1; return .stopped }
        #expect(observed == (earlierClaim ? 1 : 0))
    }

    /// What `simctl spawn A launchctl list` says, whether the project's install record names A, and whether down releases it.
    enum Unfinished: CaseIterable {
        case shutDown, onlyApple, recordedAppGone, anotherApp, anotherAppBesideRecorded, recordedAppRunning, unreadable

        var launchctl: FakeProcessRunner.Response {
            func list(_ app: String) -> FakeProcessRunner.Response { .ok("PID\tStatus\tLabel\n4242\t0\tUIKitApplication:\(app)[a1b2][rb-legacy]\n") }
            return switch self {
            case .shutDown: .failed(149, "Process spawn via launchd failed because device is not booted.")
            case .onlyApple, .recordedAppGone: list("com.apple.mobilesafari")
            // It may be another app of the same workspace, which the record does not name.
            case .anotherApp, .anotherAppBesideRecorded: list("com.test.Second")
            case .recordedAppRunning: list("com.test.MyApp")
            case .unreadable: .failed(1, "Simulator observation failed")
            }
        }
        var isRecorded: Bool { [.recordedAppGone, .anotherAppBesideRecorded, .recordedAppRunning].contains(self) }
        var isReleased: Bool { [.shutDown, .onlyApple, .recordedAppGone].contains(self) }
    }

    @Test("down releases what an unfinished run reserved once nothing of that run can be running there", arguments: Unfinished.allCases)
    func downSettlesUnfinishedReservation(_ scenario: Unfinished) async throws {
        let repo = try iosProject(), logs = RunLogs(project: repo.root)
        defer { try? FileManager.default.removeItem(at: logs.directory) }
        if scenario.isRecorded { #expect(InstallRecord(udid: "A", bundleId: "com.test.MyApp").write(to: logs) != nil) }
        let leases = temporaryLeases(), device = ResourceKey.device(.ios, "A")
        let crashed = LeaseOwner(operationId: "crashed-up", command: "up", project: try FolderIdentity(directory: repo.root).path)
        try leases.reserve(device: device, owner: crashed)
        var runner = try iosUpRunner(repo)
        runner.responses[MetroStatus.command] = .failed(7, "")
        runner.responses["xcrun simctl spawn A launchctl list"] = scenario.launchctl
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: leases)
        #expect(result.exitCode == 0, Comment(rawValue: result.down?.toolFailures.joined(separator: "\n") ?? ""))
        let item = result.down?.items.first { $0.id == "ios.reservation" }
        #expect(item?.status == (scenario.isReleased ? .stopped : .unknown))
        #expect(leases.hold(on: device) == (scenario.isReleased ? nil : .unconfirmed(crashed)))
        // Only the recorded app is stopped.
        #expect(runner.log.all.filter { $0.arguments.contains("terminate") }.map(\.description)
            == (scenario.isRecorded ? ["xcrun simctl terminate A com.test.MyApp"] : []))
        #expect(!runner.log.all.contains { $0.arguments.contains("shutdown") || $0.executable == "kill" })
    }

    @Test("down leaves another project's reservation alone and does not list the Simulators for it")
    func downLeavesForeignReservation() async throws {
        let repo = try iosProject()
        let leases = temporaryLeases(), device = ResourceKey.device(.ios, "A")
        let other = LeaseOwner(operationId: "other-up", command: "up", project: "/work/other")
        try leases.reserve(device: device, owner: other)
        var runner = try iosUpRunner(repo)
        runner.responses[MetroStatus.command] = .failed(7, "")
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: leases)
        #expect(result.exitCode == 0)
        #expect(result.down?.items.contains { $0.id == "ios.reservation" } == false)
        #expect(leases.hold(on: device) == .unconfirmed(other))
        #expect(!runner.log.all.contains { $0.arguments.contains("simctl") })
    }

    @Test("a down that cannot list the Simulators says so and keeps the reservation")
    func downWithoutSimulatorList() async throws {
        let repo = try iosProject()
        let leases = temporaryLeases(), device = ResourceKey.device(.ios, "A")
        let crashed = LeaseOwner(operationId: "crashed-up", command: "up", project: try FolderIdentity(directory: repo.root).path)
        try leases.reserve(device: device, owner: crashed)
        var runner = try iosUpRunner(repo)
        runner.responses[MetroStatus.command] = .failed(7, "")
        runner.responses["xcrun simctl list devices -j"] = .failed(1, "CoreSimulatorService connection became invalid")
        let result = await WorkflowExecution.run(.down, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: leases)
        #expect(result.exitCode == 2)
        #expect(result.down?.items.first { $0.id == "metro" }?.status == .skipped)
        #expect(result.down?.items.first { $0.id == "ios.reservation" }?.status == .unknown)
        #expect(leases.hold(on: device) == .unconfirmed(crashed))
    }

    @Test("a failed build's result alone names the stage, the tool's sentence and the log, for CLI and GUI alike")
    func failedBuildSummary() async throws {
        let repo = try iosProject()
        var runner = try iosUpRunner(repo)
        let build = runner.responses.keys.first { $0.hasPrefix("xcodebuild ") && $0.hasSuffix(" build") && $0.contains("id=A") }!
        runner.responses[build] = .failed(65, "error: no such module 'React'")
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: temporaryLeases())
        let summary = try #require(FailureSummary(workflow: result))
        #expect(summary.kind == .failed)
        #expect(summary.stage == "build")
        #expect(summary.reason?.hasPrefix("the build failed") == true)
        #expect(summary.logs.first?.label == "빌드 로그")
        #expect(summary.logs.first?.path.hasSuffix("/build.log") == true)
        // The log row gives the path, so the summary does not repeat it; the operation keeps the whole sentence.
        #expect(summary.nextAction == nil)
        let log = try #require(summary.logs.first?.path)
        #expect(result.operation.nextAction?.contains(log) == true)
    }

    @Test("a final claim write failure preserves stages, app evidence and cancellation", arguments: [0, 1, 130])
    func claimWriteFailure(launchExit: Int) async throws {
        let repo = try iosProject()
        var runner = try iosUpRunner(repo)
        let launch = "xcrun simctl launch A com.test.MyApp"
        if launchExit == 130 { runner.failures[launch] = CancellationError() }
        else if launchExit != 0 { runner.responses[launch] = .failed(1, "launch failed") }
        let leases = temporaryLeases()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: leases.directory.path) }
        let result = await WorkflowExecution.run(.up, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios), device: "A"), runner: runner, leases: leases) { event in
                if event.stageId == "launch", event.state != "running" {
                    do { try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: leases.directory.path) }
                    catch { Issue.record("Could not inject claim write failure: \(error)") }
                }
            }
        #expect(result.exitCode == (launchExit == 130 ? 130 : 2))
        #expect(result.up?.context.product?.bundleIdentifier == "com.test.MyApp")
        #expect(result.up?.context.device?.udid == "A")
        #expect(result.operation.completed.contains("build"))
        #expect(result.operation.completed.contains("install"))
        #expect(result.operation.remaining.contains { $0.contains("Could not record the app claim") })
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await leases.check(device: .device(.ios, "A"), project: "/work/other") { _ in
                Issue.record("A failed final write must leave an unknown reservation")
                return .stopped
            }
        }
        #expect(conflict.owner?.operationId == result.operation.id)
    }

    @Test("up and build on a managed Expo app stop with the prebuild instructions before any target lookup", arguments: [WorkflowKind.build, .up])
    func managedExpoStopsWithPrebuild(_ kind: WorkflowKind) async throws {
        let repo = try iosProject(expoManaged: true)
        let runner = try iosRunner(repo)
        let result = await WorkflowExecution.run(kind, input: WorkflowInput(project: ProjectInspectionInput(
            directory: repo.root, environment: [:], platform: .ios)), runner: runner, leases: temporaryLeases())

        #expect(result.exitCode == 1)
        #expect(result.up?.failure?.remediation?.command == "cd \(repo.root.path) && npx expo prebuild")
        #expect(result.up?.failure?.message.contains("project.detected") == true)
        #expect(!FileManager.default.fileExists(atPath: repo.url("ios").path))
    }

    // Released with this test's suite instance, so no lease directory outlives the test.
    private let scratch = try! FixtureRepo()

    private func temporaryLeases() -> ResourceLeases {
        ResourceLeases(directory: scratch.url("leases-\(UUID().uuidString)"))
    }

    private func iosProject(workspaceOnly: Bool = false, expoManaged: Bool = false) throws -> FixtureRepo {
        let repo = try FixtureRepo()
        try repo.write("package.json", expoManaged
            ? #"{"dependencies":{"expo":"~54.0.0","react-native":"0.81.0"}}"# : #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try repo.write("yarn.lock", "")
        try repo.directory("node_modules")
        if !expoManaged { try repo.directory(workspaceOnly ? "ios/MyApp.xcworkspace" : "ios/MyApp.xcodeproj") }
        let node = try repo.write(".mobile/tool-fixtures/node", "fixture node")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
        return repo
    }

    private func iosRunner(_ repo: FixtureRepo, workspaceOnly: Bool = false) throws -> FakeProcessRunner {
        let target = workspaceOnly ? "-workspace \(repo.url("ios/MyApp.xcworkspace").path)" : "-project \(repo.url("ios/MyApp.xcodeproj").path)"
        let destination = "\(target) -scheme MyApp -configuration Debug -destination generic/platform=iOS Simulator -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        return FakeProcessRunner(responses: [
            "xcode-select -p": .ok("/test/Xcode"),
            "xcodebuild -version": .ok("Xcode 27.0\nBuild version 18A100"),
            "xcodebuild -checkFirstLaunchStatus": .ok(""),
            "xcrun simctl list runtimes -j": .ok(#"{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","name":"iOS 27.0","version":"27.0","isAvailable":true}]}"#),
            "node --version": .ok("v22.14.0"),
            "/usr/bin/which node": .ok(repo.url(".mobile/tool-fixtures/node").path),
            "\(repo.url(".mobile/tool-fixtures/node").path) --version": .ok("v22.14.0"),
            "yarn --version": .ok("1.22.22"),
            "yarn install --frozen-lockfile": .ok(""),
            "xcodebuild -list -json \(target)": .ok(workspaceOnly ? #"{"workspace":{"schemes":["MyApp"]}}"# : #"{"project":{"schemes":["MyApp"],"configurations":["Debug","Release"]}}"#),
            "xcodebuild \(destination) build": .ok("** BUILD SUCCEEDED **"),
            "xcodebuild -showBuildSettings -json \(destination)": .ok(#"[{"target":"MyApp","buildSettings":{"CONFIGURATION":"Debug","BUILT_PRODUCTS_DIR":"/test/build","FULL_PRODUCT_NAME":"MyApp.app","PRODUCT_BUNDLE_IDENTIFIER":"com.test.MyApp"}}]"#),
        ])
    }

    private func iosUpRunner(_ repo: FixtureRepo) throws -> FakeProcessRunner {
        var runner = try iosRunner(repo)
        let destination = "-project \(repo.url("ios/MyApp.xcodeproj").path) -scheme MyApp -configuration Debug -destination platform=iOS Simulator,id=A -derivedDataPath \(try RunLogs(project: repo.root).derivedDataDirectory.path)"
        runner.responses["xcrun simctl list devices -j"] = .ok(#"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone A","udid":"A","state":"Booted","isAvailable":true}]}}"#)
        runner.responses[MetroStatus.command] = .ok(MetroStatus.running(projectRoot: repo.root))
        runner.responses["xcodebuild \(destination) build"] = .ok("** BUILD SUCCEEDED **")
        runner.responses["xcodebuild -showBuildSettings -json \(destination)"] = .ok(#"[{"target":"MyApp","buildSettings":{"CONFIGURATION":"Debug","BUILT_PRODUCTS_DIR":"/test/build","FULL_PRODUCT_NAME":"MyApp.app","PRODUCT_BUNDLE_IDENTIFIER":"com.test.MyApp"}}]"#)
        runner.responses["xcrun simctl install A /test/build/MyApp.app"] = .ok("")
        runner.responses["xcrun simctl terminate A com.test.MyApp"] = .ok("")
        runner.responses["xcrun simctl launch A com.test.MyApp"] = .ok("com.test.MyApp: 3538")
        return runner
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [WorkflowEvent] = []
    func append(_ event: WorkflowEvent) { lock.withLock { events.append(event) } }
    var all: [WorkflowEvent] { lock.withLock { events } }
}

private actor BuildGate {
    private var entered = false
    private var released = false
    private(set) var timedOut = false

    func pause() async throws {
        entered = true
        let deadline = ContinuousClock.now + .seconds(30)
        while !released {
            guard ContinuousClock.now < deadline else {
                timedOut = true
                throw CocoaError(.userCancelled)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func waitForEntry() async {
        let deadline = ContinuousClock.now + .seconds(30)
        while !entered && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func release() { released = true }
}

private struct PausedBuildRunner: ProcessRunner {
    let base: FakeProcessRunner
    let gate: BuildGate

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        if command.executable == "xcodebuild", command.arguments.last == "build" { try await gate.pause() }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        try await base.spawnDetached(command, logFile: logFile)
    }
}
