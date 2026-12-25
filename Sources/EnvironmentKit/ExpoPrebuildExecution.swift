import Core
import CryptoKit
import Foundation

/// What the official `expo prebuild` will do to a managed Expo app, shown before anything runs.
/// The id covers this plan and private digests of every source file, so any change re-plans.
public struct ExpoPrebuildPlan: Codable, Sendable, Equatable {
    public var id: String
    public let project: FolderIdentity
    public let app: String
    /// The Expo app folder the command runs in.
    public let directory: String
    /// Exact argv: the project's own `expo` binary, never a registry download.
    public let command: [String]
    /// Folders the command creates, relative to `directory`.
    public let creates: [String]
    /// Existing files the command may rewrite, relative to `directory`.
    public let mayModify: [String]
}

/// Before/after difference of the app folder, relative paths. `unplanned` is every change outside the plan.
public struct ExpoPrebuildChanges: Codable, Sendable, Equatable {
    public var added: [String] = []
    public var modified: [String] = []
    public var removed: [String] = []
    public var unplanned: [String] = []
    public var filesBefore = 0
    public var filesAfter = 0

    public init(added: [String] = [], modified: [String] = [], removed: [String] = [], unplanned: [String] = [],
                filesBefore: Int = 0, filesAfter: Int = 0) {
        (self.added, self.modified, self.removed, self.unplanned) = (added, modified, removed, unplanned)
        (self.filesBefore, self.filesAfter) = (filesBefore, filesAfter)
    }

    /// Added files counted per top-level entry (`ios/`, `android/`, a single file), in path order.
    public var addedByFolder: [(folder: String, count: Int)] {
        var counts: [String: Int] = [:]
        for path in added {
            let parts = path.split(separator: "/", maxSplits: 1)
            counts[parts.count > 1 ? parts[0] + "/" : path, default: 0] += 1
        }
        return counts.keys.sorted().map { ($0, counts[$0]!) }
    }
}

public struct ExpoPrebuildOperation: Encodable, Sendable {
    public let id: String
    public let kind = "prebuild"
    public var state = "needs-selection"
    public var requiredInput: [String] = []
    public var changes: ExpoPrebuildChanges?
    public var nextAction: String?
    public var error: String?
    public var log: String?
    public var conflict: ResourceConflict?
}

public struct ExpoPrebuildResult: Sendable {
    public var plan: ExpoPrebuildPlan?
    public var selection: ProjectSelection?
    public var operation: ExpoPrebuildOperation
    public var exitCode: Int32

    public func encoded(toolVersion: String) throws -> String {
        struct Document: Encodable {
            let schemaVersion = JSONOutput.schemaVersion
            let command = "prebuild"
            let toolVersion: String
            let status: CheckStatus
            let exitCode: Int32
            let selection: ProjectSelection?
            let plan: ExpoPrebuildPlan?
            let operation: ExpoPrebuildOperation
        }
        return try JSONOutput.encode(Document(toolVersion: toolVersion, status: exitCode == 0 ? .pass : .error,
            exitCode: exitCode, selection: selection, plan: plan, operation: operation))
    }
}

