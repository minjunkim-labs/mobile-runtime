import ArgumentParser
import Core
import EnvironmentKit
import Foundation

struct Prebuild: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Plan and, after approval, run the official `expo prebuild` for a managed Expo app. Changes nothing without approval.")
    @Option(name: .long, help: "Project working folder.") var project: String?
    @Option(name: .long, help: "Detected app candidate id.") var app: String?
    @Flag(name: .long, help: "Inspect and return the change plan without making changes.") var plan = false
    @Option(name: .long, help: "Approve exactly the current plan-id. Conditions are rechecked before changes.") var approve: String?
    @Flag(name: .long, help: "Separately trust the repository's Expo config and plugins, which prebuild runs.") var trustRepository = false
    @Flag(name: .long, help: "Never prompt. Requires an exact --approve plan-id to make changes.") var nonInteractive = false
    @Flag(name: .long, help: "Emit one final JSON document on stdout. Implies non-interactive input.") var json = false
    @Flag(name: .long, help: "Emit versioned NDJSON progress on stderr.") var progressJson = false
    @Flag(name: [.short, .long], help: "Show tool invocations.") var verbose = false

    mutating func validate() throws {
        if plan && approve != nil { throw ValidationError("--plan and --approve cannot be combined.") }
    }

    func run() async throws {
        bootstrapLogging(verbose: verbose, silent: progressJson)
        let input = ProjectInspectionInput(directory: URL(fileURLWithPath: project ?? FileManager.default.currentDirectoryPath),
            environment: ProcessInfo.processInfo.environment, app: app)
        var approved = approve
        var trusted = trustRepository
        if !plan, approved == nil, !nonInteractive, !json, !progressJson, isatty(FileHandle.standardInput.fileDescriptor) == 1 {
            let proposed = try await cancellingOnSignals { await ExpoPrebuildExecution.run(input: input, planOnly: true) }
            Self.report(proposed, to: writeError)
            if let id = proposed.plan?.id {
                writeError("Type this exact plan-id to approve, or press Return to stop: \(id)")
                if readLine() == id {
                    approved = id
                    if !trusted {
                        writeError("Repository trust is separate. Inspect its Expo config and plugins. Type TRUST to allow them to run:")
                        trusted = readLine() == "TRUST"
                    }
                }
            }
        }
        let approvedID = approved
        let trust = trusted
        let structured = progressJson
        let result = try await cancellingOnSignals {
            await ExpoPrebuildExecution.run(input: input, planOnly: plan, approvedPlanID: approvedID, trustRepository: trust) { event in
                if structured {
                    if let line = try? event.encoded() { writeError(line) }
                } else {
                    writeError(AppFileHumanOutput.progress(event))
                }
            }
        }
        if json { print(try result.encoded(toolVersion: Tool.version)) } else { Self.report(result) { print($0) } }
        if result.exitCode != 0 { throw ExitCode(result.exitCode) }
    }

    private static func report(_ result: ExpoPrebuildResult, to write: (String) -> Void) {
        write("prebuild: \(result.operation.state)")
        if let plan = result.plan {
            write("plan-id: \(plan.id)")
            write("directory: \(plan.directory)")
            write("command: \(plan.command.joined(separator: " "))")
            write("creates: \(plan.creates.joined(separator: ", "))")
            write("may modify: \(plan.mayModify.isEmpty ? "nothing" : plan.mayModify.joined(separator: ", "))")
        }
        if let changes = result.operation.changes {
            write("files: \(changes.filesBefore) before, \(changes.filesAfter) after")
            for (folder, count) in changes.addedByFolder { write("added: \(folder) \(count) file(s)") }
            changes.modified.forEach { write("modified: \($0)") }
            changes.removed.forEach { write("removed: \($0)") }
            changes.unplanned.forEach { write("outside the plan: \($0)") }
        }
        if let error = result.operation.error { writeError(error) }
        if let next = result.operation.nextAction { write(next) }
        if let log = result.operation.log { write("log: \(log)") }
    }
}
