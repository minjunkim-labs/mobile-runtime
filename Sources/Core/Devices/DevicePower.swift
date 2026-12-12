import Foundation

/// What the device home may do to a device: turn it on or off. Never create, wipe or delete.
public enum DevicePowerAction: String, Codable, Sendable {
    case start, stop
}

/// Whether the device home may start or stop a listed device, judged from the same
/// lease record `devices`, `up` and `down` read. A held device is never touched.
public enum DevicePowerJudgement: Sendable, Equatable {
    case allowed(DevicePowerAction)
    /// Another task holds it, or a hold exists whose owner cannot be confirmed.
    case held(DeviceUsage)
    /// Booting or shutting down: neither action is safe until it settles.
    case transitioning

    public init(_ device: DeviceListEntry) {
        guard device.usage.status == .free else { self = .held(device.usage); return }
        switch device.state {
        case .stopped: self = .allowed(.start)
        case .running: self = .allowed(.stop)
        case .transitioning: self = .transitioning
        }
    }

    /// The owner every device-home lease names. Not a folder path, so it never equals a project.
    public static let ownerProject = "device-home"

    public static func command(_ action: DevicePowerAction) -> String { "device \(action.rawValue)" }
}
