import Core

/// An app that runs, in one line: where it is and which server it reads from (#558). Everything that started it — the settings,
/// the plan, the check and the logs' paths — is folded below.
public struct RunSummary: Equatable, Sendable {
    /// `iPhone 17 · Metro 8081`. nil when neither is known.
    public let line: String?
    public let logs: [FailureSummary.Log]

    /// nil unless the run succeeded. `device` is the picker's name for the device it ran on.
    public init?(_ workflow: WorkflowResult?, device: String?) {
        guard let workflow, workflow.operation.kind == .up, workflow.operation.state == "succeeded" else { return nil }
        let context = workflow.up?.context
        let parts = [device, context?.metro.map { "Metro \($0.port)" }].compactMap { $0 }
        line = parts.isEmpty ? nil : parts.joined(separator: " · ")
        logs = [context?.buildLog.map { FailureSummary.Log(label: "빌드 로그", path: $0) },
                context?.metro?.logPath.map { FailureSummary.Log(label: "Metro 로그", path: $0) }].compactMap { $0 }
    }
}

extension ProjectHeadline {
    /// The run is all that matters: it goes on, or its app is up and nothing started after it. What was used to start it then
    /// makes room. Not while something there waits for the person.
    public static func foldsSettings(activity: Activity?, latestRun: WorkflowResult?, readiness: ProjectReadiness?, targets: WorkflowOperation?) -> Bool {
        guard targets?.nextAction == nil else { return false }
        if let activity { return activity == .workflow(.up) }
        if case .needsSelection? = readiness { return false }
        return RunSummary(latestRun, device: nil) != nil
    }
}
