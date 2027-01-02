@testable import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("the window chooses a free device and port, and never takes another project's")
struct RunDefaultsTests {
    // MARK: Device

    private func device(_ id: String, _ name: String, _ detail: String = "iOS 27.0", origin: DeviceOrigin = .external) -> RuntimeDeviceCandidate {
        RuntimeDeviceCandidate(id: id, name: name, detail: detail, origin: origin)
    }

    @Test("the last device comes first, then the declared one, then the best that fits")
    func order() {
        let devices = [device("A", "iPad Pro"), device("B", "iPhone 16", "iOS 26.1"), device("C", "iPhone 17"), device("D", "iPhone 15", "iOS 9.0")]
        func choose(_ last: String?, _ declared: String?) -> DeviceSelection { DeviceSelection.choose(devices, last: last, declared: declared) { _ in .free } }
        #expect(choose("A", "B") == DeviceSelection(device: "A", reason: .lastRun, held: nil))
        #expect(choose("gone", "B") == DeviceSelection(device: "B", reason: .declared, held: nil))
        #expect(choose(nil, nil) == DeviceSelection(device: "C", reason: .suitable, held: nil))
        let own = devices + [device("E", "iPhone 16", "iOS 26.0", origin: .runstir)]
        #expect(DeviceSelection.choose(own, last: nil, declared: nil) { _ in .free }.device == "E")
        #expect(DeviceSelection.choose([], last: "A", declared: nil) { _ in .free } == DeviceSelection(device: nil, reason: nil, held: nil))
    }

    @Test("a device that another project uses, or whose user is unknown, is passed over and named")
    func held() {
        let devices = [device("A", "iPhone 16"), device("B", "iPhone 17")]
        func choose(_ uses: [String: DeviceSelection.Use]) -> DeviceSelection {
            DeviceSelection.choose(devices, last: "A", declared: nil) { uses[$0] ?? .free }
        }
        let passed = choose(["A": .held(by: "/work/other")])
        #expect(passed == DeviceSelection(device: "B", reason: .suitable, held: .init(name: "iPhone 16", project: "/work/other")))
        #expect(GUIText.deviceNotes(passed).count == 2 && GUIText.deviceNotes(passed)[1].contains("other"))
        let none = choose(["A": .held(by: nil), "B": .held(by: nil)])
        #expect(none == DeviceSelection(device: nil, reason: nil, held: .init(name: "iPhone 16", project: nil)))
        #expect(GUIText.deviceNotes(none).count == 1 && GUIText.deviceNotes(nil).isEmpty)
    }

    @Test("this project's own run does not hold its device back; another project's does")
    func leases() throws {
        let repo = try FixtureRepo(), records = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try repo.directory("ios/MyApp.xcodeproj")
        let app = try #require(try ProjectInspectionInput(directory: repo.root, environment: [:]).selection().selected)
        let leases = ResourceLeases(directory: records.url("leases")), store = LastRunStore(directory: records.root, leases: leases)
        try store.record(.ios, device: "A", of: repo.root, app: app.id)
        #expect(store.device(of: repo.root, app: app.id, platform: .ios) == "A" && store.device(of: repo.root, app: app.id, platform: .android) == nil)
        for (project, expected) in [(app.app.path, "A"), ("/work/other", "B")] {
            let lease = try leases.acquire([.device(.ios, "A")], owner: LeaseOwner(operationId: "op", command: "up", project: project))
            defer { lease.release() }
            let choice = DeviceSelection.run([device("A", "iPhone 16"), device("B", "iPhone 17")], declared: nil, app: app, directory: repo.root, platform: .ios,
                                             lastRuns: store, leases: leases)
            #expect(choice.device == expected)
        }
        // A run holds its device for the whole workspace, so there the app on the device says whose hold it is.
        let workspace = try FixtureRepo(), member = app.resolvingWorkspace(try FolderIdentity(directory: workspace.root))
        let path = try #require(member.workspace?.path)
        func run(_ appID: String) throws {
            try leases.record(ResourceClaim(device: .device(.ios, "A"), platform: .ios, handle: "A", appID: appID,
                                            owner: LeaseOwner(operationId: "op", command: "up", project: path)))
        }
        func chosen() -> String? {
            DeviceSelection.run([device("A", "iPhone 16"), device("B", "iPhone 17")], declared: nil, app: member, directory: repo.root,
                                platform: .ios, lastRuns: store, leases: leases).device
        }
        func reserve() throws {
            try leases.reserve(device: .device(.ios, "A"), owner: LeaseOwner(operationId: "op", command: "up", project: path))
        }
        // The run above left no app, so this one is from elsewhere.
        try run("com.test.one")
        #expect(chosen() == "B")
        try store.record(.ios, device: "A", appID: "com.test.one", of: repo.root, app: app.id)
        #expect(chosen() == "A")
        // A run that was forced to quit leaves only the reservation. An operation that runs now uses the device.
        try reserve()
        #expect(chosen() == "A")
        let lease = try leases.acquire([.device(.ios, "A")], owner: LeaseOwner(operationId: "op2", command: "up", project: path))
        #expect(chosen() == "B")
        lease.release()
        // Another app of the workspace ran on it since, also when the window has no record of that run.
        try run("com.test.two")
        #expect(chosen() == "B")
        // Two apps may have the same ID, and a build of the other one may have failed since. Then the newest run tells.
        try store.record(.ios, device: "A", appID: "com.test.one", of: repo.root, app: "apps/other")
        try run("com.test.one")
        #expect(chosen() == "B")
        try reserve()
        #expect(chosen() == "B")
        // A first build that failed is no reason to leave the device.
        let first = DeviceSelection.run([device("A", "iPhone 16")], declared: nil, app: member, directory: repo.root, platform: .ios,
                                        lastRuns: LastRunStore(directory: records.url("new"), leases: leases), leases: leases)
        #expect(first.device == "A")
    }

