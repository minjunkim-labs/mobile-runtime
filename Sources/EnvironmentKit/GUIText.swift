import Core
import Foundation

/// Presentation only. CLI/JSON values and tool diagnostics keep their original meaning.
public enum GUIText {
    public static func state(_ value: String) -> String {
        ["ready": "선택 항목 확인됨", "planned": "계획 확인됨", "inspecting": "확인 중", "running": "진행 중",
         "succeeded": "완료", "failed": "실패", "cancelled": "취소됨",
         "needs-selection": "선택 필요", "needs-approval": "승인 필요",
         "waiting-manual": "직접 준비 필요", "partially-completed": "일부 완료", "partial": "일부 완료",
         "pass": "확인됨", "error": "오류", "warning": "주의", "unknown": "확인 불가",
         "skipped": "생략됨", "stopped": "종료됨", "blocked": "진행할 수 없음",
         "not-requested": "요청하지 않음", "not-observed": "확인하지 못함",
         "unconfirmed": "확인되지 않음", "installed": "설치됨", "accepted": "요청 전달됨",
         "requested": "요청함", "absent": "없음", "present": "있음", "required": "필요",
         "not-required": "필요 없음", "unavailable": "사용할 수 없음",
         "started": "시작됨", "unobserved": "아직 확인하지 않음",
         "satisfied": "충족", "unsatisfied": "충족하지 않음"][value] ?? value
    }

    /// What a sighted user reads next to a result headline, once the keyboard focus has moved on.
    public static let manualPreparationGuidance = "아래 단계를 직접 마친 뒤 환경과 준비 계획을 다시 확인하세요."

    /// One spoken announcement: the headline, then the sentences shown under it. Empty parts are dropped.
    public static func spoken(_ headline: String, _ details: [String?] = []) -> String {
        ([headline] + details).compactMap { part in
            guard let text = part?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text.hasSuffix(".") || text.hasSuffix("!") || text.hasSuffix("?") ? text : text + "."
        }.joined(separator: " ")
    }

    /// How ready an app-file target is, in words (a status is never conveyed by color alone).
    public static func deviceReadiness(_ device: AppFileDevice) -> String {
        device.ready ? "준비됨" : device.boot == "required" ? "꺼짐(승인하면 켬)" : "직접 준비 필요"
    }

    /// One picker row for an app-file device candidate. A narrow picker cuts the end, so readiness stands first.
    public static func deviceChoice(_ device: AppFileDevice) -> String {
        "\(deviceReadiness(device)) / \(device.name) / OS \(device.os)"
            + (device.origin.map { " / " + $0.displayName } ?? "") + (device.avdDirectory.map { " / " + $0 } ?? "")
    }

    /// What kind of non-success an operation state is: cancellation and missing input are not failures.
    public enum Outcome: Equatable, Sendable { case cancelled, needsInput, failed }

    public static func outcome(_ state: String) -> Outcome {
        switch state {
        case "cancelled": .cancelled
        case "needs-selection", "needs-approval", "waiting-manual": .needsInput
        default: .failed
        }
    }

    public static func outcomeLabel(_ state: String) -> String {
        switch state {
        case "cancelled": "취소됨"
        case "needs-selection": "선택 필요"
        case "needs-approval": "승인 필요"
        case "waiting-manual": "직접 준비 필요"
        default: "실패"
        }
    }

    public static func operation(_ kind: WorkflowKind) -> String {
        switch kind { case .build: "빌드"; case .up: "실행"; case .down: "종료" }
    }

    public static func appRunning(_ value: String) -> String {
        if value == "running" { return "실행 중" }
        if value.hasPrefix("running: ") { return "실행 중: " + runningApp(String(value.dropFirst("running: ".count))) }
        if value.hasPrefix("unknown: ") { return "확인 불가: " + projectText(String(value.dropFirst("unknown: ".count))) }
        return state(value)
    }

