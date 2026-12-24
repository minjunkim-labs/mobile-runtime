import Core

/// The app file window's largest line: the task that runs now, else what the latest result says about the selection.
public struct AppFileHeadline: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case checking, planning, installing

        public var title: String {
            switch self {
            case .checking: "파일과 기기를 확인하는 중입니다."
            case .planning: "변경 계획을 확인하는 중입니다."
            case .installing: "앱을 설치하고 실행하는 중입니다."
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
            let details = [ended.detail, risked ? "기존 앱 데이터가 남아 있는지는 확인하지 않았습니다." : nil].compactMap { $0 }
            self.init(ended.title, details.isEmpty ? nil : details.joined(separator: " "), ended.tone)
        } else if operation?.artifact == nil {
            self.init("파일 확인 결과가 아직 없습니다.", nil, .pending)
        } else if let plan = progress.plan, let operation {
            self = Self.approval(plan, operation)
        } else if let name {
            self.init("\(name): 변경 계획을 확인하세요.", "계획을 확인하는 동안에는 설치하지 않습니다.", .pending)
        } else if operation?.devices.isEmpty == false {
            self.init("설치할 기기를 선택하세요.", "파일을 확인했습니다. 계획을 승인하기 전에는 설치하지 않습니다.", .pending)
        } else {
            self.init("설치할 기기를 찾지 못했습니다.", "기기를 준비한 뒤 다시 확인하세요.", .warning)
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
                return Self("취소했습니다. 앱은 설치했습니다.",
                            progress.run == nil ? "실행은 요청하지 않았습니다." : "앱이 실행 중인지는 확인하지 못했습니다.", .cancelled)
            }
            return progress.install == .unknown
                ? Self("취소했습니다. 설치 결과는 확인하지 못했습니다.", "다시 확인하면 지금 상태로 새 계획을 만듭니다.", .cancelled)
                : Self("취소했습니다. 이 작업에서는 앱을 설치하지 않았습니다.", nil, .cancelled)
        case "failed":
            let title = if progress.file == .error { "파일을 확인하지 못했습니다." }
                else if progress.device == .error { name.map { "\($0): 지금은 설치할 수 없습니다." }
                    ?? (operation.devices.isEmpty ? "기기를 확인하지 못했습니다." : "선택한 기기를 찾지 못했습니다. 다시 선택하세요.") }
                else if installed { operation.launch == "accepted" ? "앱은 설치했지만 실행 중인지 확인하지 못했습니다." : "앱은 설치했지만 실행하지 못했습니다." }
                else if operation.installation == "unconfirmed" { "앱을 설치하지 못했거나 설치 결과를 확인하지 못했습니다." }
                else { "앱 설치를 시작하지 못했습니다." }
            return Self(title, nil, .failed)
        case "succeeded" where progress.run == .pass:
            return Self("\(name ?? "기기"): 앱이 실행 중입니다.", "앱 화면은 기기에서 직접 확인하세요.", .success)
        case "partially-completed":
            return progress.run == .warning
                ? Self("앱은 설치했지만 실행 중이 아닙니다.", "실행은 요청했습니다. 기기에서 앱을 확인하세요.", .warning)
                : Self("앱은 설치했지만 실행 중인지 확인하지 못했습니다.", "실행은 요청했습니다. 기기에서 앱을 확인하세요.", .unknown)
        default: return nil
        }
    }

    private static func approval(_ plan: AppFilePlan, _ operation: AppFileOperation) -> Self {
        let name = plan.device.name
        if operation.state == "needs-approval" {
            return Self("변경 계획을 다시 승인하세요.", operation.deviceBoot != nil
                ? "\(name) 기기를 부팅했습니다. 같은 앱이 이미 있어 아직 설치하지 않았습니다."
                : "승인한 뒤 파일이나 기기, 설치된 앱이 달라져 설치하지 않았습니다.", .warning)
        }
        if plan.downgrade { return Self("\(name): 설치된 앱보다 이전 빌드입니다.", "아래 위험을 확인해야 승인할 수 있습니다.", .warning) }
        if plan.buildOrderUnknown { return Self("\(name): 설치된 앱과 빌드 순서를 비교할 수 없습니다.", "아래 위험을 확인해야 승인할 수 있습니다.", .warning) }
        if plan.replacement { return Self("\(name): 설치된 앱을 교체할 수 있습니다.", "승인하면 앱 데이터를 보존하는 방식으로 설치하고 실행을 요청합니다.", .pending) }
        return Self("\(name): 설치할 수 있습니다.", plan.device.boot == "required"
            ? "기기가 꺼져 있어 승인하면 먼저 부팅합니다. 실행한 뒤에도 켜 둡니다." : "승인하면 설치하고 실행을 요청합니다.", .pending)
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
        if metadata.platform == .android { return "확인됨 · 설치된 앱과 맞는지는 설치할 때 확인" }
        guard let provisioning = metadata.provisioning else { return "시뮬레이터용 · 설치할 때 확인" }
        return (provisioning.signatureMatchesProfile ? "확인됨" : "프로파일과 맞지 않거나 확인하지 못함") + " · 최종 판단은 설치할 때"
    }

    /// The app that is on the plan's device now, before anything is installed.
    public static func existingApp(_ installed: AppFileInstalledState) -> String {
        switch installed.state {
        case "installed": "버전 \(installed.version ?? "확인 불가") (\(installed.build ?? "확인 불가"))"
        case "unobserved": "기기를 부팅한 뒤 확인"
        default: state(installed.state)
        }
    }

    /// What the approve button approves. A name alone does not tell two devices apart.
    public static func appFileApproval(_ plan: AppFilePlan) -> String {
        "승인 대상: \(plan.device.name) · OS \(plan.device.os) · \(plan.device.id) · plan-id \(plan.id.prefix(12)). 설치 직전에 계획이 달라지면 다시 승인받습니다."
    }

    public static let unknownProducer = "제작자와 안전성은 확인하지 않았습니다. 받은 곳을 믿을 때만 설치하세요."

    /// One warning of an app file plan in Korean. A warning this list does not know is shown as Core wrote it, never dropped.
    public static func appFileWarning(_ warning: String) -> String {
        let known = [
            "File identity does not prove": unknownProducer,
            "Installation, launch request": "설치, 실행 요청, 실행 상태를 따로 확인합니다. 앱의 첫 화면은 확인하지 않습니다.",
            "BOOT:": "승인하면 이 기기만 부팅하고 계속 켜 둡니다. 부팅한 뒤 같은 앱이 있으면 다시 승인받고, 설치 상태를 확인하지 못하면 설치하지 않고 멈춥니다.",
            "Replace the same app ID": "앱 ID가 같은 앱을 데이터를 보존하는 방식으로 교체합니다. 삭제하거나 초기화하지 않습니다.",
            "OLDER BUILD:": "설치된 앱보다 이전 빌드입니다. 설치가 거부될 수 있습니다. 데이터 보존과 되돌리기는 보장하지 않습니다.",
            "UNKNOWN BUILD ORDER:": "설치된 앱과 빌드 순서를 비교할 수 없습니다. 이전 빌드일 수 있습니다. 설치 성공과 데이터 보존은 보장하지 않습니다.",
        ]
        return known.first { warning.hasPrefix($0.key) }?.value ?? warning
    }
}
