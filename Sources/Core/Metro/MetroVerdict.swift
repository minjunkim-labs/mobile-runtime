import Foundation

/// What one query to 8081 found there. Six answers, and only the first is this
/// project's bundler: the `/status` body says `packager-status:running` for *any*
/// Metro, so a run that reads only the body attaches this project's app to whatever
/// bundler happened to be up and calls it a success (#45).
///
/// The identity comes from `X-React-Native-Project-Root`, the header the status page
/// has carried since `@react-native-community/cli-server-api` 12.3.7 — and it is the
/// same comparison React Native's own `isDevServerRunning` makes. Orchestrate, don't
/// replace: we do not invent a rule where the platform already has one. Newer servers
/// send the path URL-escaped, and `folders(sending:)` reads that too (#563).
///
/// `up`'s "may I reuse this" and `down`'s "may I kill this" are the same question,
/// so they read the same verdict (ADR-0007).
public enum MetroVerdict: Sendable, Equatable {
    /// Metro, serving the anchor. The only branch that may be reused or killed.
    case mine
    /// Metro, serving somewhere else. `projectRoot` is what the header said — the
    /// occupant's working directory, which is not promised to be an anchor.
    case another(projectRoot: String)
    /// The port answered and the question could not be put to it. From RN 0.76 a
    /// project without `cli-server-api` serves no `/status` at all, and reading that
    /// as somebody else's Metro would hand a user a sentence about their own. A header
    /// that fits two folders on this disk, or folders that cannot be read, is here too.
    case unidentifiable(observed: String, cause: Undecided = .noAnswer)
    /// Something answered, and it was not Metro's answer. A connection that broke off
    /// is here too — it is held, whatever holds it.
    case notMetro(observed: String)
    /// The connection opened and no answer came in time. A Metro that is busy bundling
    /// looks the same as anything else that hangs, so this names neither.
    case silent(observed: String)
    /// Nothing is listening. The only branch that starts one.
    case empty

    /// Why a port that answered stays undecided. What to do next differs, the stop does not.
    public enum Undecided: Sendable, Equatable {
        /// The port did not say which project it serves.
        case noAnswer
        /// The path it sent fits this project and these other folders.
        case fitsAlso([String])
        /// The path it sent may fit a folder that cannot be read.
        case unreadableFolders
    }

    /// Legacy default. Explicit workflow ports also reach the native Debug build.
    public static let port = 8081

    /// Asked with curl through the same runner rather than by opening a socket: a new
    /// way to reach the network would be a second seam to fake, and `/status` is the
    /// answer Metro itself publishes for exactly this question. `-i` because the
    /// answer is in the headers as much as in the body.
    ///
    /// - Parameter anchor: the project directory the occupant is measured against.
    ///
    /// Only curl's exit 7 — "failed to connect" — is an empty port. Every other
    /// failure means something answered the connection and then did not finish the
    /// sentence: a timeout (28), an empty reply (52), a reset. Reading those as empty
    /// is how `up` starts a second Metro that cannot bind and reports it as started,
    /// which is exactly the blank screen this verdict exists to replace with a
    /// sentence.
    ///
    /// A timeout is asked once more with more time: this project's own Metro can need
    /// longer than the first limit on a busy Mac, and its late answer still says whose
    /// it is.
    public static func ask(anchor: URL, runner: any ProcessRunner, port: Int = Self.port) async throws -> MetroVerdict {
        var result = try await probe(runner: runner, port: port)
        if result.terminationStatus == .exited(Self.ranOutOfTime) {
            result = try await probe(runner: runner, port: port, seconds: Self.patience)
        }
        return verdict(result, anchor: anchor)
    }

    /// Only for a newly spawned listener whose process identity and cwd were
    /// confirmed by MetroLaunch. A status timeout waits for its next fresh poll.
    public static func startupReady(anchor: URL, runner: any ProcessRunner, port: Int = Self.port) async throws -> Bool {
        let result = try await probe(runner: runner, port: port)
        try Task.checkCancellation()
        if result.terminationStatus == .exited(Self.ranOutOfTime) { return false }
        let observed = verdict(result, anchor: anchor)
        if let blocker = observed.blocker(port: port) { throw blocker }
        return observed == .mine
    }

    private static func probe(runner: any ProcessRunner, port: Int, seconds: Int = 2) async throws -> ProcessResult {
        try await runner.run(
            ProcessCommand(
                "curl", ["-s", "-i", "-m", "\(seconds)", "http://localhost:\(port)/status"],
                timeout: .seconds(seconds + 8)
            )
        )
    }

    private static func verdict(_ result: ProcessResult, anchor: URL) -> MetroVerdict {
        switch result.terminationStatus {
        case .exited(0): return read(result.standardOutput, anchor: anchor)
        case .exited(Self.couldNotConnect): return .empty
        case .exited(Self.ranOutOfTime):
            return .silent(observed: "no answer to /status within \(Self.patience) seconds")
        case .exited(let code):
            return .notMetro(observed: "curl exited \(code) — the port answered but Metro did not")
        // A probe that was killed brought back no answer at all. Reading it as held is
        // the conservative half of the same rule: a wrong stop costs a sentence, and a
        // wrong start costs a second Metro that cannot bind (#14).
        case .signaled(let signal): return .notMetro(observed: "curl was killed by signal \(signal)")
        }
    }

