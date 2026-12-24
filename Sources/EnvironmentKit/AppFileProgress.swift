import Core

/// How each step until an app file runs ended, read from the operation the CLI reports too. nil means the step has not
/// ended. Installing and starting are separate facts: 설치 needs the app observed as installed, 실행 needs its process
/// observed as running.
public struct AppFileProgress: Sendable {
    public let file: CheckStatus?
    /// Passes once a plan exists: only then was the chosen device checked against the file.
    public let device: CheckStatus?
    public let install: CheckStatus?
    public let run: CheckStatus?
    /// The plan that waits for approval. The plan of a finished, failed or cancelled run does not: approving again starts
    /// from a new check.
    public let plan: AppFilePlan?

    /// `current`: `operation` was made for the device that is selected now. Otherwise only its file facts still hold.
    public init(_ operation: AppFileOperation?, current: Bool) {
        let failed = operation?.state == "failed"
        guard let operation, operation.artifact != nil else {
            (file, device, install, run, plan) = (failed ? .error : nil, nil, nil, nil, nil)
            return
        }
        file = .pass
        guard current else { (device, install, run, plan) = (nil, nil, nil, nil); return }
        plan = ["planned", "needs-approval"].contains(operation.state) ? operation.plan : nil
        guard operation.plan != nil else { (device, install, run) = (failed ? .error : nil, nil, nil); return }
        device = .pass
        guard operation.installation == "installed" else {
            // A cancelled request may still have installed the app.
            install = failed ? .error : operation.installation == "unconfirmed" ? .unknown : nil
            run = nil
            return
        }
        install = .pass
        // An accepted launch whose process could not be looked at is not a failed launch.
        run = if failed { operation.launch == "accepted" ? .unknown : .error }
            else if operation.running.hasPrefix("running:") { .pass }
            else if operation.running == "stopped" { .warning }
            else { operation.launch == "not-requested" ? nil : .unknown }
    }

    /// The device that stays chosen after `operation`. A device that is gone is never replaced by another one: the person
    /// chooses again. A cancelled or failed check without any device may never have read the list, so it changes nothing.
    public static func selection(_ device: String, after operation: AppFileOperation) -> String {
        let unread = operation.devices.isEmpty && ["failed", "cancelled"].contains(operation.state)
        return unread || operation.devices.contains { $0.id == device } ? device : ""
    }
}
