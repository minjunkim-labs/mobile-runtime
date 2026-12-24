import Core
import EnvironmentKit
import Foundation
import Testing

@Suite("the app file window's steps, largest line and filled button")
struct AppFileProgressTests {
    private let phone = AppFileDevice(id: "U1", handle: "U1", name: "iPhone 17", os: "27.2", architectures: ["arm64"], ready: true, toolIdentity: "t")

    private func artifact() throws -> AppFileArtifact {
        AppFileArtifact(file: try AppFileIdentity(url: FileManager.default.temporaryDirectory), contentIdentity: "hash",
                        metadata: AppFileMetadata(platform: .ios, appID: "dev.app", name: "App", version: "1.0", build: "1",
                                                  architectures: ["arm64"], minimumOS: "17.0", signatureCondition: "s"))
    }

    /// The result of a check: `plan` adds the plan for the phone.
    private func operation(_ state: String, plan: Bool = true, boot: Bool = false, downgrade: Bool = false, unknownOrder: Bool = false,
                           replacement: Bool = false) throws -> AppFileOperation {
        var operation = AppFileOperation(id: "op", command: "app run")
        let file = try artifact()
        let device = boot ? AppFileDevice(id: "U1", handle: "U1", name: "iPhone 17", os: "27.2", architectures: ["arm64"], ready: false,
                                          toolIdentity: "t", boot: "required") : phone
        operation.state = state
        operation.artifact = file
        operation.devices = [device]
        if plan {
            operation.plan = AppFilePlan(id: "plan", artifact: file, device: device, installed: AppFileInstalledState(state: "absent"),
                                         replacement: replacement, downgrade: downgrade, buildOrderUnknown: unknownOrder, warnings: [])
        }
        return operation
    }

    private func ran(_ state: String, installation: String, launch: String = "not-requested", running: String = "not-observed") throws -> AppFileOperation {
        var operation = try operation(state)
        operation.installation = installation
        operation.launch = launch
        operation.running = running
        return operation
    }

    private func steps(_ operation: AppFileOperation?, current: Bool = true) -> [CheckStatus?] {
        let progress = AppFileProgress(operation, current: current)
        return [progress.file, progress.device, progress.install, progress.run]
    }

    private func headline(_ operation: AppFileOperation?, device: String? = "U1", current: Bool = true) -> AppFileHeadline {
        AppFileHeadline(operation: operation, device: device, current: current)
    }

    private func action(_ operation: AppFileOperation?, device: String? = "U1", current: Bool = true) -> AppFileMainAction {
        AppFileMainAction(operation: operation, device: device, current: current)
    }

    @Test("a file check moves only the file step, and a cancelled one is not a failed one")
    func file() throws {
        #expect(steps(nil) == [nil, nil, nil, nil])
        var unread = AppFileOperation(id: "op", command: "app inspect")
        unread.state = "failed"
        #expect(steps(unread) == [.error, nil, nil, nil])
        #expect(headline(unread, device: nil).tone == .failed)
        #expect(action(unread, device: nil) == .recheck)
        unread.state = "cancelled"
        #expect(steps(unread) == [nil, nil, nil, nil])
        #expect(headline(unread, device: nil).tone == .cancelled)

        let checked = try operation("succeeded", plan: false)
        #expect(steps(checked) == [.pass, nil, nil, nil])
        #expect(headline(checked, device: nil).title == "설치할 기기를 선택하세요")
        // A finished file check says "succeeded" too, and must not read as a running app.
        #expect(headline(checked, device: nil).tone == .pending)
        #expect(action(checked, device: nil) == .plan)
        #expect(headline(checked, current: false).title == "iPhone 17: 변경 계획을 확인하세요")
        #expect(action(checked, current: false) == .plan)
        var none = checked
        none.devices = []
        #expect(headline(none, device: nil).title == "설치할 기기를 찾지 못함")
        #expect(action(none, device: nil) == .recheck)
    }

