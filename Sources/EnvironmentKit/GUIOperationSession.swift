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
        task = Task {
            await operation()
            guard generation == id else { return }
            task = nil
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

    public func record(_ event: WorkflowEvent) { progress = GUIText.progress(event) }

    public func cancelAndWait() async {
        await withCheckedContinuation { continuation in
            cancel { continuation.resume() }
        }
    }
}
