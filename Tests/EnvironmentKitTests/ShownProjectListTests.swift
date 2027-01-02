import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("the window lists its projects without waiting for a folder that was not read yet (#546)")
@MainActor
struct ShownProjectListTests {
    private let home: FixtureRepo
    private let repo: FixtureRepo
    private let list: ProjectList
    init() throws {
        home = try FixtureRepo(); repo = try FixtureRepo()
        list = ProjectList(directory: home.url("support"), leases: ResourceLeases(directory: home.url("leases")))
    }

    @Test("a folder whose first read is held shows as not read yet, and neither the list nor the other folders wait for it", .timeLimit(.minutes(1)))
    func heldRead() async throws {
        try list.add(try repo.directory("held"))
        try list.add(try repo.directory("free"))
        // Stands for macOS, which holds the read until the person answers its question about the volume.
        let answer = DispatchSemaphore(value: 0)
        let shown = ShownProjectList(list) { item in
            // Bounded, so a list that reads on the calling thread fails this test and does not stop it.
            if item.name == "held" { _ = answer.wait(timeout: .now() + .seconds(20)) }
            return ProjectList.read(item)
        }
        let changes = Changes()
        shown.onChange = { changes.signal() }
        // As when Runstir starts: the list is there at once, and no folder was waited for.
        let first = try shown.items()
        #expect(first.map(\.name) == ["free", "held"])
        #expect(first.allSatisfy { !$0.isRead && !$0.isFound })
        try await changes.next()
        let second = try shown.items()
        #expect(second.map(\.isFound) == [true, false] && second.map(\.isRead) == [true, false])
        #expect(GUIText.projectRow(framework: nil, isFound: second[1].isFound, isRead: second[1].isRead, status: nil) == "폴더 확인 중")
        #expect(ProjectRowAction(isFound: second[1].isFound, isBusy: false, isCancelling: false, isRunning: false) == .none)
        answer.signal()
        try await changes.next()
        #expect(try shown.items().allSatisfy { $0.isFound && $0.isRead })
    }

    @Test("a folder that was found is read again at once, and one that came back is noticed by a read in the background", .timeLimit(.minutes(1)))
    func foundAndBack() async throws {
        let app = try repo.directory("app"), moved = repo.url("moved")
        let shown = ShownProjectList(list)
        let changes = Changes()
        shown.onChange = { changes.signal() }
        // The person picked it, so it was read there.
        let added = try shown.add(app)
        #expect(added.isFound && added.isRead)
        #expect(try shown.items() == [added])
        try FileManager.default.moveItem(at: app, to: moved)
        // Gone since: the next read says so at once, and says that the folder is gone, not that it was not read.
        #expect(try shown.items() == [added.read(isFound: false)])
        try FileManager.default.moveItem(at: moved, to: app)
        // Back: it was not found last, so it is not read on this thread, and the list has the last answer until the read returns.
        #expect(try shown.items() == [added.read(isFound: false)])
        try await changes.next()
        #expect(try shown.items() == [added])
        try shown.remove(added)
        #expect(try shown.items().isEmpty)
    }

    @Test("the list file alone gives every project, also one whose folder is gone")
    func unread() throws {
        let app = try repo.directory("app")
        try list.add(app)
        try FileManager.default.removeItem(at: app)
        let items = try list.unread()
        #expect(items.map(\.name) == ["app"] && items.allSatisfy { !$0.isRead && !$0.isFound })
        #expect(items.map(ProjectList.read) == items.map { $0.read(isFound: false) })
    }
}

/// The changes that the list reported, one at a time.
@MainActor
private final class Changes {
    private var unseen = 0

    func signal() { unseen += 1 }

    /// Ends with the test's time limit when no change comes.
    func next() async throws {
        while unseen == 0 { try await Task.sleep(for: .milliseconds(5)) }
        unseen -= 1
    }
}