    public static func field(_ value: String) -> String {
        ["--app": "앱", "--platform": "플랫폼", "--device": "실행 기기", "--scheme": "Scheme",
         "--configuration": "빌드 구성", "--module": "모듈", "--variant": "빌드 변형",
         "--entrypoint": "Flutter 실행 파일", "--port": "포트", "--trust-repository": "이 폴더의 코드 실행 허용"][value] ?? value
    }

    /// The first row of the app and the platform picker. `needed` is what the headline asks to choose.
    public static func automaticChoice(_ field: String, needed: ProjectReadiness?) -> String {
        if case .needsSelection(let fields)? = needed, fields.contains(field) { "선택하세요" } else { "자동 선택" }
    }

    public static func platformName(_ platform: ProjectPlatform) -> String { platform == .ios ? "iOS" : "Android" }

    /// The platform picker's first row: what the window chose, so the person sees it before anything is prepared for it.
    public static func automaticPlatform(_ chosen: ProjectPlatform?, needed: ProjectReadiness?) -> String {
        chosen.map { "자동 선택: \(platformName($0))" } ?? automaticChoice("--platform", needed: needed)
    }

    public static func platformReason(_ reason: PlatformSelection.Reason) -> String {
        switch reason {
        case .prepared: "이미 준비된 플랫폼입니다."
        case .approvalOnly: "승인만 하면 준비할 수 있는 플랫폼입니다. 다른 플랫폼은 직접 할 일이 있거나 받을 크기를 확인하지 못했습니다."
        case .smaller: "지금까지 확인한 받을 크기가 더 작은 플랫폼입니다."
        case .lastRun: "마지막에 실행한 플랫폼입니다."
        case .running: "지금 켜진 기기가 있는 플랫폼입니다."
        }
    }

    /// Why the window chose this device, and which expected one it passed over. nil when the person picked it.
    public static func deviceNotes(_ selection: DeviceSelection?) -> [String] {
        guard let selection else { return [] }
        let reason: String? = switch selection.reason {
        case .lastRun?: "기기: 마지막에 실행한 기기를 골랐습니다."
        case .declared?: "기기: 프로젝트가 정한 기기를 골랐습니다."
        case .suitable?: "기기: 앱을 실행할 수 있고 다른 작업이 쓰지 않는 기기를 골랐습니다."
        case nil: nil
        }
        let held = selection.held.map { held in
            let user = held.project.map { URL(fileURLWithPath: $0).lastPathComponent }
            return "\(held.name): " + (user.map { "다른 프로젝트 \($0)에서 쓰고 있어 고르지 않았습니다." } ?? "쓰는 작업을 확인할 수 없어 고르지 않았습니다.")
        }
        return [reason, held].compactMap { $0 }
    }

    /// The fact beside a run whose port the window chose.
    public static func automaticPort(_ port: Int) -> String {
        port == MetroVerdict.port ? "\(port)" : "\(port) · 기본 포트 \(MetroVerdict.port) 대신 골랐습니다. 다른 작업이 쓰고 있거나, 이 프로젝트의 서버가 이 포트에서 실행 중입니다."
    }

    /// A picker of the run settings without anything to choose. `checked`: the last check finished. A list that could not
    /// be read is not an empty one, and without a platform nobody tried to read it.
    public static func emptyChoice(checked: Bool, targets: WorkflowOperation?, platformKnown: Bool) -> String {
        guard checked else { return "환경 확인이 필요합니다" }
        if targets == nil, !platformKnown { return state("unobserved") }
        return targets.map { $0.nextAction == nil } == true ? "선택할 항목 없음" : "확인 불가"
    }

    /// Shown when only dependency alignment is left, so the project can already run.
    public static let alignmentNote = "승인하지 않아도 실행할 수 있습니다. 대신 의존성이 잠금 파일과 다를 수 있습니다."

    /// What `up` does without the alignment, for the details: `DependenciesStage` installs `node_modules` only when missing,
    /// incomplete or a workspace, Pods only when Manifest.lock differs from Podfile.lock, and has no Flutter stage.
    public static let alignmentWithoutApproval = "실행은 node_modules가 없거나 설치가 끝나지 않았을 때(작업공간은 매번)와 Pods가 Podfile.lock과 다를 때만 설치하고, "
        + "Flutter 의존성은 정렬하지 않습니다."