    /// The sentence that stops a run, or nil for the two branches that do not stop
    /// one. `up` and `down` differ in what they do with `mine`, not in what they say
    /// about the rest.
    public var blocker: DomainError? {
        blocker(port: Self.port)
    }

    public func blocker(port: Int) -> DomainError? {
        switch self {
        case .mine, .empty:
            return nil

        case .another(let projectRoot):
            return DomainError(
                summary: "port \(port) is held by another project's Metro",
                observed: "it is serving \(projectRoot)",
                // The header is that process's working directory, not a React Native
                // anchor, so `cd <it> && mobile down` is not promised to work. The
                // line that always works points at the process (ADR-0006).
                remediation: Remediation(
                    summary: "Select a different development server port or inspect the existing server.",
                    command: Self.listenerCommand(port: port)
                )
            )

        case .unidentifiable(let observed, let cause):
            return DomainError(
                summary: "port \(port) answered, but which project's Metro is there "
                    + "could not be confirmed",
                observed: observed,
                remediation: Remediation(summary: Self.nextStep(cause, port: port), command: Self.listenerCommand(port: port))
            )

        case .notMetro(let observed):
            // The alternative is a blank screen in the simulator and nothing to read.
            return DomainError(
                summary: "port \(port) is held by something that is not Metro",
                observed: observed,
                remediation: Remediation(
                    summary: "Select a different development server port or inspect the existing listener.",
                    command: Self.listenerCommand(port: port)
                )
            )

        case .silent(let observed):
            return DomainError(
                summary: "what holds port \(port) did not answer in time",
                observed: observed,
                remediation: Remediation(
                    summary: "A busy Metro of this project looks the same, so it was neither reused nor "
                        + "stopped. Wait a moment and run this again. If it stays silent, this says "
                        + "which process is listening on \(port).",
                    command: Self.listenerCommand(port: port)
                )
            )
        }
    }

    /// The other folder is the one to rename: the stopped run reserved its device under
    /// this project's path. Its Metro has to stop first, because a server keeps sending the
    /// path it started in and would then read as this project's.
    private static func nextStep(_ cause: Undecided, port: Int) -> String {
        switch cause {
        case .noAnswer:
            "A React Native project without `@react-native-community/cli-server-api` "
                + "serves no `/status`, and neither does anything that is not Metro — from "
                + "here the two look alike. This says which process is listening on "
                + "\(port)."
        case .fitsAlso(let folders):
            "Find the process listening on \(port) and stop it yourself, and any Metro started in the other "
                + "folder. Then rename that folder before running again: \(folders.joined(separator: ", "))"
        case .unreadableFolders:
            "Find the process listening on \(port) and stop it yourself. Then allow reading the folders above "
                + "and next to this project before running again."
        }
    }

    /// Which process is listening is `lsof`'s answer in every stopping branch — even
    /// the one where the header already named a directory, and above all the one where
    /// nothing about the port is known beyond the fact that it answered.
    ///
    /// Public because `down` asks the same question for real, and a line a user is
    /// told to paste must be the line the tool itself runs (ADR-0006).
    public static let listenerArguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
    public static let listenerCommand = (["lsof"] + listenerArguments).joined(separator: " ")

