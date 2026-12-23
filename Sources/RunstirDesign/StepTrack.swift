/// One step on the way to a running app. Both flows end with `run`.
public enum TrackStep: Sendable {
    case checkEnvironment, installTools, manualWork
    case checkFile, chooseDevice, install
    case run

    public var title: String {
        switch self {
        case .checkEnvironment: "환경 확인"
        case .installTools: "도구 설치"
        case .manualWork: "직접 할 일"
        case .checkFile: "파일 확인"
        case .chooseDevice: "기기 선택"
        case .install: "설치"
        case .run: "실행"
        }
    }
}

/// How a step ended. A step without a result has not ended yet.
public enum StepResult: CaseIterable, Sendable {
    case succeeded, warning, unknown, failed

    var title: String {
        switch self {
        case .succeeded: "완료"
        case .warning: "주의"
        case .unknown: "확인 불가"
        case .failed: "실패"
        }
    }
}

/// The steps until the app runs, drawn above a project or an app file. It names the current step, never an overall
/// percentage. Callers pass results, not states: only `succeeded` moves the track on, so a warning or an unknown
/// result stays the current step, with its own mark, and cannot be shown as done. Neither blocks a run, so once the run
/// has a result the track shows it and leaves that step `behind`, still with its own mark.
public struct StepTrack: Equatable, Sendable {
    public enum Flow: CaseIterable, Sendable {
        case project, appFile

        public var steps: [TrackStep] {
            switch self {
            case .project: [.checkEnvironment, .installTools, .manualWork, .run]
            case .appFile: [.checkFile, .chooseDevice, .install, .run]
            }
        }
    }

    public enum State: Sendable {
        case done, behind, current, upcoming

        var title: String {
            switch self {
            case .done: "완료"
            case .behind: "지나온 단계"
            case .current: "지금 단계"
            case .upcoming: "남은 단계"
            }
        }
    }

    /// What the step's circle holds, so its state never rests on color alone.
    public enum Mark: Equatable, Sendable { case check, number(Int), play, warning, unknown, failed }

    public struct Item: Equatable, Sendable {
        public let step: TrackStep, number: Int, state: State
        /// Why the current step, or one left behind, has not succeeded; nil while it has no result, and on every other step.
        public let result: StepResult?

        public var mark: Mark {
            switch result {
            case .warning: .warning
            case .unknown: .unknown
            case .failed: .failed
            case .succeeded, nil: state == .done ? .check : step == .run ? .play : .number(number)
            }
        }
        /// What VoiceOver reads for the step.
        public var spoken: String { "\(number)단계, \(step.title), \(state.title)" + (result.map { ", \($0.title)" } ?? "") }
    }

    public let items: [Item]

    /// The first step that has not succeeded is current, whatever later steps report, unless it ended with a warning or an
    /// unknown and the run has a result. Steps of the other flow are ignored.
    public init(_ flow: Flow, results: [TrackStep: StepResult] = [:]) {
        let steps = flow.steps
        let current = steps.firstIndex { results[$0] != .succeeded } ?? steps.count
        if current < steps.count - 1, [.warning, .unknown].contains(results[steps[current]]), let run = results[.run] {
            items = steps.enumerated().map { index, step in
                let result = results[step]
                // A step between them that nothing proved stays open.
                let state: State = result == .succeeded ? .done : index == current ? .behind : step == .run ? .current : .upcoming
                return Item(step: step, number: index + 1, state: state,
                            result: index == current ? result : step == .run && run != .succeeded ? run : nil)
            }
            return
        }
        items = steps.enumerated().map { index, step in
            Item(step: step, number: index + 1, state: index < current ? .done : index == current ? .current : .upcoming,
                 result: index == current ? results[step] : nil)
        }
    }
}
