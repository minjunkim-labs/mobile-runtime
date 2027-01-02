import Foundation

/// One name per real resource. CLI, GUI and separate processes derive the same key,
/// so they collide on the same lock.
public struct ResourceKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    private init(_ rawValue: String) { self.rawValue = rawValue }

    /// The real folder: symlinks and path aliases share one key.
    public static func folder(_ identity: FolderIdentity) -> Self {
        Self("folder:\(identity.volume):\(identity.file)")
    }

    public static func appFile(_ identity: AppFileIdentity) -> Self {
        // Stable if a user replaces the bytes at the same path while a task is active.
        Self("app-file:\(identity.path)")
    }

    public static func appFileObject(_ identity: AppFileIdentity) -> Self {
        Self("app-file-object:\(identity.volume):\(identity.file)")
    }

    /// The canonical path stays the same before and after installation creates it.
    public static func destination(_ url: URL) -> Self {
        Self("destination:\(url.resolvingSymlinksInPath().standardizedFileURL.path)")
    }

    public static func device(_ platform: ProjectPlatform, _ id: String) -> Self {
        Self("device:\(platform.rawValue):\(id)")
    }

    public static func app(_ platform: ProjectPlatform, device: String, appID: String) -> Self {
        Self("app:\(platform.rawValue):\(device):\(appID)")
    }

    public static func port(_ port: Int) -> Self { Self("port:\(port)") }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var description: String { rawValue }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct LeaseOwner: Codable, Sendable, Equatable {
    public let operationId: String
    public let command: String
    public let project: String
    /// Shown to people only. Liveness comes from the kernel lock or a fresh observation,
    /// never from a pid that the system can reuse.
    public let pid: Int32

    public init(operationId: String, command: String, project: String,
                pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        self.operationId = operationId
        self.command = command
        self.project = project
        self.pid = pid
    }
}

public struct ResourceConflict: Error, Codable, Sendable, Equatable {
    public let key: ResourceKey
    /// nil when the owner cannot be confirmed. The resource is preserved either way.
    public let owner: LeaseOwner?
    public let reason: String
    /// Set when no live operation owns the resource, such as an app a finished run left.
    public let next: Remediation?

    public init(key: ResourceKey, owner: LeaseOwner?, reason: String, next: Remediation? = nil) {
        self.key = key
        self.owner = owner
        self.reason = reason
        self.next = next
    }

    public var domainError: DomainError {
        DomainError(
            summary: "\(key) is in use: \(reason)",
            remediation: next ?? Remediation(summary: "Select another resource or explicitly stop the owning operation, then check again. Nothing was switched, stopped, queued or removed.")
        )
    }
}

/// Nonblocking process leases in one fixed per-user directory. The kernel drops a lock
/// when its process ends, so a dead owner never blocks and a live one always does.
public struct ResourceLeases: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Independent of TMPDIR, so every client of one user meets the same locks.
    public static var user: ResourceLeases {
        ResourceLeases(directory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/dev.runstir/leases"))
    }

    /// What holds any lease now, of every client of this user. nil for a holder whose record cannot be read. It only looks: an
    /// operation may start right after.
    public func activeOperations() throws -> [LeaseOwner?] {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: directory.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        return try names.filter { $0.hasSuffix(".lock") }.sorted().compactMap { name -> LeaseOwner?? in
            let location = directory.appendingPathComponent(name)
            let descriptor = open(location.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            defer { close(descriptor) }
            if flock(descriptor, LOCK_SH | LOCK_NB) == 0 { _ = flock(descriptor, LOCK_UN); return nil }
            return .some((try? Data(contentsOf: location)).flatMap { try? JSONDecoder().decode(LeaseOwner.self, from: $0) })
        }
    }

    /// Takes every key or none: a conflict releases only the keys this call took.
    public func acquire(_ keys: [ResourceKey], owner: LeaseOwner) throws -> ResourceLease {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lease = ResourceLease()
        // One global order, so two operations never each hold half of the other's keys.
        for key in Set(keys).sorted() {
            try lease.take(key, file: file(key, "lock"), owner: owner)
        }
        return lease
    }

    func file(_ key: ResourceKey, _ suffix: String) -> URL {
        // FNV-1a: stable across processes. A collision only adds a false conflict.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.rawValue.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return directory.appendingPathComponent(String(repeating: "0", count: 16 - hex.count) + hex + "." + suffix)
    }
}

public final class ResourceLease: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptors: [Int32] = []

    fileprivate init() {}

    deinit { release() }

    fileprivate func take(_ key: ResourceKey, file: URL, owner: LeaseOwner) throws {
        // Close-on-exec: a detached Metro or emulator must not inherit the lock.
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            guard code == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            let holder = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(LeaseOwner.self, from: $0) }
            throw ResourceConflict(key: key, owner: holder, reason: holder.map {
                "held by \($0.command) operation \($0.operationId) for \($0.project) (pid \($0.pid))"
            } ?? "a running process holds it and its owner record is missing or unreadable")
        }
        lock.withLock { descriptors.append(descriptor) }
        // A record already here belongs to a process the kernel released: replace it.
        let record = try JSONEncoder().encode(owner)
        let written = record.withUnsafeBytes { ftruncate(descriptor, 0) == 0 ? pwrite(descriptor, $0.baseAddress, $0.count, 0) : -1 }
        guard written == record.count else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Idempotent. Releases only this operation's keys.
    public func release() {
        lock.withLock {
            for descriptor in descriptors.reversed() {
                _ = ftruncate(descriptor, 0)
                _ = flock(descriptor, LOCK_UN)
                close(descriptor)
            }
            descriptors = []
        }
    }
}

