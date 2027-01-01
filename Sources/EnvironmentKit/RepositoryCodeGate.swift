import Core
import Foundation

/// Runs only commands that cannot run code of the project (ADR-0050 decision 2). The window checks a folder with it until the
/// person allows that folder. It lists what is known to be safe, so a new command is withheld until someone adds it here.
struct RepositoryCodeGate: ProcessRunner {
    let base: any ProcessRunner
    /// The project, its workspace and their checkouts, in lower case.
    private let folders: [String]
    private let path: String?

    /// `path`: the PATH that `base` starts a bare name with.
    init(base: any ProcessRunner, directory: URL, anchor: ProjectAnchor?, path: String?) {
        self.base = base
        self.path = path
        let places = [directory, anchor?.directory, anchor?.workspaceRoot?.directory].compactMap { $0 }
        folders = Set((places + places.compactMap(Self.repository)).map { $0.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() }).sorted()
    }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        guard allows(command) else { throw WithheldCommand() }
        return try await base.run(command, onLine: onLine)
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 { throw WithheldCommand() }

    func allows(_ command: ProcessCommand) -> Bool {
        guard isSystemTool(command), command.environment.values.allSatisfy(staysOutside) else { return false }
        let arguments = command.arguments
        switch command.executable.split(separator: "/").last.map(String.init) ?? "" {
        // None of these reads the project's files.
        case "which", "curl", "xcode-select": return true
        case "xcrun": return ["simctl", "devicectl", "--find", "--show-sdk-path"].contains(arguments.first)
        // With a project it resolves that project's Swift packages.
        case "xcodebuild": return ["-version", "-checkFirstLaunchStatus"].contains(arguments.first) && arguments.count == 1
        // macOS's own, by its whole path: a `ruby` of another name may be a shim. It prints its version before it reads anything.
        case "ruby": return command.executable == "/usr/bin/ruby" && arguments == ["--version"]
        // Everything else may follow the folder it starts in. Git runs commands from the repository's own config, even to list
        // files. `mise exec` trusts a config by itself. `node`, `ruby` and `java` may be shims of a version manager that
        // reads the folder. Package managers, Bundler, CocoaPods, Dart and Gradle are made to run the project's code.
        default: return false
        }
    }

    /// The tool that macOS itself has. Another one of that name, e.g. a shim, may read the folder. The whole PATH must stay out
    /// of the project, because the shell that starts the command is found with it too.
    private func isSystemTool(_ command: ProcessCommand) -> Bool {
        let system = ["/usr/bin", "/bin"]
        let search = command.environment["PATH"] ?? path
        guard search.map(staysOutside) != false else { return false }
        if command.executable.contains("/") {
            let name = command.executable.split(separator: "/").last ?? ""
            return system.contains { command.executable == "\($0)/\(name)" }
        }
        // Without a PATH only the system's own folders are searched.
        guard let search else { return true }
        let first = search.split(separator: ":").map(String.init).first { FileManager.default.isExecutableFile(atPath: $0 + "/" + command.executable) }
        return first.map(system.contains) == true
    }

    /// Every path in the value is absolute and not in the project, also once its links are followed. Two names that differ only
    /// in case may be the same folder.
    private func staysOutside(_ value: String) -> Bool {
        guard value.contains("/") || value.contains(":") else { return value != "" && value != "." && value != ".." }
        return value.split(separator: ":", omittingEmptySubsequences: false).allSatisfy { entry in
            guard entry.hasPrefix("/") else { return false }
            let file = URL(fileURLWithPath: String(entry)).standardizedFileURL
            return [file.path, file.resolvingSymlinksInPath().path].map { $0.lowercased() }.allSatisfy { path in
                !folders.contains { path == $0 || path.hasPrefix($0 + "/") }
            }
        }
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
