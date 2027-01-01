import Core
import Foundation

public struct AndroidEnvironment: Sendable {
    public let values: [String: String]

    public init(values: [String: String] = ProcessInfo.processInfo.environment) {
        self.values = values
    }

    var home: URL? { values["HOME"].map(URL.init(fileURLWithPath:)) }
    var gradleHome: URL? {
        values["GRADLE_USER_HOME"].map(URL.init(fileURLWithPath:))
            ?? home?.appendingPathComponent(".gradle")
    }
    public var avdHome: URL? {
        values["ANDROID_AVD_HOME"].map(URL.init(fileURLWithPath:))
            ?? values["ANDROID_USER_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("avd") }
            ?? home?.appendingPathComponent(".android/avd")
    }

    /// Project workflows and the source-free app-file path read installed AVDs the same way.
    func avds(names: [String], sdk: URL) -> [AndroidAVD] {
        guard let avdHome else {
            return names.map {
                AndroidAVD(name: $0, apiLevel: nil, abi: nil, config: nil, systemImagePresent: false, systemImageDirectory: nil)
            }
        }
        return names.map { name in
            let pointer = avdHome.appendingPathComponent("\(name).ini")
            let pointerValues = FileManager.default.contents(atPath: pointer.path).map {
                AndroidDoctorContext.properties(String(decoding: $0, as: UTF8.self))
            } ?? [:]
            let directory = pointerValues["path"].map(URL.init(fileURLWithPath:))
                ?? avdHome.appendingPathComponent("\(name).avd")
            let config = directory.appendingPathComponent("config.ini")
            let values = FileManager.default.contents(atPath: config.path).map {
                AndroidDoctorContext.properties(String(decoding: $0, as: UTF8.self))
            } ?? [:]
            let image = values["image.sysdir.1"] ?? ""
            let imageDirectory = image.hasPrefix("/")
                ? URL(fileURLWithPath: image)
                : sdk.appendingPathComponent(image)
            let api = image.firstMatch(#"android-([0-9]+)"#).flatMap { Int($0[1]) }
                ?? values["target"].flatMap { $0.firstMatch(#"android-([0-9]+)"#) }.flatMap { Int($0[1]) }
            let abi = values["abi.type"] ?? image.firstMatch(#"/(arm64-v8a|x86_64|x86|armeabi-v7a)/?"#)?[1]
            return AndroidAVD(
                name: name,
                apiLevel: api,
                abi: abi,
                config: FileManager.default.fileExists(atPath: config.path) ? config : nil,
                directory: directory.standardizedFileURL.resolvingSymlinksInPath(),
                deviceProfile: values["hw.device.name"],
                systemImagePresent: !image.isEmpty
                    && FileManager.default.fileExists(atPath: imageDirectory.path),
                systemImageDirectory: image.isEmpty ? nil : imageDirectory
            )
        }
    }
}

struct AndroidPackageVersion: Sendable, Equatable {
    let value: String
    let origin: String
}

struct AndroidGradleWrapper: Sendable, Equatable {
    let version: SemanticVersion
    let versionText: String
    let distributionURL: String
    let distributionName: String
    let source: CheckSource
    let materialized: Bool
}

struct AndroidGradleModel: Sendable, Decodable, Equatable {
    struct Module: Sendable, Decodable, Equatable {
        struct Variant: Sendable, Decodable, Equatable {
            let name: String
            let debuggable: Bool
            let assembleTask: String?
            let installTask: String?
            let compileSdk: String?
            let minSdk: String?
            let targetSdk: String?
            let applicationId: String?
            let abiFilters: [String]?
            let apkDirectory: String?
            let mergedManifest: String?
        }

        let path: String
        let agpVersion: String?
        let compileSdk: String?
        let buildToolsVersion: String?
        var effectiveBuildToolsVersion: String? {
            AndroidCompatibility.effectiveBuildTools(declared: buildToolsVersion, agp: agpVersion)
        }
        let minSdk: String?
        let targetSdk: String?
        let ndkVersion: String?
        let cmakeVersion: String?
        let nativeBuildConfigured: Bool
        let cmakeConfigured: Bool?
        let ndkBuildConfigured: Bool?
        let toolchainJavaVersion: String?
        let sourceCompatibility: String?
        let targetCompatibility: String?
        let abiFilters: [String]
        let variants: [Variant]
    }

    let gradleVersion: String
    let daemonJavaVersion: String
    let daemonJavaVendor: String?
    let daemonJavaHome: String?
    let modules: [Module]
}

enum AndroidModelProbeOutcome: Sendable, Equatable {
    case model(AndroidGradleModel)
    case unavailable(String)
    case failure(String)
}

func androidAVDName(from output: String) -> String? {
    guard let line = output.split(whereSeparator: \.isNewline).first else { return nil }
    let name = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
}

/// Whether a recorded Emulator launcher PID is still alive; nil when `ps` cannot say.
/// Shared by `down` and the app-file boot wait.
func androidLauncherPresence(_ pid: Int32, runner: any ProcessRunner) async throws -> Bool? {
    let result = try await runner.run(
        ProcessCommand("ps", ["-p", "\(pid)", "-o", "pid="], timeout: .seconds(10))
    )
    guard result.standardError.isEmpty else { return nil }
    let pids = result.standardOutput.split(whereSeparator: \.isWhitespace).map(String.init)
    if case .exited(1) = result.terminationStatus, pids.isEmpty { return false }
    return result.terminationStatus.isSuccess && pids == [String(pid)] ? true : nil
}

/// `up` and the app-file path agree on when an Emulator is ready: boot completed, a readable
/// API level and ABI list, and a package manager that answers. nil means not ready yet.
func androidEmulatorReadiness(
    serial: String, adb: @Sendable ([String]) async throws -> ProcessResult
) async throws -> (api: Int, abis: [String])? {
    let shell = ["-s", serial, "shell"]
    let booted = try await adb(shell + ["getprop", "sys.boot_completed"])
    guard booted.terminationStatus.isSuccess,
        booted.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    else { return nil }
    let apiResult = try await adb(shell + ["getprop", "ro.build.version.sdk"])
    let abiResult = try await adb(shell + ["getprop", "ro.product.cpu.abilist"])
    let packages = try await adb(shell + ["pm", "path", "android"])
    guard apiResult.terminationStatus.isSuccess,
        abiResult.terminationStatus.isSuccess,
        packages.terminationStatus.isSuccess,
        packages.standardOutput.contains("package:"),
        let api = Int(apiResult.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    let abis = abiResult.standardOutput
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: ",").map(String.init)
    return abis.isEmpty ? nil : (api, abis)
}

public struct AndroidJavaObservation: Sendable, Equatable {
    public let version: SemanticVersion
    public let versionText: String
    public let vendor: String?
    public let home: String?
    public let propertiesVersion: String?
    public let runtimeVersion: String?
    public let architecture: String?
}

struct AndroidDaemonJDKRequirement: Sendable, Equatable {
    let version: Int?
    let vendor: String?
    let home: String?
    let origin: String
}

public struct AndroidObservationFailure: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String

    init(_ description: String) { self.description = description }
}

enum AndroidSDKRootResolution: Sendable, Equatable {
    case resolved(URL, source: CheckSource)
    case conflict(String)
    case missing(String)
}

struct AndroidAVD: Sendable, Equatable {
    let name: String
    let apiLevel: Int?
    let abi: String?
    let config: URL?
    var directory: URL? = nil
    /// `hw.device.name`, the device profile the AVD was created from, such as `pixel_7`.
    var deviceProfile: String? = nil
    let systemImagePresent: Bool
    let systemImageDirectory: URL?
}

public actor AndroidDoctorContext {
    nonisolated let anchor: ProjectAnchor
    nonisolated let config: ConfigContext
    nonisolated let hostRunner: any ProcessRunner
    nonisolated let projectRunner: any ProcessRunner
    nonisolated let environment: AndroidEnvironment

    private var modelTask: Task<AndroidModelProbeOutcome, any Error>?

    public init(
        anchor: ProjectAnchor,
        config: ConfigContext,
        hostRunner: any ProcessRunner,
        projectRunner: any ProcessRunner,
        environment: AndroidEnvironment
    ) {
        self.anchor = anchor
        self.config = config
        self.hostRunner = hostRunner
        self.projectRunner = projectRunner
        self.environment = environment
    }

    nonisolated var androidDirectory: URL {
        anchor.framework == .nativeAndroid ? anchor.directory : anchor.directory.appendingPathComponent("android")
    }

    nonisolated func projectRelativePath(_ path: String) -> String {
        anchor.framework == .nativeAndroid ? path : "android/\(path)"
    }

    nonisolated func gradlePluginVersion() -> AndroidPackageVersion? {
        Self.packageVersion("@react-native/gradle-plugin", anchor: anchor)
    }

    nonisolated func wrapper() -> Result<AndroidGradleWrapper, AndroidObservationFailure> {
        let directory = androidDirectory
        let script = directory.appendingPathComponent("gradlew")
        let jar = directory.appendingPathComponent("gradle/wrapper/gradle-wrapper.jar")
        let properties = directory.appendingPathComponent("gradle/wrapper/gradle-wrapper.properties")
        let manager = FileManager.default

        var missing: [String] = []
        if !manager.isExecutableFile(atPath: script.path) { missing.append("executable \(projectRelativePath("gradlew"))") }
        if (try? jar.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 > 0 }) != true {
            missing.append(projectRelativePath("gradle/wrapper/gradle-wrapper.jar"))
        }
        guard let data = manager.contents(atPath: properties.path) else {
            missing.append(projectRelativePath("gradle/wrapper/gradle-wrapper.properties"))
            return .failure(AndroidObservationFailure("missing \(missing.joined(separator: ", "))"))
        }
        guard missing.isEmpty else {
            return .failure(AndroidObservationFailure("missing \(missing.joined(separator: ", "))"))
        }

        let values = Self.properties(String(decoding: data, as: UTF8.self))
        guard let rawURL = values["distributionUrl"] else {
            return .failure(AndroidObservationFailure("gradle-wrapper.properties has no distributionUrl"))
        }
        let distributionURL = rawURL
            .replacingOccurrences(of: "\\:", with: ":")
            .replacingOccurrences(of: "\\=", with: "=")
        let filename = URL(string: distributionURL)?.lastPathComponent
            ?? distributionURL.split(separator: "/").last.map(String.init)
            ?? ""
        let pattern = #"^gradle-([0-9]+(?:\.[0-9]+){1,2}(?:-[A-Za-z0-9.-]+)?)-(bin|all)\.zip$"#
        guard let match = filename.firstMatch(pattern), let version = SemanticVersion(match[1]) else {
            return .failure(
                AndroidObservationFailure(
                    "distributionUrl does not pin an exact Gradle distribution: \(distributionURL)"
                )
            )
        }

        let base: URL?
        switch values["distributionBase"] ?? "GRADLE_USER_HOME" {
        case "GRADLE_USER_HOME": base = environment.gradleHome
        case "PROJECT": base = directory
        case let value: return .failure(AndroidObservationFailure("unsupported distributionBase \(value)"))
        }
        let path = values["distributionPath"] ?? "wrapper/dists"
        let distributionName = String(filename.dropLast(4))
        let root = base?.appendingPathComponent(path).appendingPathComponent(distributionName)
        let materialized = root.map {
            Self.containsGradle(
                version: match[1],
                distributionName: distributionName,
                below: $0,
                fileManager: manager
            )
        } ?? false

        return .success(
            AndroidGradleWrapper(
                version: version,
                versionText: match[1],
                distributionURL: distributionURL,
                distributionName: distributionName,
                source: CheckSource(tier: 1, origin: projectRelativePath("gradle/wrapper/gradle-wrapper.properties")),
                materialized: materialized
            )
        )
    }

    nonisolated func daemonJDKRequirement() -> AndroidDaemonJDKRequirement {
        let criteria = androidDirectory.appendingPathComponent("gradle/gradle-daemon-jvm.properties")
        if let data = FileManager.default.contents(atPath: criteria.path) {
            let values = Self.properties(String(decoding: data, as: UTF8.self))
            return AndroidDaemonJDKRequirement(
                version: values["toolchainVersion"].flatMap(Int.init),
                vendor: values["toolchainVendor"],
                home: nil,
                origin: projectRelativePath("gradle/gradle-daemon-jvm.properties")
            )
        }
        for (file, origin) in [
            (androidDirectory.appendingPathComponent("gradle.properties"), projectRelativePath("gradle.properties")),
            (environment.gradleHome?.appendingPathComponent("gradle.properties"), "GRADLE_USER_HOME/gradle.properties"),
        ] {
            guard let file, let data = FileManager.default.contents(atPath: file.path),
                let home = Self.properties(String(decoding: data, as: UTF8.self))["org.gradle.java.home"]
            else { continue }
            return AndroidDaemonJDKRequirement(
                version: nil,
                vendor: nil,
                home: Self.unescapeProperty(home),
                origin: "\(origin) org.gradle.java.home"
            )
        }
        return AndroidDaemonJDKRequirement(
            version: nil,
            vendor: nil,
            home: nil,
            origin: "activated JAVA_HOME/PATH"
        )
    }

    func java() async throws -> Result<AndroidJavaObservation, AndroidObservationFailure> {
        try await Self.observeJava(directory: androidDirectory, runner: projectRunner)
    }

    /// Observe the selected executable. Missing properties stay absent; a banner
    /// fallback remains available to the existing Android doctor verdict only.
    public static func observeJava(executable: String = "java", directory: URL,
                                   runner: any ProcessRunner) async throws -> Result<AndroidJavaObservation, AndroidObservationFailure> {
        let command = ProcessCommand(
            executable, ["-XshowSettings:properties", "-version"],
            workingDirectory: directory, timeout: .seconds(15)
        )
        let result = try await runner.run(command)
        guard result.terminationStatus.isSuccess else {
            let detail = result.combinedOutput.lastLines(8)
            return .failure(AndroidObservationFailure(detail.isEmpty ? "java exited unsuccessfully" : detail))
        }
        let output = result.combinedOutput
        let versionText = Self.property(named: "java.version", in: output)
            ?? output.firstMatch(#"(?:java|openjdk) version \"([^\"]+)\""#)?[1]
        guard let versionText, let version = SemanticVersion(java: versionText) else {
            return .failure(AndroidObservationFailure("java did not report a parseable version"))
        }
        return .success(
            AndroidJavaObservation(
                version: version,
                versionText: versionText,
                vendor: Self.property(named: "java.vendor", in: output),
                home: Self.property(named: "java.home", in: output),
                propertiesVersion: Self.property(named: "java.version", in: output),
                runtimeVersion: Self.property(named: "java.runtime.version", in: output),
                architecture: Self.property(named: "os.arch", in: output)
            )
        )
    }

    func model() async throws -> AndroidModelProbeOutcome {
        try Task.checkCancellation()
        guard case .success(let wrapper) = wrapper(), wrapper.materialized,
              anchor.framework != .reactNative || anchor.hasNodeModules else {
            return .unavailable("The wrapper and project inputs must already exist locally; inspection never downloads them")
        }
        let task: Task<AndroidModelProbeOutcome, any Error>
        if let modelTask { task = modelTask }
        else {
            task = Task { try await probeModel(offline: true, timeout: .seconds(90)) }
            modelTask = task
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    /// Build may materialize the wrapper distribution and Gradle project
    /// dependencies, so it re-evaluates without doctor's offline restriction.
    func buildModel() async throws -> AndroidModelProbeOutcome {
        try await probeModel(offline: false, timeout: nil)
    }

    private func probeModel(offline: Bool, timeout: Duration?) async throws -> AndroidModelProbeOutcome {
        guard let command = AndroidGradleModelProbe.command(
            androidDirectory: androidDirectory,
            offline: offline,
            timeout: timeout
        ) else {
            return .failure("mobile's bundled Android model script is unavailable")
        }
        let result = try await projectRunner.run(command)
        let output = result.combinedOutput
        guard result.terminationStatus.isSuccess else {
            let detail = output.lastLines(12)
            let missing = offline && [
                "offline mode", "no cached version", "could not resolve", "not available for offline",
                "could not find", "plugin was not found",
            ].contains { output.localizedCaseInsensitiveContains($0) }
            return missing
                ? .unavailable(detail.isEmpty ? "Gradle inputs are not materialized locally" : detail)
                : .failure(detail.isEmpty ? "Gradle model query failed" : detail)
        }
        guard let marker = output.split(separator: "\n").last(where: {
            $0.hasPrefix(AndroidGradleModelProbe.marker)
        }) else {
            return .failure("Gradle completed without returning the Android model")
        }
        let json = marker.dropFirst(AndroidGradleModelProbe.marker.count)
        do {
            return .model(try JSONDecoder().decode(AndroidGradleModel.self, from: Data(json.utf8)))
        } catch {
            return .failure("Gradle returned an unreadable Android model: \(error)")
        }
    }

    nonisolated func sdkRoot() -> AndroidSDKRootResolution {
        let local = androidDirectory.appendingPathComponent("local.properties")
        let localPath: String? = FileManager.default.contents(atPath: local.path).flatMap { data in
            Self.properties(String(decoding: data, as: UTF8.self))["sdk.dir"]
        }.map(Self.unescapeProperty)
        let homePath = environment.values["ANDROID_HOME"]
        let deprecatedPath = environment.values["ANDROID_SDK_ROOT"]

        func normalized(_ path: String) -> URL {
            let declared = path.hasPrefix("/") ? URL(fileURLWithPath: path) : androidDirectory.appendingPathComponent(path)
            return declared.standardizedFileURL.resolvingSymlinksInPath()
        }
        if let localPath, let homePath, normalized(localPath).path != normalized(homePath).path {
            return .conflict("\(projectRelativePath("local.properties")) sdk.dir and ANDROID_HOME point to different SDK roots")
        }
        if let homePath, let deprecatedPath, normalized(homePath).path != normalized(deprecatedPath).path {
            return .conflict("ANDROID_SDK_ROOT disagrees with ANDROID_HOME")
        }
        if deprecatedPath != nil, homePath == nil, localPath == nil {
            return .missing("ANDROID_SDK_ROOT is deprecated and is not promoted to the SDK root")
        }
        if let localPath {
            return .resolved(normalized(localPath), source: CheckSource(tier: 1, origin: "\(projectRelativePath("local.properties")) sdk.dir"))
        }
        if let homePath {
            return .resolved(normalized(homePath), source: CheckSource(tier: 1, origin: "ANDROID_HOME"))
        }
        return .missing("neither \(projectRelativePath("local.properties")) sdk.dir nor ANDROID_HOME declares the SDK root")
    }

    nonisolated var sdkRootRemediation: Remediation {
        Remediation(summary: "Make \(projectRelativePath("local.properties")) sdk.dir and ANDROID_HOME name one installed SDK.")
    }

    nonisolated func requiredSDKRoot() throws -> URL {
        switch sdkRoot() {
        case .resolved(let sdk, _): return sdk
        case .conflict(let reason), .missing(let reason):
            throw DomainError(
                summary: reason,
                remediation: sdkRootRemediation
            )
        }
    }

    func cmakeDirectory() async throws -> URL? {
        try await cmakeInstallation()?.directory
    }

    func cmakeInstallation() async throws -> (directory: URL, version: String)? {
        let local = androidDirectory.appendingPathComponent("local.properties")
        let text: String
        do {
            text = try String(contentsOf: local, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        guard let path = Self.properties(text)["cmake.dir"].map(Self.unescapeProperty) else { return nil }
        guard !path.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let directory = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : androidDirectory.appendingPathComponent(path))
            .standardizedFileURL.resolvingSymlinksInPath()
        let cmake = directory.appendingPathComponent("bin/cmake")
        guard FileManager.default.isReadableFile(atPath: cmake.path),
            FileManager.default.isExecutableFile(atPath: cmake.path)
        else { throw CocoaError(.fileReadNoPermission) }
        let result = try await projectRunner.run(
            ProcessCommand(cmake.path, ["--version"], workingDirectory: androidDirectory, timeout: .seconds(15))
        )
        guard result.terminationStatus.isSuccess,
            let version = result.standardOutput.firstMatch(#"(?m)^cmake version (\S+)"#)?.last,
            SemanticVersion(version) != nil
        else { throw CocoaError(.fileReadCorruptFile) }
        return (directory, version)
    }

    /// `adb reverse --list` as a source → target map. `up` and `down` both decide
    /// ownership from it, so they read it the same way.
    nonisolated func reverseMappings(
        serial: String, sdk: URL, runner: any ProcessRunner
    ) async throws -> [String: String] {
        let result = try await runner.run(toolCommand("adb", ["-s", serial, "reverse", "--list"], sdk: sdk))
        guard result.terminationStatus.isSuccess else {
            throw AndroidStateError("adb reverse --list could not be observed")
        }
        return result.standardOutput.split(separator: "\n").reduce(into: [:]) { mappings, line in
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 2 else { return }
            mappings[fields[fields.count - 2]] = fields[fields.count - 1]
        }
    }

    nonisolated func toolCommand(
        _ executable: String,
        _ arguments: [String],
        sdk: URL,
        buildToolsVersion: String? = nil,
        timeout: Duration = .seconds(15)
    ) -> ProcessCommand {
        let inherited = environment.values["PATH"] ?? ""
        let path = [
            buildToolsVersion.map { sdk.appendingPathComponent("build-tools/\($0)").path },
            sdk.appendingPathComponent("platform-tools").path,
            sdk.appendingPathComponent("emulator").path,
            inherited,
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ":")
        return ProcessCommand(
            executable, arguments, environment: ["PATH": path], timeout: timeout
        )
    }

    nonisolated func avds(names: [String], sdk: URL) -> [AndroidAVD] {
        environment.avds(names: names, sdk: sdk)
    }

    private static func packageVersion(_ package: String, anchor: ProjectAnchor) -> AndroidPackageVersion? {
        let installed = anchor.directory.appendingPathComponent("node_modules/\(package)/package.json")
        let measured: AndroidPackageVersion? = FileManager.default.contents(atPath: installed.path).flatMap { data in
            ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["version"] as? String
        }.flatMap { SemanticVersion($0) == nil ? nil : AndroidPackageVersion(value: $0, origin: "node_modules/\(package)") }

        let locked: AndroidPackageVersion? = anchor.workspaceRoot.flatMap { workspace in
            let lock = workspace.directory.appendingPathComponent(workspace.lockfile)
            guard let data = FileManager.default.contents(atPath: lock.path) else { return nil }
            let text = String(decoding: data, as: UTF8.self)
            switch workspace.lockfile {
            case "package-lock.json":
                guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                    let packages = json["packages"] as? [String: Any]
                else { return nil }
                let relative = anchor.directory.path.replacingOccurrences(of: workspace.directory.path + "/", with: "")
                let candidates = [
                    "\(relative)/node_modules/\(package)",
                    "node_modules/\(package)",
                ]
                for key in candidates {
                    if let version = (packages[key] as? [String: Any])?["version"] as? String,
                        SemanticVersion(version) != nil
                    {
                        return AndroidPackageVersion(value: version, origin: workspace.lockfile)
                    }
                }
                return nil
            case "yarn.lock", "pnpm-lock.yaml":
                let escaped = NSRegularExpression.escapedPattern(for: package)
                let patterns = [
                    "\(escaped)@(?:npm:)?([0-9]+\\.[0-9]+\\.[0-9]+)",
                    "\"?\(escaped)\"?[^\\n]*\\n\\s+version[: ]+\"?([0-9]+\\.[0-9]+\\.[0-9]+)",
                ]
                for pattern in patterns {
                    if let match = text.firstMatch(pattern) {
                        return AndroidPackageVersion(value: match[1], origin: workspace.lockfile)
                    }
                }
                return nil
            default: return nil
            }
        }

        if let measured {
            guard let locked, locked.value != measured.value else { return measured }
            return AndroidPackageVersion(
                value: measured.value,
                origin: "\(measured.origin) — but \(locked.origin) resolves \(locked.value)"
            )
        }
        if let locked { return locked }

        let manifest = anchor.directory.appendingPathComponent("package.json")
        guard let data = FileManager.default.contents(atPath: manifest.path),
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        for field in ["dependencies", "devDependencies"] {
            if let value = (json[field] as? [String: Any])?[package] as? String,
                SemanticVersion(value) != nil
            {
                return AndroidPackageVersion(value: value, origin: "package.json \(field).\(package)")
            }
        }
        return nil
    }

    static func properties(_ text: String) -> [String: String] {
        text.split(separator: "\n").reduce(into: [:]) { values, raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("!"),
                let separator = line.firstIndex(where: { $0 == "=" || $0 == ":" })
            else { return }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            values[key] = value
        }
    }

    private static func unescapeProperty(_ value: String) -> String {
        value.replacingOccurrences(of: "\\ ", with: " ")
            .replacingOccurrences(of: "\\:", with: ":")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private static func containsGradle(
        version: String,
        distributionName: String,
        below root: URL,
        fileManager: FileManager
    ) -> Bool {
        guard let hashes = try? fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return false }
        return hashes.contains { hash in
            fileManager.fileExists(
                atPath: hash.appendingPathComponent("\(distributionName).zip.ok").path
            ) && fileManager.isExecutableFile(
                atPath: hash.appendingPathComponent("gradle-\(version)/bin/gradle").path
            )
        }
    }

    private static func property(named name: String, in output: String) -> String? {
        output.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            return parts.count == 2 && parts[0] == name ? parts[1] : nil
        }.first
    }
}

enum AndroidGradleModelProbe {
    static let marker = "MOBILE_ANDROID_MODEL="
    static let artifactMarker = "MOBILE_ANDROID_ARTIFACT="
    // The model init script uses cross-project callbacks, which require both cache and isolation off.
    static let configurationArguments = ["--no-configuration-cache", "-Dorg.gradle.unsafe.isolated-projects=false"]
    static var scriptURL: URL? {
        Bundle.module.url(forResource: "mobile-doctor", withExtension: "gradle")
    }

    static func command(
        androidDirectory: URL,
        offline: Bool = true,
        timeout: Duration? = .seconds(90)
    ) -> ProcessCommand? {
        guard let script = scriptURL else {
            return nil
        }
        var arguments = ["--no-daemon"] + configurationArguments + [
            "--console=plain",
            "--warning-mode=none", "-Dorg.gradle.java.installations.auto-download=false",
            "-Pandroid.builder.sdkDownload=false",
            "-q", "-I", script.path, "help",
        ]
        if offline { arguments.insert("--offline", at: 0) }
        return ProcessCommand(
            "./gradlew", arguments,
            workingDirectory: androidDirectory,
            timeout: timeout
        )
    }
}

private extension String {
    func firstMatch(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self))
        else { return nil }
        return (0..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: self).map { String(self[$0]) }
        }
    }
}
