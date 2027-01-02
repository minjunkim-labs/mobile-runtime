import Core
import Foundation

/// Korean for what Core reports about an app file, for the window only: the CLI and JSON keep Core's own sentences.
/// Text that is not listed stays as Core wrote it, so a new sentence is shown in English instead of being lost.
extension GUIText {
    /// Next steps, manual actions and event details.
    public static func appFileSentences(_ value: String) -> String { translated(value, appFileTable) }

    /// Sentences that Core joins are translated one after another; from the first one that `table` does not list, the rest stays.
    static func translated(_ value: String, _ table: [(core: String, korean: String)]) -> String {
        // Core puts the reason a resource is held behind its key, which starts with its kind (`device:…`). A name may hold these words too.
        if let held = value.range(of: " is in use: "), !value[..<held.lowerBound].contains(": "),
           value[..<held.lowerBound].range(of: "^[a-z-]+:", options: .regularExpression) != nil {
            return "사용 중입니다: \(value[..<held.lowerBound]) — " + translated(String(value[held.upperBound...]), table)
        }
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
    private static let conditionTable = mostSpecificFirst(conditions)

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
        guard let error = operation.error else { return nil }
        guard !isSwiftValue(error) else {
            return operation.state == "cancelled" ? "취소 요청을 받아 작업을 멈췄습니다."
                : "예상하지 못한 오류입니다. 원본은 기술 정보에 있습니다."
        }
        // Core lists each condition with what it observed, as the window's own card does.
        let open = (operation.prerequisites ?? []).filter { $0.state != "satisfied" }
        if !open.isEmpty, error.hasPrefix("Physical iOS installation conditions are not met: ") {
            return "실제 기기에 설치할 조건이 맞지 않습니다: " + open.map { appFileCondition($0).name + ($0.state == "unknown" ? "(확인 불가)" : "") }.joined(separator: ", ")
        }
        return projectText(error)
    }

    /// What to do after an app file task. Android's one remediation speaks of the APK and the AVD, which does not fit an APK
    /// signed with another key; whatever Core added behind it stays.
    public static func appFileNextStep(_ operation: AppFileOperation) -> String? {
        guard let next = operation.nextAction else { return nil }
        guard let error = operation.error, error.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE"), error.contains("signatures do not match"),
              let general = sentences.first(where: { $0.core.hasPrefix("Use one complete APK") })?.core, next.hasPrefix(general) else {
            return appFileSentences(next)
        }
        let rest = next.dropFirst(general.count).drop { $0 == " " }
        return "설치된 앱과 서명이 다릅니다. 같은 키로 서명한 APK를 쓰세요. 기존 앱을 직접 삭제하면 설치할 수 있지만, 그 앱의 데이터도 모두 지워집니다."
            + (rest.isEmpty ? "" : " " + appFileSentences(String(rest)))
    }

    /// The app that runs, as each platform names it. Anything else stays.
    static func runningApp(_ value: String) -> String { translated(value, conditionTable) }

