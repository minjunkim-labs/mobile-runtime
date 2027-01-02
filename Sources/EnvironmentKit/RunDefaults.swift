import Core
import Foundation
import SimulatorKit

/// The scheme the window takes when nobody declared or picked one: that of the last run, otherwise the only shared one that
/// launches an app. Test and tool schemes beside it are no choice to ask about. With two apps the person is asked once.
public enum SchemeDefault {
    public static func choose(_ input: ProjectInspectionInput, lastRuns: LastRunStore = .user) -> String? {
        guard let app = (try? input.selection())?.selected, app.platforms.contains(.ios), let anchor = ProjectAnchor.detect(candidate: app),
              ConfigContext.detect(anchor: anchor, workingDirectory: input.directory).configuration?.scheme == nil else { return nil }
        return SharedSchemes.choose(in: anchor, last: lastRuns.scheme(of: input.directory, app: app.id))
    }
}

/// The device the window runs on when the person picked none (ADR-0050 decision 7). It only reads the shared leases. The run
/// checks the device again under its own lease, and never changes it.
public struct DeviceSelection: Equatable, Sendable {
    public enum Reason: Equatable, Sendable { case lastRun, declared, suitable }
    /// The device that would have been chosen, and the project that holds it. `project` is nil when that cannot be read.
    public struct Held: Equatable, Sendable {
        public let name: String
        public let project: String?
    }

    /// nil when every device is held, or there is none: then the person is asked.
    public let device: String?
    public let reason: Reason?
    public let held: Held?

    /// `candidates` are the virtual devices that fit the app. A physical device is never among them.
    /// A run holds its device for the whole workspace, so there the kind of hold says whether another app of it uses the device.
    public static func run(_ candidates: [RuntimeDeviceCandidate], declared: String?, app: ProjectCandidate, directory: URL, platform: ProjectPlatform,
                           lastRuns: LastRunStore = .user, leases: ResourceLeases = .user) -> Self {
        let last = lastRuns.device(of: directory, app: app.id, platform: platform)
        return choose(candidates, last: last, declared: declared) { id in
            guard let hold = leases.hold(on: .device(platform, id)) else { return .free }
            guard let project = DeviceUsage(hold: hold).project else { return .held(by: nil) }
            if project == app.app.path { return .free }
            // Another app of the workspace may be the one that uses it.
            if project == app.workspace?.path {
                switch hold {
                // A run that ended before it had an app, such as one that was forced to quit. The app of an earlier run may still be there.
                case .unconfirmed: return lastRuns.owns(nil, on: id, of: directory, app: app.id, platform: platform) ? .free : .held(by: nil)
                case .claim(let claim): return lastRuns.owns(claim, on: id, of: directory, app: app.id, platform: platform) ? .free : .held(by: nil)
                case .operation, .unreadable: return .held(by: nil)
                }
            }
            return .held(by: project)
        }
    }

    /// This project's own hold counts as free.
    enum Use: Equatable { case free, held(by: String?) }

    static func choose(_ candidates: [RuntimeDeviceCandidate], last: String?, declared: String?, use: (String) -> Use) -> Self {
        var held: Held?
        func take(_ id: String?, _ reason: Reason) -> Self? {
            guard let candidate = candidates.first(where: { $0.id == id }) else { return nil }
            guard case .held(let project) = use(candidate.id) else { return Self(device: candidate.id, reason: reason, held: held) }
            // Only a device that was expected is worth a line, and the first one says enough.
            if reason != .suitable { held = held ?? Held(name: candidate.name, project: project) }
            return nil
        }
        if let chosen = take(last, .lastRun) ?? take(declared, .declared) { return chosen }
        for candidate in candidates.sorted(by: suitsBetter) {
            if let chosen = take(candidate.id, .suitable) { return chosen }
        }
        return Self(device: nil, reason: nil, held: held)
    }

    /// Phones before tablets, Runstir's own before the others, then the newest OS.
    private static func suitsBetter(_ one: RuntimeDeviceCandidate, _ other: RuntimeDeviceCandidate) -> Bool {
        func rank(_ device: RuntimeDeviceCandidate) -> Int { (device.name.hasPrefix("iPad") ? 2 : 0) + (device.origin == .runstir ? 0 : 1) }
        if rank(one) != rank(other) { return rank(one) < rank(other) }
        let os = one.detail.compare(other.detail, options: .numeric)
        if os != .orderedSame { return os == .orderedDescending }
        return (one.name, one.id) < (other.name, other.id)
    }
}

/// The development server port of a React Native run when the person typed none (ADR-0050 decision 8).
public enum PortSelection {
    static let others = 8082...8181

    /// nil keeps the default. Another port goes the same way as one that the person typed, with the same checks: an app that
    /// cannot receive it stops the run with the reason. Nobody's server is stopped.
    public static func run(input: ProjectInspectionInput, runner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user) async throws -> Int? {
        let selection = try input.selection()
        guard let app = selection.selected, let platform = selection.platform, let anchor = ProjectAnchor.detect(candidate: app),
              anchor.framework == .reactNative else { return nil }
        let runner = runner ?? SystemProcessRunner(environment: input.environment, workingDirectory: anchor.directory)
        // A record that cannot be read stops the run itself, with its own reason.
        // Both platforms use one server, so the other platform's port counts too, after this one's.
        let logs = RunLogs(project: anchor.directory)
        let recorded = [platform, platform == .ios ? .android : .ios].compactMap { try? logs.metroPort(platform: $0) }
        return try await choose(recorded: recorded, isHeld: { leases.hold(on: .port($0)) != nil },
                                isBindable: { (try? FlutterIOSWorkflow.availablePort($0)) != nil },
                                ask: { try await MetroVerdict.ask(anchor: anchor.directory, runner: runner, port: $0) })
    }

    static func choose(recorded: [Int], isHeld: (Int) -> Bool, isBindable: (Int) -> Bool, ask: (Int) async throws -> MetroVerdict) async throws -> Int? {
        let standard = MetroVerdict.port
        var known: MetroVerdict?
        for port in recorded {
            let verdict = try await ask(port)
            // This project's own server still runs there.
            if verdict == .mine { return port == standard ? nil : port }
            // A server that hangs takes seconds to say so. It is not asked twice.
            if port == standard { known = verdict }
        }
        if !isHeld(standard) {
            let verdict = if let known { known } else { try await ask(standard) }
            if verdict == .mine || verdict == .empty { return nil }
        }
        for port in others where !isHeld(port) && isBindable(port) {
            try Task.checkCancellation()
            if try await ask(port) == .empty { return port }
        }
        return nil
    }
}