/// The one approval boundary for Expo managed prebuild, shared by `mobile prebuild` and the GUI.
/// Same rules as setup: exact plan-id, repository trust separately, recheck and folder lease before running.
public enum ExpoPrebuildExecution {
    public static func run(
        input: ProjectInspectionInput, planOnly: Bool = false,
        approvedPlanID: String? = nil, trustRepository: Bool = false,
        runner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user, logs: RunLogs? = nil,
        onEvent: @escaping @Sendable (WorkflowEvent) -> Void = { _ in }
    ) async -> ExpoPrebuildResult {
        var result = ExpoPrebuildResult(operation: ExpoPrebuildOperation(id: UUID().uuidString), exitCode: 1)
        let events = WorkflowEvents(id: result.operation.id, callback: onEvent)
        events.send("started", state: "running", detail: "Inspect Expo prebuild")
        let host = runner ?? SystemProcessRunner(environment: input.environment, workingDirectory: input.directory)
        var before: [String: String]?
        var root: URL?
        var plan: ExpoPrebuildPlan?
        do {
            try Task.checkCancellation()
            let first = try inspect(input)
            result.selection = first.selection
            guard let anchor = first.anchor, let current = first.plan else {
                result.operation.requiredInput = first.selection.requiredInput
                result.operation.error = first.error
                result.operation.state = first.state
                result.operation.nextAction = first.nextAction
                result.exitCode = first.state == "not-required" ? 0 : 1
                return finish(result, events)
            }
            result.plan = current
            plan = current
            if planOnly || approvedPlanID == nil {
                result.operation.state = "needs-approval"
                result.operation.nextAction = "Review this plan. Approve only its exact plan-id; repository trust is separate."
                result.exitCode = planOnly ? 0 : 1
                return finish(result, events)
            }
            guard approvedPlanID == current.id else {
                result.operation.state = "needs-approval"
                result.operation.error = "Plan conditions changed. Nothing was run and no file changed."
                result.operation.nextAction = "Review the new plan and approve its new plan-id."
                return finish(result, events)
            }
            guard trustRepository else {
                result.operation.state = "waiting-manual"
                result.operation.requiredInput = ["--trust-repository"]
                result.operation.nextAction = "Prebuild runs the repository's Expo config and plugins. Inspect them, then trust this repository separately from plan approval."
                return finish(result, events)
            }
            // The same workspace lease as setup and up, so a monorepo install and prebuild never overlap.
            let folder = try FolderIdentity(directory: anchor.workspaceRoot?.directory ?? anchor.directory)
            let lease = try leases.acquire([.folder(folder)],
                owner: LeaseOwner(operationId: result.operation.id, command: "prebuild", project: folder.path))
            defer { lease.release() }
            // Recheck under the lease: another operation may have changed the folder since approval.
            let fresh = try inspect(input)
            guard fresh.plan?.id == current.id else {
                result.plan = fresh.plan
                result.operation.state = fresh.plan == nil ? fresh.state : "needs-approval"
                result.operation.error = "Conditions changed immediately before execution. Nothing was run."
                result.operation.nextAction = fresh.plan == nil ? fresh.nextAction : "Review and approve the new plan-id."
                return finish(result, events)
            }
            // Doctor's gate: a committed toolchain that cannot be verified never falls back to the host PATH.
            let environment = await ProjectExecutionEnvironment.resolve(anchor: anchor, hostRunner: host)
            let activation = try await environment.run()
            guard activation.status == .pass else {
                result.operation.state = "waiting-manual"
                result.operation.error = "The project toolchain is not usable: \(activation.observed ?? "unknown"). Nothing was run."
                result.operation.nextAction = activation.remediation?.summary
                return finish(result, events)
            }
            root = anchor.directory
            before = try PreparationExecution.sourceFiles(anchor.directory)
            let log = try (logs ?? RunLogs(project: anchor.directory)).url("expo-prebuild.log")
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            result.operation.log = log.path
            var command = ProcessCommand(current.command[0], Array(current.command.dropFirst()),
                workingDirectory: anchor.directory, timeout: nil)
            command.output = .streamed(to: log)
            let excerpt = LineExcerpt(limit: 10) { $0.localizedCaseInsensitiveContains("error") }
            result.operation.state = "running"
            events.send("stage", stage: "prebuild", state: "running", detail: command.description)
            let output = try await environment.runner.run(command, onLine: { excerpt.append($0) })
            try Task.checkCancellation()
            let changes = try diff(before: before ?? [:], root: anchor.directory, plan: current)
            result.operation.changes = changes
            let missing = current.creates.filter { ["ios/", "android/"].contains($0) }
                .filter { !FileManager.default.fileExists(atPath: anchor.directory.appendingPathComponent($0).path) }
            if !output.terminationStatus.isSuccess {
                events.send("stage", stage: "prebuild", state: "failed")
                result.operation.state = changes.isUnchanged ? "failed" : "partial"
                result.operation.error = "expo prebuild failed (\(output.terminationStatus))" + (excerpt.text.isEmpty ? "" : ": \(excerpt.text)")
                result.operation.nextAction = "Read the log. Runstir did not restore or delete any file; inspect the listed changes before trying again."
            } else if !missing.isEmpty || !changes.unplanned.isEmpty {
                events.send("stage", stage: "prebuild", state: "failed")
                result.operation.state = "partial"
                result.operation.error = (missing.isEmpty ? "" : "Expected folders are missing: \(missing.joined(separator: ", ")). ")
                    + (changes.unplanned.isEmpty ? "" : "Changes outside the approved plan: \(changes.unplanned.joined(separator: ", ")).")
                result.operation.nextAction = "Runstir did not restore or delete any file. Inspect the listed changes, then check the environment again."
            } else {
                events.send("stage", stage: "prebuild", state: "succeeded")
                result.operation.state = "succeeded"
                result.exitCode = 0
                result.operation.nextAction = "Native folders were generated. Check the environment again; Pods and the build run with `mobile up`."
            }
        } catch {
            if let root, let before, let plan { result.operation.changes = try? diff(before: before, root: root, plan: plan) }
            // Without the files from before the run, prebuild never started: there is no change to inspect.
            let started = before != nil
            let changed = result.operation.changes.map { !$0.isUnchanged } ?? false
            switch error {
            case is CancellationError:
                result.exitCode = 130
                result.operation.state = "cancelled"
                result.operation.nextAction = started ? "Changes made before cancellation were kept. Inspect them, then plan again." : "Plan again."
            case let conflict as ResourceConflict:
                result.operation.state = "failed"
                result.operation.conflict = conflict
                result.operation.error = conflict.domainError.message
                result.operation.nextAction = conflict.domainError.remediation.summary
            default:
                result.operation.state = changed ? "partial" : "failed"
                result.operation.error = (error as? DomainError)?.message ?? message(error)
                result.operation.nextAction = started ? "Runstir did not restore or delete any file. Inspect the listed changes, then plan again."
                    : "Fix the cause, then plan again."
            }
            events.send("stage", stage: "prebuild", state: result.operation.state)
        }
        return finish(result, events)
    }

