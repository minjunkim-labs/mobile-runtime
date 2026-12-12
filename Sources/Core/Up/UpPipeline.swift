import Foundation

/// Why `up` stopped. The two cases are the two exit codes: a project problem the
/// user can act on, and a tool problem they cannot.
public enum UpFailure: Sendable {
    case domain(DomainError)
    case cancelled
    /// Already spelled with the stage that hit it — nothing else names where it broke.
    case tool(String)

    public var message: String {
        switch self {
        case .domain(let error): error.message
        case .tool(let description): description
        case .cancelled: "operation cancelled"
        }
    }

    public var remediation: Remediation? {
        switch self {
        case .domain(let error): error.remediation
        case .tool: nil
        case .cancelled: Remediation(summary: "Inspect completed stages and run down for any remaining runtime resources.")
        }
    }
}

/// What a run of `up` produced: every Stage that finished, whatever the Stages left
/// in the context, and the failure that stopped it.
public struct UpReport: Sendable {
    public let stages: [StageResult]
    public let context: UpContext
    public let failure: UpFailure?

    public init(stages: [StageResult], context: UpContext = UpContext(), failure: UpFailure? = nil) {
        self.stages = stages
        self.context = context
        self.failure = failure
    }

    /// The envelope's verdict, in the same vocabulary doctor uses: a machine that
    /// makes doctor say `warning` must not make up say `pass`. Only `error` is the
    /// pipeline's own word — the rest is whatever the Stages observed.
    public var status: CheckStatus {
        failure == nil ? (context.validation?.status ?? .pass) : .error
    }

    /// The Stage that stopped the run. nil when nothing ran (a block before the first Stage) or nothing failed.
    public var failedStageID: String? { stages.last { $0.status == .failed }?.id }

    /// What a failed run leaves behind that a user can clean up in one line. Android
    /// names a valid residual ownership record; legacy iOS names only spawned Metro.
    public var teardownHint: String? {
        if failure != nil, context.androidRequiresTeardown {
            return "Android rollback left owned resources to retry — "
                + "`mobile down --platform android` retries them."
        }
        guard failure != nil, context.metro?.state == .spawned else { return nil }
        if context.metro?.listenerPid == nil {
            return "Metro startup did not confirm a listener on \(context.metro?.port ?? MetroVerdict.port) — "
                + "inspect its log; `mobile down` checks this project's current endpoint."
        }
        return "The Metro this run started is still on \(context.metro?.port ?? MetroVerdict.port) — "
            + "`mobile down` stops it."
    }

    /// The same split doctor makes: 1 is the project's problem, 2 is ours. 64 (usage)
    /// is the CLI parser's.
    public var exitCode: Int32 {
        let pipeline: Int32 = switch failure {
        case .none: 0
        case .domain: 1
        case .tool: 2
        case .cancelled: 130
        }
        return max(pipeline, context.androidRollbackExitCode ?? 0)
    }
}

/// Runs Stages in order and stops at the first failure. Serial and fail-fast, the
/// opposite of `DoctorEngine` on both counts — a Stage builds on the one before it,
/// so running past a failure would only produce damage that needs explaining.
public struct UpPipeline: Sendable {
    private let stages: [any Stage]

    public init(stages: [any Stage]) {
        self.stages = stages
    }

    /// - Parameter onStageFinished: called as each Stage lands, so progress is
    ///   printed while the pipeline runs rather than collected for the end.
    public func run(
        onStageFinished: (@Sendable (StageResult) -> Void)? = nil,
        onStageStarted: (@Sendable (String) -> Void)? = nil
    ) async -> UpReport {
        var context = UpContext()
        var results: [StageResult] = []

        for stage in stages {
            let start = ContinuousClock.now

            func finish(_ status: StageStatus, _ detail: String?) -> StageResult {
                let result = StageResult(
                    id: stage.id, status: status, duration: start.duration(to: .now), detail: detail
                )
                results.append(result)
                onStageFinished?(result)
                return result
            }

            do {
                try Task.checkCancellation()
                onStageStarted?(stage.id)
                let outcome = try await stage.run(&context)
                _ = finish(outcome.status, outcome.detail)
            } catch is CancellationError {
                _ = finish(.failed, "cancelled")
                return UpReport(stages: results, context: context, failure: .cancelled)
            } catch let error as DomainError {
                _ = finish(.failed, error.summary)
                return UpReport(stages: results, context: context, failure: .domain(error))
            } catch {
                _ = finish(.failed, "could not run")
                return UpReport(
                    stages: results, context: context, failure: .tool("\(stage.id): \(error)")
                )
            }
        }

        return UpReport(stages: results, context: context)
    }
}
