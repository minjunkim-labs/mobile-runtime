import Core
import Foundation

/// Runs only commands that cannot run code of the project (ADR-0050 decision 2). The window checks a folder with it until the
/// person allows that folder. It lists what is known to be safe, so a new command is withheld until someone adds it here.
struct RepositoryCodeGate: ProcessRunner {
    let base: any ProcessRunner
    /// A tool inside one of these is the project's own code, e.g. an SDK that `local.properties` points to.
    private let folders: [String]
    private let path: String

    /// `path`: the PATH that `base` starts a bare name with.
    init(base: any ProcessRunner, directory: URL, anchor: ProjectAnchor?, path: String?) {
        self.base = base
        self.path = path ?? ""
        let places = [directory, anchor?.directory, anchor?.workspaceRoot?.directory].compactMap { $0 }
        folders = Set((places + places.compactMap(Self.repository)).map { $0.standardizedFileURL.resolvingSymlinksInPath().path }).sorted()
    }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        guard allows(command) else { throw WithheldCommand() }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 { throw WithheldCommand() }

    func allows(_ command: ProcessCommand) -> Bool {
        guard startsOutside(command), command.environment.allSatisfy({ $0.key == "PATH" || isOutside(values: $0.value) }) else { return false }
        let arguments = command.arguments
        switch command.executable.split(separator: "/").last.map(String.init) ?? "" {
        // None of these reads the project's files.
        case "which", "curl", "xcode-select", "adb", "emulator", "ps", "pgrep", "lsof", "lipo", "otool": return true
        case "xcrun": return ["simctl", "devicectl", "--find", "--show-sdk-path"].contains(arguments.first)
        // With a project it resolves that project's Swift packages.
        case "xcodebuild": return ["-version", "-checkFirstLaunchStatus"].contains(arguments.first) && arguments.count == 1
        // Everything else follows the folder it starts in. Git runs commands from the repository's own config, even to list
        // files. `mise exec` trusts a config by itself. `node`, `ruby` and `java` may be shims of a version manager that
        // reads the folder. Package managers, Bundler, CocoaPods, Dart and Gradle are made to run the project's code.
        default: return false
        }
    }

    /// Finds a bare name as the shell will. Whatever could lead into the project is refused, also a PATH entry that is
    /// relative to the folder the command starts in.
    private func startsOutside(_ command: ProcessCommand) -> Bool {
        if command.executable.contains("/") { return isOutside(command.executable) }
        let search = command.environment["PATH"] ?? path
        // Without a PATH only the system's own folders are searched.
        for entry in search.isEmpty ? [] : search.split(separator: ":", omittingEmptySubsequences: false).map(String.init) {
            guard entry.hasPrefix("/") else { return false }
            let file = URL(fileURLWithPath: entry).appendingPathComponent(command.executable).path
            if FileManager.default.isExecutableFile(atPath: file) { return isOutside(file) }
        }
        return true
    }

    private func isOutside(values: String) -> Bool {
        values.split(separator: ":").allSatisfy { !$0.hasPrefix("/") || isOutside(String($0)) }
    }

    /// Absolute, and not in the project, also once its links are followed.
    private func isOutside(_ file: String) -> Bool {
        guard file.hasPrefix("/") else { return false }
        let file = URL(fileURLWithPath: file).standardizedFileURL
        return [file.path, file.resolvingSymlinksInPath().path].allSatisfy { path in !folders.contains { path == $0 || path.hasPrefix($0 + "/") } }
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
