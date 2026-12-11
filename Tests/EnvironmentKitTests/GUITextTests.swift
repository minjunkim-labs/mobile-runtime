import Core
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

    @Test("a device choice row names readiness in words, and an AVD path only when known")
    func deviceChoice() {
        func device(ready: Bool, boot: String?) -> AppFileDevice {
            AppFileDevice(id: "avd:Pixel", handle: "h", name: "Pixel", os: "35", architectures: ["arm64-v8a"],
                          ready: ready, toolIdentity: "t", boot: boot)
        }
        #expect(GUIText.deviceChoice(device(ready: true, boot: nil)) == "Pixel / OS 35 / 준비됨")
        #expect(GUIText.deviceChoice(device(ready: false, boot: "required")) == "Pixel / OS 35 / 꺼짐 · 승인 후 Runstir가 부팅")
        var manual = device(ready: false, boot: nil)
        manual.avdDirectory = "/avd"
        #expect(GUIText.deviceChoice(manual) == "Pixel / OS 35 / 수동 준비 필요 / /avd")
    }

    @Test("cancellation and missing input are named and classified apart from failure")
    func outcomes() {
        #expect(GUIText.outcomeLabel("cancelled") == "취소됨")
        #expect(GUIText.outcomeLabel("waiting-manual") == "직접 준비 필요")
        #expect(GUIText.outcomeLabel("failed") == "실패")
        #expect(GUIText.outcome("cancelled") == .cancelled)
        #expect(GUIText.outcome("needs-approval") == .needsInput)
        #expect(GUIText.outcome("needs-selection") == .needsInput)
        #expect(GUIText.outcome("failed") == .failed)
        #expect(GUIText.outcome("blocked") == .failed)
    }

    @Test("prebuild changes are counted per folder and every change outside the plan is named")
    func prebuildChanges() {
        var changes = ExpoPrebuildChanges(added: ["android/a", "ios/b", "ios/c"], modified: ["app.json"], filesBefore: 4, filesAfter: 7)
        #expect(GUIText.prebuildChanges(changes) == ["실행 전 파일 4개, 실행 후 7개", "새 파일: android/ 1개, ios/ 2개",
            "바뀐 파일: app.json", "지운 파일: 없음", "계획 밖 변경: 없음"])
        changes.removed = ["App.js"]
        changes.unplanned = ["App.js"]
        #expect(GUIText.prebuildChanges(changes).suffix(2) == ["지운 파일: App.js", "계획 밖 변경: App.js"])
    }
}
