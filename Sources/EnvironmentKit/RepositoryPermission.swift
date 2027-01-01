import Core
import Foundation

/// The folders whose code the person allowed to run (ADR-0050 decision 2), one record for each real folder. Only the window
/// writes it, on the person's own press. Anything that cannot be confirmed reads as not allowed, so the window asks again.
public struct RepositoryPermissionStore: Sendable {
    public let file: URL
    private let leases: ResourceLeases

    public static var user: Self {
        Self(directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/dev.runstir"), leases: .user)
    }

    public init(directory: URL, leases: ResourceLeases) {
        file = directory.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent("repository-permissions.json")
        self.leases = leases
    }

    /// Not the path: a renamed folder stays the same one, and another folder at its old path does not.
    private struct Folder: Codable, Equatable {
        let volume: String
        let file: UInt64
        let created: Date
    }
    private struct Document: Codable {
        var version = 1
        var folders: [Folder] = []
    }

    public func isAllowed(_ directory: URL) -> Bool {
        guard let folder = try? Self.folder(directory), let document = try? read() else { return false }
        return document.folders.contains(folder)
    }

    public func allow(_ directory: URL) throws {
        let folder = try Self.folder(directory)
        try change { folders in if !folders.contains(folder) { folders.append(folder) } }
    }

    /// Also for a folder that was never allowed.
    public func forget(_ directory: URL) throws {
        let folder = try Self.folder(directory)
        try change { $0.removeAll { $0 == folder } }
    }

    private func change(_ edit: (inout [Folder]) -> Void) throws {
        let lease = try leases.acquire([.destination(file)], owner: LeaseOwner(
            operationId: UUID().uuidString, command: "repository-permission", project: file.path))
        defer { lease.release() }
        var document = try read()
        edit(&document.folders)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(document).write(to: file, options: .atomic)
    }

    private func read() throws -> Document {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: file.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Document() }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 4_000_000 else { throw Self.unreadable }
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
        guard document.version == 1 else { throw Self.unreadable }
        return document
    }

    private static func folder(_ directory: URL) throws -> Folder {
        let identity = try FolderIdentity(directory: directory)
        // The device number of a volume may change when it is mounted again. Its UUID does not.
        let values = try URL(fileURLWithPath: identity.path).resourceValues(forKeys: [.volumeUUIDStringKey, .creationDateKey])
        guard let volume = values.volumeUUIDString, let created = values.creationDate else { throw unreadable }
        return Folder(volume: volume, file: identity.file, created: created)
    }

    private static let unreadable = DomainError(summary: "The folder's permission could not be recorded.",
        remediation: Remediation(summary: "Inspect the permission record and the folder manually. Runstir did not repair or overwrite the record."))
}