    @Test("a plan passes the device step and waits for approval, naming its risk")
    func plan() throws {
        for state in ["planned", "needs-approval"] {
            #expect(steps(try operation(state)) == [.pass, .pass, nil, nil])
            #expect(AppFileProgress(try operation(state), current: true).plan?.id == "plan")
            #expect(action(try operation(state)) == .approve)
        }
        #expect(headline(try operation("planned")).title == "iPhone 17: 설치 가능")
        #expect(headline(try operation("planned", replacement: true)).title.contains("교체"))
        #expect(headline(try operation("planned", downgrade: true, replacement: true)).tone == .warning)
        #expect(headline(try operation("planned", unknownOrder: true, replacement: true)).tone == .warning)
        var booted = try operation("needs-approval", replacement: true)
        #expect(headline(booted).detail?.contains("달라져") == true)
        booted.deviceBoot = AppFileDeviceBoot(state: "started", device: "U1", detail: "d")
        #expect(headline(booted).detail?.contains("부팅했습니다") == true)
    }

    @Test("a result for another device keeps its file facts only, so its plan cannot be approved")
    func otherDevice() throws {
        for operation in [try operation("planned"), try ran("succeeded", installation: "installed", launch: "accepted", running: "running: pid 1")] {
            #expect(steps(operation, current: false) == [.pass, nil, nil, nil])
            #expect(AppFileProgress(operation, current: false).plan == nil)
            #expect(headline(operation, device: nil, current: false).title == "설치할 기기를 선택하세요")
            #expect(action(operation, current: false) == .plan)
        }
    }

    @Test("installing and running need their own evidence")
    func evidence() throws {
        let running = try ran("succeeded", installation: "installed", launch: "accepted", running: "running: pid 1")
        #expect(steps(running) == [.pass, .pass, .pass, .pass])
        #expect(headline(running).tone == .success)
        // Nothing is left, so nothing asks to be pressed; another device starts over.
        #expect(action(running) == .done)
        #expect(action(running, current: false) == .plan)

        let stopped = try ran("partially-completed", installation: "installed", launch: "accepted", running: "stopped")
        #expect(steps(stopped) == [.pass, .pass, .pass, .warning])
        #expect(headline(stopped).tone == .warning)
        let unclear = try ran("partially-completed", installation: "installed", launch: "accepted", running: "unknown: no answer")
        #expect(steps(unclear) == [.pass, .pass, .pass, .unknown])
        #expect(headline(unclear).tone == .unknown)
        #expect(action(unclear) == .recheck)
    }

    @Test("a build approved with its risk never ends without saying the data was not checked")
    func riskyResult() throws {
        let unchecked = "기존 앱 데이터는 확인하지 않았습니다."
        func ended(_ state: String, _ installation: String, launch: String = "accepted", running: String = "not-observed",
                   downgrade: Bool = false, unknownOrder: Bool = false) throws -> AppFileHeadline {
            var operation = try operation(state, downgrade: downgrade, unknownOrder: unknownOrder, replacement: true)
            operation.installation = installation
            operation.launch = launch
            operation.running = running
            return headline(operation)
        }
        let running = try ended("succeeded", "installed", running: "running: pid 1", downgrade: true)
        #expect(running.tone == .success)
        #expect(running.detail == "첫 화면은 기기에서 직접 확인하세요. " + unchecked)
        #expect(try ended("partially-completed", "installed", running: "stopped", unknownOrder: true).detail?.hasSuffix(unchecked) == true)
        #expect(try ended("failed", "unconfirmed", downgrade: true).detail == unchecked)
        #expect(try ended("cancelled", "unconfirmed", downgrade: true).detail?.hasSuffix(unchecked) == true)
        // Nothing was installed yet, or the platform keeps the data of a newer build.
        #expect(try ended("failed", "not-requested", downgrade: true).detail == nil)
        #expect(try ended("succeeded", "installed", running: "running: pid 1").detail == "첫 화면은 기기에서 직접 확인하세요.")
    }

