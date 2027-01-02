import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("the first screen lists real folders, and one that leaves the list loses its permission")
struct ProjectListTests {
    private let home: FixtureRepo
    private let repo: FixtureRepo
    private let list: ProjectList
    private let permissions: RepositoryPermissionStore
    init() throws {
        home = try FixtureRepo(); repo = try FixtureRepo()
        let leases = ResourceLeases(directory: home.url("leases"))
        list = ProjectList(directory: home.url("support"), leases: leases)
        permissions = RepositoryPermissionStore(directory: home.url("support"), leases: leases)
    }

    @Test("the newest is on top, and a folder stands once under every path to it")
    func order() throws {
        let one = try repo.directory("one"), two = try repo.directory("two")
        #expect(try list.items().isEmpty)
        try list.add(one)
        try list.add(two)
        #expect(try list.items().map(\.name) == ["two", "one"])
        let link = repo.url("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: one)
        let again = try list.add(link)
        let items = try list.items()
        #expect(items.map(\.name) == ["one", "two"] && items.first == again && items.allSatisfy(\.isFound))
        #expect(Set(items.map(\.id)).count == 2)
        // Adding a folder allows nothing.
        #expect(!permissions.isAllowed(one))
        #expect(throws: (any Error).self) { try list.add(repo.url("absent")) }
    }

    @Test("a moved folder is not found at its old path, also when another one took it, and keeps its place once it is added again")
    func moved() throws {
        let app = try repo.directory("app")
        let item = try list.add(app)
        let moved = repo.url("moved")
        try FileManager.default.moveItem(at: app, to: moved)
        #expect(try list.items().map(\.isFound) == [false])
        try repo.directory("app")
        #expect(try list.items().map(\.isFound) == [false])
        // The list was read before the other folder came. Allowing the item does not allow that one.
        #expect(item.isFound)
        #expect(throws: DomainError.self) { try permissions.allow(item) }
        #expect(!permissions.isAllowed(app) && !permissions.isAllowed(moved))
        let found = try list.add(moved)
        #expect(found.id == item.id && found.isFound && found.name == "moved")
        try permissions.allow(found)
        #expect(permissions.isAllowed(moved) && !permissions.isAllowed(app))
        #expect(try list.items() == [found])
        // Taking it back from the item read before the move forgets its folder, and not the one at the old path.
        try permissions.allow(app)
        try permissions.forget(item)
        #expect(permissions.isAllowed(app) && !permissions.isAllowed(moved))
    }

    @Test("leaving the list takes the permission along, also for a folder that is gone, and leaves the folder itself")
    func remove() throws {
        let app = try repo.directory("app"), other = try repo.directory("other")
        let item = try list.add(app)
        try list.add(other)
        try permissions.allow(app)
        try permissions.allow(other)
        let moved = repo.url("moved")
        try FileManager.default.moveItem(at: app, to: moved)
        #expect(permissions.isAllowed(moved))
        try list.remove(item)
        #expect(try list.items().map(\.name) == ["other"])
        #expect(!permissions.isAllowed(moved) && permissions.isAllowed(other))
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }

    @Test("a list that cannot be read is not overwritten")
    func unreadable() throws {
        let app = try repo.directory("app")
        try home.write("support/projects.json", "not json")
        #expect(throws: (any Error).self) { try list.items() }
        #expect(throws: (any Error).self) { try list.add(app) }
        #expect(try String(contentsOf: list.file, encoding: .utf8) == "not json")
    }

    @Test("a project with a task stays when the list file no longer has it, and goes once the task ended")
    func kept() throws {
        for name in ["one", "two", "three"] { try list.add(repo.directory(name)) }
        let shown = try list.items()
        func kept(busy: Set<String>) throws -> [String] {
            ProjectList.kept(shown, besides: try list.items()) { busy.contains($0.name) }.map(\.name)
        }
        #expect(try kept(busy: ["one", "three"]).isEmpty)
        // A list file that is gone reads as an empty list and not as an error.
        try FileManager.default.removeItem(at: list.file)
        #expect(try list.items().isEmpty)
        #expect(try kept(busy: ["one", "three"]) == ["three", "one"])
        #expect(try kept(busy: []).isEmpty)
        // One that is listed again is not there twice.
        try list.add(repo.url("three"))
        #expect(try kept(busy: ["one", "three"]) == ["one"])
    }

    @Test("a row has one button at most", arguments: [
        (true, false, false, false, ProjectRowAction.run), (true, true, false, false, .cancel), (true, true, true, false, .none),
        (true, false, false, true, .stop), (true, true, false, true, .cancel), (false, false, false, false, .none), (false, true, false, false, .cancel),
    ])
    func action(_ found: Bool, _ busy: Bool, _ cancelling: Bool, _ running: Bool, _ expected: ProjectRowAction) {
        #expect(ProjectRowAction(isFound: found, isBusy: busy, isCancelling: cancelling, isRunning: running) == expected)
        #expect((expected.title == nil) == (expected == .none))
    }

    @Test("a row says what the project is and how it stands, and a missing folder only that")
    func text() {
        #expect(GUIText.projectRow(framework: .flutter, isFound: true, status: "실행 준비됨") == "Flutter · 실행 준비됨")
        #expect(GUIText.projectRow(framework: nil, isFound: true, status: nil).isEmpty)
        #expect(GUIText.projectRow(framework: .flutter, isFound: false, status: "실행 준비됨").contains("찾을 수 없습니다"))
    }

    @Test("the menu bar offers the row's button, names the project once on screen and with the command for VoiceOver, and disables what the row does not offer", arguments: [
        (true, false, false, false, "실행", true), (true, false, false, true, "종료", true), (true, true, false, false, "작업 취소", true),
        (true, true, true, false, "작업 취소", false), (false, false, false, false, "실행", false),
    ])
    func menu(_ found: Bool, _ busy: Bool, _ cancelling: Bool, _ running: Bool, _ command: String, _ enabled: Bool) {
        let row = GUIText.projectRow(framework: .flutter, isFound: found, status: "실행 준비됨")
        let entry = ProjectMenuEntry(name: "app", row: row,
            action: ProjectRowAction(isFound: found, isBusy: busy, isCancelling: cancelling, isRunning: running), isCancelling: cancelling)
        #expect(entry.command == command && entry.isEnabled == enabled)
        #expect(entry.state == "app: \(row)" && entry.spokenCommand == "app \(command)")
    }

    @Test("a project that says nothing yet is only its name in the menu bar")
    func menuWithoutState() {
        #expect(ProjectMenuEntry(name: "app", row: "", action: .run, isCancelling: false).state == "app")
    }

    @Test("projects that share a name in the menu bar get as many parent folders as tell them apart, and the others only their name", arguments: [
        (["/work/app", "/work/shop"], ["app", "shop"]),
        (["/work/client/app", "/work/server/app", "/work/shop"], ["app (client)", "app (server)", "shop"]),
        (["/one/client/app", "/two/client/app", "/two/server/app"], ["app (one/client)", "app (two/client)", "app (server)"]),
        // One path ends the other.
        (["/client/app", "/one/client/app"], ["app (client)", "app (one/client)"]),
        (["/app", "/work/app"], ["app", "app (work)"]),
        // The home folder's own path stays out.
        (["/Users/me/app", "/Users/me/work/app"], ["app (~)", "app (work)"]),
        (["/Users/me/work/app", "/Volumes/disk/work/app"], ["app (~/work)", "app (disk/work)"]),
        (["/Users/me2/app", "/Users/me/work/app"], ["app (me2)", "app (work)"]),
        // A folder that is gone, and another one that took its path.
        (["/work/app", "/work/app"], ["app", "app"]),
        (["/work/app", "/work/app", "/b/app"], ["app (work)", "app (work)", "app (b)"]),
        (["/"], ["/"]),
        ([], []),
    ] as [([String], [String])])
    func menuNames(_ paths: [String], _ names: [String]) {
        #expect(ProjectMenuEntry.names(paths, home: "/Users/me") == names)
    }

    @Test("a long list is cut in its order in the menu bar, and a project with a task is never cut")
    func menuLength() {
        func listed(_ count: Int, busy: Set<Int> = []) -> [Int] {
            ProjectMenuEntry.listed(Array(0..<count)) { busy.contains($0) }
        }
        #expect(listed(0).isEmpty)
        #expect(listed(8) == Array(0..<8))
        #expect(listed(12) == Array(0..<8))
        #expect(listed(12, busy: [2, 10]) == [0, 1, 2, 3, 4, 5, 6, 10])
        #expect(listed(12, busy: Set(2..<12)) == Array(2..<12))
    }
}
