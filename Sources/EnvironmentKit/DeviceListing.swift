import AndroidKit
import Core
import Foundation
import SimulatorKit

/// The machine's virtual devices. The CLI and the GUI both read this, so they cannot
/// disagree and neither parses the other's text.
public enum DeviceListing {
    /// - Parameter platform: only this platform is read; nil reads both.
    public static func run(environment: [String: String], platform: ProjectPlatform? = nil,
                           runner suppliedRunner: (any ProcessRunner)? = nil,
                           inventory: DeviceInventory = DeviceInventory()) async throws -> DeviceList {
        let runner = suppliedRunner ?? SystemProcessRunner(environment: environment)
        var devices: [ObservedDevice] = []
        var platforms: [PlatformObservation] = []
        if platform != .android {
            let ios = try await SimulatorInventory(runner: runner, environment: environment).observe()
            devices += ios.devices
            platforms.append(ios.status)
        }
        if platform != .ios {
            let android = try await AndroidInventory(runner: runner, environment: environment).observe()
            devices += android.devices
            platforms.append(android.status)
        }
        return inventory.list(observed: devices, platforms: platforms)
    }
}

/// Human CLI output only. `--json` and the GUI keep the original values.
public enum DeviceListHumanOutput {
    public static func lines(_ list: DeviceList) -> (output: [String], errors: [String]) {
        var output: [String] = []
        for device in list.devices {
            let model = device.model.map { ", \($0)" } ?? ""
            let usage: String
            switch device.usage.status {
            case .free: usage = "free"
            case .inUse:
                usage = "in use by \(device.usage.project ?? "an unknown project")"
                    + (device.usage.command.map { " (\($0))" } ?? "")
            case .unknown: usage = "usage unknown"
            }
            output.append("\(device.platform.rawValue): \(device.name) — \(device.os)\(model), \(device.state.rawValue), \(device.origin.displayName), \(usage) [\(device.id)]\(device.directory.map { ", " + $0 } ?? "")")
            if let detail = device.usage.detail, device.usage.status != .free { output.append("  \(detail)") }
        }
        switch list.state {
        case .devices: break
        case .empty: output.append("no virtual devices on this machine")
        case .unavailable: output.append("no virtual devices were found, and not every platform could be read")
        }
        var errors = list.platforms.compactMap { observation in
            observation.reason.map { "\(observation.platform.rawValue): \($0)" }
        }
        if let warning = list.warning { errors.append(warning) }
        return (output.map(AppFileHumanOutput.escape), errors.map(AppFileHumanOutput.escape))
    }
}
