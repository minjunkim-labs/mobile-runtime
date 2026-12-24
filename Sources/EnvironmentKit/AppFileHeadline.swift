import Core

/// The app file window's largest line: the task that runs now, else what the latest result says about the selection.
public struct AppFileHeadline: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case checking, planning, installing

        public var title: String {
            switch self {
            case .checking: "파일과 기기 확인 중"
            case .planning: "변경 계획 확인 중"
            case .installing: "앱을 설치하고 실행하는 중"
            }
        }
    }

    public let title: String
    public let detail: String?
    public let tone: ProjectHeadline.Tone

    /// `device` is the selected device's id, nil while none is selected. `current` as in `AppFileProgress`.
    public init(activity: Activity? = nil, operation: AppFileOperation?, device: String?, current: Bool) {
        let progress = AppFileProgress(operation, current: current)
        let name = operation?.devices.first { $0.id == device }?.name
        if let activity {
            self.init(activity.title, nil, .pending)
        } else if let operation, current || operation.artifact == nil, let ended = Self.ended(operation, progress, name) {
            // The risk was accepted, not settled: nothing looked at the data after the install was requested.
            let risked = operation.plan?.requiresRiskApproval == true && operation.installation != "not-requested"
            let details = [ended.detail, risked ? "기존 앱 데이터는 확인하지 않았습니다." : nil].compactMap { $0 }
            self.init(ended.title, details.isEmpty ? nil : details.joined(separator: " "), ended.tone)
        } else if operation?.artifact == nil {
            self.init("파일 확인 결과 없음", nil, .pending)
        } else if let plan = progress.plan, let operation {
            self = Self.approval(plan, operation)
        } else if let name {
            self.init("\(name): 변경 계획을 확인하세요", nil, .pending)
        } else if operation?.devices.isEmpty == false {
            self.init("설치할 기기를 선택하세요", "승인하기 전에는 설치하지 않습니다.", .pending)
        } else {
            self.init("설치할 기기를 찾지 못함", "기기를 준비한 뒤 다시 확인하세요.", .warning)
        }
    }

    private init(_ title: String, _ detail: String?, _ tone: ProjectHeadline.Tone) {
        self.title = title; self.detail = detail; self.tone = tone
    }

    /// A run, a failure or a cancellation. nil while the next thing to do is a choice or an approval.
    private static func ended(_ operation: AppFileOperation, _ progress: AppFileProgress, _ name: String?) -> Self? {
        let installed = operation.installation == "installed"
        switch operation.state {
        case "cancelled":
            if installed {
                return Self("취소됨 · 앱은 설치됨",
                            progress.run == nil ? "실행은 요청하지 않았습니다." : "앱이 실행 중인지는 확인하지 못했습니다.", .cancelled)
            }
            return progress.install == .unknown
                ? Self("취소됨 · 설치 결과 확인 불가", "다시 확인하세요.", .cancelled)
                : Self("취소됨 · 이 작업에서는 설치하지 않음", nil, .cancelled)
        case "failed":
            let title = if progress.file == .error { "파일을 확인하지 못함" }
                else if progress.device == .error { name.map { "\($0): 지금은 설치할 수 없음" }
                    ?? (operation.devices.isEmpty ? "기기를 확인하지 못함" : "선택한 기기가 없음 · 다시 선택하세요") }
                else if installed { operation.launch == "accepted" ? "설치됨 · 실행 여부 확인 불가" : "설치됨 · 실행 실패" }
                else if operation.installation == "unconfirmed" { "설치 실패 또는 결과 확인 불가" }
                else { "설치를 시작하지 못함" }
            return Self(title, nil, .failed)
        case "succeeded" where progress.run == .pass:
            return Self("\(name ?? "기기"): 앱 실행 중", "첫 화면은 기기에서 직접 확인하세요.", .success)
        case "partially-completed":
            return progress.run == .warning
                ? Self("설치됨 · 실행 중 아님", "기기에서 앱을 확인하세요.", .warning)
                : Self("설치됨 · 실행 여부 확인 불가", "기기에서 앱을 확인하세요.", .unknown)
        default: return nil
        }
    }

    private static func approval(_ plan: AppFilePlan, _ operation: AppFileOperation) -> Self {
        let name = plan.device.name
        if operation.state == "needs-approval" {
            return Self("다시 승인 필요", operation.deviceBoot != nil
                ? "\(name) 기기를 부팅했습니다. 같은 앱이 있어 아직 설치하지 않았습니다."
                : "파일이나 기기, 설치된 앱이 달라져 설치하지 않았습니다.", .warning)
        }
        // What the approval does and risks stands right under it, as the plan's warnings.
        if plan.downgrade { return Self("\(name): 이전 빌드로 교체", nil, .warning) }
        if plan.buildOrderUnknown { return Self("\(name): 빌드 순서 비교 불가", nil, .warning) }
        return Self("\(name): " + (plan.replacement ? "설치된 앱 교체" : "설치 가능"), nil, .pending)
    }
}

/// What the app file window offers next. Each is its one filled button, except `done`: nothing is left, so none is filled.
public enum AppFileMainAction: Equatable, Sendable {
    case approve, recheck, plan, done

    /// `plan` also leads to the device choice while none is selected.
    public init(operation: AppFileOperation?, device: String?, current: Bool) {
        let progress = AppFileProgress(operation, current: current)
        if progress.plan != nil {
            self = .approve
        } else if progress.run == .pass {
            self = .done
        } else if let operation {
            let stopped = current && device != nil && ["failed", "cancelled", "partially-completed"].contains(operation.state)
            self = stopped || operation.artifact == nil || operation.devices.isEmpty ? .recheck : .plan
        } else {
            self = .plan
        }
    }
}

