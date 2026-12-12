import AndroidKit
import Core
import Foundation
import SimulatorKit

/// What one device-home start or stop did. Only an observed new state is `succeeded`.
public struct DevicePowerResult: Sendable, Equatable {
    public enum Outcome: String, Sendable {
        case succeeded
        /// Another task holds the device, or its state no longer allows the action. Nothing was run.
        case refused
        case failed
        /// The action returned, but the new state was not observed.
        case unknown
        case cancelled
    }

    public let action: DevicePowerAction
    public let deviceID: String
    public let outcome: Outcome
    /// The owning task when a lease or claim refused the action; nil when it cannot be confirmed.
    public let owner: LeaseOwner?
    /// The tool's or the lease's own words; empty on success.
    public let detail: String
    /// The state observed after the action, when it could be read.
    public let state: DeviceRunState?

    public init(action: DevicePowerAction, deviceID: String, outcome: Outcome, owner: LeaseOwner? = nil,
                detail: String = "", state: DeviceRunState? = nil) {
        self.action = action
        self.deviceID = deviceID
        self.outcome = outcome
        self.owner = owner
        self.detail = detail
        self.state = state
    }
}

/// Starts or stops one device from the device home. The device lease and the claim check
/// are the same ones `up` and `down` use, so the CLI and the GUI refuse the same devices.
/// It records no claim: a device started here is pre-existing to a later `up`, so its `down` keeps it.
public enum DevicePower {
    public static func run(_ action: DevicePowerAction, device: DeviceListEntry, environment: [String: String],
                           runner suppliedRunner: (any ProcessRunner)? = nil, inventory: DeviceInventory = DeviceInventory(),
                           operationID: String = UUID().uuidString,
                           androidTimeouts: AndroidRuntimeTimeouts = AndroidRuntimeTimeouts(),
                           androidStopWait: Duration = .seconds(60)) async -> DevicePowerResult {
        let runner = suppliedRunner ?? SystemProcessRunner(environment: environment)
        func result(_ outcome: DevicePowerResult.Outcome, owner: LeaseOwner? = nil, _ detail: String = "",
                    state: DeviceRunState? = nil) -> DevicePowerResult {
            DevicePowerResult(action: action, deviceID: device.id, outcome: outcome, owner: owner, detail: detail, state: state)
        }
        func observe() async throws -> DeviceListEntry? {
            try await DeviceListing.run(environment: environment, platform: device.platform, runner: runner, inventory: inventory)
                .devices.first { $0.id == device.id }
        }
        let key = ResourceKey.device(device.platform, device.id)
        let owner = LeaseOwner(operationId: operationID, command: DevicePowerJudgement.command(action),
                               project: DevicePowerJudgement.ownerProject)
        let lease: ResourceLease
        do {
            lease = try inventory.leases.acquire([key], owner: owner)
        } catch let conflict as ResourceConflict {
            return result(.refused, owner: conflict.owner, conflict.reason)
        } catch {
            return result(.failed, "The device lease could not be taken: \(error)")
        }
        defer { lease.release() }
        do {
            // A finished run's claim or an unconfirmed reservation refuses here and stays in place:
            // the device home never observes another project's app, so it never settles its claim.
            try await inventory.leases.check(device: key, project: owner.project) { _ in
                .unknown("the device home does not observe other projects' apps")
            }
            // Read the state again under the lease, right before acting.
            guard let current = try await observe() else {
                return result(.refused, "The device is no longer listed. Nothing was run.")
            }
            let expected: DeviceRunState = action == .start ? .stopped : .running
            guard current.state == expected else {
                return result(.refused, "The device is \(current.state.rawValue) now. Nothing was run.", state: current.state)
            }
            switch (action, device.platform) {
            case (.start, .ios):
                try await SimulatorPower(runner: runner, environment: environment).boot(udid: device.id, name: device.name)
            case (.stop, .ios):
                try await SimulatorPower(runner: runner, environment: environment).shutdown(udid: device.id, name: device.name)
            case (.start, .android):
                let log = FileManager.default.temporaryDirectory.appendingPathComponent("dev.runstir-device-\(operationID)-emulator.log")
                try await AndroidDevicePower(runner: runner, environment: environment, timeouts: androidTimeouts)
                    .start(avd: device.name, log: log)
            case (.stop, .android):
                try await AndroidDevicePower(runner: runner, environment: environment, timeouts: androidTimeouts, stopWait: androidStopWait)
                    .stop(avd: device.name)
            }
            let after = try await observe()
            let goal: DeviceRunState = action == .start ? .running : .stopped
            guard let after, after.state == goal else {
                return result(.unknown, "The action returned, but the device was observed as \(after?.state.rawValue ?? "absent").",
                              state: after?.state)
            }
            return result(.succeeded, state: after.state)
        } catch let conflict as ResourceConflict {
            return result(.refused, owner: conflict.owner, conflict.reason)
        } catch is CancellationError {
            return result(.cancelled, "Cancelled. The device may still be changing state; refresh to see it.")
        } catch let error as DomainError {
            return result(.failed, error.message)
        } catch {
            return result(.failed, "\(error)")
        }
    }
}
