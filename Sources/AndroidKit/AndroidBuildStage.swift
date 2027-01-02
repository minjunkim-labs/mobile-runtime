import Core
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum AndroidWorkflowValidation {
    public static let checkIDs: Set<String> = [
        "host.workspace-access",
        "host.storage",
        "config.syntax",
        "project.execution-environment",
        "node.version",
        "package-manager.version",
        "android.project",
        "android.gradle.wrapper",
        "android.jdk",
        "android.target",
        "android.gradle.compatibility",
        "android.sdk",
    ]
}

public enum AndroidUpValidation {
    public static let checkIDs = AndroidWorkflowValidation.checkIDs.union(["android.avd"])
}

/// The complete Phase 4A Android build pipeline. It deliberately ends at an APK:
/// Emulator selection, install, Metro and launch belong to the later `up` stages.
/// - Parameter stopsMetro: only `up`, which starts Metro again after the dependencies are installed.
public func androidBuildStages(
    anchor: ProjectAnchor,
    doctor: DoctorEngine,
    config: ConfigContext,
    hostRunner: any ProcessRunner,
    projectRunner: any ProcessRunner,
    environment: AndroidEnvironment = AndroidEnvironment(),
    preparedDependencies: Bool = false,
    validationCheckIDs: Set<String> = AndroidWorkflowValidation.checkIDs,
    metroPort: Int? = nil,
    stopsMetro: Bool = false,
    note: @escaping @Sendable (String) -> Void
) -> [any Stage] {
    var stages: [any Stage] = [ValidateStage(engine: doctor, checkIDs: validationCheckIDs)]
    if anchor.framework == .reactNative || (anchor.framework == .flutter && preparedDependencies) {
        stages.append(DependenciesStage(anchor: anchor, runner: projectRunner, includePods: false,
            preparedDependencies: preparedDependencies, metroPort: stopsMetro ? metroPort ?? MetroVerdict.port : nil))
    }
    stages.append(
        AndroidBuildStage(
            anchor: anchor,
            config: config,
            hostRunner: hostRunner,
            projectRunner: projectRunner,
            environment: environment,
            metroPort: metroPort,
            note: note
        )
    )
    return stages
}

public struct AndroidBuildStage: Stage {
    public let id = "android.build"

    private let anchor: ProjectAnchor
    private let config: ConfigContext
    private let hostRunner: any ProcessRunner
    private let projectRunner: any ProcessRunner
    private let environment: AndroidEnvironment
    private let logs: RunLogs
    private let note: @Sendable (String) -> Void
    private let metroPort: Int?

    public init(
        anchor: ProjectAnchor,
        config: ConfigContext,
        hostRunner: any ProcessRunner,
        projectRunner: any ProcessRunner,
        environment: AndroidEnvironment = AndroidEnvironment(),
        logs: RunLogs? = nil,
        metroPort: Int? = nil,
        note: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.anchor = anchor
        self.config = config
        self.hostRunner = hostRunner
        self.projectRunner = projectRunner
        self.environment = environment
        self.logs = logs ?? RunLogs(project: anchor.directory)
        self.note = note
        self.metroPort = metroPort
    }