    /// One condition of a physical device: its name and what was observed. An unknown id keeps its own name.
    public static func appFileCondition(_ check: AppFilePrerequisite) -> (name: String, observed: String) {
        let names = ["signature": "서명", "profile-app-id": "프로파일의 앱 ID", "profile-expiration": "프로파일 만료일",
                     "profile-device": "프로파일의 기기", "os": "iOS 버전", "architecture": "아키텍처", "trust": "컴퓨터 신뢰",
                     "developer-mode": "개발자 모드", "connection": "기기 연결"]
        // Three findings about the signature stand in one line.
        let parts = check.id == "signature" ? check.observed.components(separatedBy: "; ") : [check.observed]
        return (names[check.id] ?? check.id, parts.map { translated($0, conditionTable) }.joined(separator: ", "))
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
        ("Run mobile down --platform ios in {} to release this unfinished reservation, then check again. Nothing was switched, stopped, queued or removed.",
         "{} 폴더에서 mobile down --platform ios를 실행해 끝나지 않은 예약을 푼 뒤 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        ("Start this AVD if it is off, run mobile down --platform android in {} to stop {} and release its claim, then check again. Nothing was switched, stopped, queued or removed.",
         "이 AVD가 꺼져 있으면 켜고, {} 폴더에서 mobile down --platform android를 실행해 {} 앱을 종료한 뒤 다시 확인하세요. 자동으로 바꾼 것은 없습니다."),
        ("held by {} operation {} for {} (pid {})", "진행 중인 작업이 쓰고 있습니다. 명령: {}, 작업: {}, 프로젝트: {} (pid {})"),
        ("a running process holds it and its owner record is missing or unreadable", "실행 중인 작업이 쓰고 있지만 그 기록을 읽을 수 없습니다"),
        ("the previous app claim is redirected or unreadable", "이전 앱 사용 기록이 다른 곳을 가리키거나 읽을 수 없습니다"),
        ("another project's reservation was preserved", "다른 프로젝트의 예약은 그대로 뒀습니다"),
        ("the reservation belongs to a different store", "예약 기록이 다른 저장소의 것입니다"),
        ("the installation reservation changed and was preserved", "설치 예약이 바뀌어 그대로 뒀습니다"),
        ("the device claim belongs to another project and was preserved", "다른 프로젝트의 기기 사용 기록이라 그대로 뒀습니다"),
        ("a previous run's claim on this device is unreadable or inconsistent: {}", "이전 실행이 남긴 기기 사용 기록을 읽을 수 없거나 내용이 맞지 않습니다: {}"),
        ("the app claim directory is redirected", "앱 사용 기록 폴더가 다른 곳을 가리킵니다"),
        ("the result of {} operation {} for {} is unconfirmed; its device reservation stays at {}",
         "결과가 확인되지 않은 작업이 있습니다. 명령: {}, 작업: {}, 프로젝트: {}. 기기 예약은 그대로 뒀습니다: {}"),
        ("{} from {} ({} operation {}) is still running on this device after its run finished: {} pid {} on {}", "끝난 실행이 남긴 앱이 이 기기에서 아직 실행 중입니다: {}. 프로젝트: {} (명령: {}, 작업: {}). 앱: {}, pid {}, 기기 {}"),
        ("{} from {} ({} operation {}) is still running on this device after its run finished: {}", "끝난 실행이 남긴 앱이 이 기기에서 아직 실행 중입니다: {}. 프로젝트: {} (명령: {}, 작업: {}) — {}"),
        ("{} from {} ({} operation {}) may still be running; it could not be observed: {}. The claim stays at {}",
         "앱이 아직 실행 중일 수 있지만 확인하지 못했습니다: {}. 프로젝트: {} (명령: {}, 작업: {}) — {}. 사용 기록은 그대로 뒀습니다: {}"),
        // DevicePower
        ("The device lease could not be taken: {}", "기기를 쓴다는 기록을 남기지 못했습니다: {}"),
        ("The device is no longer listed. Nothing was run.", "기기가 더는 목록에 없습니다. 아무것도 하지 않았습니다."),
        ("The device is running now. Nothing was run.", "지금 실행 중입니다. 아무것도 하지 않았습니다."),
        ("The device is stopped now. Nothing was run.", "지금 꺼져 있습니다. 아무것도 하지 않았습니다."),
        ("The device is transitioning now. Nothing was run.", "지금 전환 중입니다. 아무것도 하지 않았습니다."),
        ("The action returned, but the device was observed as running.", "명령은 끝났지만 기기가 아직 실행 중입니다."),
        ("The action returned, but the device was observed as stopped.", "명령은 끝났지만 기기가 꺼져 있습니다."),
        ("The action returned, but the device was observed as transitioning.", "명령은 끝났지만 기기가 아직 전환 중입니다."),
        ("The action returned, but the device was observed as absent.", "명령은 끝났지만 기기가 목록에 없습니다."),
        ("Cancelled. The device may still be changing state; refresh to see it.", "기기 상태가 아직 바뀌는 중일 수 있습니다. 새로고침해 확인하세요."),
        ("{} did not shut down", "꺼지지 않았습니다: {}"),
        ("The SDK has no emulator/emulator, so {} cannot be started.", "SDK에 emulator/emulator가 없어 {} 기기를 켤 수 없습니다."),
        ("An Emulator for {} is already running. Nothing was started.", "{} 기기의 Emulator가 이미 실행 중입니다. 새로 켜지 않았습니다."),
        ("The Emulator launcher Runstir started (pid {}) exited before {} became ready. See {}.", "켠 Emulator(pid {})가 {} 기기를 준비하기 전에 끝났습니다. 로그: {}."),
        ("Whether the Emulator launcher Runstir started (pid {}) is alive could not be confirmed.", "켠 Emulator(pid {})가 살아 있는지 확인하지 못했습니다."),
        ("{} did not become ready within {}. Runstir left it running.", "{} 기기가 제한 시간 안에 준비되지 않았습니다: {}. 계속 켜 둡니다."),
        ("No running Emulator reports {}. Nothing was stopped.", "실행 중인 Emulator 가운데 {} 기기가 없습니다. 아무것도 끄지 않았습니다."),
        ("More than one Emulator reports {}. Nothing was stopped.", "{} 기기라고 알리는 Emulator가 여러 개입니다. 아무것도 끄지 않았습니다."),
        ("`adb -s {} emu kill` failed: {}", "`adb -s {} emu kill` 명령이 실패했습니다: {}"),
        ("{} is still listed by adb {} after the stop request.", "종료를 요청했지만 {} 기기가 아직 adb 목록에 있습니다. 기다린 시간: {}."),
        // SimulatorInventory, AndroidInventory
        ("`xcrun simctl list devices` did not return a device list.", "`xcrun simctl list devices` 명령이 기기 목록을 주지 않았습니다."),
        ("Some Simulators may be missing: runtime {} is not understood.", "알 수 없는 런타임: {}."),
        ("The Simulator tools could not be run: {}", "Simulator 도구를 실행하지 못했습니다: {}"),
        ("ANDROID_HOME must name the installed Android SDK.", "ANDROID_HOME이 설치된 Android SDK를 가리켜야 합니다."),
        ("ANDROID_SDK_ROOT disagrees with ANDROID_HOME.", "ANDROID_SDK_ROOT와 ANDROID_HOME이 다릅니다."),
        ("The SDK has no platform-tools/adb, so running Emulators cannot be read.", "SDK에 platform-tools/adb가 없어 실행 중인 Emulator를 읽을 수 없습니다."),
        ("adb could not list connected Emulators.", "adb가 연결된 Emulator를 알려 주지 않았습니다."),
        ("{} did not report its AVD name", "AVD 이름을 알려 주지 않은 기기: {}"),
        ("installed AVDs could not be listed", "설치된 AVD 목록을 읽지 못했습니다"),
        ("The Android tools could not be run: {}", "Android 도구를 실행하지 못했습니다: {}"),
        // AppFileExecution: why a task stopped
        ("The selected device is absent or disconnected. Select a current candidate; Runstir will not switch targets.", "선택한 기기가 없거나 연결이 끊겼습니다. 기기를 다시 고르세요."),
        ("The copied app bytes or metadata differ from the approved file.", "복사한 앱이 승인한 파일과 다릅니다."),
        ("The approved device disconnected before installation.", "설치하기 전에 승인한 기기의 연결이 끊겼습니다."),
        ("The approved device is no longer shut down. Nothing was booted; inspect and approve again.", "승인한 기기가 더는 꺼져 있지 않습니다. 부팅하지 않았습니다. 다시 확인하고 승인하세요."),
        ("The booted device's identity differs from the approved plan. Inspect and approve again.", "부팅한 기기가 승인한 기기와 다릅니다. 다시 확인하고 승인하세요."),
        ("The installer returned, but the selected app and build were not observed as installed. No launch was requested.",
         "설치 명령은 끝났지만 선택한 빌드가 설치됐는지 확인되지 않았습니다. 실행은 요청하지 않았습니다."),
        ("The file changed while its metadata was inspected.", "확인하는 동안 파일이 바뀌었습니다."),
        ("The selected platform {} does not match the inspected file's platform {}. Select a matching file or platform, then inspect again.",
         "선택한 플랫폼({})과 파일의 플랫폼({})이 다릅니다. 맞는 파일이나 플랫폼을 고르고 다시 확인하세요."),
        ("The selected virtual device is not ready and Runstir cannot boot it. Runstir boots only a shut-down Simulator on an installed runtime or an installed AVD with its system image that no Emulator runs. Prepare it manually, then inspect again. No runtime, image or device was created or downloaded.",
         "선택한 가상 기기가 준비되지 않았고 여기서 부팅할 수 없습니다. 직접 준비한 뒤 다시 확인하세요. 새로 만들거나 내려받은 것은 없습니다."),
        ("Native arm64 Simulator compatibility is unknown. Confirm the selected runtime's identity, build and architecture capabilities on native macOS arm64, then inspect again.",
         "이 Simulator가 arm64 앱을 실행할 수 있는지 확인하지 못했습니다. 런타임을 확인한 뒤 다시 확인하세요."),
        ("Native arm64 Simulator compatibility is unknown for this app and runtime. x86-only or Rosetta-dependent execution is not confirmed.",
         "이 앱이 선택한 런타임에서 arm64로 실행되는지 확인하지 못했습니다. x86 전용이거나 Rosetta가 필요한 앱은 확인하지 않습니다."),
        ("The app architecture or minimum OS is incompatible with the selected device.", "앱의 아키텍처나 최소 OS가 선택한 기기와 맞지 않습니다."),
        ("The current installed app or its build is unknown. Confirm the device state before approval.", "지금 설치된 앱이나 빌드를 확인하지 못했습니다. 승인하기 전에 기기 상태를 확인하세요."),
        ("Runstir does not boot physical devices.", "실제 기기는 부팅하지 않습니다."),
        // AppFileSnapshot
        ("Choose an iOS Simulator .app, a Development/Ad Hoc device .app or .ipa, or one Android .apk file. AAB, split bundles and other archives are excluded here.",
         "iOS 시뮬레이터용 .app, Development·Ad Hoc용 .app이나 .ipa, Android .apk 가운데 하나를 고르세요. AAB, 나뉜 APK, 다른 압축 파일은 지원하지 않습니다."),
        ("The .app directory cannot be read completely.", ".app 폴더를 끝까지 읽지 못했습니다."),
        ("The .app exceeds the inspection member limit.", ".app 안의 파일 수가 확인할 수 있는 한도를 넘습니다."),
        ("The .app member is outside its inspected root.", ".app 안의 파일이 .app 폴더 밖을 가리킵니다."),
        ("The .app contains an escaping or dangling symbolic link: {}", ".app에 폴더 밖을 가리키거나 끊어진 심볼릭 링크가 있습니다: {}"),
        ("The .app contains an absolute symbolic link: {}", ".app에 절대 경로 심볼릭 링크가 있습니다: {}"),
        ("The app input contains an unsupported special file: {}", "앱에 지원하지 않는 특수 파일이 있습니다: {}"),
        ("The app file changed during inspection. Inspect it again.", "확인하는 동안 앱 파일이 바뀌었습니다. 다시 확인하세요."),
        // IPAArchive
        ("The IPA expands to {} bytes, above the {}-byte extraction limit.", "IPA를 풀면 {}바이트로, 한도 {}바이트를 넘습니다."),
        ("The IPA needs {} bytes but the temporary volume has {} available.", "IPA를 푸는 데 {}바이트가 필요하지만 임시 폴더의 디스크에 {}바이트만 남았습니다."),
        ("The IPA entry cannot be created: {}", "IPA의 파일을 만들지 못했습니다: {}"),
        ("The IPA entry mode cannot be applied.", "IPA 파일의 권한을 적용하지 못했습니다."),
        ("The IPA contains an absolute or escaping symbolic link: {}", "IPA에 절대 경로이거나 폴더 밖을 가리키는 심볼릭 링크가 있습니다: {}"),
        ("The IPA symbolic link collides with an extracted entry: {}", "IPA의 심볼릭 링크가 이미 푼 파일과 겹칩니다: {}"),
        ("The IPA entry collides with an extracted file or link: {}", "IPA의 파일이 이미 푼 파일이나 링크와 겹칩니다: {}"),
        ("The IPA directory cannot be created: {}", "IPA의 폴더를 만들지 못했습니다: {}"),
        ("The IPA directory mode cannot be applied: {}", "IPA 폴더의 권한을 적용하지 못했습니다: {}"),
        ("The IPA is not a complete zip archive.", "IPA가 온전한 zip 파일이 아닙니다."),
        ("The IPA uses a multi-part or ZIP64 layout, which this extraction does not accept.", "나뉜 zip이거나 ZIP64인 IPA는 지원하지 않습니다."),
        ("The IPA has more entries or directory data than the extraction limit ({} entries).", "IPA의 항목이나 목록이 한도({}개)를 넘습니다."),
        ("The IPA central directory does not end at its end record.", "IPA의 zip 목록이 끝나는 위치가 맞지 않습니다."),
        ("The IPA central directory is malformed.", "IPA의 zip 목록이 손상됐습니다."),
        ("The IPA entry is encrypted: {}", "IPA에 암호화된 파일이 있습니다: {}"),
        ("The IPA entry uses unsupported compression {}: {}", "IPA에 지원하지 않는 압축 방식({})을 쓴 파일이 있습니다: {}"),
        ("The IPA stored entry sizes disagree: {}", "압축하지 않은 IPA 파일의 크기가 서로 다릅니다: {}"),
        ("The IPA entry name is not exact UTF-8 (invalid bytes or a leading byte-order mark): {}", "IPA의 파일 이름이 올바른 UTF-8이 아닙니다: {}"),
        ("The IPA entry path is absolute, escaping or malformed: {}", "IPA의 파일 경로가 절대 경로이거나 폴더 밖을 가리키거나 잘못됐습니다: {}"),
        ("The IPA contains a special or contradictory entry type: {}", "IPA에 특수 파일이거나 종류가 맞지 않는 항목이 있습니다: {}"),
        ("The IPA symbolic link target is too long: {}", "IPA의 심볼릭 링크 경로가 너무 깁니다: {}"),
        ("The IPA central directory has trailing data.", "IPA의 zip 목록 뒤에 남는 데이터가 있습니다."),
        ("The IPA has duplicate or case/normalization-colliding entries: {}", "IPA에 이름이 같거나 대소문자·유니코드 표기만 다른 파일이 있습니다: {}"),
        ("The IPA places an entry below a file or link: {}", "IPA에 파일이나 링크 아래에 놓인 항목이 있습니다: {}"),
        ("The IPA has an ambiguous payload folder: {}", "IPA의 Payload 폴더가 분명하지 않습니다: {}"),
        ("The IPA has no Payload/*.app application.", "IPA에 Payload/*.app이 없습니다."),
        ("The IPA Payload must hold exactly one .app and nothing else; found: {}.", "IPA의 Payload에는 .app 하나만 있어야 합니다. 찾은 것: {}."),
        ("The IPA Payload app {} is not a directory with contents.", "IPA의 앱 {} 항목이 내용이 있는 폴더가 아닙니다."),
        ("The IPA local header disagrees with its central directory: {}", "IPA의 파일 정보가 zip 목록과 다릅니다: {}"),
        ("The IPA entries overlap or run past the archive: {}", "IPA의 파일이 서로 겹치거나 압축 파일의 끝을 넘습니다: {}"),
        ("The IPA entry expands past its declared size: {}", "IPA의 파일을 풀면 적힌 크기를 넘습니다: {}"),
        ("The IPA entry data is truncated: {}", "IPA의 파일 데이터가 잘렸습니다: {}"),
        ("The IPA entry size or CRC does not match its declaration: {}", "IPA 파일의 크기나 CRC가 적힌 값과 다릅니다: {}"),
        ("The IPA is truncated.", "IPA가 잘렸습니다."),
        // SimulatorAppFile
        ("The available Simulator identities could not be read.", "쓸 수 있는 Simulator를 읽지 못했습니다."),
        ("The Simulator runtime capability inventory could not be read.", "Simulator 런타임 정보를 읽지 못했습니다."),
        ("A Simulator identity appears on more than one runtime. Its target is unknown.", "같은 Simulator가 여러 런타임에 있어 어느 것인지 알 수 없습니다."),
        ("The selected Simulator cannot be booted by Runstir.", "선택한 Simulator는 여기서 부팅할 수 없습니다."),
        ("The Simulator was booted but is not observed as Booted.", "Simulator를 부팅했지만 켜진 것이 확인되지 않았습니다."),
        ("simctl listapps could not confirm the installed state", "simctl listapps로 설치 상태를 확인하지 못했습니다"),
        ("simctl refused the app installation: {}", "simctl이 앱 설치를 거부했습니다: {}"),
        ("simctl refused the launch request: {}", "simctl이 실행 요청을 거부했습니다: {}"),
        ("the recorded claim does not identify this Simulator platform and device", "앱 사용 기록이 이 Simulator의 것이 아닙니다"),
        ("The .app lacks required {} platform, app ID, build, executable or OS metadata.", ".app에 필요한 정보가 없습니다. 플랫폼({}), 앱 ID, 빌드, 실행 파일, OS를 확인하세요."),
        ("The app executable must be a regular file inside the .app.", "앱의 실행 파일은 .app 안에 있는 일반 파일이어야 합니다."),
        ("The app has unknown or unsupported executable architectures.", "앱의 아키텍처를 알 수 없거나 지원하지 않습니다."),
        ("The executable's {} platform or minimum OS is unknown or disagrees with Info.plist.", "실행 파일의 플랫폼({})이나 최소 OS를 알 수 없거나 Info.plist와 다릅니다."),
        // IOSDeviceAppFile
        ("The device .app has no embedded provisioning profile. Only Development and Ad Hoc builds are supported.",
         "실기기용 .app에 프로파일이 없습니다. Development와 Ad Hoc 빌드만 지원합니다."),
        ("The embedded provisioning profile could not be read completely.", "앱에 든 프로파일을 끝까지 읽지 못했습니다."),
        ("Enterprise profiles that provision all devices are excluded from direct installation. Use a Development or Ad Hoc build.",
         "모든 기기를 허용하는 Enterprise 프로파일은 지원하지 않습니다. Development나 Ad Hoc 빌드를 쓰세요."),
        ("The profile lists no devices. App Store distribution builds are excluded; use a Development or Ad Hoc build.",
         "프로파일에 기기가 없습니다. App Store 배포용 빌드는 지원하지 않습니다. Development나 Ad Hoc 빌드를 쓰세요."),
        ("The physical device list could not be read: {}", "실제 기기 목록을 읽지 못했습니다: {}"),
        ("A physical device UDID appears more than once. Its target is unknown.", "같은 UDID의 기기가 여러 번 나와 어느 것인지 알 수 없습니다."),
        ("devicectl refused the app installation: {}", "devicectl이 앱 설치를 거부했습니다: {}"),
        ("devicectl refused the launch request: {}", "devicectl이 실행 요청을 거부했습니다: {}"),
        ("the recorded claim does not identify this physical iOS device", "앱 사용 기록이 이 기기의 것이 아닙니다"),
        ("the installed app location is unknown", "설치된 앱의 위치를 알 수 없습니다"),
        ("devicectl could not list processes: {}", "devicectl로 실행 중인 앱을 확인하지 못했습니다: {}"),
        ("the installed app location could not be compared", "설치된 앱의 위치를 비교하지 못했습니다"),
        ("devicectl reported a process location that could not be compared", "devicectl이 알린 앱의 위치를 비교하지 못했습니다"),
        ("the app's process has no identifier", "앱의 프로세스 번호가 없습니다"),
        // AndroidAppFile
        ("ANDROID_HOME must identify the installed SDK for source-free APK inspection.", "APK를 확인하려면 ANDROID_HOME이 설치된 SDK를 가리켜야 합니다."),
        ("JAVA_HOME must identify an installed JDK for APK signature inspection. Runstir does not invoke project-aware Java shims or install a JDK.",
         "APK 서명을 확인하려면 JAVA_HOME이 설치된 JDK를 가리켜야 합니다."),
        ("JAVA_HOME has no installed bin/java. Prepare it manually and inspect again.", "JAVA_HOME에 bin/java가 없습니다. 직접 준비한 뒤 다시 확인하세요."),
        ("The installed SDK build-tools inventory is missing or unreadable. Prepare it manually, then inspect again.",
         "SDK의 build-tools가 없거나 읽을 수 없습니다. 직접 준비한 뒤 다시 확인하세요."),
        ("Installed aapt2/apksigner build-tools and platform-tools/adb are required. No download was started.",
         "SDK의 aapt2, apksigner(build-tools), adb(platform-tools)가 필요합니다. 내려받지 않았습니다."),
        ("The APK lacks required package/build/OS/launcher metadata or is a split APK. AAB and split bundles are excluded.",
         "APK에 필요한 정보(패키지, 빌드, OS, 실행 화면)가 없거나 나뉜 APK입니다. AAB와 나뉜 APK는 지원하지 않습니다."),
        ("The APK's native ABI metadata is unknown or unsupported.", "APK의 ABI를 알 수 없거나 지원하지 않습니다."),
        ("The APK major version code is invalid.", "APK의 버전 코드가 올바르지 않습니다."),
        ("The APK's compiled manifest cannot confirm that this is a complete standalone app.", "APK의 manifest로 온전한 단일 앱인지 확인하지 못했습니다."),
        ("The APK requires split installation or has unknown split requirements.", "나눠 설치해야 하는 APK이거나 그런지 알 수 없습니다."),
        ("A split APK is not a standalone app input.", "나뉜 APK 하나로는 설치할 수 없습니다."),
        ("The APK signature or signer identity could not be verified. Configure the installed SDK's Java requirements manually if needed; no tool installation or re-signing was attempted.",
         "APK의 서명이나 서명한 사람을 확인하지 못했습니다. SDK에 맞는 Java가 있는지 확인하세요."),
        ("More than one Emulator reports the same AVD identity. Resolve the ambiguity before choosing a target.", "같은 AVD라고 알리는 Emulator가 여러 개입니다. 하나만 남기고 다시 고르세요."),
        ("The selected AVD cannot be booted by Runstir.", "선택한 AVD는 여기서 부팅할 수 없습니다."),
        ("The started Emulator launcher is unknown.", "켠 Emulator의 프로세스를 알 수 없습니다."),
        ("The Emulator launcher Runstir started (pid {}) exited before {} became ready. See {}. Another Emulator may hold this AVD; Runstir did not stop or replace it.",
         "켠 Emulator(pid {})가 {} 기기를 준비하기 전에 끝났습니다. 로그: {}. 다른 Emulator가 이 AVD를 쓰고 있을 수 있습니다."),
        ("Android Emulator {} did not become ready within {}. Runstir left it running and did not replace or recreate it.", "{} 기기가 제한 시간 안에 준비되지 않았습니다: {}. 계속 켜 둡니다."),
        ("adb could not list connected Emulator identities.", "adb가 연결된 Emulator를 알려 주지 않았습니다."),
        ("adb refused the data-preserving installation: {}", "adb가 설치를 거부했습니다: {}"),
        ("The APK launcher is unknown.", "APK에서 실행할 화면을 찾지 못했습니다."),
        ("Android refused the launch request: {}", "Android가 실행 요청을 거부했습니다: {}"),
        ("the recorded claim belongs to another platform", "앱 사용 기록이 다른 플랫폼의 것입니다"),
        ("the recorded serial no longer confirms the selected AVD", "기록한 serial이 더는 선택한 AVD가 아닙니다"),
        ("the app's running state could not be confirmed: {}", "앱이 실행 중인지 확인하지 못했습니다: {}"),
        ("The selected serial no longer identifies the approved Emulator. Inspect and approve the target again.", "선택한 serial이 더는 승인한 Emulator가 아닙니다. 다시 확인하고 승인하세요."),
    ]

