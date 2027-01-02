import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

// The waits are long because the main actor is shared with every other suite of a run, where a turn can take many seconds.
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

    @Test("a folder whose first read is held shows as not read yet, and neither the list nor the other folders wait for it", .timeLimit(.minutes(5)))
    func heldRead() async throws {
        try list.add(try repo.directory("held"))
        try list.add(try repo.directory("free"))
        // Stands for macOS, which holds the read until the person answers its question about the volume.
        let answer = DispatchSemaphore(value: 0)
        let shown = ShownProjectList(list) { item in
            // Bounded, so a list that reads on the calling thread fails this test and does not stop it.
            if item.name == "held" { _ = answer.wait(timeout: .now() + .seconds(240)) }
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

    @Test("a folder that was found is read again at once, and one that came back is noticed by a read in the background", .timeLimit(.minutes(5)))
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

    @Test("a read in the background that returns after the folder was added or taken off the list changes nothing", .timeLimit(.minutes(5)))
    func lateRead() async throws {
        let app = try repo.directory("app"), moved = repo.url("moved")
        try list.add(app)
        try FileManager.default.moveItem(at: app, to: moved)
        let started = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0), returned = DispatchSemaphore(value: 0)
        let shown = ShownProjectList(list) { item in
            // Only the read of the old path is held. It finds nothing there.
            guard item.path.hasSuffix("/app") else { return ProjectList.read(item) }
            started.signal()
            _ = answer.wait(timeout: .now() + .seconds(240))
            defer { returned.signal() }
            return ProjectList.read(item)
        }
        let changes = Changes()
        shown.onChange = { changes.signal() }
        #expect(try shown.items().map(\.isRead) == [false])
        let didStart = await waited(for: started)
        #expect(didStart)
        // The person adds the moved folder while the old path is still being read.
        let added = try shown.add(moved)
        #expect(try shown.items() == [added] && added.isFound)
        answer.signal()
        let didReturn = await waited(for: returned)
        #expect(didReturn)
        // The old answer would have come to the main actor by now.
        try await Task.sleep(for: .milliseconds(200))
        #expect(changes.isEmpty)
        #expect(try shown.items() == [added])
    }

    /// Off the main actor, so a read that reports back to it is not held up.
    private func waited(for semaphore: DispatchSemaphore) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: semaphore.wait(timeout: .now() + .seconds(240)) == .success) }
        }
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

    var isEmpty: Bool { unseen == 0 }

    func signal() { unseen += 1 }

    /// Ends with the test's time limit when no change comes.
    func next() async throws {
        while unseen == 0 { try await Task.sleep(for: .milliseconds(5)) }
        unseen -= 1
    }
}
