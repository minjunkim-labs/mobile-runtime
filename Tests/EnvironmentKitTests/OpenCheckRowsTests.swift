@testable import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("the checks under the headline name each cause once, with a tool's output apart")
struct OpenCheckRowsTests {
    private static let printed = """
    FAILURE: Build failed with an exception.

    * What went wrong:
    Could not resolve all artifacts for configuration 'classpath'.
    > Could not resolve org.jetbrains.kotlin:kotlin-stdlib:2.3.21.
      Required by: project :gradle-plugin

    BUILD FAILED in 5s
    """

    private func check(_ id: String, _ outcome: CheckOutcome) -> CheckResult { CheckResult(id: id, category: "t", title: "t", outcome: outcome) }
    private func waits(_ id: String, for other: String) -> CheckResult { check(id, .unknown(reason: "depends on `\(other)`, which did not pass")) }
    private func plan(_ steps: (String, String)...) throws -> PreparationPlan {
        PreparationPlan(id: "p", project: try FolderIdentity(directory: FileManager.default.temporaryDirectory), app: ".", projectKind: "react-native", platforms: [],
                        steps: steps.map { PreparationStep(id: $0.0, platform: nil, kind: $0.1, target: "t", observed: nil, required: nil,
                                                           source: CheckSource(origin: "t"), command: nil, remediation: nil) }, files: [:], installed: [:])
    }

    /// What `mobile doctor` reports for a project whose Gradle files were never downloaded (#555).
    private var gradle: [CheckResult] {
        [check("android.target", .warning(observed: "the offline Gradle model is not locally materialized — \(Self.printed)", remediation: Remediation(
            summary: "Materialize the project's declared Gradle inputs explicitly, then re-run mobile doctor.", command: "cd /app/android && ./gradlew help"))),
         check("android.jdk", .unknown(reason: "client JDK 17.0.20.1 is usable, but the offline Gradle model cannot select a daemon yet — \(Self.printed)")),
         waits("android.gradle.compatibility", for: "android.jdk"),
         check("android.sdk", .unknown(reason: "the selected Gradle target is unavailable")),
         waits("android.avd", for: "android.sdk")]
    }

