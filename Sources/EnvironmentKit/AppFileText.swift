import Core
import Foundation

/// Korean for what Core reports about an app file, for the window only: the CLI and JSON keep Core's own sentences.
/// Text that is not listed stays as Core wrote it, so a new sentence is shown in English instead of being lost.
extension GUIText {
    /// Next steps, manual actions and event details.
    public static func appFileSentences(_ value: String) -> String { translated(value, appFileTable) }

    /// Sentences that Core joins are translated one after another; from the first one that `table` does not list, the rest stays.
    static func translated(_ value: String, _ table: [(core: String, korean: String)]) -> String {
        var rest = Substring(value), result = ""
        while !rest.isEmpty {
            guard let (korean, after) = table.lazy.compactMap({ match(rest, $0.core, $0.korean) }).first else { break }
            rest = after.drop { $0 == " " }
            let mark = joints.first { after.hasPrefix($0) }
            if let mark { rest = after.dropFirst(mark.count) }
            result += korean + (rest.isEmpty ? "" : mark ?? " ")
        }
        return result + rest
    }

    /// The first row that fits wins, so a sentence stands before a template that would take it in: whole sentences, then
    /// the template that says the most before its first value, then the longest.
    static func mostSpecificFirst(_ table: [(core: String, korean: String)]) -> [(core: String, korean: String)] {
        func rank(_ core: String) -> (Int, Int, Int) {
            let parts = core.components(separatedBy: "{}")
            return (parts.count == 1 ? 1 : 0, parts[0].count, core.count)
        }
        return table.map { (rank($0.core), $0) }.sorted { $0.0 > $1.0 }.map(\.1)
    }

    private static let appFileTable = mostSpecificFirst(sentences)

    /// What Core puts between two findings, and between a finding and what the tool said.
    private static let joints = ["; ", " — "]

    /// One progress line. The step and its state come from Core's stable codes; an unknown code is shown as it is.
    public static func appFileProgress(_ event: WorkflowEvent) -> String {
        let steps = ["inspect": "파일 확인", "snapshot": "승인한 파일 복사",
                     "boot": "기기 부팅", "install": "설치", "launch": "실행 요청", "reobserve": "지금 상태 확인"]
        let code = event.stageId ?? event.kind
        return AppFileHumanOutput.escape("\(steps[code] ?? stage(code)): \(state(event.state))"
            + (event.detail.map { " — " + appFileSentences($0) } ?? ""))
    }

    /// Why an app file task stopped. A Swift value printed as text is no reason a person can read, so a sentence stands in.
    public static func appFileReason(_ operation: AppFileOperation) -> String? {
        guard let error = operation.error, isSwiftValue(error) else { return operation.error }
        return operation.state == "cancelled" ? "취소 요청을 받아 작업을 멈췄습니다."
            : "예상하지 못한 오류입니다. 원본은 기술 정보에 있습니다."
    }

    /// The value `appFileReason` replaced, for the details. A cancellation has no cause to look up.
    public static func appFileOriginalError(_ operation: AppFileOperation) -> String? {
        operation.state == "cancelled" ? nil : operation.error.flatMap { isSwiftValue($0) ? $0 : nil }
    }