    public static func listenerArguments(port: Int) -> [String] { ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"] }
    public static func listenerCommand(port: Int) -> String { (["lsof"] + listenerArguments(port: port)).joined(separator: " ") }

    /// curl's `CURLE_COULDNT_CONNECT`.
    private static let couldNotConnect: Int32 = 7

    /// curl's `CURLE_OPERATION_TIMEDOUT`.
    private static let ranOutOfTime: Int32 = 28

    /// The second limit, in seconds.
    private static let patience = 8

    /// What Metro answers `/status` with.
    private static let runningMarker = "packager-status:running"

    private static let projectRootHeader = "x-react-native-project-root"

    private static func read(_ response: String, anchor: URL) -> MetroVerdict {
        let (head, body) = split(response)

        guard body.contains(runningMarker) else {
            // A page served where Metro's status page should be is somebody else's
            // page; anything else — a 404 above all — is a port that could not be
            // asked, and 0.76+ Metro without `cli-server-api` looks exactly like that.
            let observed = excerpt(body.isEmpty ? head : body)
            return statusCode(head) == 200 ? .notMetro(observed: observed) : .unidentifiable(observed: observed)
        }
        guard let root = header(projectRootHeader, in: head) else {
            return .unidentifiable(observed: "\(runningMarker), with no project root header")
        }
        let own = normalized(anchor)
        guard root.contains("%") else {
            return normalized(URL(fileURLWithPath: root)) == own ? .mine : .another(projectRoot: root)
        }
        // A header whose last name this project could not have sent is settled without
        // the disk.
        let sent = Array((root.split(separator: "/").last ?? "").utf8)
        guard [anchor.lastPathComponent, URL(fileURLWithPath: own).lastPathComponent].contains(where: { couldSend(sent, from: $0) })
        else { return .another(projectRoot: root) }
        guard let senders = folders(sending: root) else {
            return .unidentifiable(observed: "\(root) is URL-escaped, and the folders it could name could not be read",
                                   cause: .unreadableFolders)
        }
        guard senders.contains(own) else { return .another(projectRoot: root) }
        guard senders.count == 1 else {
            return .unidentifiable(observed: "\(root) fits two folders, with and without URL escapes",
                                   cause: .fitsAlso(senders.subtracting([own]).sorted()))
        }
        return .mine
    }

    /// Every folder on this disk whose server could send `root`. Expo CLI sends
    /// `encodeURI(path)`, React Native a URL's `pathname`, which leaves a literal `%`
    /// as it is, and older servers the path itself. So `My%20App` is sent by the folder
    /// `My App` and also by one really named `My%20App`, and the header does not say
    /// which server wrote it (#563). nil when a folder on the way cannot be read: the
    /// sender may be in there.
    private static func folders(sending root: String) -> Set<String>? {
        var found = [""]
        let parts = root.split(separator: "/")
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            guard part.contains("%") || isLast else {
                found = found.map { "\($0)/\(part)" }
                continue
            }
            let sent = Array(part.utf8)
            var next: [String] = []
            for parent in found {
                guard let exists = isFolder(parent + "/") else { return nil }
                guard exists else { continue }
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent + "/") else { return nil }
                next += names.filter { couldSend(sent, from: $0) || (isLast && couldSend(sent, from: cut($0))) }
                    .map { "\(parent)/\($0)" }
            }
            found = next
        }
        var senders: Set<String> = []
        for path in found {
            guard let exists = isFolder(path) else { return nil }
            if exists { senders.insert(normalized(URL(fileURLWithPath: path))) }
        }
        return senders
    }

    /// What is left of a name after React Native reads the path as a URL: it ends at
    /// `#` or `?`, and trailing spaces go. So `My App#2` sends the same as `My App`.
    private static func cut(_ name: String) -> String {
        let bytes = Array(name.utf8)
        if let end = bytes.firstIndex(where: { $0 == UInt8(ascii: "#") || $0 == UInt8(ascii: "?") }) {
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
        return String(decoding: bytes.prefix((bytes.lastIndex { $0 > UInt8(ascii: " ") } ?? -1) + 1), as: UTF8.self)
    }

    /// nil when the disk does not say, which is not the same as no folder.
    private static func isFolder(_ path: String) -> Bool? {
        var status = stat()
        guard stat(path, &status) == 0 else { return errno == ENOENT || errno == ENOTDIR ? false : nil }
        return status.st_mode & S_IFMT == S_IFDIR
    }

    /// Whether `sent` is `name` with each byte either as it is or as `%XX`. A Korean
    /// name has two Unicode spellings, and the server's need not be the disk's.
    private static func couldSend(_ sent: [UInt8], from name: String) -> Bool {
        let spellings = [name, name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping]
        return spellings.contains { spelling in
            // `%` can be sent as `%` or `%25`, so more than one position may be open.
            var positions: Set<Int> = [0]
            for byte in spelling.utf8 {
                let forms = [[byte], Array(String(format: "%%%02X", Int(byte)).utf8)]
                positions = Set(positions.flatMap { start in
                    forms.filter { sent[start...].starts(with: $0) }.map { start + $0.count }
                })
                if positions.isEmpty { return false }
            }
            return positions.contains(sent.count)
        }
    }

    /// Head and body, at the blank line curl leaves between them. A response with no
    /// blank line is all head — there is nothing to read as a body.
    private static func split(_ response: String) -> (head: String, body: String) {
        let normalized = response.replacingOccurrences(of: "\r\n", with: "\n")
        guard let separator = normalized.range(of: "\n\n") else { return (normalized, "") }
        return (String(normalized[..<separator.lowerBound]), String(normalized[separator.upperBound...]))
    }

    /// From `HTTP/1.1 404 Not Found`. nil when the head is not one — a verdict that
    /// cannot read the status line has not been told the port serves anything.
    private static func statusCode(_ head: String) -> Int? {
        guard let statusLine = head.split(separator: "\n").first else { return nil }
        let fields = statusLine.split(separator: " ")
        guard fields.count >= 2 else { return nil }
        return Int(fields[1])
    }

    private static func header(_ name: String, in head: String) -> String? {
        for line in head.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":"),
                line[..<colon].lowercased() == name
            else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Two spellings of one directory — a trailing slash, `/var` against
    /// `/private/var` — are one directory.
    private static func normalized(_ directory: URL) -> String {
        directory.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func excerpt(_ text: String) -> String {
        String(text.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
