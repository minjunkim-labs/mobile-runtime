import Core
import Foundation

/// Boots or shuts down one existing Simulator for the device home. It never creates,
/// erases or deletes one. The caller holds the device lease.
public struct SimulatorPower: Sendable {
    private let runner: any ProcessRunner
    private let locator: XcodeLocator

    public init(runner: any ProcessRunner, environment: [String: String]) {
        self.runner = runner
        locator = XcodeLocator(runner: runner, developerDirOverride: environment["DEVELOPER_DIR"])
    }

    /// Returns once the Simulator has finished booting, the way `up` waits for it.
    public func boot(udid: String, name: String) async throws {
        _ = try await locator.locate()
        try await bootSimulator(udid: udid, name: name, runner: runner, environment: await locator.pinnedEnvironment())
    }

    public func shutdown(udid: String, name: String) async throws {
        _ = try await locator.locate()
        let command = ProcessCommand("xcrun", ["simctl", "shutdown", udid],
            environment: await locator.pinnedEnvironment(), timeout: .seconds(120))
        let result = try await runner.run(command)
        guard result.terminationStatus.isSuccess else {
            throw DomainError(summary: "\(name) did not shut down",
                observed: result.standardError.firstLine ?? result.standardOutput.firstLine ?? "`\(command.description)` failed",
                remediation: Remediation(summary: "Shut it down from the Simulator app, then refresh the device list.",
                    command: "xcrun simctl shutdown \(udid)"))
        }
    }
}