extension GUIText {
    public static func appFileKind(_ metadata: AppFileMetadata) -> String {
        metadata.platform == .android ? "Android 앱 파일" : metadata.provisioning == nil ? "iOS 시뮬레이터용 앱 파일" : "iOS 실기기용 앱 파일"
    }

    /// What was checked about the signature. The platform installer decides last; the full condition stays in the details.
    public static func appFileSignature(_ metadata: AppFileMetadata) -> String {
        if metadata.platform == .android { return "확인됨 · 최종 판단은 설치할 때" }
        guard let provisioning = metadata.provisioning else { return "시뮬레이터용 · 설치할 때 확인" }
        return provisioning.signatureMatchesProfile ? "확인됨 · 최종 판단은 설치할 때" : "프로파일과 맞지 않거나 확인 불가"
    }

    /// The app that is on the plan's device now, before anything is installed.
    public static func existingApp(_ installed: AppFileInstalledState) -> String {
        switch installed.state {
        case "installed": "버전 " + version(installed.version, installed.build)
        case "unobserved": "부팅한 뒤 확인"
        default: state(installed.state)
        }
    }

    /// The version to install and, once an installed one is known, the one it replaces. `spoken` says the arrow in words.
    public static func appFileVersion(_ metadata: AppFileMetadata, plan: AppFilePlan?) -> (value: String, spoken: String?) {
        let new = version(metadata.version, metadata.build)
        guard let installed = plan?.installed, installed.state == "installed" else { return (new, nil) }
        let old = version(installed.version, installed.build)
        return ("기기 \(old) → 파일 \(new)", "버전, 지금 기기 \(old). 설치할 파일 \(new).")
    }

    private static func version(_ version: String?, _ build: String?) -> String { "\(version ?? "확인 불가") (\(build ?? "확인 불가"))" }

    /// What the approve button approves, a line each. A name alone does not tell two devices apart, and nothing is cut.
    public static func appFileApproval(_ plan: AppFilePlan) -> (target: String, device: String, plan: String) {
        ("승인 대상 \(plan.device.name) · OS \(plan.device.os)", plan.device.id, "plan-id \(plan.id)")
    }

    public static let unknownProducer = "제작자와 안전성은 확인하지 않았습니다. 믿는 파일만 설치하세요."

    /// One warning of an app file plan in Korean. A warning this list does not know is shown as Core wrote it, never dropped.
    public static func appFileWarning(_ warning: String) -> String { knownWarning(warning)?.korean ?? warning }

    /// What a warning is about, so a risk does not look like everything else. The words always stand beside its icon.
    public enum AppFileWarningKind: Sendable { case risk, boot, replace, unchecked, other }

    public static func appFileWarningKind(_ warning: String) -> AppFileWarningKind { knownWarning(warning)?.kind ?? .other }

    /// The plan's warnings as the window orders them: `decision` is what the approval does and risks, the risk first;
    /// `unchecked` is what nobody looked at. Without a plan only the file's producer is known to be unchecked.
    public static func appFileWarnings(_ plan: AppFilePlan?) -> (decision: [String], unchecked: [String]) {
        guard let plan else { return ([], [unknownProducer]) }
        let known = plan.warnings.filter { appFileWarningKind($0) != .unchecked }
        return (known.filter { appFileWarningKind($0) == .risk } + known.filter { appFileWarningKind($0) != .risk },
                plan.warnings.filter { appFileWarningKind($0) == .unchecked })
    }

    /// The announcement of a finished task: the headline, what an approval would do and risk, why it stopped and what to do.
    public static func appFileSpoken(_ operation: AppFileOperation, device: String?) -> String {
        let headline = AppFileHeadline(operation: operation, device: device, current: true)
        let plan = AppFileProgress(operation, current: true).plan
        return spoken(headline.title, [headline.detail] + appFileWarnings(plan).decision.map(appFileWarning)
            + [appFileReason(operation), operation.error == nil ? nil : operation.nextAction.map(appFileSentences)])
    }

    private static func knownWarning(_ warning: String) -> (kind: AppFileWarningKind, korean: String)? {
        let known: [(prefix: String, kind: AppFileWarningKind, korean: String)] = [
            (unknownProducer, .unchecked, unknownProducer),
            ("File identity does not prove", .unchecked, unknownProducer),
            ("Installation, launch request", .unchecked, "앱의 첫 화면은 확인하지 않습니다."),
            ("BOOT:", .boot, "이 기기만 부팅하고 켜 둡니다. 같은 앱이 있으면 다시 승인받고, 설치 상태를 확인하지 못하면 설치하지 않고 멈춥니다."),
            ("Replace the same app ID", .replace, "같은 앱을 데이터 보존 방식으로 교체합니다. 삭제·초기화하지 않습니다."),
            ("OLDER BUILD:", .risk, "이전 빌드: 설치가 거부될 수 있습니다. 데이터 보존과 되돌리기를 보장하지 않습니다."),
            ("UNKNOWN BUILD ORDER:", .risk, "이전 빌드일 수 있음: 설치 성공과 데이터 보존을 보장하지 않습니다."),
        ]
        return known.first { warning.hasPrefix($0.prefix) }.map { ($0.kind, $0.korean) }
    }
}
