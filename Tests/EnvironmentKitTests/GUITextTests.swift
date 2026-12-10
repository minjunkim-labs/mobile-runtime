import EnvironmentKit
import Testing

@Suite("GUI status text preserves app observations")
struct GUITextTests {
    @Test("only exact app-state prefixes are translated, keeping diagnostics and future states")
    func appRunning() {
        let detail = "pid 8123 on emulator-5554: running: unchanged"
        #expect(GUIText.appRunning("running: " + detail) == "실행 중: " + detail)
        #expect(GUIText.appRunning("unknown: " + detail) == "확인 불가: " + detail)
        #expect(GUIText.appRunning("running:without-space") == "running:without-space")
        #expect(GUIText.appRunning("future-state: " + detail) == "future-state: " + detail)
        #expect(GUIText.appRunning("stopped") == "종료됨")
    }

    @Test("a spoken result keeps the failure sentence and the manual-step guidance after the headline")
    func spokenResult() {
        #expect(GUIText.spoken("환경 준비: 직접 준비가 필요합니다", [GUIText.manualPreparationGuidance, nil, "  ", "Xcode를 설치하세요"])
            == "환경 준비: 직접 준비가 필요합니다. 아래 단계를 직접 마친 뒤 환경과 준비 계획을 다시 확인하세요. Xcode를 설치하세요.")
        #expect(GUIText.spoken("실행: 실패", ["실행할 기기를 선택하세요."]) == "실행: 실패. 실행할 기기를 선택하세요.")
        #expect(GUIText.spoken("환경 확인 취소됨") == "환경 확인 취소됨.")
    }

    @Test("dialogs name the task and never repeat the tool's raw progress line")
    func activeTaskLine() {
        #expect(GUIText.activeTask(window: "Runstir — Food Truck", activity: "빌드", cancelling: false) == "Runstir — Food Truck — 빌드 진행 중")
        #expect(GUIText.activeTask(window: "Runstir — Food Truck", activity: "", cancelling: true) == "Runstir — Food Truck — 작업 취소하는 중")
    }

    @Test("a plan-id is spoken as a short spaced prefix")
    func planIdentifierPrefix() {
        #expect(GUIText.spokenPrefix("5d2547b7c4a50ac8e000") == "5 d 2 5 4 7 b 7")
        #expect(GUIText.spokenPrefix("ab") == "a b")
    }
}
