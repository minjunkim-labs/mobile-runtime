import Core
import Foundation
import TestSupport
import Testing

@testable import AndroidKit

@Suite("android.project for Expo")
struct AndroidExpoProjectTests {
    private func result(_ repo: FixtureRepo) async throws -> CheckResult {
        let anchor = try #require(ProjectAnchor.detect(from: repo.root))
        let runner = FakeProcessRunner(responses: [:])
        let checks = androidChecks(
            anchor: anchor,
            config: ConfigContext.detect(anchor: anchor, workingDirectory: repo.root),
            hostRunner: runner, projectRunner: runner)
        let report = await DoctorEngine(checks: checks).run(only: ["android.project"])
        return try #require(report.checks.first)
    }

    private func app(ios: Bool = false) throws -> FixtureRepo {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies": {"expo": "~54.0.0", "react-native": "0.81.4"}}"#)
        try repo.directory("node_modules")
        if ios { try repo.directory("ios") }
        return repo
    }

    @Test("a managed Expo app is told to prebuild; the check never runs it")
    func managedNamesPrebuild() async throws {
        let repo = try app()
        let check = try await result(repo)

        #expect(check.status == .error)
        #expect(check.outcome.required == ProjectDetectedCheck.prebuildRequirement)
        #expect(check.outcome.remediation?.command == "cd \(repo.root.path) && npx expo prebuild")
        #expect(!FileManager.default.fileExists(atPath: repo.url("android").path))
    }

    @Test("an Expo app that already has ios/ keeps the plain React Native message")
    func bareExpoKeepsGenericMessage() async throws {
        let check = try await result(try app(ios: true))

        #expect(check.status == .error)
        #expect(check.outcome.observed == "the React Native anchor has no android/ directory")
    }
}
