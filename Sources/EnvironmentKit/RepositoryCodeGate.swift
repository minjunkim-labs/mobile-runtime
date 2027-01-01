import Core
import Foundation

/// Runs only commands that cannot run code of the project (ADR-0050 decision 2). The window checks a folder with it until the
/// person allows that folder. It lists what is known to be safe, so a new command is withheld until someone adds it here.
struct RepositoryCodeGate: ProcessRunner {
    let base: any ProcessRunner
    /// A tool inside one of these is the project's own code, e.g. an SDK that `local.properties` points to.
    private let folders: [String]

    init(base: any ProcessRunner, directory: URL, anchor: ProjectAnchor?) {
        self.base = base
        let places = [directory, anchor?.directory, anchor?.workspaceRoot?.directory].compactMap { $0 }
        folders = Set((places + places.compactMap(Self.repository)).map { $0.standardizedFileURL.resolvingSymlinksInPath().path }).sorted()
    }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        guard allows(command) else { throw WithheldCommand() }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 { throw WithheldCommand() }

    func allows(_ command: ProcessCommand) -> Bool {
        guard isOutside(command.executable) else { return false }
        // mise reads the project's config only after the person trusted it in mise itself. The command it starts is judged too.
        if let inner = command.startedByMise { return inner.executable == "true" || (inner.startedByMise == nil && allows(inner)) }
        let arguments = command.arguments
        switch command.executable.split(separator: "/").last.map(String.init) ?? "" {
        // None of these reads the project's files as code.
        case "which", "curl", "xcode-select", "adb", "emulator", "ps", "pgrep", "lsof", "lipo", "otool": return true
        case "xcrun": return ["simctl", "devicectl", "--find", "--show-sdk-path"].contains(arguments.first)
        // With a project it resolves that project's Swift packages.
        case "xcodebuild": return ["-version", "-checkFirstLaunchStatus"].contains(arguments.first) && arguments.count == 1
        case "git": return arguments.first == "-C" && arguments.dropFirst(2).first == "ls-files"
        case "node", "ruby", "mise": return arguments == ["--version"]
        case "java": return arguments == ["-XshowSettings:properties", "-version"]
        // Reads pubspec.yaml files. The SDK was chosen outside the project.
        case "dart": return arguments == ["pub", "--suppress-analytics", "workspace", "list", "--json"]
        // Package managers, Bundler, CocoaPods and Gradle follow the project: `yarnPath`, a pinned Corepack release, the
        // Gemfile, the wrapper.
        default: return false
        }
    }

    /// A bare name comes from the PATH of the app. A path must be absolute and lead out of the project.
    private func isOutside(_ executable: String) -> Bool {
        guard executable.contains("/") else { return true }
        guard executable.hasPrefix("/") else { return false }
        let file = URL(fileURLWithPath: executable).standardizedFileURL
        return [file.path, file.resolvingSymlinksInPath().path].allSatisfy { path in !folders.contains { path.hasPrefix($0 + "/") } }
    }

    /// The checkout that holds a folder, which may be opened below its root.
    private static func repository(_ folder: URL) -> URL? {
        var current = folder.standardizedFileURL.resolvingSymlinksInPath()
        while current.path != "/" {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) { return current }
            current.deleteLastPathComponent()
        }
        return nil
    }
}
