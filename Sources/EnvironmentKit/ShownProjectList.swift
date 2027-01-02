import Core
import Foundation

/// The project list as the window shows it. macOS may hold the first read of a folder until the person answers its question
/// about the volume, and a main thread that waits there shows no window at all (#546). So the main thread reads a folder
/// again only after a read in the background found it. Any other folder keeps what was last found, and is read in the background.
@MainActor
public final class ShownProjectList {
    private let list: ProjectList
    private let read: @Sendable (ProjectList.Item) -> ProjectList.Item
    /// What the last read of each folder found, by the id of its item. No entry while it was never read.
    private var found: [String: Bool] = [:]
    private var reading: Set<String> = []
    /// A read in the background found something else than `items()` last gave.
    public var onChange: (@MainActor () -> Void)?

    public var file: URL { list.file }

    /// `read`: for tests, which cannot make macOS ask.
    public init(_ list: ProjectList = .user, read: @escaping @Sendable (ProjectList.Item) -> ProjectList.Item = { ProjectList.read($0) }) {
        self.list = list
        self.read = read
    }

    /// Waits for the list file and for folders that were found before, and for no other folder.
    public func items() throws -> [ProjectList.Item] {
        try list.unread().map { item in
            if found[item.id] == true { return note(read(item)) }
            readInBackground(item)
            return found[item.id] == nil ? item : item.read(isFound: false)
        }
    }

    /// The person picked the folder, so it is read here.
    @discardableResult
    public func add(_ directory: URL) throws -> ProjectList.Item { note(try list.add(directory)) }

    public func remove(_ item: ProjectList.Item) throws {
        try list.remove(item)
        found[item.id] = nil
    }

    private func note(_ item: ProjectList.Item) -> ProjectList.Item {
        found[item.id] = item.isFound
        return item
    }

    private func readInBackground(_ item: ProjectList.Item) {
        guard reading.insert(item.id).inserted else { return }
        let read = read
        // A queue of its own threads: each read may wait for the person, and the threads of the concurrency pool are few.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = read(item)
            Task { @MainActor [weak self] in self?.finish(result) }
        }
    }

    private func finish(_ item: ProjectList.Item) {
        reading.remove(item.id)
        guard found[item.id] != item.isFound else { return }
        found[item.id] = item.isFound
        onChange?()
    }
}
