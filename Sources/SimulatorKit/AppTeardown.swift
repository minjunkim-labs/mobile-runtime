import Core
import Foundation

/// `down`'s app half: terminate the app this project installed, on the simulator it
/// was installed on, as the install record says.
///
/// Nothing is uninstalled and the record is not deleted — `down` stops the app, and
/// the app is still installed afterwards, which is what the record still describes.
public struct AppTeardown: Sendable {
    public static let id = "app"

    private let logs: RunLogs
    private let runner: any ProcessRunner
    private let locator: XcodeLocator
    private let leases: ResourceLeases
    private let ownerProject: String?

    public init(logs: RunLogs, runner: any ProcessRunner, locator: XcodeLocator,
                leases: ResourceLeases = .user, ownerProject: String? = nil) {
        self.logs = logs
        self.runner = runner
        self.locator = locator
        self.leases = leases
        self.ownerProject = ownerProject
    }

    public func run() async -> TeardownItem {
        let record: InstallRecord
        do {
            guard let saved = try InstallRecord.read(from: logs, leases: leases, ownerProject: ownerProject) else {
                return .skipped(Self.id, "no install record — nothing to stop")
            }
            record = saved
        } catch {
            return .blocked(Self.id, error as? DomainError ?? DomainError(
                summary: "The install record could not be confirmed.",
                remediation: Remediation(summary: "Inspect the existing record. Existing apps were preserved.")))
        }

        let result = try? await runner.run(
            ProcessCommand(
                "xcrun", ["simctl", "terminate", record.udid, record.bundleId],
                environment: await locator.pinnedEnvironment(),
                timeout: .seconds(30)
            )
        )
        // Every failure ignored, the runner's own included — `launch` already made
        // this judgement for the same command: an app that was not running is not a
        // failure to stop it, and simctl says so with a paragraph and exit 3.
        //
        // What simctl said, rather than why we think it said it: "not running" is the
        // usual reason and not the only one, and a guess printed as a fact is the
        // habit the `unidentifiable` verdict exists to break.
        guard let result, result.terminationStatus.isSuccess else {
            let said = result?.combinedOutput.lastLines(1) ?? "simctl could not be run"
            return .skipped(Self.id, "\(record.bundleId) was not stopped — \(said)")
        }
        return .stopped(Self.id, "\(record.bundleId) on \(record.udid)")
    }
}

/// Whether an app a finished `up` left on a Simulator is still running there. A
/// shut-down Simulator runs nothing; any other failure stays unknown.
public func simulatorAppObservation(udid: String, bundleID: String, runner: any ProcessRunner,
                                    locator: XcodeLocator) async throws -> ClaimObservation {
    switch try await runningApps(udid: udid, runner: runner, locator: locator) {
    case .unknown(let said): return .unknown(said)
    case .running(let apps):
        guard let app = apps.first(where: { $0.bundleID == bundleID }) else { return .stopped }
        return .running("\(bundleID) pid \(app.pid) on \(udid)")
    }
}

public let simulatorReservationID = "ios.reservation"

/// The Simulators that an `up` of this project reserved and ended without recording its result. simctl is
/// asked only when there is such a reservation. Call while holding the project's folder.
public func simulatorReservations(project: String, leases: ResourceLeases, runner: any ProcessRunner,
                                  locator: XcodeLocator) async throws -> [String] {
    guard try leases.hasUnconfirmed(project: project) else { return [] }
    let command = SimctlDeviceList.command(environment: await locator.pinnedEnvironment())
    let result = try await runner.run(command)
    guard result.terminationStatus.isSuccess, let list = SimctlDeviceList.decode(result.standardOutput) else {
        throw ToolUnavailable(description: "`\(command.description)` did not list the simulators — "
            + (result.standardError.firstLine ?? "its output was not a device list"))
    }
    return list.devices.values.joined().map(\.udid).sorted().filter { udid in
        guard case .unconfirmed(let owner) = leases.hold(on: .device(.ios, udid)) else { return false }
        return owner.project == project
    }
}

/// Releases one of `simulatorReservations` once nothing that run could have left is running there. Call while
/// holding the device, after `AppTeardown` stopped the recorded app. Nothing else is stopped here.
///
/// - Parameter installed: what the project's install record names. It names the app only for its own
///   Simulator; on another one the run may have left any app, so every app but Apple's own counts.
public func simulatorReservationCleanup(udid: String, installed: InstallRecord?, leases: ResourceLeases, project: String,
                                        runner: any ProcessRunner, locator: XcodeLocator) async throws -> TeardownItem {
    switch try await runningApps(udid: udid, runner: runner, locator: locator) {
    case .unknown(let said):
        return .unknown(simulatorReservationID, "the unfinished reservation on Simulator \(udid) was preserved; its apps could not be observed: \(said)")
    case .running(let apps):
        let left = apps.first { app in
            if let installed, installed.udid == udid { return app.bundleID == installed.bundleId }
            return !app.bundleID.hasPrefix("com.apple.")
        }
        if let left {
            return .unknown(simulatorReservationID, "the unfinished reservation on Simulator \(udid) was preserved because \(left.bundleID) is still running there. "
                + "Stop that app or shut down the Simulator, then run mobile down --platform ios again.")
        }
        try leases.releaseAfterTeardown(device: .device(.ios, udid), project: project)
        return .stopped(simulatorReservationID, "released the unfinished reservation on Simulator \(udid)")
    }
}

private enum RunningApps {
    /// Empty also for a Simulator that is shut down or deleted.
    case running([(bundleID: String, pid: Int32)])
    case unknown(String)
}

private func runningApps(udid: String, runner: any ProcessRunner, locator: XcodeLocator) async throws -> RunningApps {
    let result: ProcessResult
    do {
        result = try await runner.run(ProcessCommand("xcrun", ["simctl", "spawn", udid, "launchctl", "list"],
            environment: await locator.pinnedEnvironment(), timeout: .seconds(30)))
    } catch let error where !(error is CancellationError) {
        return .unknown("simctl could not be run: \(error)")
    }
    guard result.terminationStatus.isSuccess else {
        // simctl 27: a shut-down Simulator exits 149, a deleted one exits 148.
        let said = result.combinedOutput
        return said.contains("device is not booted") || said.contains("Invalid device: \(udid)") ? .running([]) : .unknown(said.lastLines(1))
    }
    // launchctl keeps a job for an exited app; only a numeric pid column is a live process.
    let label = "UIKitApplication:"
    return .running(result.standardOutput.split(whereSeparator: \.isNewline).compactMap { line in
        let columns = line.split(separator: "\t")
        guard columns.count == 3, let pid = Int32(columns[0]), columns[2].hasPrefix(label),
              let end = columns[2].firstIndex(of: "[") else { return nil }
        return (String(columns[2][..<end].dropFirst(label.count)), pid)
    })
}