    /// Foundation prints a file it could not read as a dump of its user info, so only the path and the cause are kept.
    /// Any other error stays as it prints itself.
    private static func message(_ error: any Error) -> String {
        let file = error as NSError
        // Foundation's codes for reading a file. Its domain also holds decoding errors, whose details matter.
        guard file.domain == NSCocoaErrorDomain, (256..<512).contains(file.code) else { return String(describing: error) }
        let unread = (file.userInfo[NSFilePathErrorKey] as? String).map { "\($0) could not be read" } ?? "A file could not be read"
        let cause = switch CocoaError.Code(rawValue: file.code) {
        case .fileReadNoPermission: "no permission to read it"
        case .fileReadNoSuchFile: "it does not exist"
        default: "\((file.userInfo[NSUnderlyingErrorKey] as? NSError ?? file).localizedDescription) (\(file.domain) \(file.code))"
        }
        return "\(unread) — \(cause)"
    }

    /// Whether a window offers prebuild for this selection: the selected app is a managed Expo app.
    /// Read from the folder alone; a managed app has no platform to choose, so no doctor report says so.
    public static func isOffered(_ selection: ProjectSelection?) -> Bool {
        guard let selected = selection?.selected, selected.isExpo else { return false }
        return ProjectAnchor.detect(candidate: selected)?.isManagedExpo == true
    }

    private static func finish(_ result: ExpoPrebuildResult, _ events: WorkflowEvents) -> ExpoPrebuildResult {
        events.send(result.operation.state == "cancelled" ? "cancelled" : "finished",
                    state: result.operation.state, detail: result.operation.nextAction)
        return result
    }

    struct Inspection {
        var selection: ProjectSelection
        var anchor: ProjectAnchor?
        var plan: ExpoPrebuildPlan?
        var state = "needs-selection"
        var error: String?
        var nextAction: String?
    }

