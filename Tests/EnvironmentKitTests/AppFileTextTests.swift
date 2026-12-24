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
        for readable in ["The app architecture or minimum OS is incompatible with the selected device.", "simctl refused the app installation: IXError (code 1)"] {
            #expect(reason("failed", readable) == readable)
            #expect(original("failed", readable) == nil)
            #expect(reason("cancelled", readable) == readable)
        }
        #expect(reason("succeeded", nil) == nil)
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
}