    public func run(_ pipeline: inout UpContext) async throws -> StageOutcome {
        let log = try logs.url("android-build.log")
        let context = AndroidDoctorContext(
            anchor: anchor,
            config: config,
            hostRunner: hostRunner,
            projectRunner: projectRunner,
            environment: environment
        )
        let model: AndroidGradleModel
        switch try await context.buildModel() {
        case .model(let value): model = value
        case .unavailable(let reason), .failure(let reason):
            throw DomainError(
                summary: "the Android Gradle model could not be evaluated",
                observed: reason,
                remediation: Remediation(
                    summary: "Fix or materialize the declared Gradle inputs, then run the same wrapper model query.",
                    command: "cd \(shellArgument(context.androidDirectory.path)) && ./gradlew help"
                )
            )
        }

        let module: AndroidGradleModel.Module
        let variant: AndroidGradleModel.Module.Variant
        switch AndroidTargetSelector.resolve(
            model: model,
            config: config,
            configFile: config.display(anchor.directory.appendingPathComponent(MobileConfig.fileName))
        ) {
        case .selected(let selectedModule, let selectedVariant, _):
            (module, variant) = (selectedModule, selectedVariant)
        case .warning(let observed, _, let remediation, _),
            .error(let observed, _, let remediation, _):
            throw DomainError(summary: observed, remediation: remediation)
        }

        guard let assembleTask = variant.assembleTask,
            let applicationId = variant.applicationId,
            let minSdk = variant.minSdk ?? module.minSdk,
            let targetSdk = variant.targetSdk ?? module.targetSdk,
            let buildTools = module.effectiveBuildToolsVersion
        else {
            throw DomainError(
                summary: "the selected Android variant did not expose complete build metadata",
                remediation: Remediation(
                    summary: "Fix the evaluated application variant so it exposes its task and metadata."
                )
            )
        }
        guard let modelScript = AndroidGradleModelProbe.scriptURL else {
            throw DomainError(
                summary: "mobile's bundled Android model script is unavailable",
                remediation: Remediation(summary: "Rebuild or reinstall mobile from the candidate SHA.")
            )
        }

        let sdk = try context.requiredSDKRoot()
        let aapt2 = sdk.appendingPathComponent("build-tools/\(buildTools)/aapt2")
        guard FileManager.default.isExecutableFile(atPath: aapt2.path) else {
            throw DomainError(
                summary: "Build Tools \(buildTools) is missing aapt2",
                remediation: Remediation(
                    summary: "Install build-tools;\(buildTools) explicitly; mobile will not download or license it."
                )
            )
        }

        pipeline.buildLog = log.path
        let command = ProcessCommand(
            "./gradlew",
            [
                assembleTask,
                "--no-daemon",
            ] + (anchor.framework == .reactNative ? metroPort.map { ["-PreactNativeDevServerPort=\($0)"] } ?? [] : [])
              + AndroidGradleModelProbe.configurationArguments + [
                "--console=plain",
                "-Dorg.gradle.java.installations.auto-download=false", "-Pandroid.builder.sdkDownload=false",
                "-I",
                modelScript.path,
            ],
            workingDirectory: context.androidDirectory,
            timeout: nil,
            output: .streamed(to: log)
        )
        note("android.build running… — \(assembleTask)")
        let excerpt = GradleFailureExcerpt()
        let artifactLine = LineExcerpt(limit: 1) {
            $0.hasPrefix(AndroidGradleModelProbe.artifactMarker)
        }
        let built = try await projectRunner.run(command, onLine: {
            excerpt.append($0)
            artifactLine.append($0)
        })
        guard built.terminationStatus.isSuccess else {
            throw DomainError(
                summary: "the Android build failed",
                observed: excerpt.text,
                remediation: Remediation(
                    summary: "The whole Gradle log is at \(log.path).",
                    command: pasteable(command)
                )
            )
        }

        let artifacts = GradleArtifactPaths.read(artifactLine.text, variant: variant.name)
        guard let apkDirectory = artifacts?.apkDirectory ?? variant.apkDirectory,
            let mergedManifest = artifacts?.mergedManifest ?? variant.mergedManifest
        else {
            throw DomainError(
                summary: "the selected Android variant did not expose public AGP artifacts after build",
                remediation: Remediation(
                    summary: "Fix the selected variant so its assemble task publishes APK and merged-manifest artifacts."
                )
            )
        }

        let apkOutput = try singleAPK(
            variant: variant.name,
            directory: URL(fileURLWithPath: apkDirectory)
        )
        guard apkOutput.element.type == "SINGLE",
            apkOutput.element.filters?.isEmpty != false,
            apkOutput.file.pathExtension == "apk"
        else {
            throw unsupportedOutput("the selected variant produced a split or non-APK output")
        }
        guard FileManager.default.fileExists(atPath: apkOutput.file.path) else {
            throw unsupportedOutput("Gradle named an APK that does not exist")
        }
        guard apkOutput.metadata.applicationId == applicationId else {
            throw mismatch(
                "applicationId",
                expected: applicationId,
                actual: apkOutput.metadata.applicationId ?? "missing"
            )
        }

        let manifest = try MergedManifest.read(URL(fileURLWithPath: mergedManifest))
        let aapt = try await inspectAPK(
            apkOutput.file,
            context: context,
            sdk: sdk,
            buildTools: buildTools
        )

        try require("applicationId", applicationId, aapt.applicationId)
        try require("minSdk", minSdk, manifest.minSdk)
        try require("minSdk", minSdk, aapt.minSdk)
        try require("targetSdk", targetSdk, manifest.targetSdk)
        try require("targetSdk", targetSdk, aapt.targetSdk)

        let declaredABIs = Set(variant.abiFilters.flatMap { $0.isEmpty ? nil : $0 } ?? module.abiFilters)
        guard anchor.framework == .nativeAndroid || !aapt.abis.isEmpty else {
            throw unsupportedOutput("the APK exposes no native ABI metadata")
        }
        if !aapt.abis.isEmpty, !declaredABIs.isEmpty, declaredABIs != Set(aapt.abis) {
            throw mismatch(
                "native ABI",
                expected: declaredABIs.sorted().joined(separator: ","),
                actual: aapt.abis.joined(separator: ",")
            )
        }

        let launcher = try selectedLauncher(from: manifest)
        try require("launcher activity", launcher, aapt.launcherActivity)

        pipeline.androidProduct = AndroidBuiltProduct(
            apkPath: apkOutput.file.path,
            module: module.path,
            variant: variant.name,
            assembleTask: assembleTask,
            applicationId: applicationId,
            minSdk: minSdk,
            targetSdk: targetSdk,
            abis: aapt.abis,
            launcherActivity: launcher
        )
        return .pass("\(module.path) \(variant.name)")
    }