    /// Read-only. Runs no process: the plan comes from the folder alone, so CLI and GUI agree on it.
    static func inspect(_ input: ProjectInspectionInput) throws -> Inspection {
        let detected = try ProjectInspectionInput(directory: input.directory, environment: input.environment,
            app: input.app, entrypoint: input.entrypoint).selection()
        // Prebuild generates both platforms, so the platform is never a required choice.
        let selection = ProjectSelection(directory: detected.directory, candidates: detected.candidates,
            selected: detected.selected, platform: nil,
            requiredInput: detected.requiredInput.filter { $0 != "--platform" }, error: detected.error)
        var value = Inspection(selection: selection)
        guard selection.error == nil, selection.requiredInput.isEmpty, let selected = selection.selected,
              let anchor = ProjectAnchor.detect(candidate: selected) else {
            value.error = selection.error ?? (selection.requiredInput.isEmpty ? "Choose a detected project app." : nil)
            value.state = selection.error == nil ? "needs-selection" : "failed"
            return value
        }
        value.anchor = anchor
        guard anchor.isManagedExpo else {
            value.state = "not-required"
            value.nextAction = "This app is not a managed Expo app without ios/ and android/. Nothing to prebuild."
            return value
        }
        guard let expo = localExpo(anchor) else {
            value.state = "waiting-manual"
            value.error = "The project's own expo package is not installed, so there is no local prebuild to run."
            value.nextAction = "Install the project's dependencies first (\(anchor.installCommand)), then plan again. Runstir never downloads a generator."
            return value
        }
        let directory = anchor.directory
        var plan = ExpoPrebuildPlan(id: "", project: try FolderIdentity(directory: directory), app: selected.id,
            directory: directory.path, command: [expo.path, "prebuild", "--no-install"],
            creates: ["android/", "ios/", ".expo/"],
            mayModify: mayModify.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Private digests stay out of the public plan but bind its id to the folder's current content.
        let files = try PreparationExecution.sourceFiles(directory)
        var identity = try encoder.encode(plan)
        identity.append(Data(files.keys.sorted().map { "\n\($0)=\(files[$0]!)" }.joined().utf8))
        plan.id = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        value.plan = plan
        value.state = "needs-approval"
        return value
    }

    /// Files the official command rewrites: the static config (bundle identifier, package) and the run scripts.
    static let mayModify = ["app.json", "package.json", ".gitignore"]

    /// The project's installed `expo` binary, nearest first up to the workspace root, inside that root only.
    private static func localExpo(_ anchor: ProjectAnchor) -> URL? {
        let top = (anchor.workspaceRoot?.directory ?? anchor.directory).resolvingSymlinksInPath()
        var directory = anchor.directory.resolvingSymlinksInPath()
        while true {
            let binary = directory.appendingPathComponent("node_modules/.bin/expo")
            let target = binary.resolvingSymlinksInPath().path
            if FileManager.default.isExecutableFile(atPath: binary.path), target.hasPrefix(top.path + "/") { return binary }
            guard directory.path.hasPrefix(top.path + "/") else { return nil }
            directory.deleteLastPathComponent()
        }
    }

    static func diff(before: [String: String], root: URL, plan: ExpoPrebuildPlan) throws -> ExpoPrebuildChanges {
        let after = try PreparationExecution.sourceFiles(root)
        // The enumerator may report the physical form (`/private/var/...`), which `resolvingSymlinksInPath` strips.
        let physical = realpath(root.path, nil).map { pointer in defer { free(pointer) }; return String(cString: pointer) }
        let prefixes = [root.path, physical].compactMap { $0.map { $0 + "/" } }
        let relative = { (path: String) in prefixes.first(where: path.hasPrefix).map { String(path.dropFirst($0.count)) } ?? path }
        var changes = ExpoPrebuildChanges(filesBefore: before.count, filesAfter: after.count)
        for path in Set(before.keys).union(after.keys).sorted() where before[path] != after[path] {
            let name = relative(path)
            if before[path] == nil { changes.added.append(name) } else if after[path] == nil { changes.removed.append(name) } else { changes.modified.append(name) }
            // Only additions under planned folders and rewrites of planned files are covered; a removal never is.
            let planned = before[path] == nil ? plan.creates.contains { name.hasPrefix($0) }
                : after[path] != nil && plan.mayModify.contains(name)
            if !planned { changes.unplanned.append(name) }
        }
        return changes
    }
}

extension ExpoPrebuildChanges {
    var isUnchanged: Bool { added.isEmpty && modified.isEmpty && removed.isEmpty }
}
