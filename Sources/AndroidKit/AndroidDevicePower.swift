import Core
import Foundation

/// Starts or stops one installed AVD's Emulator for the device home, with the commands
/// `up` and `down` use. It never creates, wipes or deletes an AVD. The caller holds the device lease.
public struct AndroidDevicePower: Sendable {
    private let runner: any ProcessRunner
    private let sdk: URL?
    private let timeouts: AndroidRuntimeTimeouts
    /// How long a killed Emulator may take to leave `adb devices`.
    private let stopWait: Duration

    public init(runner: any ProcessRunner, environment: [String: String],
                timeouts: AndroidRuntimeTimeouts = AndroidRuntimeTimeouts(), stopWait: Duration = .seconds(60)) {
        self.runner = runner
        // The same SDK the device list reads.
        sdk = environment["ANDROID_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() : nil }
        self.timeouts = timeouts
        self.stopWait = stopWait
    }

    /// Spawns `emulator -avd <name>` detached, so it outlives this operation, and waits as long
    /// as `up` does for it to be ready. A ready AVD counts only while the started launcher lives.
    public func start(avd name: String, log: URL) async throws {
        let sdk = try requiredSDK()
        let emulator = sdk.appendingPathComponent("emulator/emulator")
        guard FileManager.default.isExecutableFile(atPath: emulator.path) else {
            throw Self.failure("The SDK has no emulator/emulator, so \(name) cannot be started.")
        }
        guard try await serials(of: name).isEmpty else {
            throw Self.failure("An Emulator for \(name) is already running. Nothing was started.")
        }
        // A serial that ran before our launcher is never the Emulator it starts (ADR-0043).
        let preexisting = Set(try await serials(sdk: sdk))
        let pid = try await runner.spawnDetached(ProcessCommand(emulator.path, ["-avd", name]), logFile: log)
        let deadline = ContinuousClock.now + timeouts.boot
        while true {
            var ready = false
            if let serial = try await serials(of: name).first(where: { !preexisting.contains($0) }) {
                ready = try await androidEmulatorReadiness(serial: serial, adb: { try await adb($0, sdk: sdk) }) != nil
            }
            // Checked after readiness, as `up` does: an AVD that appears after our launcher exits is not ours.
            switch try await androidLauncherPresence(pid, runner: runner) {
            case false?:
                throw Self.failure("The Emulator launcher Runstir started (pid \(pid)) exited before \(name) became ready. See \(log.path).")
            case nil:
                throw Self.failure("Whether the Emulator launcher Runstir started (pid \(pid)) is alive could not be confirmed.")
            case true?:
                if ready { return }
            }
            guard ContinuousClock.now < deadline else {
                throw Self.failure("\(name) did not become ready within \(timeouts.boot). Runstir left it running.")
            }
            try await Task.sleep(for: timeouts.poll)
        }
    }

    /// `adb emu kill` on the one Emulator that reports this AVD, then waits for it to leave adb.
    public func stop(avd name: String) async throws {
        let sdk = try requiredSDK()
        let running = try await serials(of: name)
        guard running.count == 1, let serial = running.first else {
            throw Self.failure(running.isEmpty ? "No running Emulator reports \(name). Nothing was stopped."
                : "More than one Emulator reports \(name). Nothing was stopped.")
        }
        let kill = try await adb(["-s", serial, "emu", "kill"], sdk: sdk)
        guard kill.terminationStatus.isSuccess else {
            throw Self.failure("`adb -s \(serial) emu kill` failed: \(kill.combinedOutput.lastLines(4))")
        }
        let deadline = ContinuousClock.now + stopWait
        while try await serials(sdk: sdk).contains(serial) {
            guard ContinuousClock.now < deadline else {
                throw Self.failure("\(name) is still listed by adb \(stopWait) after the stop request.")
            }
            try await Task.sleep(for: timeouts.poll)
        }
    }

    private func requiredSDK() throws -> URL {
        guard let sdk else { throw Self.failure("ANDROID_HOME must name the installed Android SDK.") }
        return sdk
    }

    /// Emulator serials whose AVD name is `name`. An Emulator that cannot say its name is not matched.
    private func serials(of name: String) async throws -> [String] {
        let sdk = try requiredSDK()
        var matched: [String] = []
        for serial in try await serials(sdk: sdk) {
            let identity = try await adb(["-s", serial, "emu", "avd", "name"], sdk: sdk)
            if identity.terminationStatus.isSuccess, androidAVDName(from: identity.standardOutput) == name { matched.append(serial) }
        }
        return matched
    }

    private func serials(sdk: URL) async throws -> [String] {
        let result = try await adb(["devices"], sdk: sdk)
        guard result.terminationStatus.isSuccess, result.standardOutput.contains("List of devices attached") else {
            throw Self.failure("adb could not list connected Emulators.")
        }
        return result.standardOutput.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[0].range(of: #"^emulator-[0-9]+$"#, options: .regularExpression) != nil else { return nil }
            return String(fields[0])
        }
    }

    private func adb(_ arguments: [String], sdk: URL) async throws -> ProcessResult {
        try await runner.run(ProcessCommand(sdk.appendingPathComponent("platform-tools/adb").path, arguments, timeout: .seconds(30)))
    }

    private static func failure(_ summary: String) -> DomainError {
        DomainError(summary: summary, remediation: Remediation(summary: "Refresh the device list and check the Emulator's state."))
    }
}