    @Test("the approval names the one device, also when another has the same name, and the whole plan-id")
    func approvalTarget() throws {
        let made = try #require(try operation("planned").plan)
        let id = String(repeating: "0123456789abcdef", count: 4)
        let plan = AppFilePlan(id: id, artifact: made.artifact, device: made.device, installed: made.installed,
                               replacement: made.replacement, downgrade: made.downgrade, buildOrderUnknown: made.buildOrderUnknown, warnings: made.warnings)
        #expect(GUIText.appFileApproval(plan) == ("승인 대상 iPhone 17 · OS 27.2", "U1", "plan-id \(id)"))
    }

    @Test("a signature the profile does not cover is not shown as confirmed",
          arguments: [(true, "TEAM", true, true), (false, "TEAM", true, false), (true, "OTHER", true, false), (true, "TEAM", false, false)])
    func signature(verified: Bool, team: String, listed: Bool, confirmed: Bool) {
        let profile = AppFileProvisioning(kind: "Development", profileUUID: "u", profileName: nil, teamID: "TEAM", applicationIdentifierPrefixes: ["TEAM"],
                                          applicationIdentifier: "TEAM.dev.app", expiration: "2027-01-01T00:00:00Z", provisionedDevices: [],
                                          signatureVerified: verified, signingTeamID: team, signingCertificateInProfile: listed)
        let text = GUIText.appFileSignature(AppFileMetadata(platform: .ios, appID: "dev.app", name: nil, version: nil, build: "1", architectures: ["arm64"],
                                                            minimumOS: "17.0", signatureCondition: "s", provisioning: profile))
        #expect(text.hasPrefix("확인됨") == confirmed)
    }

    @Test("a failure stays on the step it stopped at")
    func failed() throws {
        let incompatible = try operation("failed", plan: false)
        #expect(steps(incompatible) == [.pass, .error, nil, nil])
        #expect(headline(incompatible).title == "iPhone 17: 지금은 설치할 수 없음")
        #expect(action(incompatible) == .recheck)
        // The chosen device is gone: a new choice comes first.
        #expect(headline(incompatible, device: nil).title.contains("다시 선택"))
        #expect(action(incompatible, device: nil) == .plan)
        #expect(steps(try operation("failed")) == [.pass, .pass, .error, nil])
        #expect(steps(try ran("failed", installation: "unconfirmed")) == [.pass, .pass, .error, nil])
        let launch = try ran("failed", installation: "installed", launch: "requested")
        #expect(steps(launch) == [.pass, .pass, .pass, .error])
        #expect(headline(launch).title == "설치됨 · 실행 실패")
        #expect(AppFileProgress(launch, current: true).plan == nil)
        // The launch was accepted and only the look at the process failed.
        let unseen = try ran("failed", installation: "installed", launch: "accepted")
        #expect(steps(unseen) == [.pass, .pass, .pass, .unknown])
        #expect(headline(unseen).title == "설치됨 · 실행 여부 확인 불가")
        #expect(action(unseen) == .recheck)
    }

    @Test("a cancelled run is never a failure and says whether the app was installed")
    func cancelled() throws {
        let cases: [(AppFileOperation, [CheckStatus?], String)] = [
            (try operation("cancelled"), [.pass, .pass, nil, nil], "취소됨 · 이 작업에서는 설치하지 않음"),
            (try ran("cancelled", installation: "unconfirmed"), [.pass, .pass, .unknown, nil], "취소됨 · 설치 결과 확인 불가"),
            (try ran("cancelled", installation: "installed"), [.pass, .pass, .pass, nil], "취소됨 · 앱은 설치됨"),
            (try ran("cancelled", installation: "installed", launch: "requested"), [.pass, .pass, .pass, .unknown], "취소됨 · 앱은 설치됨"),
        ]
        for (operation, expected, title) in cases {
            #expect(steps(operation) == expected)
            #expect(headline(operation).title == title)
            #expect(headline(operation).tone == .cancelled)
            #expect(action(operation) == .recheck)
        }
    }

