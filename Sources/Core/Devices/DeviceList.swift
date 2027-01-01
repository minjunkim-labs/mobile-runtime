import Foundation

/// Whether a virtual device is up right now.
public enum DeviceRunState: String, Codable, Sendable {
    case running, stopped
    /// Booting, creating or shutting down: neither up nor safely down.
    case transitioning
}

/// What a platform tool reported for one virtual device, before Runstir judges it.
public struct ObservedDevice: Sendable, Equatable {
    public let platform: ProjectPlatform
    /// The identity every workflow uses: a Simulator UDID or `avd:<name>`.
    public let id: String
    public let name: String
    public let os: String
    public let model: String?
    public let state: DeviceRunState
    /// Android only. The AVD folder is part of the identity that decides device origin.
    public let directory: URL?

    public init(platform: ProjectPlatform, id: String, name: String, os: String, model: String? = nil,
                state: DeviceRunState, directory: URL? = nil) {
        self.platform = platform
        self.id = id
        self.name = name
        self.os = os
        self.model = model
        self.state = state
        self.directory = directory
    }
}

/// Whether the platform's tools could be read. A platform that could not be read is
/// not the same as a platform with no devices.
public struct PlatformObservation: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case observed
        /// Some devices may be missing from the list; `reason` says why.
        case partial
        case unavailable
    }

    public let platform: ProjectPlatform
    public let status: Status
    public let reason: String?

    public init(platform: ProjectPlatform, status: Status, reason: String? = nil) {
        self.platform = platform
        self.status = status
        self.reason = reason
    }
}

/// Who is using a device, as the shared leases record it. Display only: it never
/// grants permission to stop, replace or delete the device.
public struct DeviceUsage: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case free
        case inUse = "in-use"
        /// A hold exists but its owner cannot be confirmed. The device is not free.
        case unknown
    }

    public let status: Status
    /// The project folder whose work holds the device.
    public let project: String?
    public let command: String?
    /// The app a finished run left on the device.
    public let appID: String?
    public let detail: String?

    public static let free = DeviceUsage(status: .free, project: nil, command: nil, appID: nil, detail: nil)

    public init(hold: DeviceHold) {
        switch hold {
        case .operation(let owner):
            self.init(status: .inUse, project: owner.project, command: owner.command, appID: nil,
                detail: "\(owner.command) operation \(owner.operationId) is running")
        case .claim(let claim):
            self.init(status: .inUse, project: claim.owner.project, command: claim.owner.command, appID: claim.appID,
                detail: "\(claim.appID) was left on it by a finished run and is not observed again here")
        case .unconfirmed(let owner):
            self.init(status: .inUse, project: owner.project, command: owner.command, appID: nil,
                detail: "the result of \(owner.command) operation \(owner.operationId) is unconfirmed")
        case .unreadable(let reason):
            self.init(status: .unknown, project: nil, command: nil, appID: nil, detail: reason)
        }
    }

    private init(status: Status, project: String?, command: String?, appID: String?, detail: String?) {
        self.status = status
        self.project = project
        self.command = command
        self.appID = appID
        self.detail = detail
    }
}

public struct DeviceListEntry: Codable, Sendable, Equatable {
    public let id: String
    public let platform: ProjectPlatform
    public let name: String
    public let os: String
    public let model: String?
    public let state: DeviceRunState
    public let origin: DeviceOrigin
    public let usage: DeviceUsage
    /// Android only: the AVD folder this entry stands for (ADR-0045 §7). Other folders are never merged in.
    public let directory: String?
}

/// The machine's virtual devices, judged once for the CLI and the GUI.
public struct DeviceList: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case devices
        /// Every platform was read and none has a device.
        case empty
        /// No device was found and some platform could not be read: absence is not proven.
        case unavailable
    }

    public let state: State
    public let platforms: [PlatformObservation]
    public let devices: [DeviceListEntry]
    /// Set when the device-origin record cannot be read; every origin is then unknown.
    public let warning: String?
}

/// Combines what the platform tools observed with Runstir's own records. The result
/// follows the machine: a device that is gone from the tools is gone from the list,
/// whatever the origin record or a lease still says about it.
public struct DeviceInventory: Sendable {
    public let origins: DeviceOriginStore
    public let leases: ResourceLeases

    public init(origins: DeviceOriginStore = .user, leases: ResourceLeases = .user) {
        self.origins = origins
        self.leases = leases
    }

    public func list(observed: [ObservedDevice], platforms: [PlatformObservation]) -> DeviceList {
        let entries = observed.map { device in
            DeviceListEntry(
                id: device.id, platform: device.platform, name: device.name, os: device.os,
                model: device.model, state: device.state,
                // The origin record keys an AVD by name, not by `avd:<name>`.
                origin: origins.origin(platform: device.platform,
                    id: device.platform == .android ? device.name : device.id, directory: device.directory),
                usage: leases.hold(on: .device(device.platform, device.id)).map(DeviceUsage.init(hold:)) ?? .free,
                directory: device.directory?.path)
        }.sorted { ($0.platform.rawValue, $0.name, $0.os, $0.id) < ($1.platform.rawValue, $1.name, $1.os, $1.id) }
        let state: DeviceList.State = !entries.isEmpty ? .devices
            : platforms.allSatisfy { $0.status == .observed } ? .empty : .unavailable
        return DeviceList(state: state, platforms: platforms.sorted { $0.platform.rawValue < $1.platform.rawValue },
            devices: entries, warning: origins.warning)
    }
}

/// `devices --json`: the envelope every command shares.
public struct DeviceListJSONDocument: Encodable, Sendable {
    public let schemaVersion = JSONOutput.schemaVersion
    public let toolVersion: String
    public let command = "devices"
    public let list: DeviceList

    public init(list: DeviceList, toolVersion: String) {
        self.list = list
        self.toolVersion = toolVersion
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, toolVersion, command, state, platforms, devices, warning
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(toolVersion, forKey: .toolVersion)
        try container.encode(command, forKey: .command)
        try container.encode(list.state, forKey: .state)
        try container.encode(list.platforms, forKey: .platforms)
        try container.encode(list.devices, forKey: .devices)
        try container.encodeIfPresent(list.warning, forKey: .warning)
    }

    public func encoded() throws -> String { try JSONOutput.encode(self) }
}
