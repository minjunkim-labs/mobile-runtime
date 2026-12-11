import Core
import Foundation

/// Presentation only. CLI/JSON values and tool diagnostics keep their original meaning.
public enum GUIText {
    public static func state(_ value: String) -> String {
        ["ready": "선택 항목 확인됨", "planned": "계획 확인됨", "inspecting": "확인 중", "running": "진행 중",
         "succeeded": "완료", "failed": "실패", "cancelled": "취소됨",
         "needs-selection": "선택 필요", "needs-approval": "승인 필요",
         "waiting-manual": "직접 준비가 필요합니다", "partially-completed": "일부 완료", "partial": "일부 완료",
         "pass": "확인됨", "error": "오류", "warning": "주의", "unknown": "확인 불가",
         "skipped": "생략됨", "stopped": "종료됨", "blocked": "진행할 수 없음",
         "not-requested": "요청하지 않음", "not-observed": "확인하지 못함",
         "unconfirmed": "확인되지 않음", "installed": "설치됨", "accepted": "요청 전달됨",
         "requested": "요청함", "absent": "없음", "present": "있음", "required": "필요",
         "not-required": "필요 없음", "unavailable": "사용할 수 없음",
         "started": "시작됨", "unobserved": "아직 확인하지 않음"][value] ?? value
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
        device.ready ? "준비됨" : device.boot == "required" ? "꺼짐 · 승인 후 Runstir가 부팅" : "수동 준비 필요"
    }

    /// One picker row for an app-file device candidate.
    public static func deviceChoice(_ device: AppFileDevice) -> String {
        "\(device.name) / OS \(device.os) / \(deviceReadiness(device))"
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
        if value.hasPrefix("running: ") { return "실행 중: " + value.dropFirst("running: ".count) }
        if value.hasPrefix("unknown: ") { return "확인 불가: " + value.dropFirst("unknown: ".count) }
        return state(value)
    }

    public static func field(_ value: String) -> String {
        ["--app": "앱", "--platform": "플랫폼", "--device": "실행 기기", "--scheme": "Scheme",
         "--configuration": "빌드 구성", "--module": "모듈", "--variant": "빌드 변형",
         "--entrypoint": "Flutter 실행 파일", "--port": "포트", "--trust-repository": "저장소 스크립트 실행 허용"][value] ?? value
    }

    /// Shown when the plan still has dependency alignment steps. Approved alignment also needs repository trust
    /// (`PreparationExecution`). `up` installs `node_modules` only when missing, incomplete or a workspace, Pods
    /// only when Manifest.lock differs from Podfile.lock, and has no Flutter dependency stage (`DependenciesStage`).
    public static func alignmentNote(steps: Int) -> String {
        "의존성 정렬 \(steps)단계는 계획을 승인하고 저장소 스크립트 실행 허용을 켜야 잠금 파일대로 맞춥니다. 승인하지 않아도 실행할 수 있습니다. "
            + "실행은 node_modules가 없거나 설치가 끝나지 않았을 때(작업공간은 매번)와 Pods가 Podfile.lock과 다를 때만 설치하고, Flutter 의존성은 맞추지 않습니다."
    }

    /// The one line a project window shows about its environment.
    public static func readiness(_ value: ProjectReadiness?) -> String {
        switch value {
        // Also the line after a check that failed or was cancelled before any result.
        case nil: "환경 확인 결과가 아직 없습니다."
        case .ready(let warnings)?: warnings == 0 ? "환경이 요구 사항과 맞습니다."
            : "환경이 요구 사항과 맞습니다. 주의 \(warnings)개는 아래에서 확인하세요."
        case .needsChange(let steps)?: "환경이 요구 사항과 다릅니다. 변경 계획 \(steps)개를 확인하고 승인하세요."
        case .manual(let steps)?: "직접 준비할 항목이 \(steps)개 있습니다. 마친 뒤 다시 확인하세요."
        case .needsSelection(let fields)?: fields.isEmpty ? "이 폴더에서 실행할 앱을 찾지 못했습니다."
            : "\(fields.map(field).joined(separator: ", ")) 선택이 필요합니다."
        case .needsAttention(let errors, let unknown)?: "환경 확인에서 오류 \(errors)개, 확인 불가 \(unknown)개가 있습니다."
        case .unchecked?: "환경 확인은 마쳤습니다. 변경이 필요한지는 다시 확인을 눌러 계획을 확인하세요."
        case .failed(let reason)?: "환경 준비를 마치지 못했습니다: \(reason)"
        }
    }

    /// Expo prebuild's before/after difference in words. Added files are counted per top-level folder.
    public static func prebuildChanges(_ changes: ExpoPrebuildChanges) -> [String] {
        let list = { (paths: [String]) in paths.isEmpty ? "없음" : paths.joined(separator: ", ") }
        return ["실행 전 파일 \(changes.filesBefore)개, 실행 후 \(changes.filesAfter)개",
                "새 파일: " + (changes.added.isEmpty ? "없음" : changes.addedByFolder.map { "\($0.folder) \($0.count)개" }.joined(separator: ", ")),
                "바뀐 파일: " + list(changes.modified), "지운 파일: " + list(changes.removed),
                "계획 밖 변경: " + list(changes.unplanned)]
    }
}
