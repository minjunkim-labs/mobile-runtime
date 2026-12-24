import Core
import Foundation

// MARK: 기기 홈: 실행과 종료

extension GUIText {
    /// The one button a row shows. A held or changing device keeps its button, disabled, with the reason beside it.
    public struct DevicePowerButton: Equatable, Sendable {
        public let action: DevicePowerAction?
        public let title: String
        public let symbol: String
        public let enabled: Bool
        /// Why the button is disabled, as one line on screen that starts with who uses the device; nil when it is enabled.
        public let note: String?
        /// The same in full sentences, spoken with the button.
        public let refusal: String?
    }

    public static func devicePowerButton(_ device: DeviceListEntry) -> DevicePowerButton {
        let judgement = DevicePowerJudgement(device)
        let shown: DevicePowerAction = device.state == .running ? .stop : .start
        let title = shown == .start ? "실행" : "종료"
        let symbol = shown == .start ? "play.fill" : "stop.fill"
        switch judgement {
        case .allowed(let action):
            return DevicePowerButton(action: action, title: title, symbol: symbol, enabled: true, note: nil, refusal: nil)
        case .transitioning:
            let changing = "전환 중입니다. 끝난 뒤 새로고침하세요."
            return DevicePowerButton(action: nil, title: title, symbol: symbol, enabled: false, note: changing, refusal: changing)
        case .held(let usage):
            let reason = deviceUsageReason(usage).map { " 이유: \($0)." } ?? ""
            let refusal = usage.status == .unknown
                ? "사용 여부를 확인하지 못해 건드리지 않습니다.\(reason)"
                : "\(deviceUsage(usage)). 다른 작업이 쓰는 기기라 \(title)할 수 없고 Runstir는 건드리지 않습니다.\(reason)"
            return DevicePowerButton(action: nil, title: title, symbol: symbol, enabled: false,
                note: deviceUsage(usage) + (deviceUsageReason(usage).map { " · \($0)" } ?? ""), refusal: refusal)
        }
    }

    /// Why the device is held, as `DeviceUsage` words it. Another text stays as it is.
    static func deviceUsageReason(_ usage: DeviceUsage) -> String? {
        guard let detail = usage.detail else { return nil }
        if let app = usage.appID, detail == "\(app) was left on it by a finished run and is not observed again here" {
            return "끝난 실행이 남긴 앱입니다. 지금 상태는 다시 확인하지 않았습니다"
        }
        let operation = (usage.command ?? "") + " operation "
        for (before, after, korean) in [(operation, " is running", "진행 중"), ("the result of " + operation, " is unconfirmed", "결과 확인 불가")]
        where detail.hasPrefix(before) && detail.hasSuffix(after) {
            return "작업 \(detail.dropFirst(before.count).dropLast(after.count)) \(korean)"
        }
        for (before, korean) in [("a running process holds it and its owner record is missing or unreadable", "실행 중인 작업이 쓰고 있지만 그 기록을 읽을 수 없습니다"),
                                 ("the device lock cannot be probed: ", "기기 잠금을 확인할 수 없습니다: "), ("the device lock cannot be opened: ", "기기 잠금을 열 수 없습니다: "),
                                 ("the lease directory is redirected", "사용 기록 폴더가 다른 곳을 가리킵니다"),
                                 ("the device claim is redirected or oversized: ", "기기 사용 기록이 다른 곳을 가리키거나 너무 큽니다: "),
                                 ("the device claim cannot be read: ", "기기 사용 기록을 읽을 수 없습니다: ")]
        where detail.hasPrefix(before) {
            return korean + detail.dropFirst(before.count)
        }
        return detail
    }

    /// The progress line, also what the quit sheet lists while it runs.
    public static func devicePowerProgress(_ action: DevicePowerAction, name: String) -> String {
        action == .start ? "\(name) 실행하는 중" : "\(name) 종료하는 중"
    }

    /// The result in words with its icon. Only an observed new state reads as done.
    public static func devicePowerResult(_ result: DevicePowerResult, name: String) -> (text: String, symbol: String) {
        let verb = result.action == .start ? "실행" : "종료"
        let detail = result.detail.isEmpty ? "" : " " + projectText(result.detail)
        switch result.outcome {
        case .succeeded:
            return ("\(name): \(verb) 완료", "checkmark.circle")
        case .refused:
            let owner = result.owner.map { owner in
                let project = URL(fileURLWithPath: owner.project).lastPathComponent
                return " \(project.isEmpty ? owner.project : project)의 \(owner.command) 작업이 사용 중입니다."
            } ?? ""
            return ("\(name): \(verb)하지 않음.\(owner)\(detail)", "hand.raised")
        case .failed:
            return ("\(name): \(verb) 실패.\(detail)", "xmark.octagon")
        case .unknown:
            return ("\(name): \(verb) 결과 확인 불가.\(detail) 새로고침하세요.", "questionmark.circle")
        case .cancelled:
            return ("\(name): \(verb) 취소됨.\(detail)", "minus.circle")
        }
    }
}
