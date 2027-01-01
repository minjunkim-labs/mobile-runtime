import Core
import Foundation
import Observation

/// A window owns one task. Cancellation finishes only after its existing cleanup returns.
@MainActor @Observable
public final class GUIOperationSession {
    public private(set) var task: Task<Void, Never>?
    public private(set) var cancelling = false
    public private(set) var acceptsNewOperations = true
    /// The last operation was asked to cancel, also when it finished its work before it noticed. Nothing follows it by itself.
    public private(set) var wasCancelled = false
    /// The latest progress line. While cancelling it names the step whose tool has not returned.
    public var progress = ""
    /// When the operation that runs now started. nil while none runs.
    public private(set) var startedAt: Date?
    /// The last lines that the operation that runs now recorded, oldest first.
    private var recorded: [String] = []
    /// What it recorded right before the line in `progress`.
    public var recent: [String] { Array((recorded.last == progress ? recorded.dropLast() : recorded[...]).suffix(2)) }
    /// Cancellation names the step still returning instead of claiming a stop it cannot force.
    public var statusText: String {
        guard cancelling else { return progress }
        return "취소하는 중 · 실행 중인 도구가 끝나길 기다립니다" + (progress.isEmpty ? "" : ": \(progress)")
    }
    /// The status to show under `title`. nil when the title already says it.
    public func status(under title: String) -> String? { statusText == title ? nil : statusText }
    /// Called each time an operation ended and the next one may start. It does not wait for the window, which may be hidden.
    @ObservationIgnored public var onIdle: (@MainActor () -> Void)?
    @ObservationIgnored private var generation: UUID?
    @ObservationIgnored private var completions: [@MainActor () -> Void] = []

    public init() {}

    @discardableResult
    public func start(_ operation: @escaping @MainActor @Sendable () async -> Void) -> Bool {
        guard task == nil, acceptsNewOperations else { return false }
        let id = UUID()
        generation = id
        wasCancelled = false
        startedAt = Date()
        recorded = []
        task = Task {
            await operation()
            guard generation == id else { return }
            task = nil
            startedAt = nil
            generation = nil
            cancelling = false
            let callbacks = completions
            completions = []
            callbacks.forEach { $0() }
            onIdle?()
        }
        return true
    }

    public func cancel(after completion: (@MainActor () -> Void)? = nil) {
        guard let task else { completion?(); return }
        if let completion { completions.append(completion) }
        cancelling = true
        wasCancelled = true
        task.cancel()
    }

    public func stopAcceptingNewOperations() { acceptsNewOperations = false }

    public func record(_ event: WorkflowEvent) {
        progress = GUIText.progress(event)
        recorded = Array((recorded + [progress]).suffix(3))
    }

    public func cancelAndWait() async {
        await withCheckedContinuation { continuation in
            cancel { continuation.resume() }
        }
    }
}
