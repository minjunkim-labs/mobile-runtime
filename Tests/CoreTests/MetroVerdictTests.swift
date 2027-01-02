import Foundation
import TestSupport
import Testing

@testable import Core

private let anchor = URL(fileURLWithPath: "/Users/me/joplin/packages/app-mobile")

private func ask(_ response: FakeProcessRunner.Response, at directory: URL = anchor) async throws
    -> MetroVerdict
{
    try await MetroVerdict.ask(
        anchor: directory,
        runner: FakeProcessRunner(responses: [MetroStatus.command: response])
    )
}

private func status(root: String) -> String {
    MetroStatus.reply(headers: ["X-React-Native-Project-Root": root], body: "packager-status:running")
}

/// Real folders under a root of this test's own: the verdict looks at which ones exist.
private func folders(_ names: [String]) throws -> URL {
    let here = FileManager.default.temporaryDirectory.appendingPathComponent("mobile-tests-\(UUID().uuidString)")
    for name in names {
        try FileManager.default.createDirectory(at: here.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    return here
}

@Suite("metro verdict")
struct MetroVerdictTests {
    /// The header is what `up` reuses on and what `down` kills on — one query,
    /// one answer, both verbs (ADR-0007).
    @Test("a Metro serving the anchor is mine")
    func mine() async throws {
        let verdict = try await ask(.ok(MetroStatus.running(projectRoot: anchor)))

        #expect(verdict == .mine)
        #expect(verdict.blocker == nil)
    }

    /// #45: joplin's app attached to mattermost's bundler and `up` said pass. The
    /// body says `running` for *any* Metro, so the body alone cannot be the answer.
    @Test("a Metro serving another project is not reusable, and is named")
    func another() async throws {
        let other = "/Users/me/mattermost-mobile"

        let verdict = try await ask(.ok(MetroStatus.running(projectRoot: URL(fileURLWithPath: other))))

        #expect(verdict == .another(projectRoot: other))
        let blocker = try #require(verdict.blocker)
        #expect(blocker.observed?.contains(other) == true)
        // The header is that process's cwd, not a React Native anchor, so the
        // command that gets pasted still points at the process (ADR-0006).
        #expect(blocker.remediation.command == "lsof -nP -iTCP:8081 -sTCP:LISTEN")
    }

    /// Two spellings of one directory — here a `.` component, and by the same call a
    /// symlinked `/var` against `/private/var` — are one directory.
    @Test("the header and the anchor are compared as paths, not as strings")
    func normalizesPaths() async throws {
        let verdict = try await ask(.ok(MetroStatus.running(projectRoot: anchor.appendingPathComponent("."))))

        #expect(verdict == .mine)
    }

    /// What each server sends for a folder: as it is (`cli-server-api` before #2491),
    /// `encodeURI(path)` (Expo CLI), or ``new URL(`file:///${path}`).pathname.slice(1)``
    /// (React Native). The last one leaves `%` alone (#563).
    @Test("a server that escapes its path is still mine, and so is one that does not", arguments: [
        ("My App", "My App"), ("My App", "My%20App"), ("내 앱", "%EB%82%B4%20%EC%95%B1"),
        // The same name, sent in its other Unicode spelling.
        ("내 앱", "%E1%84%82%E1%85%A2%20%E1%84%8B%E1%85%A2%E1%86%B8"),
        ("100%", "100%"), ("100%", "100%25"), ("100% 앱", "100%25%20%EC%95%B1"), ("100% 앱", "100%%20%EC%95%B1"),
        ("My%20App", "My%20App"), ("My%20App", "My%2520App"), ("My%20App v2", "My%20App%20v2"), ("a[b]", "a%5Bb%5D"),
    ])
    func escapedRoot(folder: String, sent: String) async throws {
        let here = try folders([folder])
        defer { try? FileManager.default.removeItem(at: here) }
        let anchor = here.appendingPathComponent(folder)
        let response = FakeProcessRunner.Response.ok(status(root: "\(here.path)/\(sent)"))

        #expect(try await ask(response, at: anchor) == .mine)
        // The first run asks through this one.
        #expect(try await MetroVerdict.startupReady(
            anchor: anchor, runner: FakeProcessRunner(responses: [MetroStatus.command: response])))
    }

    @Test("an escaped folder above the project is read the same way")
    func escapedParent() async throws {
        let here = try folders(["내 작업/apps/My App"])
        defer { try? FileManager.default.removeItem(at: here) }
        let root = "\(here.path)/%EB%82%B4%20%EC%9E%91%EC%97%85/apps/My%20App"

        #expect(try await ask(.ok(status(root: root)), at: here.appendingPathComponent("내 작업/apps/My App")) == .mine)
        #expect(try await ask(.ok(status(root: root)), at: here.appendingPathComponent("내 작업/apps")) == .another(projectRoot: root))
    }

    @Test("an escaped path of another project stays another's", arguments: [
        ("My App", "My%20App", "My%2520App"), ("My App", "My App2", "My%20App2"), ("My App", "내 앱", "%EB%82%B4%20%EC%95%B1"),
        ("My App", "gone", "My%FFApp"),
    ])
    func escapedOther(folder: String, other: String, sent: String) async throws {
        let here = try folders([folder, other])
        defer { try? FileManager.default.removeItem(at: here) }
        let root = "\(here.path)/\(sent)"

        #expect(try await ask(.ok(status(root: root)), at: here.appendingPathComponent(folder)) == .another(projectRoot: root))
    }

    /// `up` would attach to a neighbour's bundler and `down` would stop it.
    @Test("a path that fits two folders here is neither one's", arguments: [
        ("My App", "My%20App", "My%20App"), ("My%20App", "My App", "My%20App"),
        ("My App v2", "My%20App v2", "My%20App%20v2"), ("My%20App v2", "My App v2", "My%20App%20v2"),
        // React Native's URL ends at `#` and `?`, and drops a trailing space.
        ("My App", "My App#2", "My%20App"), ("My App", "My App?", "My%20App"), ("My App", "My App ", "My%20App"),
        ("내 작업/app", "내 작업/app#2", "%EB%82%B4%20%EC%9E%91%EC%97%85/app"),
    ])
    func escapedAmbiguous(folder: String, other: String, sent: String) async throws {
        let here = try folders([folder, other])
        defer { try? FileManager.default.removeItem(at: here) }

        let verdict = try await ask(.ok(status(root: "\(here.path)/\(sent)")), at: here.appendingPathComponent(folder))
        guard case .unidentifiable = verdict else {
            Issue.record("expected unidentifiable, got \(verdict)")
            return
        }
        // The next step names the other folder and how to find the process, not a missing package.
        let next = try #require(verdict.blocker).remediation
        #expect(next.summary.hasSuffix(": " + here.appendingPathComponent(other).resolvingSymlinksInPath().path))
        #expect(!next.summary.contains("cli-server-api"))
        #expect(next.command == "lsof -nP -iTCP:8081 -sTCP:LISTEN")
    }

    @Test("a neighbour that cannot be entered may be the server")
    func escapedPrivate() async throws {
        let here = try folders(["My App/app", "My%20App/app"])
        let neighbour = here.appendingPathComponent("My%20App").path
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: neighbour)
            try? FileManager.default.removeItem(at: here)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: neighbour)

        let verdict = try await ask(.ok(status(root: "\(here.path)/My%20App/app")), at: here.appendingPathComponent("My App/app"))
        guard case .unidentifiable = verdict else {
            Issue.record("expected unidentifiable, got \(verdict)")
            return
        }
        #expect(verdict.blocker?.remediation.summary.contains("allow reading the folders") == true)
    }

    /// Mode 0311: the project is reached, but its neighbours cannot be listed. One of
    /// them may be the server.
    @Test("neighbours that cannot be read leave an escaped path undecided")
    func escapedUnreadable() async throws {
        let here = try folders(["My App"])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: here.path)
            try? FileManager.default.removeItem(at: here)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o311], ofItemAtPath: here.path)
        let root = "\(here.path)/My%20App"

        let verdict = try await ask(.ok(status(root: root)), at: here.appendingPathComponent("My App"))
        guard case .unidentifiable = verdict else {
            Issue.record("expected unidentifiable, got \(verdict)")
            return
        }
        // A project that could not have sent the header needs no look at the disk.
        #expect(try await ask(.ok(status(root: root)), at: here.appendingPathComponent("Other")) == .another(projectRoot: root))
    }

    /// RN 0.76+ without `cli-server-api` serves no `/status` at all. Calling that
    /// "not Metro" would tell a user their own Metro belongs to somebody else.
    @Test("a port that answers without a /status is unidentifiable, not somebody else's")
    func unidentifiable() async throws {
        let verdict = try await ask(.ok(MetroStatus.reply("HTTP/1.1 404 Not Found", body: "Not found")))

        guard case .unidentifiable = verdict else {
            Issue.record("expected unidentifiable, got \(verdict)")
            return
        }
        let blocker = try #require(verdict.blocker)
        #expect(blocker.summary.contains("8081"))
        #expect(blocker.remediation.command == "lsof -nP -iTCP:8081 -sTCP:LISTEN")
    }

    /// A Metro that reports running but not where it runs cannot be reused either.
    @Test("a running Metro with no project root header is unidentifiable")
    func runningWithoutHeader() async throws {
        let verdict = try await ask(.ok(MetroStatus.reply(body: "packager-status:running")))

        guard case .unidentifiable = verdict else {
            Issue.record("expected unidentifiable, got \(verdict)")
            return
        }
    }

    @Test("a served page that is not Metro's stops the run")
    func notMetro() async throws {
        let verdict = try await ask(.ok(MetroStatus.reply(body: "<!DOCTYPE html><title>Grafana</title>")))

        guard case .notMetro = verdict else {
            Issue.record("expected notMetro, got \(verdict)")
            return
        }
        #expect(verdict.blocker?.summary.contains("not Metro") == true)
    }

    /// curl's `CURLE_COULDNT_CONNECT` — nothing is listening, and only then do we
    /// start one.
    @Test("a refused connection is an empty port")
    func empty() async throws {
        let verdict = try await ask(.failed(7, ""))

        #expect(verdict == .empty)
        #expect(verdict.blocker == nil)
    }

    /// A connection that opened and then said nothing is held, not empty. What holds it
    /// may be this project's own busy Metro, so it is not called something else either.
    @Test("a port that never answers is held, and is not called something that is not Metro")
    func silentOccupant() async throws {
        let verdict = try await MetroVerdict.ask(anchor: anchor, runner: FakeProcessRunner(responses: [
            MetroStatus.command: .failed(28, ""), MetroStatus.patientCommand: .failed(28, ""),
        ]))

        guard case .silent = verdict else { Issue.record("expected silent, got \(verdict)"); return }
        let blocker = try #require(verdict.blocker)
        #expect(!blocker.summary.contains("not Metro"))
        #expect(blocker.remediation.command == "lsof -nP -iTCP:8081 -sTCP:LISTEN")
    }

    @Test("a late answer is still read for whose it is", arguments: [true, false])
    func lateAnswer(own: Bool) async throws {
        let root = own ? anchor : URL(fileURLWithPath: "/Users/me/other")
        let verdict = try await MetroVerdict.ask(anchor: anchor, runner: FakeProcessRunner(responses: [
            MetroStatus.command: .failed(28, ""), MetroStatus.patientCommand: .ok(MetroStatus.running(projectRoot: root)),
        ]))

        #expect(verdict == (own ? .mine : .another(projectRoot: root.path)))
    }

    /// No answer at all is not a verdict — guessing "empty" starts a second Metro
    /// next to a live one.
    @Test("a curl that cannot run stays an infrastructure failure")
    func probeFailure() async throws {
        let runner = FakeProcessRunner(failures: [
            MetroStatus.command: ProcessError.spawnFailed(
                command: MetroStatus.command, underlying: FixtureMiss(command: "curl")
            )
        ])

        await #expect(throws: ProcessError.self) {
            try await MetroVerdict.ask(anchor: anchor, runner: runner)
        }
    }
}