    /// The headline a project window shows about its environment, and the sentence under it.
    public static func readinessLines(_ value: ProjectReadiness?) -> (title: String, detail: String?) {
        switch value {
        // Also the line after a check that failed or was cancelled before any result.
        case nil: ("환경 확인 결과 없음", nil)
        // A warning is not hidden behind the words a clean environment gets.
        case .ready(let warnings)?: warnings == 0 ? ("환경 준비됨", nil) : ("환경 확인: 주의 \(warnings)개", "실행할 수 있습니다.")
        // The plan's groups right below count their steps.
        case .needsChange?: ("도구 설치 필요", "계획을 확인하고 승인하세요.")
        case .alignment?: ("의존성 정렬 권장", "계획을 확인하고 승인하세요.")
        case .manual?: ("직접 준비 필요", "마친 뒤 다시 확인하세요.")
        case .needsPermission?: ("이 폴더의 코드 실행 허용 필요", nil)
        case .needsSelection([])?: ("실행할 앱을 찾지 못함", "앱이 있는 폴더인지 확인하세요.")
        case .needsSelection(let fields)?: ("\(fields.map(field).joined(separator: ", ")) 선택 필요", nil)
        // The causes stand right under it.
        case .needsAttention(let errors, let unknown)?: ("환경 확인: " + problemCounts(errors: errors, unknown: unknown), nil)
        // Also true once the app runs, and while warnings are left.
        case .unchecked?: ("환경 확인: 오류 없음", "변경 계획은 아직 확인하지 않았습니다.")
        case .failed(let reason)?: ("환경 준비를 마치지 못함", projectText(reason))
        }
    }