    @Test("a check that read no device keeps the chosen one, and a device that is gone is chosen again")
    func selection() throws {
        var operation = try operation("planned")
        #expect(AppFileProgress.selection("U1", after: operation) == "U1")
        #expect(AppFileProgress.selection("U2", after: operation) == "")
        for state in ["failed", "cancelled"] {
            operation.state = state
            operation.devices = [phone]
            #expect(AppFileProgress.selection("U2", after: operation) == "")
            operation.devices = []
            #expect(AppFileProgress.selection("U1", after: operation) == "U1")
            #expect(AppFileProgress.selection("", after: operation) == "")
            #expect(action(operation) == .recheck)
        }
        // A list that was read and is empty has no such device.
        operation.state = "succeeded"
        #expect(AppFileProgress.selection("U1", after: operation) == "")
    }

    @Test("a running task is the headline whatever the last result was", arguments: [AppFileHeadline.Activity.checking, .planning, .installing])
    func running(activity: AppFileHeadline.Activity) throws {
        let headline = AppFileHeadline(activity: activity, operation: try operation("failed"), device: "U1", current: true)
        #expect(headline.title == activity.title)
        #expect(headline.tone == .pending)
    }

    @Test("what an approval does and risks comes first and is spoken; what nobody checked follows, and no warning is lost")
    func warningOrder() throws {
        let core = ["File identity does not prove x", "Installation, launch request x", "BOOT: x", "Replace the same app ID x", "OLDER BUILD: x", "NEW RISK: x"]
        var operation = try operation("planned", downgrade: true, replacement: true)
        let plan = try #require(operation.plan)
        operation.plan = AppFilePlan(id: plan.id, artifact: plan.artifact, device: plan.device, installed: plan.installed,
                                     replacement: true, downgrade: true, buildOrderUnknown: false, warnings: core)
        let shown = GUIText.appFileWarnings(operation.plan)
        #expect(shown.decision == ["OLDER BUILD: x", "BOOT: x", "Replace the same app ID x", "NEW RISK: x"])
        #expect(shown.unchecked == Array(core.prefix(2)))
        let spoken = GUIText.appFileSpoken(operation, device: "U1")
        #expect(shown.decision.map(GUIText.appFileWarning).allSatisfy(spoken.contains))
        #expect(spoken.hasPrefix("iPhone 17: 이전 빌드로 교체. 이전 빌드: 설치가 거부될 수 있습니다."))
        // A plan that can no longer be approved asks for nothing.
        operation.state = "cancelled"
        #expect(!GUIText.appFileSpoken(operation, device: "U1").contains("보장하지"))
        #expect(GUIText.appFileWarnings(nil).unchecked == [GUIText.unknownProducer])
    }

    @Test("a replacement shows both versions, and an app that could not be read is not called absent")
    func versions() throws {
        let file = try artifact(), metadata = file.metadata
        func plan(_ installed: AppFileInstalledState) -> AppFilePlan {
            AppFilePlan(id: "plan", artifact: file, device: phone, installed: installed, replacement: true, downgrade: false, buildOrderUnknown: false, warnings: [])
        }
        let both = GUIText.appFileVersion(metadata, plan: plan(AppFileInstalledState(state: "installed", version: "0.9", build: "7")))
        #expect(both == ("기기 0.9 (7) → 파일 1.0 (1)", "버전, 지금 기기 0.9 (7). 설치할 파일 1.0 (1)."))
        #expect(GUIText.appFileVersion(metadata, plan: nil).value == "1.0 (1)")
        #expect(GUIText.existingApp(AppFileInstalledState(state: "unobserved")) == "부팅한 뒤 확인")
    }

    @Test("a warning Core adds later is shown as written, not dropped")
    func warnings() {
        #expect(GUIText.appFileWarning("NEW RISK: x") == "NEW RISK: x")
        // The boot is approved before anyone knows whether the installed app can be read.
        #expect(GUIText.appFileWarning("BOOT: x").contains("설치 상태를 확인하지 못하면"))
        #expect(GUIText.appFileWarning("BOOT: x").hasPrefix("이 기기만 부팅하고 켜 둡니다."))
        #expect(GUIText.appFileWarning("OLDER BUILD: the new build is older").hasPrefix("이전 빌드: "))
    }
}
