import Core
import Foundation

/// The folders whose code the person allowed to run (ADR-0050 decision 2), one record for each real folder. Only the window
/// writes it, on the person's own press. Anything that cannot be confirmed reads as not allowed, so the window asks again.
public struct RepositoryPermissionStore: Sendable {
    private let records: FolderRecords<RecordedFolder>
    public var file: URL { records.file }

    public static var user: Self { Self(directory: FolderRecords<RecordedFolder>.directory, leases: .user) }

    public init(directory: URL, leases: ResourceLeases) {
        records = FolderRecords(directory: directory, name: "repository-permissions.json", command: "repository-permission", leases: leases,
            unreadable: DomainError(summary: "The folder's permission could not be recorded.",
                remediation: Remediation(summary: "Inspect the permission record and the folder manually. Runstir did not repair or overwrite the record.")))
    }

    public func isAllowed(_ directory: URL) -> Bool {
        guard let folder = try? RecordedFolder(directory), let folders = try? records.all() else { return false }
        return folders.contains(folder)
    }

    public func allow(_ directory: URL) throws {
        let folder = try RecordedFolder(directory)
        try records.change { folders in if !folders.contains(folder) { folders.append(folder) } }
    }

    /// Also for a folder that was never allowed.
    public func forget(_ directory: URL) throws { try forget(RecordedFolder(directory)) }

    /// By its record, so a folder that was moved or deleted is forgotten too.
    func forget(_ folder: RecordedFolder) throws {
        try records.change { $0.removeAll { $0 == folder } }
    }
}
