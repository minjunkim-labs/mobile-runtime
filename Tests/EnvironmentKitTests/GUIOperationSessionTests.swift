import Core
import EnvironmentKit
import Foundation
import Testing

@Suite("GUI operation cancellation completion boundary")
@MainActor
struct GUIOperationSessionTests {
    @Test("cancel does not close a task until its cleanup returns")
    func waitsForCleanup() async {
        let session = GUIOperationSession()
        let gate = SessionGate()
        var closeRequested = false
        #expect(session.start { await gate.wait() })
        await gate.entered()
        session.cancel { closeRequested = true }
        #expect(session.cancelling)
        #expect(session.task != nil)
        #expect(!closeRequested)
        #expect(!session.start {})
        await gate.release()
        await session.cancelAndWait()
        #expect(closeRequested)
        #expect(session.task == nil)
        #expect(!session.cancelling)
    }

    @Test("canceling one window preserves an independent active window")
    func independentWindows() async {
        let first = GUIOperationSession()
        let second = GUIOperationSession()
        let firstGate = SessionGate()
        let secondGate = SessionGate()
        first.start { await firstGate.wait() }
        second.start { await secondGate.wait() }
        await firstGate.entered()
        await secondGate.entered()
        first.cancel()
        await firstGate.release()
        await first.cancelAndWait()
        #expect(first.task == nil)
        #expect(second.task != nil)
        #expect(!second.cancelling)
        await secondGate.release()
        await second.cancelAndWait()
    }

    @Test("a cancelled operation is remembered until the next one starts, also when it finished its work")
    func remembersCancellation() async {
        let session = GUIOperationSession(), gate = SessionGate()
        session.start { await gate.wait() }
        await gate.entered()
        session.cancel()
        await gate.release()
        await session.cancelAndWait()
        #expect(session.task == nil && !session.cancelling && session.wasCancelled)
        session.start {}
        #expect(!session.wasCancelled)
    }

    @Test("what follows an operation starts from the session itself, after that operation has ended")
    func idle() async {
        let session = GUIOperationSession(), gate = SessionGate()
        var steps: [String] = []
        session.onIdle = {
            guard steps.count == 1 else { return }
            let started = session.start { steps.append("second"); await gate.wait() }
            #expect(started)
        }
        session.start { steps.append("first") }
        await gate.entered()
        #expect(steps == ["first", "second"] && session.task != nil)
        await gate.release()
        await session.cancelAndWait()
        #expect(session.task == nil)
        session.onIdle = nil
    }

    @Test("a running operation has its own start and its own last lines, and the line in progress is not among them")
    func runningLines() async {
        func event(_ stage: String) -> WorkflowEvent { WorkflowEvent(operationId: "op", sequence: 1, kind: "stage", stageId: stage, state: "running") }
        let session = GUIOperationSession(), gate = SessionGate()
        #expect(session.startedAt == nil && session.recent.isEmpty)
        session.start { await gate.wait() }
        await gate.entered()
        #expect(session.startedAt != nil && session.recent.isEmpty)
        let lines = ["one", "two", "three", "four"].map { GUIText.progress(event($0)) }
        session.record(event("one"))
        #expect(session.progress == lines[0] && session.recent.isEmpty)
        for stage in ["two", "three", "four"] { session.record(event(stage)) }
        #expect(session.progress == lines[3] && session.recent == [lines[1], lines[2]])
        // A line that the window writes itself follows what was recorded.
        session.progress = "window"
        #expect(session.recent == [lines[2], lines[3]])
        await gate.release()
        await session.cancelAndWait()
        #expect(session.startedAt == nil)
        // The next one does not show what the last one did.
        session.start {}
        #expect(session.startedAt != nil && session.recent.isEmpty)
        await session.cancelAndWait()
    }

    @Test("the status under a title is left out only while it says the same as the title")
    func statusUnderTitle() async {
        let session = GUIOperationSession(), gate = SessionGate()
        let title = ProjectHeadline(activity: .checking, readiness: nil).title
        session.progress = title
        session.start { await gate.wait() }
        await gate.entered()
        #expect(session.status(under: title) == nil)
        #expect(session.status(under: "other") == title)
        session.progress = "\(title) — Xcode"
        #expect(session.status(under: title) == session.progress)
        // While cancelling it says more than the title, also when the step has the same name.
        session.progress = title
        session.cancel()
        let cancelling = session.status(under: title)
        #expect(cancelling == session.statusText && cancelling?.contains(title) == true)
        await gate.release()
        await session.cancelAndWait()
    }

    @Test("termination prevents new work and waits for every cancellation")
    func terminationBarrier() async {
        let first = GUIOperationSession()
        let second = GUIOperationSession()
        let gate = SessionGate()
        first.start { await gate.wait() }
        await gate.entered()
        [first, second].forEach { $0.stopAcceptingNewOperations() }
        #expect(!second.start {})
        var replied = false
        let shutdown = Task { @MainActor in
            await first.cancelAndWait()
            await second.cancelAndWait()
            replied = true
        }
        // The gate has not completed. Cancellation cannot fabricate cleanup completion.
        #expect(!replied)
        await gate.release()
        await shutdown.value
        #expect(replied)
        #expect(first.task == nil)
        #expect(second.task == nil)
    }
}

private actor SessionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var didEnter = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            didEnter = true
            entryWaiters.forEach { $0.resume() }
            entryWaiters = []
        }
    }

    func entered() async {
        if didEnter { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