    private func inspectAPK(
        _ apk: URL,
        context: AndroidDoctorContext,
        sdk: URL,
        buildTools: String
    ) async throws -> APKBadging {
        let command = context.toolCommand(
            "aapt2", ["dump", "badging", apk.path], sdk: sdk, buildToolsVersion: buildTools
        )
        let result = try await hostRunner.run(command)
        guard result.terminationStatus.isSuccess else {
            throw unsupportedOutput(
                result.combinedOutput.lastLines(8).isEmpty
                    ? "aapt2 could not inspect the APK"
                    : result.combinedOutput.lastLines(8)
            )
        }
        return try APKBadging.read(result.standardOutput)
    }

    private func selectedLauncher(from manifest: MergedManifest) throws -> String {
        let candidates = manifest.launcherActivities.sorted()
        if let declared = config.configuration?.androidLauncherActivity {
            let normalized = manifest.qualified(declared)
            guard candidates.contains(normalized) else {
                throw DomainError(
                    summary: "android.launcherActivity names \(declared), merged manifest launchers: \(names(candidates))",
                    remediation: Remediation(
                        summary: "Set android.launcherActivity to one merged-manifest launcher in mobile.yml."
                    )
                )
            }
            return normalized
        }
        guard candidates.count == 1, let launcher = candidates.first else {
            throw DomainError(
                summary: candidates.isEmpty
                    ? "the merged manifest has no launcher activity"
                    : "multiple merged-manifest launcher activities: \(names(candidates))",
                remediation: Remediation(
                    summary: candidates.isEmpty
                        ? "Declare one MAIN/LAUNCHER activity in the Android manifest."
                        : "Set android.launcherActivity to one merged-manifest launcher in mobile.yml."
                )
            )
        }
        return launcher
    }

    private func require(_ field: String, _ expected: String, _ actual: String?) throws {
        guard actual == expected else {
            throw mismatch(field, expected: expected, actual: actual ?? "missing")
        }
    }

    private func mismatch(_ field: String, expected: String, actual: String) -> DomainError {
        DomainError(
            summary: "the APK \(field) does not match the evaluated variant",
            observed: "expected \(expected), APK reports \(actual)",
            remediation: Remediation(
                summary: "Fix the Gradle variant or manifest; mobile will not silently accept stale or mismatched output."
            )
        )
    }

    private func unsupportedOutput(_ observed: String) -> DomainError {
        DomainError(
            summary: "the Android build did not produce one installable APK",
            observed: observed,
            remediation: Remediation(
                summary: "Phase 4A supports one universal APK only; disable splits or choose a supported debug variant."
            )
        )
    }
}

/// What a failed Gradle run said went wrong. Gradle writes the cause on the lines after `* What went wrong:`,
/// up to the next `* ` heading, and a native build puts the whole output of CMake or ninja there. So the lines are
/// ranked: the failed task and its first sentence, then the first error in the cause with the lines under it, then the
/// lines that name an error wherever they stand, then what follows such a line in the cause, then the rest.
private final class GradleFailureExcerpt: @unchecked Sendable {
    private enum Rank: Int { case task, first, error, detail, rest }
    private struct Line {
        let rank: Rank
        let order: Int
        let text: String
    }

    private static let limit = 10
    /// A compiler command can be thousands of characters long.
    private static let width = 300