    /// What `AppFilePrerequisite` observed. Short words that a tool's output may also hold, so only that card reads them.
    static let conditions: [(core: String, korean: String)] = [
        ("codesign strict verification passed", "codesign 검증 통과"),
        ("codesign strict verification failed", "codesign 검증 실패"),
        ("signing team unknown, profile team {}", "서명한 팀: 확인 불가, 프로파일의 팀: {}"),
        ("signing team {}, profile team {}", "서명한 팀: {}, 프로파일의 팀: {}"),
        ("signing certificate is in the profile", "서명한 인증서가 프로파일에 있음"),
        ("signing certificate is not in the profile", "서명한 인증서가 프로파일에 없음"),
        ("profile application identifier {}; app ID {}", "프로파일의 앱 ID: {}, 파일의 앱 ID: {}"),
        ("{} profile {} expires {}", "{} 프로파일 {}, 만료: {}"),
        ("UDID {} is among the profile's {} devices", "UDID {}: 프로파일의 기기 {}대에 있음"),
        ("UDID {} is not among the profile's {} devices", "UDID {}: 프로파일의 기기 {}대에 없음"),
        ("app minimum iOS {}; device iOS {}", "앱의 최소 iOS: {}, 기기의 iOS: {}"),
        ("app {}; device unknown", "앱: {}, 기기: 확인 불가"),
        ("app {}; device {}", "앱: {}, 기기: {}"),
        ("pairing paired", "신뢰함"),
        ("pairing unpaired", "신뢰하지 않음"),
        ("pairing unknown", "확인 불가"),
        ("pairing {}", "페어링 상태: {}"),
        ("Developer Mode enabled", "켜짐"),
        ("Developer Mode disabled", "꺼짐"),
        ("Developer Mode unknown", "확인 불가"),
        ("Developer Mode {}", "개발자 모드 상태: {}"),
        ("connection connected", "연결됨"),
        ("connection disconnected", "연결 안 됨"),
        ("connection unknown", "확인 불가"),
        ("connection not contacted: the device is not paired with this Mac", "이 Mac을 신뢰하지 않아 연결하지 않았습니다"),
        ("connection unreachable: {}", "연결하지 못했습니다: {}"),
        ("connection {}", "연결 상태: {}"),
        // What runs after a launch
        ("{} pid {} on {}", "{}, pid {}, 기기 {}"),
    ]
}
