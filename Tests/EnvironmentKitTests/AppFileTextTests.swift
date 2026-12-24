import Core
import EnvironmentKit
import Testing

@Suite("the app file window's Korean for Core's sentences")
struct AppFileTextTests {
    @Test("a known sentence is translated with its values, and joined ones follow each other")
    func sentences() {
        #expect(GUIText.appFileSentences("Booting iPhone 17. Other devices are not booted or stopped.")
            == "iPhone 17 기기를 부팅합니다. 다른 기기는 그대로 둡니다.")
        #expect(GUIText.appFileSentences("Review the file, target, replacement and warnings. Approve exactly: DOWNGRADE:abc").hasSuffix("승인하세요: DOWNGRADE:abc"))
        #expect(GUIText.appFileSentences("Pixel 10 is ready on emulator-5554. Runstir started it and leaves it running.").hasPrefix("Pixel 10 기기가 준비됐습니다(emulator-5554)."))
        #expect(GUIText.appFileSentences("Free space on the temporary volume, then inspect the same IPA again. Runstir did not change the original file.").hasPrefix("임시 폴더가 있는 디스크"))
        // An app ID holds dots, as a sentence end does.
        #expect(GUIText.appFileSentences("Use a profile whose App ID matches dev.runstir.app. Sign and export the app again yourself in Xcode or your build system. Runstir does not re-sign. Use a build with an architecture this device supports.")
            == "앱 ID dev.runstir.app에 맞는 프로파일을 쓰세요. Xcode나 빌드 시스템에서 직접 다시 서명해 내보내세요. 이 기기가 지원하는 아키텍처의 빌드를 쓰세요.")
    }

    @Test("conditions that fail together are all translated, though they end with the same words")
    func joinedConditions() {
        let export = " Sign and export the app again yourself in Xcode or your build system. Runstir does not re-sign."
        let text = GUIText.appFileSentences("Use a profile whose App ID matches dev.app." + export + " Use a current, unexpired profile." + export)
        #expect(text.hasPrefix("앱 ID dev.app에 맞는 프로파일을 쓰세요. ") && text.contains("만료되지 않은 프로파일을 쓰세요. "))
        #expect(!text.contains("Sign and export"))
    }

    @Test("a value that holds a placeholder is copied as it is, and one that holds the words around it stays in English")
    func values() {
        func next(_ project: String) -> String {
            "Start this AVD if it is off, run mobile down --platform android in \(project) to stop dev.app and release its claim, then check again. Nothing was switched, stopped, queued or removed."
        }
        #expect(GUIText.appFileSentences(next("/tmp/work")).contains("/tmp/work 폴더에서 mobile down --platform android를 실행해 dev.app 앱을"))
        #expect(GUIText.appFileSentences(next("/tmp/{}/app")).contains("/tmp/{}/app 폴더에서 mobile down --platform android를 실행해 dev.app 앱을"))
        // Cutting at the first " to stop " would name the wrong folder.
        #expect(GUIText.appFileSentences(next("/tmp/work to stop backup")) == next("/tmp/work to stop backup"))
    }

    @Test("an unknown sentence, alone or after a known one, stays as Core wrote it")
    func unknown() {
        #expect(GUIText.appFileSentences("Turn the device around.") == "Turn the device around.")
        #expect(GUIText.appFileSentences("Inspect again. Turn the device around.") == "다시 확인하세요. Turn the device around.")
        #expect(GUIText.appFileSentences("") == "")
    }

    @Test("a progress line is named by its codes, keeps an unknown code and escapes control characters")
    func progress() {
        func line(_ kind: String, _ stage: String? = nil, _ state: String, _ detail: String? = nil) -> String {
            GUIText.appFileProgress(WorkflowEvent(operationId: "op", sequence: 1, kind: kind, stageId: stage, state: state, detail: detail))
        }
        #expect(line("stage", "install", "running") == "설치: 진행 중")
        #expect(line("started", nil, "inspecting") == "작업 시작: 확인 중")
        #expect(line("stage", "inspect", "succeeded", "dev.app, sha256 abc") == "파일 확인: 완료 — dev.app, sha256 abc")
        #expect(line("stage", "later", "paused") == "later: paused")
        #expect(line("stage", "boot", "running", "a\u{1B}[2J") == #"기기 부팅: 진행 중 — a\u{001B}[2J"#)
    }

    @Test("a Swift error value is replaced by a sentence, and a readable cause is kept")
    func reason() {
        func operation(_ state: String, _ error: String?) -> AppFileOperation {
            var operation = AppFileOperation(id: "op", command: "app run")
            operation.state = state
            operation.error = error
            return operation
        }
        func reason(_ state: String, _ error: String?) -> String? { GUIText.appFileReason(operation(state, error)) }
        func original(_ state: String, _ error: String?) -> String? { GUIText.appFileOriginalError(operation(state, error)) }
        #expect(reason("cancelled", "CancellationError()") == "취소 요청을 받아 작업을 멈췄습니다.")
        #expect(original("cancelled", "CancellationError()") == nil)
        for raw in ["CancellationError()", "timedOut", "Kit.Failure.spawn(code: 2)", "Error Domain=NSCocoaErrorDomain Code=640 \"No space\"\nUserInfo={}"] {
            #expect(reason("failed", raw)?.contains("기술 정보") == true)
            #expect(original("failed", raw) == raw)
        }
        for (readable, korean) in [("The app architecture or minimum OS is incompatible with the selected device.", "앱의 아키텍처나 최소 OS가 선택한 기기와 맞지 않습니다."),
                                   ("simctl refused the app installation: IXError (code 1)", "simctl이 앱 설치를 거부했습니다: IXError (code 1)"),
                                   ("The device is on fire.", "The device is on fire.")] {
            #expect(reason("failed", readable) == korean)
            #expect(original("failed", readable) == nil)
            #expect(reason("cancelled", readable) == korean)
        }
        // Who holds the resource stands behind its key.
        #expect(reason("failed", "app-file:/tmp/My App.ipa is in use: held by app run /tmp/My App.ipa operation op-1 for app-file:/tmp/My App.ipa:app:dev.app (pid 42)")
            == "사용 중입니다: app-file:/tmp/My App.ipa — 진행 중인 작업이 쓰고 있습니다. 명령: app run /tmp/My App.ipa, 작업: op-1, 프로젝트: app-file:/tmp/My App.ipa:app:dev.app (pid 42)")
        #expect(reason("failed", "device:ios:U1 is in use: dev.app from /tmp/app (up operation op-1) is still running on this device after its run finished: pid 42")
            == "사용 중입니다: device:ios:U1 — 끝난 실행이 남긴 앱이 이 기기에서 아직 실행 중입니다: dev.app. 프로젝트: /tmp/app (명령: up, 작업: op-1) — pid 42")
        // A device's own name is no key.
        #expect(GUIText.appFileSentences("Booting Phone is in use: test. Other devices are not booted or stopped.").contains("Phone is in use: test"))
        #expect(reason("succeeded", nil) == nil)
    }

    @Test("a condition of a physical device is named, and what was observed is in Korean")
    func conditions() {
        func condition(_ id: String, _ observed: String) -> String {
            let text = GUIText.appFileCondition(AppFilePrerequisite(id: id, satisfied: false, observed: observed, action: "x"))
            return "\(text.name): \(text.observed)"
        }
        #expect(condition("developer-mode", "Developer Mode disabled") == "개발자 모드: 꺼짐")
        #expect(condition("trust", "pairing unpaired") == "컴퓨터 신뢰: 신뢰하지 않음")
        #expect(condition("connection", "connection unreachable: ERROR: timed out") == "기기 연결: 연결하지 못했습니다: ERROR: timed out")
        #expect(condition("os", "app minimum iOS 18.0; device iOS 17.2") == "iOS 버전: 앱의 최소 iOS: 18.0, 기기의 iOS: 17.2")
        #expect(condition("architecture", "app x86_64; device unknown") == "아키텍처: 앱: x86_64, 기기: 확인 불가")
        #expect(condition("signature", "codesign strict verification failed; signing team unknown, profile team T1; signing certificate is not in the profile")
            == "서명: codesign 검증 실패, 서명한 팀: 확인 불가, 프로파일의 팀: T1, 서명한 인증서가 프로파일에 없음")
        #expect(condition("profile-device", "UDID U1 is not among the profile's 3 devices") == "프로파일의 기기: UDID U1: 프로파일의 기기 3대에 없음")
        #expect(condition("later", "later value") == "later: later value")

        var operation = AppFileOperation(id: "op", command: "app run")
        operation.state = "failed"
        operation.prerequisites = [AppFilePrerequisite(id: "trust", satisfied: true, observed: "pairing paired", action: "x"),
                                   AppFilePrerequisite(id: "developer-mode", satisfied: false, observed: "Developer Mode disabled", action: "x"),
                                   AppFilePrerequisite(id: "connection", satisfied: nil, observed: "connection unknown", action: "x")]
        operation.error = "Physical iOS installation conditions are not met: developer-mode unsatisfied (Developer Mode disabled); connection unknown (connection unknown)"
        #expect(GUIText.appFileReason(operation) == "실제 기기에 설치할 조건이 맞지 않습니다: 개발자 모드, 기기 연결(확인 불가)")
        #expect(GUIText.appRunning("unknown: the installed app location is unknown") == "확인 불가: 설치된 앱의 위치를 알 수 없습니다")
        #expect(GUIText.appRunning("unknown: adb said no") == "확인 불가: adb said no")
    }

    @Test("a step after a failed install or launch does not say the installed app is unchanged",
          arguments: ["Choose a supported iOS Simulator .app and a booted Simulator, or a shut-down one Runstir boots after approval, then inspect again. No app was deleted or re-signed.",
                      "Use one complete APK and a booted Android Emulator, or an installed AVD that Runstir boots after approval. Inspect again after fixing the reported condition. No SDK install, AVD creation, app deletion or data reset was attempted."])
    func replacedApp(core: String) {
        // The providers give the same step when a launch is refused after the app was replaced.
        let korean = GUIText.appFileSentences(core)
        #expect(korean != core && korean.contains("삭제하거나"))
        #expect(!korean.contains("그대로"))
    }

    @Test("only the build-order warnings are the risk to confirm")
    func risk() {
        #expect(GUIText.appFileWarningKind("OLDER BUILD: x") == .risk && GUIText.appFileWarningKind("UNKNOWN BUILD ORDER: x") == .risk)
        #expect(GUIText.appFileWarningKind("BOOT: x") == .boot && GUIText.appFileWarningKind(GUIText.unknownProducer) == .unchecked)
        #expect(GUIText.appFileWarningKind("NEW RISK: x") == .other)
    }

    @Test("an APK signed with another key gets its own next step, which says that deleting the app deletes its data")
    func signatureMismatch() {
        let general = "Use one complete APK and a booted Android Emulator, or an installed AVD that Runstir boots after approval. Inspect again after fixing the reported condition. No SDK install, AVD creation, app deletion or data reset was attempted."
        func next(_ error: String, _ action: String) -> String? {
            var operation = AppFileOperation(id: "op", command: "run")
            operation.state = "failed"
            operation.error = error
            operation.nextAction = action
            return GUIText.appFileNextStep(operation)
        }
        let refused = "adb refused the data-preserving installation: adb: failed to install /a.apk: Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: Existing package com.a signatures do not match newer version; ignoring!]"
        let own = next(refused, general)
        #expect(own?.contains("같은 키로 서명한 APK") == true)
        #expect(own?.contains("데이터도 모두 지워집니다") == true)
        #expect(next(refused, general + " Inspect again.") == own.map { $0 + " 다시 확인하세요." })
        // Any other refusal or step keeps its own words.
        #expect(next("adb: device offline", general) == GUIText.appFileSentences(general))
        #expect(next(refused, "Inspect again.") == "다시 확인하세요.")
    }

    @Test("the app that runs and its device are named in Korean")
    func runningApp() {
        #expect(GUIText.appRunning("running: com.a pid 48213 on 5A1B") == "실행 중: com.a, pid 48213, 기기 5A1B")
        #expect(GUIText.projectText("com.a from /p (up operation 1) is still running on this device after its run finished: com.a pid 7 on 5A1B")
            .hasSuffix("앱: com.a, pid 7, 기기 5A1B"))
    }

    @Test("the replacement line promises nothing that the older build's risk denies")
    func replacement() {
        let line = GUIText.appFileWarning("Replace the same app ID using the platform's data-preserving install. No uninstall, reset or delete-and-retry is allowed.")
        #expect(line.contains("교체합니다"))
        #expect(!line.contains("보존"))
    }
}