/// What a finished run leaves on a device. The lease ends with the command; the app
/// and its device stay in use until someone observes otherwise.
public struct ResourceClaim: Codable, Sendable, Equatable {
    public let device: ResourceKey
    public let platform: ProjectPlatform
    /// The handle an observer addresses: a Simulator udid or an adb serial.
    public let handle: String
    public let appID: String
    public let owner: LeaseOwner

    public init(device: ResourceKey, platform: ProjectPlatform, handle: String, appID: String, owner: LeaseOwner) {
        self.device = device
        self.platform = platform
        self.handle = handle
        self.appID = appID
        self.owner = owner
    }

    public var app: ResourceKey { .app(platform, device: handle, appID: appID) }
}

public enum ClaimObservation: Sendable, Equatable {
    case running(String)
    case stopped
    case unknown(String)
}

/// A previous reservation bound to the store, device and exact operation replacing it.
public struct InstallationReservation: Sendable {
    fileprivate let directory: URL
    fileprivate let device: ResourceKey
    fileprivate let owner: LeaseOwner
    fileprivate let previous: DeviceReservation?
}

extension ResourceLeases {
    /// A legacy install record may name a device but cannot prove its folder owner.
    /// Read the existing reservation book without creating or changing a claim.
    public func ownsClaim(device: ResourceKey, project: String, appID: String) throws -> Bool {
        try claim(device: device, project: project)?.appID == appID
    }

