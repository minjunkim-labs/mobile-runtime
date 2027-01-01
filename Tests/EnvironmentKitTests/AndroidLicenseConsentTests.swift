@testable import AndroidKit
import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("an SDK license is shown in full and only the person's own consent to that text is recorded")
struct AndroidLicenseConsentTests {
    private func leases(_ repo: FixtureRepo) -> ResourceLeases { ResourceLeases(directory: repo.url("leases")) }

    @Test("one text stands once for every package that needs it, and its consent is what the plan waits for")
    func consent() async throws {
        let fixture = try await SDKFixture(licensed: false)
        let runner = fixture.runner()
        let result = await PreparationExecution.run(input: fixture.input, planOnly: true, runner: runner)
        let plan = try #require(result.plan)
        let waiting = plan.steps.filter(AndroidLicenseConsent.isWaiting)
        let reading = try await AndroidLicenseConsent.read(for: plan, runner: runner)
        let documents = reading.documents(for: plan)
        let document = try #require(documents.first)
        #expect(documents.count == 1 && document.license.text == SDKFixture.licenseText && document.license.sha1 == SDKFixture.licenseHash)
        #expect(document.steps == Set(waiting.map(\.id)) && document.packages.contains("platforms;android-36") && document.packages.contains("build-tools;35.0.0"))
        #expect(document.sdk.path == fixture.repo.url("sdk").path)
        // Reading it accepts nothing.
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("sdk/licenses").path))
        try AndroidLicenseConsent.accept(document, leases: leases(fixture.repo))
        let again = await PreparationExecution.run(input: fixture.input, planOnly: true, runner: runner)
        let next = try #require(again.plan)
        #expect(!next.steps.contains(where: AndroidLicenseConsent.isWaiting) && next.steps.filter { $0.kind == "install" }.count == 2)
        // What was read for the plan before says nothing about this one.
        #expect(reading.documents(for: next).isEmpty && reading.documents(for: nil).isEmpty && runner.downloads.isEmpty)
    }

    @Test("a package list that changed since the plan, or cannot be read, shows no text for it and says why")
    func changed() async throws {
        let fixture = try await SDKFixture(licensed: false)
        let result = await PreparationExecution.run(input: fixture.input, planOnly: true, runner: fixture.runner())
        let plan = try #require(result.plan)
        for runner in [fixture.runner(repositorySuffix: "<!-- later -->"), FakeProcessRunner()] as [any ProcessRunner] {
            let reading = try await AndroidLicenseConsent.read(for: plan, runner: runner)
            #expect(reading.documents(for: plan).allSatisfy { !$0.packages.contains("platforms;android-36") } && !reading.failures(for: plan).isEmpty)
        }
    }

    private func installed(_ name: String, in repo: FixtureRepo, reason: String = "SDK root /sdk; license acceptance missing: x") -> PreparationStep {
        PreparationStep(id: "android.sdk.package.\(name)", platform: .android, kind: "license", target: repo.url("sdk/\(name)").path,
            observed: nil, required: nil, source: CheckSource(origin: "test"), command: nil, remediation: Remediation(summary: reason))
    }

    private func plan(_ steps: [PreparationStep], in repo: FixtureRepo) throws -> PreparationPlan {
        PreparationPlan(id: "p", project: try FolderIdentity(directory: repo.root), app: "app", projectKind: "native", platforms: [],
                        steps: steps, files: [:], installed: [:])
    }

    @Test("one package that cannot be read leaves the others, and a broken one keeps its own reason listed")
    func partly() async throws {
        let repo = try FixtureRepo()
        _ = try await document(repo)
        try repo.write("sdk/platform-tools/package.xml", "not xml")
        let broken = try plan([installed("platform-tools", in: repo), installed("emulator", in: repo, reason: "Existing package content is incomplete; setup preserves it")], in: repo)
        let reading = try await AndroidLicenseConsent.read(for: broken, runner: FakeProcessRunner())
        #expect(reading.failures(for: broken).map(\.packages) == [["platform-tools"]])
        #expect(AndroidLicenseConsent.unread(for: broken).failures(for: broken).map(\.packages) == [["platform-tools", "emulator"]])
        #expect(reading.documents(for: broken).map(\.packages) == [["emulator"]])
        #expect(reading.documents(for: broken).first?.steps.isEmpty == true)
    }

    @Test("the SDK check does not ask again by hand for what the consent settles")
    func sdkCheck() throws {
        let repo = try FixtureRepo()
        let check = PreparationStep(id: "android.android.sdk", platform: .android, kind: "provider", target: "host", observed: nil,
            required: "accepted licenses for the selected SDK packages", source: CheckSource(origin: "test"), command: nil, remediation: nil)
        let both = try plan([check, installed("emulator", in: repo)], in: repo), alone = try plan([check], in: repo)
        #expect(EnvironmentInstallPlan(both).humanSteps.map(\.id) == ["android.sdk.package.emulator"])
        #expect(EnvironmentInstallPlan(alone).humanSteps.map(\.id) == ["android.android.sdk"])
    }

    private func document(_ repo: FixtureRepo, text: String = "Terms\n\nAll of them.") async throws -> AndroidLicenseConsent.Document {
        try repo.write("sdk/emulator/package.xml", "<repository><license id=\"some-license\">\(text)</license><localPackage><uses-license ref=\"some-license\"/></localPackage></repository>")
        let plan = try plan([installed("emulator", in: repo)], in: repo)
        let documents = try await AndroidLicenseConsent.read(for: plan, runner: FakeProcessRunner()).documents(for: plan)
        return try #require(documents.first)
    }

    @Test("an installed package gives its own text, and earlier consents stay")
    func installed() async throws {
        let repo = try FixtureRepo()
        let document = try await document(repo)
        #expect(document.license.text == "Terms\n\nAll of them." && document.packages == ["emulator"] && document.sdk.path == repo.url("sdk").path)
        try repo.write("sdk/licenses/some-license", "\nearlier")
        try AndroidLicenseConsent.accept(document, leases: leases(repo))
        try AndroidLicenseConsent.accept(document, leases: leases(repo))
        let record = try String(contentsOf: repo.url("sdk/licenses/some-license"), encoding: .utf8)
        #expect(record == "\nearlier\n\(document.license.sha1)")
        // Another text of the same name is another license.
        let changed = try await self.document(repo, text: "Other terms")
        #expect(!changed.license.isAccepted(in: changed.sdk) && document.license.isAccepted(in: document.sdk))
    }

    @Test("the record is never written through a link")
    func link() async throws {
        let repo = try FixtureRepo()
        let document = try await document(repo)
        let elsewhere = try repo.directory("elsewhere")
        try FileManager.default.createSymbolicLink(at: repo.url("sdk/licenses"), withDestinationURL: elsewhere)
        #expect(throws: DomainError.self) { try AndroidLicenseConsent.accept(document, leases: leases(repo)) }
        let written = try FileManager.default.contentsOfDirectory(atPath: elsewhere.path)
        #expect(written.isEmpty)
        try FileManager.default.removeItem(at: repo.url("sdk/licenses"))
        try repo.write("elsewhere/file", "kept")
        try repo.directory("sdk/licenses")
        try FileManager.default.createSymbolicLink(at: repo.url("sdk/licenses/some-license"), withDestinationURL: repo.url("elsewhere/file"))
        #expect(throws: DomainError.self) { try AndroidLicenseConsent.accept(document, leases: leases(repo)) }
        #expect(try String(contentsOf: repo.url("elsewhere/file"), encoding: .utf8) == "kept")
    }

    @Test("a record that cannot be read back is left as it is")
    func unreadable() async throws {
        let repo = try FixtureRepo()
        let document = try await document(repo), record = repo.url("sdk/licenses/some-license")
        try repo.directory("sdk/licenses")
        try Data([0xFF, 0xFE, 0x0A]).write(to: record)
        #expect(throws: DomainError.self) { try AndroidLicenseConsent.accept(document, leases: leases(repo)) }
        #expect(try Data(contentsOf: record) == Data([0xFF, 0xFE, 0x0A]))
    }

    @Test("while another work holds the SDK nothing is recorded")
    func held() async throws {
        let repo = try FixtureRepo()
        let document = try await document(repo), leases = leases(repo)
        let lease = try leases.acquire([.destination(document.sdk)], owner: LeaseOwner(operationId: "op", command: "setup", project: "/other"))
        #expect(throws: ResourceConflict.self) { try AndroidLicenseConsent.accept(document, leases: leases) }
        #expect(!document.license.isAccepted(in: document.sdk))
        lease.release()
        try AndroidLicenseConsent.accept(document, leases: leases)
        #expect(document.license.isAccepted(in: document.sdk))
    }

    @Test("a name that is no plain file name is no license")
    func name() {
        #expect(AndroidSDKLicense(id: "../x", text: "t") == nil && AndroidSDKLicense(id: "a", text: " \n ") == nil)
        // A name that ends with a line break would be another file, and a text of blanks shows nothing to agree to.
        #expect(AndroidSDKLicense(id: "a\n", text: "t") == nil && AndroidSDKLicense(id: "a", text: "\u{A0}") == nil)
        #expect(AndroidSDKLicense(id: "a", text: "t") != nil)
    }

    @Test("while a consent waits no button is filled, and neither the approval nor a new check takes its place")
    func action() {
        for approvable in [true, false] {
            let action = ProjectMainAction(readiness: .manual(steps: 1), applied: nil, approvable: approvable, consentWaits: true)
            #expect(action == .consent && !action.rechecks)
            #expect(ProjectHeadline(readiness: .manual(steps: 1), action: action).title == "Android SDK 라이선스 동의 필요")
        }
        #expect(ProjectMainAction(readiness: .needsPermission, applied: nil, approvable: false, consentWaits: true) == .allow)
        #expect(ProjectMainAction(readiness: .ready(warnings: 0), applied: nil, approvable: false, consentWaits: true) == .run)
    }
}
