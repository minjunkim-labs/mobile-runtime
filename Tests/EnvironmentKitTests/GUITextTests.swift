import Core
import EnvironmentKit
import Foundation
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
        #expect(GUIText.deviceChoice(device(ready: true, boot: nil)) == "준비됨 / Pixel / OS 35")
        #expect(GUIText.deviceChoice(device(ready: false, boot: "required")) == "꺼짐(승인하면 켬) / Pixel / OS 35")
        var manual = device(ready: false, boot: nil)
        manual.avdDirectory = "/avd"
        #expect(GUIText.deviceChoice(manual) == "직접 준비 필요 / Pixel / OS 35 / /avd")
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

    @Test("elapsed time is whole seconds in at most two units, never below zero", arguments: [
        (-1.0, "0초"), (0.9, "0초"), (59.9, "59초"), (60.0, "1분 0초"), (80.0, "1분 20초"), (3599.0, "59분 59초"), (3600.0, "1시간 0분"), (7384.0, "2시간 3분"),
    ])
    func elapsed(seconds: Double, text: String) {
        #expect(GUIText.elapsed(seconds) == text)
    }

    @Test("prebuild changes are counted per folder and every change outside the plan is named")
    func prebuildChanges() {
        var changes = ExpoPrebuildChanges(added: ["android/a", "ios/b", "ios/c"], modified: ["app.json"], filesBefore: 4, filesAfter: 7)
        #expect(GUIText.prebuildChanges(changes).map { "\($0.name): \($0.value)" } == ["파일 수: 4 → 7", "새 파일: android/ 1개, ios/ 2개",
            "바뀐 파일: app.json", "지운 파일: 없음", "계획 밖 변경: 없음"])
        #expect(GUIText.prebuildChanges(changes).first?.spoken == "실행 전 파일 4개, 실행 후 7개")
        #expect(!GUIText.prebuildChanges(changes).contains { $0.warning })
        changes.removed = ["App.js"]
        changes.unplanned = ["App.js"]
        #expect(GUIText.prebuildChanges(changes).suffix(2).map { "\($0.name): \($0.value)" } == ["지운 파일: App.js", "계획 밖 변경: App.js"])
        #expect(GUIText.prebuildChanges(changes).filter { $0.warning }.map(\.name) == ["계획 밖 변경"])
    }

    // MARK: 기기 홈

    private func list(_ json: String) throws -> DeviceList {
        try JSONDecoder().decode(DeviceList.self, from: Data(json.utf8))
    }

    private func entry(platform: String = "ios", id: String = "U1", name: String = "My phone", os: String = "iOS 18.2",
                       model: String? = "iPhone 16", state: String = "stopped", origin: String = "external",
                       usage: String = "{\"status\":\"free\"}", directory: String? = nil) -> String {
        """
        {"id":"\(id)","platform":"\(platform)","name":"\(name)","os":"\(os)",\(model.map { "\"model\":\"\($0)\"," } ?? "")
         "state":"\(state)","origin":"\(origin)","usage":\(usage)\(directory.map { ",\"directory\":\"\($0)\"" } ?? "")}
        """
    }

    private func document(_ state: String, platforms: String, devices: [String] = [], warning: String? = nil) throws -> DeviceList {
        try list("{\"state\":\"\(state)\",\"platforms\":[\(platforms)],\"devices\":[\(devices.joined(separator: ","))]\(warning.map { ",\"warning\":\"\($0)\"" } ?? "")}")
    }

    private let readOK = "{\"platform\":\"ios\",\"status\":\"observed\"},{\"platform\":\"android\",\"status\":\"observed\"}"

    @Test("a row reads as one sentence with state in text, origin and usage; each origin and state has its own words")
    func deviceRow() throws {
        let cases: [(String, String, String)] = [("runstir", "stopped", "Runstir가 만듦"), ("external", "running", "외부 기기"), ("unknown", "transitioning", "출처 불명")]
        for (origin, state, words) in cases {
            let result = try document("devices", platforms: readOK, devices: [entry(state: state, origin: origin)])
            let row = GUIText.deviceRow(result.devices[0])
            #expect(row.origin == words)
            #expect(row.spoken == "iOS 시뮬레이터 My phone, iOS 18.2 · iPhone 16, \(GUIText.deviceRunState(result.devices[0].state).text), \(words), 사용하는 프로젝트 없음")
            #expect(!row.stateSymbol.isEmpty)
        }
        #expect(Set(cases.map { GUIText.deviceRunState(try! document("devices", platforms: readOK, devices: [entry(state: $0.1)]).devices[0].state).text }).count == 3)
    }

    @Test("an Android row keeps the AVD folder and tolerates a missing model")
    func androidRow() throws {
        let result = try document("devices", platforms: readOK, devices: [entry(platform: "android", id: "avd:Pixel", name: "Pixel", os: "API 35", model: nil, directory: "/avd/Pixel.avd")])
        let row = GUIText.deviceRow(result.devices[0])
        #expect(row.detail == "API 35")
        #expect(row.directory == "/avd/Pixel.avd")
        #expect(row.spoken.hasPrefix("Android 에뮬레이터 Pixel, API 35, 종료됨"))
        #expect(row.spoken.hasSuffix("폴더 /avd/Pixel.avd"))
    }

    @Test("usage names the project folder and command; a held but unconfirmed device is not shown as free")
    func usage() throws {
        let inUse = try document("devices", platforms: readOK, devices: [
            entry(usage: "{\"status\":\"in-use\",\"project\":\"/Users/a/work/shop\",\"command\":\"up\"}"),
            entry(id: "U2", usage: "{\"status\":\"in-use\",\"project\":\"/x/app\",\"command\":\"up\",\"appID\":\"com.a.b\"}"),
            entry(id: "U3", usage: "{\"status\":\"in-use\"}"),
            entry(id: "U4", usage: "{\"status\":\"unknown\",\"detail\":\"unreadable\"}"),
        ])
        let texts = inUse.devices.map { GUIText.deviceUsage($0.usage) }
        #expect(texts == ["사용 중: shop (실행)", "사용 중: app (실행), 앱 com.a.b", "사용 중: 알 수 없는 프로젝트", "사용 여부 확인 불가"])
    }

    @Test("reading the list again leads only when nothing could be read")
    func refreshLeads() throws {
        #expect(GUIText.refreshLeads(nil, failed: true))
        #expect(!GUIText.refreshLeads(nil, failed: false))
        for (state, leads) in [("unavailable", true), ("empty", false)] {
            #expect(GUIText.refreshLeads(try document(state, platforms: readOK), failed: false) == leads)
        }
        #expect(!GUIText.refreshLeads(try document("devices", platforms: readOK, devices: [entry()]), failed: false))
    }

    @Test("empty gets next-step guidance; unavailable says absence is not proven; partial lists the platform")
    func listStates() throws {
        let devices = try document("devices", platforms: readOK, devices: [entry(), entry(id: "U2")])
        #expect(GUIText.deviceListHeadline(devices) == "기기 2대")
        #expect(GUIText.deviceListGuidance(devices) == nil && GUIText.platformNotices(devices).isEmpty)
        #expect(GUIText.deviceListAnnouncement(devices) == "기기 2대.")

        let empty = try document("empty", platforms: readOK)
        #expect(GUIText.deviceListHeadline(empty) == "가상 기기 없음")
        #expect(GUIText.deviceListGuidance(empty)?.contains("프로젝트를 열어") == true)

        let unavailable = try document("unavailable", platforms: "{\"platform\":\"ios\",\"status\":\"observed\"},{\"platform\":\"android\",\"status\":\"unavailable\",\"reason\":\"no SDK\"}")
        #expect(GUIText.deviceListHeadline(unavailable) == "기기를 읽지 못함")
        #expect(GUIText.deviceListGuidance(unavailable)?.hasPrefix("기기가 없다는 뜻은 아닙니다") == true)
        #expect(GUIText.platformNotices(unavailable) == ["Android 에뮬레이터: 읽지 못했습니다 (no SDK)"])

        let partial = try document("devices", platforms: "{\"platform\":\"ios\",\"status\":\"partial\",\"reason\":\"one failed\"},{\"platform\":\"android\",\"status\":\"observed\"}", devices: [entry()], warning: "x")
        #expect(GUIText.deviceListHeadline(partial) == "기기 1대")
        #expect(GUIText.platformNotices(partial) == ["iOS 시뮬레이터: 일부 기기가 빠졌을 수 있습니다 (one failed)", "출처 기록을 읽지 못해 모두 출처 불명으로 표시합니다."])
        #expect(GUIText.deviceListAnnouncement(partial).hasPrefix("기기 1대. iOS 시뮬레이터: 일부 기기가"))

        func notice(_ status: String, _ reason: String) throws -> [String] {
            GUIText.platformNotices(try document("devices", platforms: "{\"platform\":\"android\",\"status\":\"\(status)\",\"reason\":\"\(reason)\"}"))
        }
        #expect(try notice("unavailable", "ANDROID_HOME must name the installed Android SDK.") == ["Android 에뮬레이터: 읽지 못했습니다 (ANDROID_HOME이 설치된 Android SDK를 가리켜야 합니다.)"])
        #expect(try notice("partial", "Some devices may be missing: emulator-5554 did not report its AVD name; installed AVDs could not be listed.")
            == ["Android 에뮬레이터: 일부 기기가 빠졌을 수 있습니다 (AVD 이름을 알려 주지 않은 기기: emulator-5554; 설치된 AVD 목록을 읽지 못했습니다)"])
    }

    @Test("a picker does not say automatic while the headline asks for that choice")
    func pickers() {
        #expect(GUIText.automaticChoice("--app", needed: .needsSelection(["--app"])) == "선택하세요")
        #expect(GUIText.automaticChoice("--platform", needed: .needsSelection(["--app"])) == "자동 선택")
        #expect(GUIText.automaticChoice("--app", needed: .unchecked) == "자동 선택")
    }

    @Test("a finished check is not asked for again, and a list that was not read is not called empty")
    func emptyPickers() {
        var targets = WorkflowOperation(id: "op", kind: .up, state: "ready")
        #expect(GUIText.emptyChoice(checked: false, targets: targets, platformKnown: true) == "환경 확인이 필요합니다")
        #expect(GUIText.emptyChoice(checked: true, targets: targets, platformKnown: true) == "선택할 항목 없음")
        #expect(GUIText.emptyChoice(checked: true, targets: nil, platformKnown: true) == "확인 불가")
        #expect(GUIText.emptyChoice(checked: true, targets: nil, platformKnown: false) == "아직 확인하지 않음")
        targets.nextAction = "xcodebuild failed"
        #expect(GUIText.emptyChoice(checked: true, targets: targets, platformKnown: true) == "확인 불가")
    }
}