    @Test("a long output leaves one line with its cause, and stays whole beside it")
    func text() {
        let gradle = ToolText("the offline Gradle model is not locally materialized — \(Self.printed)")
        #expect(gradle.summary == "Gradle을 오프라인으로 읽는 데 필요한 파일이 이 Mac에 없습니다 — Could not resolve all artifacts for configuration 'classpath'. Could not resolve org.jetbrains.kotlin:kotlin-stdlib:2.3.21.")
        #expect(gradle.original == Self.printed)
        let bare = ToolText("one\ntwo\n  error: no such module 'React'\nfour")
        #expect(bare.summary == "error: no such module 'React'" && bare.original == "one\ntwo\n  error: no such module 'React'\nfour")
        #expect(ToolText("first\nsecond\nthird\nfourth").summary == "first")
        // What failed and why, each once, also where the start of the output was cut. Progress is neither.
        let nested = "A problem occurred configuring project ':app'.\n> SDK location not found.\n> SDK location not found.\n\n* Try:\n> Run with --stacktrace"
        #expect(ToolText("> Task :a:b FAILED\n\n* What went wrong:\n" + nested).summary == "A problem occurred configuring project ':app'. SDK location not found.")
        #expect(ToolText("project :a\n> Task :a:b FAILED\n> No cached version available for offline mode.\n\n* Try:\n> Run with --info").summary == "No cached version available for offline mode.")
        // A build script's error has no mark of its own.
        #expect(ToolText("* What went wrong:\nScript compilation error:\n\n  Line 12: foo()\n           ^ Unresolved reference: foo\n\n1 error\n\n* Try:\n> Run with --info").summary
            == "Script compilation error: Line 12: foo() ^ Unresolved reference: foo 1 error")
        // A short one is read whole.
        #expect(ToolText("the build failed — error: a\nerror: b").original == nil)
        #expect(ToolText("node is not on PATH").summary == GUIText.projectText("node is not on PATH"))
    }

    @Test("what waits for an open check, or repeats its output, shares one line and stays unknown")
    func waiting() throws {
        let rows = OpenCheckRows(gradle, plan: nil)
        #expect(rows.causes.map(\.id) == ["android.target"] && rows.shownInFull == ["android.target"])
        #expect(rows.waiting.map(\.id) == ["android.jdk", "android.gradle.compatibility", "android.sdk", "android.avd"])
        #expect(GUIText.waitingChecks(rows.waiting).hasPrefix("위 항목을 해결하면 확인합니다: JDK, "))
        // Nothing on screen explains these, so each one stands by itself.
        let alone = [check("android.jdk", .unknown(reason: "java did not report a version")), waits("android.avd", for: "android.sdk")]
        #expect(OpenCheckRows(alone, plan: nil).causes == alone && OpenCheckRows(alone, plan: nil).waiting.isEmpty)
    }

    @Test("the missing Gradle files are the headline, not the devices that could not be listed")
    func headline() {
        let report = DoctorReport(checks: gradle)
        #expect(report.missesGradleFiles && report.says(Self.printed) && !report.says("another"))
        #expect(!DoctorReport(checks: [check("android.target", .error(observed: "x", remediation: Remediation(summary: "Fix the Gradle configuration")))]).missesGradleFiles)
        // Without node_modules the same check warns too, and the install of those is what to do.
        let bare = check("android.project", .warning(observed: "node_modules missing", remediation: Remediation(summary: "x")))
        #expect(!DoctorReport(checks: [bare] + gradle).missesGradleFiles)
        let readiness = ProjectReadiness.needsAttention(errors: 0, unknown: 4)
        let action = ProjectMainAction(readiness: readiness, applied: nil, approvable: false, device: .unread)
        let headline = ProjectHeadline(readiness: readiness, report: report, action: action, notChecked: .ios)
        #expect(headline.title == "Gradle 파일 내려받기 필요" && headline.tone == .warning)
        #expect(headline.detail == "이 파일이 없어서 기기 목록도 읽지 못했습니다. iOS는 확인하지 않았습니다.")
        let progress = ProjectProgress(readiness: readiness, report: report, chosen: .unread, action: action)
        #expect(progress.stand == nil && progress.device == nil && progress.check != .pass)
        // Another reason keeps the line about the devices.
        #expect(ProjectHeadline(readiness: readiness, report: DoctorReport(checks: []), action: action).title == "실행할 기기를 읽지 못함")
    }

    /// #561: these stood above the list of what the approval installs, with nothing for the person to do.
    @Test("what the approval on screen settles by itself is no line above it")
    func settled() throws {
        let cache = check("host.workspace-access", .unknown(reason: "npm's effective cache path could not be read: node: not found. Run npm config get cache in the project's toolchain environment."))
        let node = check("node.version", .error(observed: "Node 18", remediation: Remediation(summary: "x")))
        let open = [node, cache, waits("host.storage", for: "host.workspace-access")]
        let install = try plan(("tools.node", "install"))
        #expect(OpenCheckRows(open, plan: install).causes.map(\.id) == ["node.version"] && OpenCheckRows(open, plan: install).waiting.isEmpty)
        #expect(OpenCheckRows(open, plan: nil).causes.map(\.id) == ["node.version", "host.workspace-access"])
        let denied = check("host.workspace-access", .unknown(reason: "permission denied"))
        #expect(OpenCheckRows([denied], plan: install).causes == [denied])

        let flutter = check("android.flutter.execution", .error(observed: "A protected Flutter Android execution view is not ready", remediation: Remediation(summary: "x")))
        for steps in [("flutter.sdk", "install"), ("tools.java", "install"), ("android.flutter.generated", "provider")] {
            #expect(OpenCheckRows([flutter], plan: try plan(steps)).causes.isEmpty)
        }
        #expect(OpenCheckRows([flutter], plan: try plan(("tools.java", "provider"))).causes == [flutter])
        #expect(OpenCheckRows([flutter], plan: nil).causes == [flutter])
    }
}
