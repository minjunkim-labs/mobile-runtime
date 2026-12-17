import Foundation

/// `ruby.version` — the Ruby on PATH against every Ruby pin the project wrote
/// (`.ruby-version`, `.tool-versions`, mise). Only a project that pinned Ruby gets
/// this Check; a pin is team convention, so breaking it warns rather than errors —
/// the same line `node.version` draws.
public struct RubyVersionCheck: Check {
    public let id = "ruby.version"
    public let category = "Ruby"
    public let title = "Ruby matches the version the project pins"

    private let pins: [ToolDeclaration]
    private let anchor: ProjectAnchor
    private let context: ConfigContext
    private let runner: any ProcessRunner

    public init(
        pins: [ToolDeclaration],
        anchor: ProjectAnchor,
        context: ConfigContext,
        runner: any ProcessRunner
    ) {
        self.pins = pins
        self.anchor = anchor
        self.context = context
        self.runner = runner
    }

    /// RVM writes `ruby-3.2.2` where rbenv writes `3.2.2` — the prefix is the version
    /// manager's, not part of the version.
    private static func version(_ pin: ToolDeclaration) -> String {
        pin.value.hasPrefix("ruby-") ? String(pin.value.dropFirst(5)) : pin.value
    }

    /// Pins mobile can compare; the rest are judged `unknown`. VersionPin, not
    /// setup's token grammar, decides: `3.2.*` stays judged as it always was.
    private static func resolved(_ pins: [ToolDeclaration]) -> [ToolDeclaration] {
        pins.filter { VersionPin(version($0)) != nil }
    }

    private static func described(_ pins: [ToolDeclaration]) -> String {
        "Ruby " + pins.map { "\(version($0)) (\($0.origin))" }.joined(separator: ", ")
    }

    private static func source(_ pins: [ToolDeclaration]) -> CheckSource {
        CheckSource(tier: 1, origin: pins.map(\.origin).joined(separator: ", "))
    }

    /// One command only when every pin resolves and accepts the same version;
    /// otherwise any command may break a pin.
    private func command() async throws -> String? {
        // An unresolved pin may want something else, so no command then.
        guard Self.resolved(pins).count == pins.count,
              let version = VersionPin.agreed(pins.map(Self.version)) else { return nil }
        return try await VersionManagerCommand.detect(for: .ruby, version: version, runner: runner)
    }

    public func run() async throws -> CheckOutcome {
        let required = Self.described(pins)

        // A pin is what makes this Check exist, so the requirement is settled
        // whenever it runs: a Ruby that cannot say what it is cannot build the
        // project's gems, which is the state of one that is not installed at all
        // (ADR-0004). An `error` carries no reason, so the tool's own words ride in
        // `observed`.
        let unusable: String
        let remediation: Remediation
        switch try await probeVersion(of: "ruby", using: runner) {
        case .reported(let installed):
            return try await judge(installed: installed)
        case .notOnPath:
            unusable = "ruby is not on PATH"
            remediation = Remediation(
                summary: "Install the pinned Ruby, then re-run mobile doctor.",
                command: try await command(),
                url: "https://www.ruby-lang.org/"
            )
        case .unreadable(let complaint):
            unusable = complaint
            remediation = await muteToolRemediation(
                "ruby", anchor: anchor, context: context, using: runner
            )
        }
        return .error(observed: unusable, required: required, source: Self.source(pins), remediation: remediation)
    }

    private func judge(installed: SemanticVersion) async throws -> CheckOutcome {
        let observed = "Ruby \(installed)"
        // Every pin is judged, so two files that disagree surface as the broken one
        // instead of whichever file happened to be read first (#471).
        let unresolved = pins.filter { Self.resolved([$0]).isEmpty }
        let broken = pins.filter { VersionPin(Self.version($0)).map { !$0.matches(installed) } == true }
        if !broken.isEmpty {
            let agreed = VersionPin.agreed(Self.resolved(pins).map(Self.version)) != nil
            let unjudged = unresolved.isEmpty ? "" : " " + NodeVersionCheck.unjudged(unresolved)
            return .warning(
                observed: observed,
                required: Self.described(broken),
                source: Self.source(broken),
                remediation: Remediation(
                    summary: agreed
                        ? "Switch to the pinned Ruby version — the project's gems are built against it.\(unjudged)"
                        : "The project pins different Ruby versions (\(Self.described(pins))). "
                            + "Settle on one in every file, then switch to it.\(unjudged)",
                    command: try await command()
                )
            )
        }
        if !unresolved.isEmpty {
            return .unknown(
                reason: unresolved.map { "`\($0.origin)` pins `\($0.value)`" }.joined(separator: " and ")
                    + ", which mobile cannot resolve to a version",
                observed: observed, required: Self.described(unresolved), source: Self.source(unresolved)
            )
        }
        return .pass(observed: observed, required: Self.described(pins), source: Self.source(pins))
    }
}