    /// What String(describing:) gives for an NSError, and for a type or a case with or without its values.
    private static func isSwiftValue(_ error: String) -> Bool {
        error.range(of: #"^(?s:Error Domain=.*|[A-Za-z_][\w.]*(\(.*\))?)$"#, options: .regularExpression) != nil
    }

    /// `{}` stands for a value Core filled in; it is copied over in the same order. When the words between two values
    /// come again, where the first value ends is a guess, so the sentence is not translated. Neither is one that goes on
    /// with other words, nor one whose first value would take in another sentence.
    private static func match(_ text: Substring, _ core: String, _ korean: String) -> (String, Substring)? {
        guard text.hasPrefix(core.prefix { $0 != "{" }) else { return nil }
        let parts = core.components(separatedBy: "{}"), translated = korean.components(separatedBy: "{}")
        guard parts.count == translated.count else { return nil }
        var rest = text.dropFirst(parts[0].count), result = translated[0]
        for index in parts.indices.dropFirst() {
            let part = parts[index]
            let last = index == parts.count - 1
            var next = part.isEmpty ? rest.endIndex..<rest.endIndex : rest.range(of: part)
            // A path may hold the full stop that ends the sentence.
            while last, let found = next, !ends(core, before: rest[found.upperBound...]) {
                next = rest.range(of: part, range: found.upperBound..<rest.endIndex)
            }
            guard let next, last || rest[next.upperBound...].range(of: part) == nil else { return nil }
            let value = rest[..<next.lowerBound]
            if index == 1, parts[0].isEmpty, (joints + [". ", ": ", "\n"]).contains(where: value.contains) { return nil }
            result += value + translated[index]
            rest = rest[next.upperBound...]
        }
        return ends(core, before: rest) ? (result, rest) : nil
    }

    private static func ends(_ core: String, before rest: Substring) -> Bool {
        rest.isEmpty || joints.contains { rest.hasPrefix($0) } || (core.hasSuffix(".") && rest.hasPrefix(" "))
    }

    private static let reexport = (core: "Sign and export the app again yourself in Xcode or your build system. Runstir does not re-sign.",
                                   korean: "Xcode나 빌드 시스템에서 직접 다시 서명해 내보내세요.")

    static let sentences: [(core: String, korean: String)] = [
        // AppFileExecution
        ("Select a listed device: a booted virtual device, a shut-down Simulator or installed AVD that Runstir boots after approval, or a connected, trusted iOS device with Developer Mode. No device was booted and no installation was requested.",
         "실행 기기를 선택하세요. 꺼진 기기는 승인한 뒤 부팅합니다. 아직 설치하지 않았습니다."),
        ("Review the file, target, replacement and warnings. Approve exactly: {}", "계획과 경고를 확인하고 이 계획만 승인하세요: {}"),
        ("Inspect and approve the current plan: {}. An older or unorderable build requires its DOWNGRADE risk acknowledgement.",
         "지금 계획을 확인하고 승인하세요: {}. 이전 빌드이거나 비교할 수 없으면 위험을 따로 확인합니다."),
        ("The file, device or installed app changed. Review the new plan and approve it again.",
         "파일이나 기기, 설치된 앱이 달라졌습니다. 새 계획을 승인하세요."),
        ("Runstir booted {} and left it running. The app is already installed there; review the replacement plan and approve it.",
         "{} 기기를 부팅해 켜 두었습니다. 같은 앱이 있으니 교체 계획을 승인하세요."),
        ("Installation and launch request are separate from first-screen and functional evidence. Check the app screen and any external server conditions. Runstir did not create a server connection.",
         "첫 화면과 필요한 서버는 직접 확인하세요. 설치와 실행 요청은 앱이 정상이라는 뜻이 아닙니다."),
        ("Inspect the current file and selected device before retrying. Completed installation and existing data remain.",
         "파일과 기기를 다시 확인하세요. 완료한 설치와 기존 데이터는 그대로입니다."),
        ("Inspect again.", "다시 확인하세요."),
        ("The previous device reservation could not be restored: {}. Its current record was preserved.",
         "이전 기기 예약을 되돌리지 못했습니다: {}. 지금 기록은 그대로입니다."),
        ("Copying only the approved input into this operation's private stage. Cancellation waits for the filesystem copy to return; installation has not started.",
         "승인한 파일을 복사합니다. 취소하면 복사가 끝난 뒤 멈춥니다. 아직 설치하지 않았습니다."),
        ("Booting {}. Other devices are not booted or stopped.", "{} 기기를 부팅합니다. 다른 기기는 그대로 둡니다."),
        ("{} is ready on {}. Runstir started it and leaves it running.", "{} 기기가 준비됐습니다({}). 계속 켜 둡니다."),
        ("The selected app build is observed as installed; existing data was not cleared.", "선택한 빌드가 설치됐습니다. 기존 데이터는 지우지 않았습니다."),
        ("Checking the device Runstir started booting. It is not stopped.", "부팅을 시작한 기기를 확인합니다. 끄지 않습니다."),
        ("Checking the installed state after the interruption. Nothing is deleted or launched.", "멈춘 뒤의 설치 상태를 확인합니다."),
        // Remediations of the file and platform providers
        ("Choose a supported app file, inspect its current state and approve the current plan again. The original file and existing app data are preserved.",
         "지원하는 앱 파일인지 확인하고 새 계획을 승인하세요. 원본과 기존 앱 데이터는 그대로입니다."),
        ("Choose a supported iOS Simulator .app and a booted Simulator, or a shut-down one Runstir boots after approval, then inspect again. No app was deleted or re-signed.",
         "시뮬레이터용 .app과 쓸 수 있는 Simulator를 고른 뒤 다시 확인하세요. 앱을 삭제하거나 다시 서명하지 않았습니다."),
        ("Choose a Development or Ad Hoc iOS device .app and a connected, trusted device with Developer Mode, then inspect again. Runstir did not register a device, re-sign the app, collect an account or delete an app.",
         "Development·Ad Hoc .app과, 연결하고 신뢰하고 개발자 모드를 켠 기기를 고른 뒤 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        ("If the connection was lost, reconnect and unlock the selected device. Inspect again to check its connection and installed app state before approving a new plan. If the error reports a signing or profile problem, correct that condition manually first. Runstir did not delete the existing app or its data, register a device or re-sign the app.",
         "연결이 끊겼으면 기기를 다시 연결하고 잠금을 푼 뒤 다시 확인하세요. 서명·프로파일 오류이면 먼저 고치세요. 기존 앱과 데이터는 지우지 않았습니다."),
        ("The installed app remains. Unlock the device. For a Development build signed by a developer this device does not yet trust, trust that developer in Settings > General > VPN & Device Management. Then open the app on the device or run again after inspecting. Runstir did not terminate or delete any app.",
         "기기 잠금을 푸세요. 개발자를 신뢰하지 않았으면 기기의 설정 > 일반 > VPN 및 기기 관리에서 신뢰하세요. 그다음 앱을 여세요. 설치한 앱은 그대로입니다."),
        ("Use one complete APK and a booted Android Emulator, or an installed AVD that Runstir boots after approval. Inspect again after fixing the reported condition. No SDK install, AVD creation, app deletion or data reset was attempted.",
         "완전한 APK 하나와 켜져 있거나 설치된 AVD를 쓰세요. 문제를 고친 뒤 다시 확인하세요. 앱을 삭제하거나 데이터를 초기화하지 않았습니다."),
        ("Boot it by hand to see what the Simulator says. A device wedged in `Creating` or `Booting` is erased with `xcrun simctl erase {}`.",
         "직접 부팅해 Simulator가 알려 주는 내용을 확인하세요. `Creating`이나 `Booting` 상태에서 멈춘 기기는 `xcrun simctl erase {}`로 내용을 지워 초기화합니다."),
        ("Choose a Development or Ad Hoc .ipa with one Payload app and a plain zip layout, or export the .app itself, then inspect again. Runstir did not change the original file.",
         "Payload에 앱이 하나 있고 일반 zip 구조인 Development나 Ad Hoc용 .ipa를 고르거나, .app을 직접 내보낸 뒤 다시 확인하세요. 원본 파일은 바꾸지 않았습니다."),
        ("Free space on the temporary volume, then inspect the same IPA again. Runstir did not change the original file.",
         "임시 폴더가 있는 디스크의 공간을 확보한 뒤 같은 IPA를 다시 확인하세요. 원본 파일은 바꾸지 않았습니다."),
        // Conditions of a physical iOS device
        ("Sign with a certificate that this {} profile lists, from the same team. " + reexport.core, "이 {} 프로파일에 있는 같은 팀의 인증서로 서명하세요. " + reexport.korean),
        ("Use a profile whose App ID matches {}. " + reexport.core, "앱 ID {}에 맞는 프로파일을 쓰세요. " + reexport.korean),
        ("Use a current, unexpired profile. " + reexport.core, "만료되지 않은 프로파일을 쓰세요. " + reexport.korean),
        ("Register this UDID in your Apple Developer account yourself and regenerate the profile. Registering the device does not change an existing app file. " + reexport.core,
         "Apple Developer 계정에 이 UDID를 등록하고 프로파일을 다시 만드세요. 이미 만든 앱 파일은 바뀌지 않습니다. " + reexport.korean),
        ("Update the device's iOS, or use a build whose minimum iOS this device meets.", "기기의 iOS를 업데이트하거나, 이 기기의 iOS에서 실행할 수 있는 빌드를 쓰세요."),
        ("Use a build with an architecture this device supports.", "이 기기가 지원하는 아키텍처의 빌드를 쓰세요."),
        ("Connect and unlock the device, then tap Trust This Computer, or pair it in Xcode's Devices and Simulators window.",
         "기기를 연결하고 잠금을 푼 뒤 이 컴퓨터를 신뢰하도록 선택하거나, Xcode의 Devices and Simulators 창에서 페어링하세요."),
        ("On the device, turn on Settings > Privacy & Security > Developer Mode and restart when asked. A device whose iOS has no Developer Mode setting is not supported by this devicectl path.",
         "기기의 설정 > 개인정보 보호 및 보안 > 개발자 모드를 켜고 다시 시작하세요. 이 설정이 없는 iOS는 지원하지 않습니다."),
        ("Connect the device by USB or the same network and unlock it.", "기기를 USB나 같은 네트워크로 연결하고 잠금을 푸세요."),
        ("Then inspect again with the same file and device. Runstir did not register a device, re-sign the app or collect an account.",
         "같은 파일과 기기로 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        // ResourceLeases
        ("Select another resource or explicitly stop the owning operation, then check again. Nothing was switched, stopped, queued or removed.",
         "다른 기기를 고르거나 소유 작업을 종료한 뒤 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        ("Run {} in {} so its result is recorded, then run mobile down --platform android there and check again. Nothing was switched, stopped, queued or removed.",
         "다음 명령을 실행해 결과를 기록하세요: {} (폴더: {}). 그다음 같은 폴더에서 mobile down --platform android를 실행하고 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        ("Start this AVD if it is off, run mobile down --platform android in {} to stop {} and release its claim, then check again. Nothing was switched, stopped, queued or removed.",
         "이 AVD가 꺼져 있으면 켜고, {} 폴더에서 mobile down --platform android를 실행해 {} 앱을 종료한 뒤 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
    ]
}
