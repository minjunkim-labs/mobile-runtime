import Foundation

/// `node.version` — is Node installed, and does it match what the project asked
/// for? A pin is team convention (`warning`); `engines` is a declared contract
/// (`error`). Keeping those two apart is the point of this Check.
public struct NodeVersionCheck: Check {
    public let id = "node.version"
    public let category = "Node"
    public let title = "Node version matches what the project requires"

    private let anchor: ProjectAnchor
    private let context: ConfigContext
    private let runner: any ProcessRunner

    public init(anchor: ProjectAnchor, context: ConfigContext, runner: any ProcessRunner) {
        self.anchor = anchor
        self.context = context
        self.runner = runner
    }

    public func run() async throws -> CheckOutcome {
        let installed: SemanticVersion
        switch try await probeVersion(of: "node", using: runner) {
        case .reported(let version):
            installed = version
        case .notOnPath:
            return .error(
                observed: "node is not on PATH",
                required: requirement,
                source: source,
                remediation: Remediation(
                    summary: "Install Node, then re-run mobile doctor.",
                    url: "https://nodejs.org/"
                )
            )
        case .unreadable(let complaint):
            // Node is the one tool judged even when nothing was declared — "is it
            // installed" stands on its own — so this is the only Check where the
            // requirement has to be looked up rather than assumed. Declared: a mute
            // Node is as unusable as an absent one, and that is an error. Undeclared:
            // there is nothing it could be failing, so the question stays open
            // (ADR-0004).
            guard !anchor.nodePins.isEmpty || !anchor.nodeEngines.isEmpty else {
                return .unknown(
                    reason: "\(complaint), and this project declares no Node version — "
                        + "mobile cannot tell whether the one here would do",
                    observed: complaint, required: requirement, source: source
                )
            }
            return .error(
                observed: complaint,
                required: requirement,
                source: source,
                remediation: await muteToolRemediation(
                    "node", anchor: anchor, context: context, using: runner
                )
            )
        }
        let observed = "Node \(installed)"

        // Every declaration binds, so the requirement is whichever ones the installed
        // Node breaks — that is the stricter side without having to order two ranges
        // against each other (ADR-0003). Each is judged on its own: one range mobile
        // cannot parse must not take the others' verdicts down with it, which is the
        // monorepo silence #26 was filed for, one level in.
        var violated: [NodeEngines] = []
        var unreadable: [NodeEngines] = []
        for engines in anchor.nodeEngines {
            guard let range = VersionRange(engines.range) else {
                unreadable.append(engines)
                continue
            }
            if !range.contains(installed) { violated.append(engines) }
        }

        // A broken contract outranks an unreadable one: it is a judgement, not a gap.
        if !violated.isEmpty {
            return .error(
                observed: observed,
                required: violated.map(\.described).joined(separator: ", "),
                source: source(of: violated),
                remediation: Remediation(
                    summary: "Switch to a Node version that satisfies `engines.node` — "
                        + "the project declares it as a contract, so the build is entitled to refuse.",
                    url: "https://nodejs.org/"
                )
            )
        }
        if !unreadable.isEmpty {
            // Say that the pin went unjudged too, rather than letting the second
            // requirement disappear behind the first one's failure.
            let pin = anchor.nodePins.isEmpty ? "" : ", so the \(Self.files(anchor.nodePins)) pin was not checked either"
            let ranges = unreadable
                .map { "`engines.node` (\($0.range)) in \($0.origin)" }
                .joined(separator: " and ")
            return .unknown(
                reason: "could not read \(ranges)\(pin)",
                observed: observed,
                required: unreadable.map(\.described).joined(separator: ", "),
                source: source(of: unreadable)
            )
        }

        // Every pin is judged, so two files that disagree surface as the broken one
        // instead of whichever file happened to be read first (#471).
        let pins = anchor.nodePins
        // VersionPin, not setup's token grammar, decides what doctor can compare:
        // `20.*` stays judged as it always was.
        let unresolved = pins.filter { VersionPin($0.value) == nil }
        let broken = pins.filter { VersionPin($0.value).map { !$0.matches(installed) } == true }
        if !broken.isEmpty {
            // One command only when every pin accepts the same version; otherwise any
            // command breaks a pin. Unresolved pins are named, not dropped.
            let agreed = VersionPin.agreed(pins.filter { !unresolved.contains($0) }.map(\.value))
            let unjudged = unresolved.isEmpty ? "" : " " + Self.unjudged(unresolved)
            let summary = agreed == nil
                ? "The project pins different Node versions (\(Self.described(pins))). "
                    + "Settle on one in every file, then switch to it.\(unjudged)"
                : "Switch to the pinned Node version — the team runs on it.\(unjudged)"
            var command: String?
            // An unresolved pin may want something else, so no command then.
            if let agreed, unresolved.isEmpty {
                command = try await VersionManagerCommand.detect(for: .node, version: agreed, runner: runner)
            }
            return .warning(
                observed: observed,
                required: Self.described(broken),
                source: CheckSource(tier: 1, origin: broken.map(\.origin).joined(separator: ", ")),
                remediation: Remediation(summary: summary, command: command)
            )
        }
        if !unresolved.isEmpty {
            return .unknown(
                reason: unresolved.map { "`\($0.origin)` pins `\($0.value)`" }.joined(separator: " and ")
                    + ", which mobile cannot resolve to a version",
                observed: observed, required: Self.described(unresolved),
                source: CheckSource(tier: 1, origin: unresolved.map(\.origin).joined(separator: ", "))
            )
        }

        return .pass(observed: observed, required: requirement, source: source)
    }

    /// Everything the project declared about Node, for the lines that are not about
    /// one specific declaration. A project that declared nothing still gets this
    /// Check: "is Node installed at all" is a verdict on its own.
    private var requirement: String {
        let declarations = anchor.nodeEngines.map(\.described)
            + anchor.nodePins.map { "\($0.value) (\($0.origin))" }
        return declarations.isEmpty ? "no Node version declared" : declarations.joined(separator: ", ")
    }

    /// Every declaration that produced the verdict, not just the nearest one: with a
    /// workspace root in play two `package.json` files answer, and naming one of them
    /// would misreport which was read (ADR-0003).
    private func source(of engines: [NodeEngines]) -> CheckSource {
        CheckSource(tier: 1, origin: engines.map(\.origin).joined(separator: ", "))
    }

    private var source: CheckSource {
        anchor.nodeEngines.isEmpty
            ? CheckSource(tier: 1, origin: anchor.nodePins.isEmpty ? "package.json" : Self.files(anchor.nodePins))
            : source(of: anchor.nodeEngines)
    }

    private static func described(_ pins: [ToolDeclaration]) -> String {
        pins.map { "\($0.value) (\($0.origin))" }.joined(separator: ", ")
    }

    /// Names pins that a warning left unjudged, so they do not vanish behind it.
    static func unjudged(_ pins: [ToolDeclaration]) -> String {
        pins.map { "`\($0.origin)` pins `\($0.value)`" }.joined(separator: " and ")
            + ", which mobile cannot resolve to a version, so it was not checked."
    }

    private static func files(_ pins: [ToolDeclaration]) -> String {
        pins.map { "`\($0.origin)`" }.joined(separator: ", ")
    }
}
