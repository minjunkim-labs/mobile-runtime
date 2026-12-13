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
        /// Why the button is disabled, in words; nil when it is enabled.
        public let refusal: String?
    }

    public static func devicePowerButton(_ device: DeviceListEntry) -> DevicePowerButton {
        let judgement = DevicePowerJudgement(device)
        let shown: DevicePowerAction = device.state == .running ? .stop : .start
        let title = shown == .start ? "실행" : "종료"
        let symbol = shown == .start ? "play.fill" : "stop.fill"
        switch judgement {
        case .allowed(let action):
            return DevicePowerButton(action: action, title: title, symbol: symbol, enabled: true, refusal: nil)
        case .transitioning:
            return DevicePowerButton(action: nil, title: title, symbol: symbol, enabled: false,
                refusal: "켜지거나 꺼지는 중이라 지금은 실행·종료할 수 없습니다. 끝난 뒤 새로고침하세요.")
        case .held(let usage):
            let reason = usage.detail.map { " 이유: \($0)" } ?? ""
            let refusal = usage.status == .unknown
                ? "사용 여부를 확인하지 못해 건드리지 않습니다.\(reason)"
                : "\(deviceUsage(usage)). 다른 작업이 쓰는 기기라 \(title)할 수 없고 Runstir는 건드리지 않습니다.\(reason)"
            return DevicePowerButton(action: nil, title: title, symbol: symbol, enabled: false, refusal: refusal)
        }
    }

    /// The progress line, also what the quit sheet lists while it runs.
    public static func devicePowerProgress(_ action: DevicePowerAction, name: String) -> String {
        action == .start ? "\(name) 실행하는 중" : "\(name) 종료하는 중"
    }

    /// The result in words with its icon. Only an observed new state reads as done.
    public static func devicePowerResult(_ result: DevicePowerResult, name: String) -> (text: String, symbol: String) {
        let verb = result.action == .start ? "실행" : "종료"
        let detail = result.detail.isEmpty ? "" : " \(result.detail)"
        switch result.outcome {
        case .succeeded:
            return ("\(name)을(를) \(verb)했습니다.", "checkmark.circle")
        case .refused:
            let owner = result.owner.map { owner in
                let project = URL(fileURLWithPath: owner.project).lastPathComponent
                return " \(project.isEmpty ? owner.project : project)의 \(owner.command) 작업이 사용 중입니다."
            } ?? ""
            return ("\(name)을(를) \(verb)하지 않았습니다.\(owner) 이유:\(detail)", "hand.raised")
        case .failed:
            return ("\(name) \(verb)에 실패했습니다.\(detail)", "xmark.octagon")
        case .unknown:
            return ("\(name) \(verb) 결과를 확인하지 못했습니다.\(detail) 새로고침해 상태를 확인하세요.", "questionmark.circle")
        case .cancelled:
            return ("\(name) \(verb)을(를) 취소했습니다.\(detail)", "minus.circle")
        }
    }
}
