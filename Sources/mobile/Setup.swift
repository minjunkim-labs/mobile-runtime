import ArgumentParser
import Core
import Dispatch
import EnvironmentKit
import Foundation

struct Setup: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Inspect and approve environment preparation. Does not build or launch an app.")
    @Option(name: .long, help: "Project working folder.") var project: String?
    @Option(name: .long, help: "Detected app candidate id.") var app: String?
    @Option(name: .long, help: "Existing Dart entrypoint relative to the selected Flutter app. Defaults to lib/main.dart.") var entrypoint: String?
    @Option(name: .long, help: "Execution platform hint. RN and Flutter setup still cover both platforms.") var platform: MobilePlatform?
    @Option(name: .long, help: "Android application module. Defaults to mobile.yml or the only module.") var module: String?
    @Option(name: .long, help: "Android debuggable variant. Defaults to mobile.yml, debug, or the only variant.") var variant: String?
    @Flag(name: .long, help: "Inspect and return the change plan without making changes.") var plan = false
    @Option(name: .long, help: "Approve exactly the current plan-id. Conditions are rechecked before changes.") var approve: String?
    @Flag(name: .long, help: "Separately trust repository dependency scripts. Does not accept licenses or grant administrator permission.") var trustRepository = false
    @Flag(name: .long, help: "Never prompt. Requires an exact --approve plan-id to make changes.") var nonInteractive = false
    @Flag(name: .long, help: "Emit one final JSON document on stdout. Implies non-interactive input.") var json = false
    @Flag(name: .long, help: "Emit versioned NDJSON progress on stderr.") var progressJson = false
    @Flag(name: [.short, .long], help: "Show tool invocations.") var verbose = false

    mutating func validate() throws {
        if let entrypoint, entrypoint.isEmpty { throw ValidationError("--entrypoint requires a nonempty Dart path.") }
        if plan && approve != nil { throw ValidationError("--plan and --approve cannot be combined.") }
    }

    func run() async throws {
        bootstrapLogging(verbose: verbose, silent: progressJson)
        let input = ProjectInspectionInput(directory: URL(fileURLWithPath: project ?? FileManager.default.currentDirectoryPath),
            environment: ProcessInfo.processInfo.environment, app: app,
            platform: platform.flatMap { ProjectPlatform(rawValue: $0.rawValue) }, entrypoint: entrypoint)
        var approved = approve
        var trusted = trustRepository
        if !plan, approved == nil, !nonInteractive, !json, !progressJson, isatty(FileHandle.standardInput.fileDescriptor) == 1 {
            let proposed = try await cancellingOnSignals { await PreparationExecution.run(input: input, planOnly: true, module: module, variant: variant) }
            writeError(try proposed.encoded(toolVersion: Tool.version))
            if let id = proposed.plan?.id {
                writeError("Type this exact plan-id to approve, or press Return to stop: \(id)")
                if readLine() == id {
                    approved = id
                    if !trusted, proposed.plan?.steps.contains(where: { $0.kind == "align" }) == true {
                        writeError("Repository trust is separate. Inspect its scripts. Type TRUST to allow dependency scripts:")
                        trusted = readLine() == "TRUST"
                    }
                }
            }
        }
        let approvedID = approved
        let trust = trusted
        let structured = progressJson
        let result = try await cancellingOnSignals {
            await PreparationExecution.run(input: input, planOnly: plan, approvedPlanID: approvedID, trustRepository: trust,
                module: module, variant: variant) { event in
                if structured {
                    if let line = try? event.encoded() { writeError(line) }
                } else {
                    writeError("\(event.stageId ?? event.kind): \(event.state)\(event.detail.map { " — \($0)" } ?? "")")
                }
            }
        }
        if json { print(try result.encoded(toolVersion: Tool.version)) }
        else {
            print("setup: \(result.operation.state)")
            if let plan = result.plan {
                print("plan-id: \(plan.id)")
                plan.inspectionLines.forEach { print($0) }
                for step in plan.steps {
                    print("\(step.id) [\(step.kind)] \(step.target)\(step.command.map { " — \($0)" } ?? "")")
                    if let advice = step.remediation {
                        print(advice.summary)
                        // "Run this command" needs its command (#556).
                        if let command = advice.command, command != step.command { print("  \(command)") }
                    }
                }
                for platform in plan.platforms { print("\(platform.platform.rawValue): \(platform.state)") }
            }
            if let error = result.operation.error { writeError(error) }
            if let step = result.operation.failedStep { writeError("failed step: \(step)") }
            if let next = result.operation.nextAction { print(next) }
            for path in result.operation.changedFiles { print("changed file: \(path)") }
            if let log = result.operation.log { print("log: \(log)") }
        }
        if result.exitCode != 0 { throw ExitCode(result.exitCode) }
    }
}