    @Test("a device whose user cannot be read is not taken, also the one of the last run")
    func unreadableUser() throws {
        let repo = try FixtureRepo(), records = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.81.0"}}"#)
        try repo.directory("ios/MyApp.xcodeproj")
        let app = try #require(try ProjectInspectionInput(directory: repo.root, environment: [:]).selection().selected)
        let leases = ResourceLeases(directory: records.url("leases")), store = LastRunStore(directory: records.root, leases: leases)
        try store.record(.ios, device: "A", of: repo.root, app: app.id)
        try FileManager.default.createDirectory(at: leases.directory, withIntermediateDirectories: true)
        try Data("unreadable fixture".utf8).write(to: leases.file(.device(.ios, "A"), "claim"))
        let choice = DeviceSelection.run([device("A", "iPhone 16"), device("B", "iPhone 17")], declared: nil, app: app, directory: repo.root, platform: .ios,
                                         lastRuns: store, leases: leases)
        #expect(choice == DeviceSelection(device: "B", reason: .suitable, held: .init(name: "iPhone 16", project: nil)))
    }

    // MARK: Port

    @Test("the default port stays unless another work has it; then the first free one is used", arguments: [
        ([:], [], nil), ([8081: .mine], [], nil),
        ([8081: .another(projectRoot: "/other")], [], 8082), ([8081: .notMetro(observed: "x"), 8082: .another(projectRoot: "/b")], [], 8083),
        ([8081: .unidentifiable(observed: "x")], [8082], 8083), ([:], [8081], 8082),
    ] as [([Int: MetroVerdict], Set<Int>, Int?)])
    func port(_ verdicts: [Int: MetroVerdict], _ held: Set<Int>, _ expected: Int?) async throws {
        #expect(try await PortSelection.choose(recorded: [], isHeld: held.contains, isBindable: { _ in true }, ask: { verdicts[$0] ?? .empty }) == expected)
    }

    @Test("this project's own server on another port is used again, and one that is gone is not")
    func recorded() async throws {
        #expect(try await PortSelection.choose(recorded: [8090], isHeld: { _ in false }, isBindable: { _ in true }, ask: { $0 == 8090 ? .mine : .empty }) == 8090)
        #expect(try await PortSelection.choose(recorded: [8090], isHeld: { _ in false }, isBindable: { _ in true }, ask: { _ in .empty }) == nil)
        // The server that the other platform's run started is the same one.
        #expect(try await PortSelection.choose(recorded: [8085, 8082], isHeld: { _ in false }, isBindable: { _ in true }, ask: { $0 == 8082 ? .mine : .empty }) == 8082)
        // This platform's own server comes first, also on the default port.
        #expect(try await PortSelection.choose(recorded: [8081, 8090], isHeld: { _ in false }, isBindable: { _ in true }, ask: { _ in .mine }) == nil)
        // A default port that hangs takes seconds to say so. It is asked once.
        var asked: [Int] = []
        #expect(try await PortSelection.choose(recorded: [8081], isHeld: { _ in false }, isBindable: { _ in true }, ask: {
            asked.append($0)
            return $0 == 8081 ? .silent(observed: "x") : .empty
        }) == 8082)
        #expect(asked == [8081, 8082])
        // Nothing free: the run itself stops with the reason.
        #expect(try await PortSelection.choose(recorded: [], isHeld: { _ in false }, isBindable: { _ in false }, ask: { _ in .notMetro(observed: "x") }) == nil)
    }

    @Test("only a React Native app has a Metro port to choose")
    func framework() async throws {
        let repo = try FixtureRepo()
        try repo.directory("MyApp.xcodeproj")
        let runner = FakeProcessRunner()
        #expect(try await PortSelection.run(input: ProjectInspectionInput(directory: repo.root, environment: [:]), runner: runner) == nil)
        #expect(runner.log.all.isEmpty)
        #expect(GUIText.automaticPort(8082).contains("8081"))
    }
}
