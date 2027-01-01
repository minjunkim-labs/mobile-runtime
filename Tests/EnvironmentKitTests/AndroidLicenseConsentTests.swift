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
        let waiting = AndroidLicenseConsent.steps(in: plan)
        let documents = try await AndroidLicenseConsent.documents(for: plan, runner: runner)
        let document = try #require(documents.first)
        #expect(documents.count == 1 && document.license.text == SDKFixture.licenseText && document.license.sha1 == SDKFixture.licenseHash)
        #expect(document.steps == Set(waiting.map(\.id)) && document.packages.contains("platforms;android-36") && document.packages.contains("build-tools;35.0.0"))
        #expect(document.sdk.path == fixture.repo.url("sdk").path)
        // Reading it accepts nothing.
        #expect(!FileManager.default.fileExists(atPath: fixture.repo.url("sdk/licenses").path))
        try AndroidLicenseConsent.accept(document, leases: leases(fixture.repo))
        let again = await PreparationExecution.run(input: fixture.input, planOnly: true, runner: runner)
        let next = try #require(again.plan)
        #expect(AndroidLicenseConsent.steps(in: next).isEmpty && next.steps.filter { $0.kind == "install" }.count == 2)
        let none = try await AndroidLicenseConsent.documents(for: next, runner: runner)
        #expect(none.isEmpty && runner.downloads.isEmpty)
    }

    @Test("a package list that changed since the plan shows no text for it")
    func changed() async throws {
        let fixture = try await SDKFixture(licensed: false)
        let result = await PreparationExecution.run(input: fixture.input, planOnly: true, runner: fixture.runner())
        let plan = try #require(result.plan)
        await #expect(throws: DomainError.self) {
            _ = try await AndroidLicenseConsent.documents(for: plan, runner: fixture.runner(repositorySuffix: "<!-- later -->"))
        }
    }

    private func document(_ repo: FixtureRepo, text: String = "Terms\n\nAll of them.") async throws -> AndroidLicenseConsent.Document {
        try repo.write("sdk/emulator/package.xml", "<repository><license id=\"some-license\">\(text)</license><localPackage><uses-license ref=\"some-license\"/></localPackage></repository>")
        let step = PreparationStep(id: "android.sdk.package.emulator", platform: .android, kind: "license", target: repo.url("sdk/emulator").path,
            observed: nil, required: nil, source: CheckSource(origin: "test"), command: nil, remediation: nil)
        let plan = PreparationPlan(id: "p", project: try FolderIdentity(directory: repo.root), app: "app", projectKind: "native", platforms: [],
                                   steps: [step], files: [:], installed: [:])
        let documents = try await AndroidLicenseConsent.documents(for: plan, runner: FakeProcessRunner())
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
    }

    @Test("a name that is no plain file name is no license")
    func name() {
        #expect(AndroidSDKLicense(id: "../x", text: "t") == nil && AndroidSDKLicense(id: "a", text: " \n ") == nil)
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
