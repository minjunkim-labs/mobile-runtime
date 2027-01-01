import Core
import Foundation

/// The folders on the first screen (ADR-0050 decision 10), newest first. Only the window writes it. Adding a folder reads and
/// runs nothing in it, and taking one off the list leaves the folder as it is.
public struct ProjectList: Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        let folder: RecordedFolder
        public let path: String
        /// The same folder is still at that path. A moved one is found again once the person adds it.
        public let isFound: Bool
        public var id: String { "\(folder.volume)/\(folder.file)/\(folder.created.timeIntervalSinceReferenceDate)" }
        public var name: String { URL(fileURLWithPath: path).lastPathComponent }
        /// Read again now. Another folder may have taken the path since the list was read, and a permission given to that one
        /// would not leave with this item.
        public var isStillThere: Bool { ProjectList.holds(folder, path) }
    }

    struct Record: Codable, Sendable {
        let folder: RecordedFolder
        var path: String
    }

    private let records: FolderRecords<Record>
    private let permissions: RepositoryPermissionStore
    public var file: URL { records.file }

    public static var user: Self { Self(directory: FolderRecords<RecordedFolder>.directory, leases: .user) }

    public init(directory: URL, leases: ResourceLeases) {
        records = FolderRecords(directory: directory, name: "projects.json", command: "project-list", leases: leases,
            unreadable: DomainError(summary: "The project list could not be read.",
                remediation: Remediation(summary: "Inspect the project list file manually. Runstir did not repair or overwrite it.")))
        permissions = RepositoryPermissionStore(directory: directory, leases: leases)
    }

    public func items() throws -> [Item] { try records.all().map(Self.item) }

    /// The folder on top of the list. One that is listed already moves up, with the path it has now.
    @discardableResult
    public func add(_ directory: URL) throws -> Item {
        let record = Record(folder: try RecordedFolder(directory), path: try FolderIdentity(directory: directory).path)
        try records.change { all in
            all.removeAll { $0.folder == record.folder }
            all.insert(record, at: 0)
        }
        return Self.item(record)
    }

    /// Its permission goes first: a folder that is off the list is asked about again (decision 2).
    public func remove(_ item: Item) throws {
        try permissions.forget(item.folder)
        try records.change { $0.removeAll { $0.folder == item.folder } }
    }

    private static func item(_ record: Record) -> Item {
        Item(folder: record.folder, path: record.path, isFound: holds(record.folder, record.path))
    }

    private static func holds(_ folder: RecordedFolder, _ path: String) -> Bool { (try? RecordedFolder(URL(fileURLWithPath: path))) == folder }
}

/// What a row of the list offers. One button at most: the rest is in the project's own view.
public enum ProjectRowAction: Equatable, Sendable {
    case run, cancel, stop
    /// The folder is gone, or the cancellation waits for a tool.
    case none

    public init(isFound: Bool, isBusy: Bool, isCancelling: Bool, isRunning: Bool) {
        self = isCancelling ? .none : isBusy ? .cancel : !isFound ? .none : isRunning ? .stop : .run
    }

    public var title: String? {
        switch self {
        case .run: "실행"
        case .cancel: "작업 취소"
        case .stop: "종료"
        case .none: nil
        }
    }
}

public extension GUIText {
    /// The second line of a row. `status`: what the project's own view says now, nil while it was not opened.
    static func projectRow(framework: ProjectFramework?, isFound: Bool, status: String?) -> String {
        guard isFound else { return "폴더를 찾을 수 없습니다. 옮겼으면 다시 추가하세요." }
        return [framework.map(Self.framework), status].compactMap { $0 }.joined(separator: " · ")
    }
}
