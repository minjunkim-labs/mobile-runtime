import Foundation

/// A process told apart from a later one that reuses its pid: the start time is part of
/// who it is, so a signal meant for this process never reaches a stranger.
struct ProcessIdentity: Hashable, Sendable, CustomStringConvertible {
    let pid: Int32
    /// Microseconds since the epoch.
    let started: UInt64

    var description: String { "\(pid)@\(started)" }
}

/// A live process and the pid of its parent.
struct ProcessEntry: Sendable {
    let identity: ProcessIdentity
    let parent: Int32
}

/// The questions asked of the process table and the one action taken on it. A seam so a
/// pid reuse, which no test can force on a real host, is still exercised.
struct ProcessTable: Sendable {
    /// The live process with this pid; nil when it is gone or already a zombie.
    var entry: @Sendable (Int32) -> ProcessEntry?
    /// Pids whose parent is `pid` right now.
    var children: @Sendable (Int32) -> [Int32]
    var signal: @Sendable (Int32, Int32) -> Void
    /// Whether this child of ours has ended and nothing else is left in the group it led.
    /// False when that cannot be told.
    var endedAlone: @Sendable (Int32) -> Bool = { _ in false }

    #if canImport(Darwin)
    static let system = ProcessTable(
        entry: { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_status != UInt32(SZOMB) else { return nil }
            return ProcessEntry(
                identity: ProcessIdentity(pid: pid, started: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec),
                parent: Int32(bitPattern: info.pbi_ppid)
            )
        },
        children: { pid in
            var buffer = [pid_t](repeating: 0, count: 512)
            while true {
                let count = Int(proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
                // A full buffer may have cut the list short.
                if count < buffer.count { return Array(buffer.prefix(max(0, count))) }
                buffer = [pid_t](repeating: 0, count: buffer.count * 2)
            }
        },
        signal: { pid, number in _ = kill(pid, number) },
        endedAlone: { pid in
            // WNOWAIT leaves the status for swift-subprocess to reap. ECHILD means it already has.
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 {
                guard info.si_pid == pid else { return false }
            } else if errno != ECHILD {
                return false
            }
            // An unreaped leader is still listed in its own group. Two slots are enough to see
            // anyone else, and a failed listing returns nothing with errno set.
            var members = [pid_t](repeating: 0, count: 2)
            errno = 0
            let count = Int(proc_listpgrppids(pid, &members, Int32(members.count * MemoryLayout<pid_t>.size)))
            guard count > 0 || errno == 0 else { return false }
            return members.prefix(max(0, count)).allSatisfy { $0 == pid }
        }
    )
    #else
    // shortcut: no process table off Darwin, so a command's descendants outside its group stay
    // unreached there; the product ships on macOS only and Linux builds Core for the compile gate.
    static let system = ProcessTable(entry: { _ in nil }, children: { _ in [] }, signal: { _, _ in })
    #endif
}

/// What a command started, whatever process group or session each piece chose. A command's
/// group is killed on cancellation or timeout, but a tool that leaves the group (Xcode's
/// SWBBuildService runs every task in a group of its own) is not reached by that, and once its
/// parent dies it is adopted by launchd, so its lineage is gone. The lineage therefore has to
/// be read before the kill: `capture` freezes and records the tree, `settle` kills what it
/// recorded and waits for it to be gone.
///
/// Only descendants found through the parent chain of the command's own process, checked
/// against their start time. Never a sweep by path or name: that would reach a user's own
/// Xcode working in the same folder.
final class OwnedDescendants: @unchecked Sendable {
    /// Enough for a tool tree to settle (a fork racing the freeze shows up next pass) and short
    /// enough that a runaway fork loop cannot hold the cancellation.
    private static let capturePasses = 8
    /// SIGKILL is delivered in milliseconds on a healthy host. This is the margin for a loaded
    /// one, and still short enough that quitting does not look hung. Whatever outlives it is
    /// reported rather than waited for.
    static let settleLimit: Duration = .seconds(3)

