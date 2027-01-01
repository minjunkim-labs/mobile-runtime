import Core
import Foundation

/// The real folder behind a path, as the window's own records name it. Not the path: a renamed folder stays the same one,
/// and another folder at its old path does not.
struct RecordedFolder: Codable, Equatable, Sendable {
    let volume: String
    let file: UInt64
    let created: Date

    init(_ directory: URL) throws {
        let identity = try FolderIdentity(directory: directory)
        // The device number of a volume may change when it is mounted again. Its UUID does not.
        let values = try URL(fileURLWithPath: identity.path).resourceValues(forKeys: [.volumeUUIDStringKey, .creationDateKey])
        guard let volume = values.volumeUUIDString, let created = values.creationDate else {
            throw DomainError(summary: "The folder could not be identified.", remediation: Remediation(summary: "Inspect the folder and its volume manually."))
        }
        self.volume = volume; file = identity.file; self.created = created
    }
}

/// One small JSON file that only the window writes, beside Runstir's other records. A file that cannot be read is never
/// repaired or overwritten.
struct FolderRecords<Record: Codable & Sendable>: Sendable {
    let file: URL
    let command: String
    let leases: ResourceLeases
    let unreadable: DomainError

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/dev.runstir")
    }

    init(directory: URL, name: String, command: String, leases: ResourceLeases, unreadable: DomainError) {
        file = directory.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent(name)
        self.command = command; self.leases = leases; self.unreadable = unreadable
    }

    private struct Document: Codable {
        var version = 1
        var folders: [Record] = []
    }

    func all() throws -> [Record] { try read().folders }

    func change(_ edit: (inout [Record]) -> Void) throws {
        let lease = try leases.acquire([.destination(file)], owner: LeaseOwner(
            operationId: UUID().uuidString, command: command, project: file.path))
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
              let size = attributes[.size] as? NSNumber, size.intValue <= 4_000_000 else { throw unreadable }
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: file))
        guard document.version == 1 else { throw unreadable }
        return document
    }
}
