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

    /// By path. The window allows an item of its list instead, which another folder cannot stand in for.
    func allow(_ directory: URL) throws {
        let folder = try RecordedFolder(directory)
        try records.change { folders in if !folders.contains(folder) { folders.append(folder) } }
    }

    /// Only the folder of this item. Another one may have taken its path since the list was read, and a permission for that one
    /// would stay after the item left the list.
    public func allow(_ item: ProjectList.Item) throws {
        guard try RecordedFolder(URL(fileURLWithPath: item.path)) == item.folder else {
            throw DomainError(summary: "Another folder is at this path now.", remediation: Remediation(summary: "Add the folder to the project list again."))
        }
        try records.change { folders in if !folders.contains(item.folder) { folders.append(item.folder) } }
    }

    /// The item's own folder, wherever it is now, and not one that took its path. Also for one that was never allowed.
    public func forget(_ item: ProjectList.Item) throws { try forget(item.folder) }

    func forget(_ directory: URL) throws { try forget(RecordedFolder(directory)) }

    /// By its record, so a folder that was moved or deleted is forgotten too.
    func forget(_ folder: RecordedFolder) throws {
        try records.change { $0.removeAll { $0 == folder } }
    }
}