    /// Zero counts are left out; empty when both are.
    public static func problemCounts(errors: Int, unknown: Int) -> String {
        [errors > 0 ? "오류 \(errors)개" : nil, unknown > 0 ? "확인 불가 \(unknown)개" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    /// What is left after an Expo prebuild once the window checked the environment again.
    public static let prebuildChecked = "Pods와 빌드는 실행할 때 진행합니다."

    /// Expo prebuild's before/after difference as names and values. Added files are counted per top-level folder; a change
    /// outside the plan is a warning. `spoken` replaces a value that only reads well on screen.
    public static func prebuildChanges(_ changes: ExpoPrebuildChanges) -> [(name: String, value: String, spoken: String?, warning: Bool)] {
        let list = { (paths: [String]) in paths.isEmpty ? "없음" : paths.joined(separator: ", ") }
        return [("파일 수", "\(changes.filesBefore) → \(changes.filesAfter)", "실행 전 파일 \(changes.filesBefore)개, 실행 후 \(changes.filesAfter)개", false),
                ("새 파일", changes.added.isEmpty ? "없음" : changes.addedByFolder.map { "\($0.folder) \($0.count)개" }.joined(separator: ", "), nil, false),
                ("바뀐 파일", list(changes.modified), nil, false), ("지운 파일", list(changes.removed), nil, false),
                ("계획 밖 변경", list(changes.unplanned), nil, !changes.unplanned.isEmpty)]
    }

    /// The next step of an Expo prebuild. Core's sentence asks to look at the changed files; when the list beside it is empty
    /// there are none. Without a list nobody knows, so that sentence stays.
    public static func prebuildNextStep(_ operation: ExpoPrebuildOperation) -> String? {
        guard operation.state != "succeeded", operation.changes?.isUnchanged == true else { return operation.nextAction.map(projectText) }
        return (operation.state == "cancelled" || operation.log == nil ? "" : "로그를 확인한 뒤 ") + "계획을 다시 확인하세요. 바뀐 파일은 없습니다."
    }

    // MARK: 기기 홈

    public static func platformTitle(_ platform: ProjectPlatform) -> String {
        platform == .ios ? "iOS 시뮬레이터" : "Android 에뮬레이터"
    }

    /// Text and icon together, so the run state never rests on color.
    public static func deviceRunState(_ state: DeviceRunState) -> (text: String, symbol: String) {
        switch state {
        case .running: ("실행 중", "play.circle.fill")
        case .stopped: ("종료됨", "stop.circle")
        case .transitioning: ("전환 중", "arrow.triangle.2.circlepath")
        }
    }

    public static func deviceUsage(_ usage: DeviceUsage) -> String {
        switch usage.status {
        case .free: return "사용하는 프로젝트 없음"
        case .unknown: return "사용 여부 확인 불가"
        case .inUse:
            let project = usage.project.map { URL(fileURLWithPath: $0).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "알 수 없는 프로젝트"
            let command = usage.command.map { ["build": "빌드", "up": "실행", "down": "종료", "device start": "기기 홈 실행", "device stop": "기기 홈 종료"][$0] ?? $0 }
            return "사용 중: \(project)" + (command.map { " (\($0))" } ?? "") + (usage.appID.map { ", 앱 \($0)" } ?? "")
        }
    }

    public struct DeviceRowText: Equatable, Sendable {
        public let id: String
        public let title: String
        /// OS and model, then the platform, as one line.
        public let detail: String
        public let stateText: String
        public let stateSymbol: String
        public let origin: String
        public let usage: String
        /// Android only: the AVD folder, so two devices with one name stay apart.
        public let directory: String?
        /// The whole row as one sentence for a screen reader.
        public let spoken: String
    }

    public static func deviceRow(_ device: DeviceListEntry) -> DeviceRowText {
        let state = deviceRunState(device.state)
        let usage = deviceUsage(device.usage)
        let detail = ([device.os] + (device.model.map { [$0] } ?? [])).joined(separator: " · ")
        return DeviceRowText(id: device.id, title: device.name, detail: detail, stateText: state.text, stateSymbol: state.symbol,
            origin: device.origin.displayName, usage: usage, directory: device.directory,
            spoken: "\(platformTitle(device.platform)) \(device.name), \(detail), \(state.text), \(device.origin.displayName), \(usage)"
                + (device.directory.map { ", 폴더 \($0)" } ?? ""))
    }

    /// Whether reading the list again is the thing to do: only when nothing could be read. `list` is nil until one was read.
    public static func refreshLeads(_ list: DeviceList?, failed: Bool) -> Bool { failed || list?.state == .unavailable }

    /// The list headline, also what is announced after a load.
    public static func deviceListHeadline(_ list: DeviceList) -> String {
        switch list.state {
        case .devices: "기기 \(list.devices.count)대"
        case .empty: "가상 기기 없음"
        case .unavailable: "기기를 읽지 못함"
        }
    }

    /// What to do next when the list is empty; nil otherwise. A platform that could not be read is not "empty".
    public static func deviceListGuidance(_ list: DeviceList) -> String? {
        switch list.state {
        case .devices: nil
        case .empty: "프로젝트를 열어 환경을 준비하면 만들 수 있습니다."
        case .unavailable: "기기가 없다는 뜻은 아닙니다. 도구를 확인하고 새로고침하세요."
        }
    }

    /// One sentence per platform that was not fully read, whether or not other devices were found.
    public static func platformNotices(_ list: DeviceList) -> [String] {
        list.platforms.compactMap { observation in
            // The notice itself says that devices may be missing.
            let gaps = "Some devices may be missing: "
            let reason = observation.reason.map { reason in
                " (" + projectText(reason.hasPrefix(gaps) ? String(reason.dropFirst(gaps.count).dropLast()) : reason) + ")"
            } ?? ""
            switch observation.status {
            case .observed: return nil
            case .partial: return "\(platformTitle(observation.platform)): 일부 기기가 빠졌을 수 있습니다\(reason)"
            case .unavailable: return "\(platformTitle(observation.platform)): 읽지 못했습니다\(reason)"
            }
        } + (list.warning != nil ? ["출처 기록을 읽지 못해 모두 출처 불명으로 표시합니다."] : [])
    }

    public static func deviceListAnnouncement(_ list: DeviceList) -> String {
        spoken(deviceListHeadline(list), [deviceListGuidance(list)] + platformNotices(list))
    }
}
