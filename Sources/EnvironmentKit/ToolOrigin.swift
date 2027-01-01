import Core
import Foundation

/// The tools that an approved preparation put on this Mac, one record for each real folder (ADR-0050 decision 13). The cleanup
/// offers only what is recorded here. A tool from before this record, or from anything else, has none and is never removed.
public struct ToolOriginStore: Sendable {
    public struct Record: Codable, Equatable, Sendable {
        /// As the plan names it, e.g. `tools.node` or `platforms;android-36`.
        public let package: String
        public let version: String
        /// Where it was put. The folder itself is the identity: another one at this path is not this tool.
        public let path: String
        /// What the installation held while it wrote, e.g. the SDK that the package is in.
        public let root: String
        let folder: RecordedFolder
    }

    private let records: FolderRecords<Record>
    public var file: URL { records.file }

    public static var user: Self { Self(leases: .user) }

    /// Beside the device origins, so the CLI and the window share one record.
    public init(leases: ResourceLeases) {
        records = FolderRecords(directory: leases.directory, name: "tool-origins.json", command: "record-tool-origin", leases: leases,
            unreadable: DomainError(summary: "The record of installed tools could not be read.",
                remediation: Remediation(summary: "Inspect the tool origin record manually. Runstir did not repair or overwrite it.")))
    }

    /// Call right after an installation that created `destination`. Platform-managed resources have no folder of their own.
    public func record(_ metadata: InstallationMetadata) throws {
        guard metadata.artifact != nil, metadata.managed == nil else { return }
        let record = Record(package: metadata.package, version: metadata.revision, path: try FolderIdentity(directory: metadata.destination).path,
                            root: metadata.resourceRoot.path, folder: try RecordedFolder(metadata.destination))
        try records.change { all in
            // The new tool has its place, and a folder that is gone from a mounted volume does not come back.
            all.removeAll { $0.path == record.path || $0.folder == record.folder || Self.isGone($0) }
            all.append(record)
        }
    }

    /// Only those whose folder is still the one that was installed.
    public func installed() throws -> [Record] { try records.all().filter(Self.isThere) }

    /// Only the place that an installation gives this package and version is ever a tool, whatever the record says.
    static func isThere(_ record: Record) -> Bool {
        guard let place = place(record), ProjectUse.real(record.path) == ProjectUse.real(record.root) + "/" + place else { return false }
        return (try? RecordedFolder(URL(fileURLWithPath: record.path))) == record.folder
    }

    /// Inside the root, as the plans choose it.
    private static func place(_ record: Record) -> String? {
        guard [record.package.replacingOccurrences(of: ";", with: "/"), record.version].allSatisfy({ text in
            text.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { $0.range(of: #"\A[A-Za-z0-9_+\-][A-Za-z0-9_.+\-]*\z"#, options: .regularExpression) != nil }
        }) else { return nil }
        if record.package == "tools.mise" { return "manager/\(record.version)" }
        if record.package.hasPrefix("tools.") { return "installs/\(record.package.dropFirst("tools.".count))/\(record.version)" }
        let parts = record.package.split(separator: ";")
        if parts.count == 4, parts[0] == "flutter" { return "versions/\(parts[1])-\(parts[3])-\(record.version.prefix(12))" }
        let kinds = ["platforms", "build-tools", "system-images", "ndk", "cmake", "cmdline-tools"]
        guard parts.count > 1 && kinds.contains(String(parts[0])) || ["emulator", "platform-tools"].contains(record.package) else { return nil }
        return parts.joined(separator: "/")
    }

    /// Gone from a volume that is there. One on a volume that is not mounted may come back.
    private static func isGone(_ record: Record) -> Bool {
        guard !isThere(record) else { return false }
        var parent = URL(fileURLWithPath: record.path).deletingLastPathComponent()
        while parent.path != "/", !FileManager.default.fileExists(atPath: parent.path) { parent.deleteLastPathComponent() }
        return (try? parent.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString == record.folder.volume
    }

    /// After the tool was removed.
    func forget(_ record: Record) throws { try records.change { $0.removeAll { $0 == record } } }
}
