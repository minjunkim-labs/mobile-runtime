import Core
import Foundation

/// What a person runs when Flutter's generated native inputs are missing or stale (#556). Runstir never runs it: an engine is
/// a download that no plan has priced, and Flutter writes into the app's folders.
extension FlutterPreparation {
    static func missingEngine(_ platform: ProjectPlatform) -> String { "selected SDK has no \(platform.rawValue) debug engine artifact marker" }
    static let staleXcconfig = "Generated.xcconfig does not identify this SDK, app and entrypoint"
    static let manualPlugins = "plugin metadata requires manual resolution of legacy or federated plugin declarations with the exact Flutter SDK"

    func generatedInputs(_ issues: [String], project: FlutterProject, sdk: FlutterSDK, platform: ProjectPlatform) -> Remediation {
        func real(_ file: URL?) -> String? { file?.standardizedFileURL.resolvingSymlinksInPath().path }
        let stale = issues.filter { $0 != Self.missingEngine(platform) }
        // `flutter pub get` names lib/main.dart, so for another entrypoint it would leave the same step behind, or break the other
        // platform's. It keeps a Generated.xcconfig that is newer than the SDK, whatever that says. Where the locked alignment is
        // not offered, Pub could change files that Runstir keeps.
        let keepsXcconfig = stale.contains(Self.staleXcconfig)
            && FileManager.default.fileExists(atPath: project.directory.appendingPathComponent("ios/Flutter/Generated.xcconfig").path)
        let otherEntrypoint = real(project.entrypoint) != real(project.directory.appendingPathComponent("lib/main.dart"))
        guard stale.isEmpty || dependencyCommand != nil && !otherEntrypoint && !keepsXcconfig else {
            return Remediation(summary: "Prepare only the listed missing or stale generated inputs with the exact SDK manually. Preserve source and lockfiles, then inspect again. Locked Dart alignment alone does not establish native preparation.")
        }
        let cache = activeEnvironment["PUB_CACHE"].map { "PUB_CACHE=\(shellArgument($0)) " } ?? ""
        let flutter = cache + shellArgument(sdk.root.appendingPathComponent("bin/flutter").path)
        var commands = ["cd \(shellArgument(project.directory.path))"]
        if issues.contains(Self.missingEngine(platform)) { commands.append("\(flutter) precache --\(platform.rawValue)") }
        if !stale.isEmpty { commands.append("\(flutter) pub get --enforce-lockfile") }
        let summary = stale.contains(Self.manualPlugins)
            ? "Setup cannot verify legacy or federated plugins. Run this command, then build or run with --prepared-dependencies (\"직접 준비한 의존성 사용\" in the GUI)."
            : "Run this command with the SDK it names, then inspect again."
        return Remediation(summary: summary, command: commands.joined(separator: " && "))
    }
}