    private let lock = NSLock()
    private let fallback = LineExcerpt(limit: GradleFailureExcerpt.limit) { $0.hasPrefix("FAILURE:") }
    private var kept: [Line] = []
    private var seen: Set<String> = []
    private var inCause = false
    /// How many more lines of the cause still belong to the error above them: CMake writes its reason there.
    private var details = 0
    /// One missing folder makes CMake print many errors, so the reason of the first one is kept before the others.
    private var detailRank = Rank.first
    private var foundFirst = false
    private var order = 0

    func append(_ line: String) {
        fallback.append(line)
        lock.withLock {
            if line.hasPrefix("* ") || line.hasPrefix("===") {
                inCause = line.hasPrefix("* What went wrong:")
                details = 0
                return
            }
            // The plugin repeats ninja's lines with this prefix as they come.
            var said = line.trimmingCharacters(in: .whitespaces)
            if said.hasPrefix("C/C++: ") { said = String(said.dropFirst("C/C++: ".count)) }
            guard !said.isEmpty else { return }
            said = Self.withoutSettings(said)
            // `[3/77] …` and `-- …` are how ninja and CMake say what went well.
            let isCause = inCause && !said.hasPrefix("> Task ") && !said.hasPrefix("-- ")
                && said.range(of: #"^\[\d+/\d+\] "#, options: .regularExpression) == nil
            let rank: Rank
            if isCause, kept.filter({ $0.rank == .task }).count < 2 { rank = .task }
            else if Self.namesError(said) {
                rank = inCause && !foundFirst ? .first : .error
                detailRank = rank == .first ? .first : .detail
                details = inCause ? 3 : 0
                foundFirst = foundFirst || inCause
            } else if isCause, details > 0 { rank = detailRank; details -= 1 }
            else if isCause { rank = .rest }
            else { return }
            guard kept.filter({ $0.rank == rank }).count < Self.limit, seen.insert(said).inserted else { return }
            order += 1
            kept.append(Line(rank: rank, order: order, text: said.count > Self.width ? String(said.prefix(Self.width)) + "…" : said))
        }
    }

    /// The project's own values stay in the log: a compiler command carries them after its first `-D`, and an address
    /// can carry a user name.
    private static func withoutSettings(_ line: String) -> String {
        line.replacingOccurrences(of: #"\s["']?-D.*$"#, with: " …", options: .regularExpression)
            .replacingOccurrences(of: #"://[^/\s]+@"#, with: "://", options: .regularExpression)
    }

    /// `e: ` is Kotlin's.
    private static func namesError(_ line: String) -> Bool {
        line.localizedCaseInsensitiveContains("error:") || line.hasPrefix("e: ")
            || ["CMake Error", "command not found", "No such file or directory"].contains { line.contains($0) }
    }

    var text: String {
        lock.withLock {
            guard !kept.isEmpty else { return fallback.text }
            return kept.sorted { ($0.rank.rawValue, $0.order) < ($1.rank.rawValue, $1.order) }.prefix(Self.limit)
                .sorted { $0.order < $1.order }.map(\.text).joined(separator: "\n")
        }
    }
}

private struct GradleArtifactPaths: Decodable {
    let variant: String
    let apkDirectory: String
    let mergedManifest: String

    static func read(_ output: String, variant: String) -> Self? {
        guard let line = output.split(separator: "\n").last(where: {
            $0.hasPrefix(AndroidGradleModelProbe.artifactMarker)
        }) else { return nil }
        let json = line.dropFirst(AndroidGradleModelProbe.artifactMarker.count)
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
            value.variant == variant
        else { return nil }
        return value
    }
}

private struct GradleOutputMetadata: Decodable {
    struct Element: Decodable {
        struct Filter: Decodable {}
        let type: String
        let filters: [Filter]?
        let outputFile: String
    }

    let applicationId: String?
    let variantName: String
    let elements: [Element]
}

private struct GradleOutput {
    let metadata: GradleOutputMetadata
    let element: GradleOutputMetadata.Element
    let file: URL
}

private func singleAPK(variant: String, directory: URL) throws -> GradleOutput {
    let metadataFile = directory.appendingPathComponent("output-metadata.json")
    guard let data = FileManager.default.contents(atPath: metadataFile.path),
        let metadata = try? JSONDecoder().decode(GradleOutputMetadata.self, from: data),
        metadata.variantName == variant
    else {
        throw outputFailure("the public APK artifact has no readable metadata for \(variant)")
    }
    guard metadata.elements.count == 1, let element = metadata.elements.first else {
        throw outputFailure("APK metadata for \(variant) names \(metadata.elements.count) outputs")
    }
    return GradleOutput(
        metadata: metadata,
        element: element,
        file: directory.appendingPathComponent(element.outputFile)
    )
}

private func outputFailure(_ observed: String) -> DomainError {
    DomainError(
        summary: "the selected Android variant has ambiguous or missing output metadata",
        observed: observed,
        remediation: Remediation(
            summary: "Fix the selected Gradle variant output; mobile does not guess among artifacts."
        )
    )
}

struct APKBadging {
    let applicationId: String
    let minSdk: String
    let targetSdk: String
    let abis: [String]
    let launcherActivity: String
    let versionCode: String?
    let versionName: String?
    let displayName: String?

    static func read(_ text: String) throws -> APKBadging {
        guard let applicationId = capture(#"(?m)^package: name='([^']+)'"#, in: text),
            let minSdk = capture(#"(?m)^(?:sdkVersion|minSdkVersion):'([^']+)'"#, in: text),
            let targetSdk = capture(#"(?m)^targetSdkVersion:'([^']+)'"#, in: text),
            let launcher = capture(#"(?m)^launchable-activity: name='([^']+)'"#, in: text)
        else {
            throw outputFailure("aapt2 did not report applicationId, SDK levels and one launcher activity")
        }
        let nativeLine = capture(#"(?m)^native-code: (.+)$"#, in: text) ?? ""
        return APKBadging(
            applicationId: applicationId,
            minSdk: minSdk,
            targetSdk: targetSdk,
            abis: captures(#"'([^']+)'"#, in: nativeLine).sorted(),
            launcherActivity: launcher,
            versionCode: capture(#"(?m)^package: .*?versionCode='([0-9]+)'"#, in: text),
            versionName: capture(#"(?m)^package: .*?versionName='([^']*)'"#, in: text),
            displayName: capture(#"(?m)^application-label:'([^']*)'"#, in: text)
        )
    }
}

private final class MergedManifest: NSObject, XMLParserDelegate {
    private struct Component {
        let name: String
        var main = false
        var launcher = false
    }

    private(set) var packageName: String?
    private(set) var minSdk: String?
    private(set) var targetSdk: String?
    private(set) var launcherActivities: [String] = []
    private var component: Component?

    static func read(_ file: URL) throws -> MergedManifest {
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw outputFailure("the merged manifest output does not exist")
        }
        let manifest = MergedManifest()
        let parser = XMLParser(data: data)
        parser.delegate = manifest
        guard parser.parse(), manifest.packageName != nil else {
            throw outputFailure("the merged manifest could not be parsed")
        }
        return manifest
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "manifest": packageName = attributeDict["package"]
        case "uses-sdk":
            minSdk = android("minSdkVersion", in: attributeDict)
            targetSdk = android("targetSdkVersion", in: attributeDict)
        case "activity", "activity-alias":
            if let name = android("name", in: attributeDict) { component = Component(name: name) }
        case "action":
            if android("name", in: attributeDict) == "android.intent.action.MAIN" { component?.main = true }
        case "category":
            if android("name", in: attributeDict) == "android.intent.category.LAUNCHER" {
                component?.launcher = true
            }
        default: break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard elementName == "activity" || elementName == "activity-alias", let component else {
            return
        }
        if component.main && component.launcher { launcherActivities.append(qualified(component.name)) }
        self.component = nil
    }

    func qualified(_ name: String) -> String {
        guard let packageName else { return name }
        if name.hasPrefix(".") { return packageName + name }
        if !name.contains(".") { return packageName + "." + name }
        return name
    }

    private func android(_ name: String, in attributes: [String: String]) -> String? {
        attributes["android:\(name)"]
            ?? attributes.first { $0.key.hasSuffix(":\(name)") }?.value
    }
}

private func capture(_ pattern: String, in text: String) -> String? {
    captures(pattern, in: text).first
}

private func captures(_ pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
        Range($0.range(at: 1), in: text).map { String(text[$0]) }
    }
}

private func names(_ values: [String]) -> String {
    values.isEmpty ? "none" : values.joined(separator: ", ")
}

private func pasteable(_ command: ProcessCommand) -> String {
    "cd \(shellArgument(command.workingDirectory?.path ?? ".")) && "
        + ([command.executable] + command.arguments).map(shellArgument).joined(separator: " ")
}
