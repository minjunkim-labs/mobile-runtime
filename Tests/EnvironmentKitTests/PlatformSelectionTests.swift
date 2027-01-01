import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("the window runs the platform that is ready, else the smaller download, else the last one")
struct PlatformSelectionTests {
    private typealias Side = PlatformSelection.Side

    private func side(_ platform: ProjectPlatform, prepared: Bool = false, download: Int64? = nil) -> Side {
        Side(platform: platform, isPrepared: prepared, download: download)
    }

    private func choose(_ ios: Side, _ android: Side, last: ProjectPlatform? = nil, running: Set<ProjectPlatform> = []) async -> [String] {
        let choice = await PlatformSelection.choose([ios, android], lastRun: { last }, running: { running })
        return choice.map { [$0.platform.rawValue, String(describing: $0.reason)] } ?? []
    }

    @Test("a prepared platform comes before a smaller download and the last run")
    func prepared() async {
        #expect(await choose(side(.ios, prepared: true, download: 0), side(.android, download: 10), last: .android, running: [.android]) == ["ios", "prepared"])
        #expect(await choose(side(.ios), side(.android, prepared: true, download: 0)) == ["android", "prepared"])
    }

    @Test("without a prepared one, the approval that downloads less")
    func smaller() async {
        #expect(await choose(side(.ios, download: 9_000), side(.android, download: 1_000), last: .ios) == ["android", "smaller"])
        // The other one needs the person, or its size is unknown.
        #expect(await choose(side(.ios), side(.android, download: 9_000), last: .ios) == ["android", "approvalOnly"])
    }

    @Test("what the plans leave open goes to the last run, then to the only platform with a running device, then to the person")
    func open() async {
        let ready = (side(.ios, prepared: true, download: 0), side(.android, prepared: true, download: 0))
        #expect(await choose(ready.0, ready.1, last: .android, running: [.ios]) == ["android", "lastRun"])
        #expect(await choose(ready.0, ready.1, running: [.ios]) == ["ios", "running"])
        #expect(await choose(ready.0, ready.1, running: [.ios, .android]) == [])
        #expect(await choose(ready.0, ready.1) == [])
        // The same size, or nothing that an approval alone finishes.
        #expect(await choose(side(.ios, download: 5), side(.android, download: 5), last: .ios) == ["ios", "lastRun"])
        #expect(await choose(side(.ios), side(.android)) == [])
    }

    @Test("a side counts what one approval downloads, and a step for the person or an unknown size leaves it open")
    func sides() throws {
        let repo = try FixtureRepo()
        func step(_ id: String, _ kind: String, size: Int64? = nil) -> PreparationStep {
            let artifact = size.map { InstallationArtifact(url: URL(fileURLWithPath: "/a"), checksumAlgorithm: "sha256", checksum: "", size: $0) }
            return PreparationStep(id: id, platform: nil, kind: kind, target: "/t", observed: nil, required: nil, source: CheckSource(origin: "t"), command: nil, remediation: nil,
                installation: kind == "install" ? InstallationMetadata(package: id, revision: "1", destination: repo.url(id), resourceRoot: repo.root, artifact: artifact, requiredFile: "f") : nil)
        }
        func read(_ steps: [PreparationStep], warnings: Set<String> = [], state: String = "needs-approval") throws -> Side {
            var operation = PreparationOperation(id: "op")
            operation.state = state
            let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: repo.root), app: ".", projectKind: "react-native", platforms: [], steps: steps, files: [:], installed: [:])
            var result = PreparationResult(plan: plan, selection: nil, operation: operation, exitCode: 0)
            result.warnings = warnings
            return Side(.ios, result, environment: [:])
        }
        #expect(try read([step("dependencies.node", "align")]) == side(.ios, prepared: true, download: 0))
        #expect(try read([step("tools.node", "install", size: 3), step("tools.ruby", "install", size: 4)]) == side(.ios, download: 7))
        // The check after the tools is part of the approval.
        #expect(try read([step("tools.node", "install", size: 3), step("ios.tools.reinspect", "provider")]) == side(.ios, download: 3))
        #expect(try read([step("tools.node", "install")]) == side(.ios))
        #expect(try read([step("tools.node", "install", size: 3), step("ios.xcode.ready", "license")]) == side(.ios))
        #expect(try read([step("ios.cocoapods.version", "provider")], warnings: ["ios.cocoapods.version"]) == side(.ios, prepared: true, download: 0))
        #expect(try read([], state: "failed") == side(.ios))
        #expect(Side(.ios, nil, environment: [:]) == side(.ios))
    }

    @Test("the last run is kept for each app of a real folder, and a record that cannot be read costs only the default")
    func lastRun() throws {
        let home = try FixtureRepo(), repo = try FixtureRepo()
        let store = LastRunStore(directory: home.root, leases: ResourceLeases(directory: home.url("leases")))
        let project = try repo.directory("project")
        #expect(store.platform(of: project, app: ".") == nil)
        try store.record(.ios, device: "D", of: project, app: ".")
        try store.record(.android, device: "D", of: project, app: ".")
        try store.record(.ios, device: "D", of: project, app: "apps/other")
        #expect(store.platform(of: project, app: ".") == .android)
        #expect(store.platform(of: project, app: "apps/other") == .ios)
        #expect(store.platform(of: repo.root, app: ".") == nil)
        try home.write("last-runs.json", "not json")
        #expect(store.platform(of: project, app: ".") == nil)
        #expect(throws: (any Error).self) { try store.record(.ios, device: "D", of: project, app: ".") }
        #expect(try String(contentsOf: home.url("last-runs.json"), encoding: .utf8) == "not json")
    }

    @Test("the window says which platform it chose and why, and that the other one was not checked")
    func text() {
        #expect(GUIText.automaticPlatform(.ios, needed: nil) == "자동 선택: iOS")
        #expect(GUIText.automaticPlatform(nil, needed: .needsSelection(["--platform"])) == "선택하세요")
        for reason in [PlatformSelection.Reason.prepared, .approvalOnly, .smaller, .lastRun, .running] {
            #expect(GUIText.platformReason(reason).hasSuffix("."))
        }
        #expect(ProjectHeadline(readiness: .ready(warnings: 0), notChecked: .android).detail == "Android는 확인하지 않았습니다.")
        #expect(ProjectHeadline(readiness: .needsChange(steps: 1), action: .approve, notChecked: .ios).detail == "계획을 확인하고 승인하세요. iOS는 확인하지 않았습니다.")
        for readiness in [ProjectReadiness.needsPermission, .needsSelection(["--platform"])] {
            #expect(ProjectHeadline(readiness: readiness, notChecked: .android).detail == nil)
        }
    }
}