    private let table: ProcessTable
    private let lock = NSLock()
    private var root: ProcessIdentity?
    /// Kept apart from `root`, which is nil when the process ended before it could be identified.
    private var rootPID: Int32?
    private var owned: Set<ProcessIdentity> = []

    init(table: ProcessTable = .system) {
        self.table = table
    }

    /// Called once the command's own process exists. Its identity anchors every later lookup.
    func adopt(rootPID: Int32) {
        let identity = table.entry(rootPID)?.identity
        lock.withLock {
            root = identity
            self.rootPID = rootPID
        }
    }

    /// Whether the command's own process has ended and left nothing running in its group. Only
    /// means something before the group is killed: afterwards every command looks like this.
    func endedAlone() -> Bool {
        guard let pid = lock.withLock({ rootPID }) else { return false }
        return table.endedAlone(pid)
    }

    /// Before the group is killed. A frozen process cannot fork, so the loop ends with every
    /// descendant of the command's own process held in place instead of racing a tool that is
    /// still starting its next one. The command's own process is never frozen: swift-subprocess
    /// waits on it and traps on a stopped status (`Unexpected exit status: 5`), and the group kill
    /// reaches it anyway. Until that kill it can still fork, and a child it starts after the last
    /// pass that also leaves the group is not captured.
    ///
    /// Held under the lock throughout: the command can exit on its own while its tree is being
    /// frozen, and `settle` must then wait for what this pass stops rather than leave it stopped.
    /// A capture that starts after `settle` finds the command already reaped and stops nothing.
    func capture() {
        lock.withLock {
            guard let root else { return }
            var frozen: Set<ProcessIdentity> = [root]
            for _ in 0..<Self.capturePasses {
                let found = descendants(of: root).subtracting(frozen)
                if found.isEmpty { break }
                for identity in found { send(SIGSTOP, to: identity) }
                frozen.formUnion(found)
            }
            // The command's own process is in the set in case the group kill did not land.
            // Once reaped its pid no longer matches and it is skipped.
            owned.formUnion(frozen)
        }
    }

    /// After the group is gone: kills everything captured that is still the same process and
    /// returns what outlived `limit`.
    func settle(limit: Duration = OwnedDescendants.settleLimit) async -> [ProcessIdentity] {
        var remaining = lock.withLock { owned }
        let deadline = ContinuousClock.now + limit
        while true {
            remaining = remaining.filter { table.entry($0.pid)?.identity == $0 }
            guard !remaining.isEmpty, ContinuousClock.now < deadline else { return remaining.sorted { $0.pid < $1.pid } }
            for identity in remaining { send(SIGKILL, to: identity) }
            // Not the caller's task: cancellation is why we are here, and a cancelled sleep
            // returns at once, which would turn this wait into a spin.
            await Task { try? await Task.sleep(for: .milliseconds(20)) }.value
        }
    }

    private func descendants(of root: ProcessIdentity) -> Set<ProcessIdentity> {
        guard let start = table.entry(root.pid), start.identity == root else { return [] }
        var found: Set<ProcessIdentity> = []
        var pending = [start.identity]
        while let parent = pending.popLast() {
            for pid in table.children(parent.pid) {
                // A child is younger than its parent and names it, or the pid was reused.
                guard let child = table.entry(pid), child.parent == parent.pid,
                      child.identity.started >= parent.started, found.insert(child.identity).inserted else { continue }
                pending.append(child.identity)
            }
        }
        return found
    }

    /// A signal checked against the identity just before it is sent. Between that check and
    /// the kill a pid can still be reused, which no platform interface here can close.
    private func send(_ number: Int32, to identity: ProcessIdentity) {
        guard table.entry(identity.pid)?.identity == identity else { return }
        table.signal(identity.pid, number)
    }
}