    /// This project's app claim on `device`, if any. Another project's claim and a
    /// reservation without a claim are nil; a redirected or unreadable claim throws.
    public func claim(device: ResourceKey, project: String) throws -> ResourceClaim? {
        do {
            guard try FileManager.default.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory,
                  try regularClaimFile(file(device, "claim")) else {
                throw ResourceConflict(key: device, owner: nil, reason: "the previous app claim is redirected or unreadable")
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        guard let saved = try reservation(device: device), let claim = saved.claim,
              saved.owner.project == project, claim.device == device else { return nil }
        return claim
    }

    private func regularClaimFile(_ location: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
        return attributes[.type] as? FileAttributeType == .typeRegular
            && (attributes[.size] as? NSNumber).map { $0.uint64Value <= 1_048_576 } == true
    }

    /// Call while holding `device`, before changes. A failed final record leaves this
    /// owner's unconfirmed reservation in place so another project cannot take over.
    public func reserve(device: ResourceKey, owner: LeaseOwner) throws {
        try write(DeviceReservation(owner: owner, claim: nil), device: device)
    }

    /// Hold the device lease through installation and any subsequent restoration.
    public func reserveForInstallation(device: ResourceKey, owner: LeaseOwner) throws -> InstallationReservation {
        let previous = try reservation(device: device)
        if let previous, previous.owner.project != owner.project {
            throw ResourceConflict(key: device, owner: previous.owner, reason: "another project's reservation was preserved")
        }
        try reserve(device: device, owner: owner)
        return InstallationReservation(directory: directory, device: device, owner: owner, previous: previous)
    }

    /// Only a verified no-change rejection permits restoring the state before this install.
    /// An earlier reservation without a claim was this project's unconfirmed one. It is restored too,
    /// unless `settlingEarlierUnconfirmed` says this run proved that unconfirmed state gone and left
    /// nothing for a later down to find it by (#421). An earlier app claim is always restored.
    public func restoreAfterRejectedInstallation(_ saved: InstallationReservation,
                                                 settlingEarlierUnconfirmed: Bool = false) throws {
        guard directory == saved.directory else {
            throw ResourceConflict(key: saved.device, owner: nil, reason: "the reservation belongs to a different store")
        }
        let current = try reservation(device: saved.device)
        guard current?.owner == saved.owner, current?.claim == nil else {
            throw ResourceConflict(key: saved.device, owner: current?.owner,
                reason: "the installation reservation changed and was preserved")
        }
        if let previous = saved.previous, previous.claim != nil || !settlingEarlierUnconfirmed {
            try write(previous, device: saved.device)
        } else { try FileManager.default.removeItem(at: file(saved.device, "claim")) }
    }

    public func record(_ claim: ResourceClaim) throws {
        try write(DeviceReservation(owner: claim.owner, claim: claim), device: claim.device)
    }

    private func write(_ reservation: DeviceReservation, device: ResourceKey) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(reservation).write(to: file(device, "claim"), options: .atomic)
    }

    /// Call under the device lease only after its owning runtime has been verified stopped.
    public func releaseAfterTeardown(device: ResourceKey, project: String) throws {
        guard let reservation = try reservation(device: device) else { return }
        guard reservation.owner.project == project else {
            throw ResourceConflict(key: device, owner: reservation.owner,
                reason: "the device claim belongs to another project and was preserved")
        }
        try FileManager.default.removeItem(at: file(device, "claim"))
    }

    private func reservation(device: ResourceKey) throws -> DeviceReservation? {
        let file = file(device, "claim")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let unreadable = ResourceConflict(key: device, owner: nil,
            reason: "a previous run's claim on this device is unreadable or inconsistent: \(file.path)")
        guard let data = try? Data(contentsOf: file), let reservation = Self.decode(data),
              reservation.claim.map({ $0.device == device }) ?? true else { throw unreadable }
        return reservation
    }

    private static func decode(_ data: Data) -> DeviceReservation? {
        let reservation: DeviceReservation
        // Existing installations wrote ResourceClaim directly rather than a reservation.
        if let claim = try? JSONDecoder().decode(ResourceClaim.self, from: data) {
            reservation = DeviceReservation(owner: claim.owner, claim: claim)
        } else if let saved = try? JSONDecoder().decode(DeviceReservation.self, from: data) {
            reservation = saved
        } else {
            return nil
        }
        if let claim = reservation.claim, claim.owner != reservation.owner { return nil }
        return reservation
    }

    /// App claims this project's finished runs left, for a `down` with no active run to name
    /// their devices. A redirected, oversized, unreadable or misplaced file names no owner and
    /// is left alone; reservations without a claim are never listed.
    public func claims(project: String, platform: ProjectPlatform) throws -> [ResourceClaim] {
        try savedReservations().compactMap { location, reservation in
            guard let claim = reservation.claim, claim.owner.project == project, claim.platform == platform,
                  file(claim.device, "claim") == location else { return nil }
            return claim
        }
    }

    /// Whether an operation of this project ended without recording its result on some device. Such a
    /// reservation does not name its device, so the caller asks `hold(on:)` of each device it knows.
    public func hasUnconfirmed(project: String) throws -> Bool {
        try savedReservations().contains { $0.reservation.claim == nil && $0.reservation.owner.project == project }
    }

    /// Every record that can be read, in a fixed order. The rest names no owner and is left alone.
    private func savedReservations() throws -> [(location: URL, reservation: DeviceReservation)] {
        let names: [String]
        do {
            guard try FileManager.default.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw ResourceConflict(key: .destination(directory), owner: nil, reason: "the app claim directory is redirected")
            }
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        return names.filter { $0.hasSuffix(".claim") }.sorted().compactMap { name in
            let location = directory.appendingPathComponent(name)
            guard (try? regularClaimFile(location)) == true, let data = try? Data(contentsOf: location),
                  let reservation = Self.decode(data) else { return nil }
            return (location, reservation)
        }
    }

    /// Call while holding `device`. Another project's claim is observed again; only an
    /// observed stop removes it. A running or unobservable app blocks the device.
    public func check(device: ResourceKey, project: String,
                      observe: (ResourceClaim) async throws -> ClaimObservation) async throws {
        let file = file(device, "claim")
        guard let reservation = try reservation(device: device) else { return }
        guard reservation.owner.project != project else { return }
        guard let claim = reservation.claim else {
            let owner = reservation.owner
            // That operation has ended without a claim; a finished up records one that its down settles (#373).
            let android = "device:\(ProjectPlatform.android.rawValue):"
            var next: Remediation?
            if owner.command == "up", device.rawValue.hasPrefix(android) {
                // Name the reserved AVD: a bare up may need --device or select another one.
                let up = "mobile up --platform android --device \(shellArgument(String(device.rawValue.dropFirst(android.count))))"
                next = Remediation(
                    summary: "Run \(up) in \(owner.project) so its result is recorded, then run mobile down --platform android there and check again. Nothing was switched, stopped, queued or removed.",
                    command: up)
            } else if owner.command == "up", device.rawValue.hasPrefix("device:\(ProjectPlatform.ios.rawValue):") {
                next = Remediation(
                    summary: "Run mobile down --platform ios in \(owner.project) to release this unfinished reservation, then check again. Nothing was switched, stopped, queued or removed.",
                    command: "mobile down --platform ios")
            }
            throw ResourceConflict(key: device, owner: owner,
                reason: "the result of \(owner.command) operation \(owner.operationId) for \(owner.project) is unconfirmed; its device reservation stays at \(file.path)",
                next: next)
        }
        let leftBehind = "\(claim.appID) from \(claim.owner.project) (\(claim.owner.command) operation \(claim.owner.operationId))"
        // That operation has ended; the owner's Android down settles its claim (#361).
        let next = claim.platform == .android ? Remediation(
            summary: "Start this AVD if it is off, run mobile down --platform android in \(claim.owner.project) to stop \(claim.appID) and release its claim, then check again. Nothing was switched, stopped, queued or removed.",
            command: "mobile down --platform android") : nil
        switch try await observe(claim) {
        case .stopped:
            try? FileManager.default.removeItem(at: file)
        case .running(let detail):
            throw ResourceConflict(key: claim.app, owner: claim.owner, reason: "\(leftBehind) is still running on this device after its run finished: \(detail)", next: next)
        case .unknown(let detail):
            throw ResourceConflict(key: claim.app, owner: claim.owner, reason: "\(leftBehind) may still be running; it could not be observed: \(detail). The claim stays at \(file.path)", next: next)
        }
    }
}

/// Why a device is not free, as the leases record it.
public enum DeviceHold: Sendable, Equatable {
    /// A live operation holds the device lock now.
    case operation(LeaseOwner)
    /// A finished run left this app on the device. It is observed again only by the next up or down.
    case claim(ResourceClaim)
    /// An operation ended without recording its result; the device stays reserved for it.
    case unconfirmed(LeaseOwner)
    /// A hold exists but cannot be read or attributed. The device is not free.
    case unreadable(String)
}

extension ResourceLeases {
    /// Read-only: takes nothing, repairs nothing and removes no stale claim, so a listing
    /// never changes what `up` and `down` later find. The shared-lock probe only fails
    /// an exclusive attempt that lands in that instant, which `up` and `down` report as
    /// a conflict they can be rerun after.
    public func hold(on device: ResourceKey) -> DeviceHold? {
        let lock = file(device, "lock")
        let descriptor = open(lock.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            defer { close(descriptor) }
            if flock(descriptor, LOCK_SH | LOCK_NB) == 0 {
                _ = flock(descriptor, LOCK_UN)
            } else if errno == EWOULDBLOCK {
                let owner = (try? Data(contentsOf: lock)).flatMap { try? JSONDecoder().decode(LeaseOwner.self, from: $0) }
                return owner.map(DeviceHold.operation)
                    ?? .unreadable("a running process holds it and its owner record is missing or unreadable")
            } else {
                return .unreadable("the device lock cannot be probed: \(String(cString: strerror(errno)))")
            }
        } else if errno != ENOENT {
            return .unreadable("the device lock cannot be opened: \(String(cString: strerror(errno)))")
        }
        do {
            guard try FileManager.default.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                return .unreadable("the lease directory is redirected")
            }
            let claim = file(device, "claim")
            guard FileManager.default.fileExists(atPath: claim.path) else { return nil }
            guard try regularClaimFile(claim) else { return .unreadable("the device claim is redirected or oversized: \(claim.path)") }
            guard let saved = try reservation(device: device) else { return nil }
            return saved.claim.map(DeviceHold.claim) ?? .unconfirmed(saved.owner)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch let conflict as ResourceConflict {
            return .unreadable(conflict.reason)
        } catch {
            return .unreadable("the device claim cannot be read: \(error.localizedDescription)")
        }
    }
}

fileprivate struct DeviceReservation: Codable, Sendable {
    let owner: LeaseOwner
    let claim: ResourceClaim?
}
