import Foundation

/// A version one project file wrote down for one tool, and where. doctor and setup
/// read these through `read(_:roots:)` so the two cannot disagree about what the
/// project declared (#471). Bytes are never edited; syntax mobile does not read is
/// kept as unsupported rather than guessed at.
public struct ToolDeclaration: Sendable, Equatable {
    public enum Tool: String, Sendable { case node, ruby, java }

    /// Trimmed, as written. For unsupported syntax this is what mobile saw, so a
    /// verdict can quote it back.
    public let value: String
    /// The file, and for multi-tool files the key, e.g. `.tool-versions nodejs`.
    public let origin: String
    /// false when mobile cannot read the value as one plain version token.
    public let isSupported: Bool
    /// false for an unreadable multi-tool file: it may not name this tool at all, so
    /// it blocks a version choice but never makes the tool required by itself.
    public let namesTool: Bool

    public init(value: String, origin: String, isSupported: Bool = true, namesTool: Bool = true) {
        self.value = value
        self.origin = origin
        self.isSupported = isSupported
        self.namesTool = namesTool
    }

    /// Every declaration in `roots`, in file order: the one-line files, then
    /// `.tool-versions`, then mise. A blank one-line file declares nothing; an
    /// unreadable file or an entry mobile cannot parse is an unsupported declaration.
    /// Roots after the first are labelled `workspace/`.
    public static func read(_ tool: Tool, roots: [URL]) -> [ToolDeclaration] {
        var found: [ToolDeclaration] = []
        let aliases = tool == .node ? ["node", "nodejs"] : [tool.rawValue]
        let filenames: [String] = switch tool {
        case .node: [".nvmrc", ".node-version"]
        case .ruby: [".ruby-version"]
        case .java: [".java-version"]
        }
        for (index, root) in roots.enumerated() {
            let prefix = index == 0 ? "" : "workspace/"
            func append(_ raw: String, _ name: String) {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let scalar = value.range(of: #"^[A-Za-z0-9_.+\-]+$"#, options: .regularExpression) != nil
                found.append(ToolDeclaration(value: value, origin: prefix + name, isSupported: scalar))
            }
            for name in filenames {
                let file = root.appendingPathComponent(name)
                guard exists(file) else { continue }
                guard let text = read(file) else { append("", name); continue }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { append(text, name) }
            }
            let toolVersions = root.appendingPathComponent(".tool-versions")
            if let text = read(toolVersions) {
                for line in text.components(separatedBy: .newlines) {
                    let fields = line.components(separatedBy: "#")[0].split(whereSeparator: \.isWhitespace)
                    if let name = fields.first, aliases.contains(String(name)) {
                        append(fields.dropFirst().joined(separator: " "), ".tool-versions \(name)")
                    }
                }
            } else if exists(toolVersions) {
                found.append(ToolDeclaration(value: "", origin: prefix + ".tool-versions", isSupported: false, namesTool: false))
            }
            for name in ["mise.toml", ".mise.toml", ".config/mise/config.toml"] {
                let file = root.appendingPathComponent(name)
                guard let text = read(file) else {
                    if exists(file) {
                        found.append(ToolDeclaration(value: "", origin: prefix + name, isSupported: false, namesTool: false))
                    }
                    continue
                }
                var section = ""
                for raw in text.components(separatedBy: .newlines) {
                    let line = raw.components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
                    if line.hasPrefix("[") {
                        section = line
                        if aliases.contains(where: { line == "[tools.\($0)]" }) { append(line, name + " tools.\(tool.rawValue)") }
                        continue
                    }
                    let fields = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard fields.count == 2 else { continue }
                    let key = fields[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    guard section == "[tools]" && aliases.contains(key)
                        || section.isEmpty && aliases.contains(where: { key == "tools.\($0)" }) else { continue }
                    let value = fields[1]
                    if value.count >= 2, let quote = value.first, ["\"", "'"].contains(String(quote)), value.last == quote {
                        append(String(value.dropFirst().dropLast()), name + " tools.\(key)")
                    } else {
                        found.append(ToolDeclaration(value: value, origin: prefix + name + " tools.\(key)", isSupported: false))
                    }
                }
            }
        }
        return found
    }

    private static func read(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }
    private static func exists(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil
    }
}
