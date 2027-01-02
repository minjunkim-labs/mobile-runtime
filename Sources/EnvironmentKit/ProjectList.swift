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
        /// false while only the list file was read, and the folder itself not yet. Such an item is not found either.
        public let isRead: Bool
        public var id: String { "\(folder.volume)/\(folder.file)/\(folder.created.timeIntervalSinceReferenceDate)" }
        /// From the text of the path alone: a file URL would ask the disk whether the path is a folder.
        public var name: String { (path as NSString).lastPathComponent }

        init(folder: RecordedFolder, path: String, isFound: Bool, isRead: Bool = true) {
            self.folder = folder; self.path = path; self.isFound = isFound; self.isRead = isRead
        }

        func read(isFound: Bool) -> Item { Item(folder: folder, path: path, isFound: isFound) }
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

    /// The list as its file has it. No listed folder is read, so nothing here waits for a disk.
    public func unread() throws -> [Item] {
        try records.all().map { Item(folder: $0.folder, path: $0.path, isFound: false, isRead: false) }
    }

    /// Reads the folder of one item. macOS may hold the first read of a folder until the person answers its question about the
    /// volume, so the main thread reads none that was not found before (`ShownProjectList`).
    public static func read(_ item: Item) -> Item { Self.item(Record(folder: item.folder, path: item.path)) }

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

    /// The entries on screen that stay although `items` no longer has them, in their order. A task that still runs must be seen and
    /// cancelled, and waited for before quitting, also when the list file is gone. Without a task an entry goes at the next read.
    public static func kept<Entry: Identifiable>(_ entries: [Entry], besides items: [Item], isBusy: (Entry) -> Bool) -> [Entry]
    where Entry.ID == String {
        let listed = Set(items.map(\.id))
        return entries.filter { !listed.contains($0.id) && isBusy($0) }
    }

    private static func item(_ record: Record) -> Item {
        Item(folder: record.folder, path: record.path, isFound: (try? RecordedFolder(URL(fileURLWithPath: record.path))) == record.folder)
    }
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

/// A project in the menu bar's menu: a header with its name and state, and the row's button under it. On screen the header names
/// the project for both. VoiceOver reads each line alone, so for it the command names the project too.
public struct ProjectMenuEntry: Equatable, Sendable {
    /// How many projects the menu lists. The window lists all of them.
    public static let limit = 8

    public let state: String
    public let command: String
    public let spokenCommand: String
    /// The row has no button now. A menu line stays and says what cannot be done.
    public let isEnabled: Bool

    /// `name`: from `names(_:)`. `row`: the second line of the project's row in the window.
    public init(name: String, row: String, action: ProjectRowAction, isCancelling: Bool) {
        let shown: ProjectRowAction = action != .none ? action : isCancelling ? .cancel : .run
        state = row.isEmpty ? name : "\(name): \(row)"
        command = shown.title ?? ""
        spokenCommand = "\(name) \(command)"
        isEnabled = action != .none
    }

    /// What the menu calls the folders at `paths`. Only those that share a name get parent folders, as many as tell them apart.
    /// The home folder is `~`, so its own path is never spelled out.
    public static func names(_ paths: [String], home: String = NSHomeDirectory()) -> [String] {
        let folders = paths.map { path -> [Substring] in
            let parts = path.split(separator: "/")
            guard path.hasPrefix(home + "/") else { return parts }
            return ["~"] + parts.dropFirst(home.split(separator: "/").count)
        }
        // A folder that is gone and the one that took its path cannot be told apart by it. Their state lines do that.
        let distinct = Set(folders)
        return folders.map { folder in
            guard let name = folder.last else { return "/" }
            let parents: ArraySlice<Substring> = folder.dropLast()
            let others: [ArraySlice<Substring>] = distinct.filter { $0 != folder && $0.last == name }.map { $0.dropLast() }
            guard !others.isEmpty, !parents.isEmpty else { return String(name) }
            var depth = 1
            while depth < parents.count, others.contains(where: { $0.suffix(depth) == parents.suffix(depth) }) { depth += 1 }
            return "\(name) (\(parents.suffix(depth).joined(separator: "/")))"
        }
    }

    /// The first ones in the order of the list. One with a task is never left out, because the menu is where it is cancelled
    /// while the window is closed.
    public static func listed<Project>(_ projects: [Project], isBusy: (Project) -> Bool) -> [Project] {
        var room = limit - projects.filter(isBusy).count
        return projects.filter { project in
            if isBusy(project) { return true }
            room -= 1
            return room >= 0
        }
    }
}

public extension GUIText {
    /// The second line of a row. `status`: what the project's own view says now, nil while it was not opened.
    /// `isRead`: false while the folder was not read yet, which is not the same as a folder that is gone.
    static func projectRow(framework: ProjectFramework?, isFound: Bool, isRead: Bool = true, status: String?) -> String {
        guard isRead else { return "폴더 확인 중" }
        guard isFound else { return "폴더를 찾을 수 없습니다. 옮겼으면 다시 추가하세요." }
        return [framework.map(Self.framework), status].compactMap { $0 }.joined(separator: " · ")
    }

    /// Under the projects of the menu bar's menu. It opens the list.
    static func projectMenuMore(_ count: Int) -> String { "프로젝트 \(count)개 더 보기" }
}
