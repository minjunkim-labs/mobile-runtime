import Core
import Foundation

extension ToolJavaObservation {
    /// The exact Temurin builds in the mise store that `isCompatible` takes, the one to use first: the fixed candidate, then
    /// its major version, then the newest. An activated shell does not name them, so without this an installed JDK is
    /// proposed once more (#557). A store with a layout of its own stays the user's.
    static func stored(environment: [String: String], candidate: String, isCompatible: (String) -> Bool) -> [(identity: String, executable: URL)] {
        guard let root = ToolPreparation.dataRoot(environment), environment["MISE_INSTALLS_DIR"] == nil,
              environment["MISE_INSTALL_LAYOUT"].map({ $0 == "legacy" }) != false else { return [] }
        let folder = root.appendingPathComponent("installs/java")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        func rank(_ name: String) -> Int {
            if name == candidate { return 0 }
            return numeric(name)?.major == numeric(candidate)?.major ? 1 : 2
        }
        let suitable: [String] = names.filter { name in
            let exact = ToolPreparationRequirement(tool: .java, version: name, source: CheckSource(origin: folder.path)).exactVersion
            return name.hasPrefix("temurin-") && exact == name && isCompatible(name)
        }
        let ordered = suitable.sorted { one, other in
            guard rank(one) == rank(other) else { return rank(one) < rank(other) }
            return one.compare(other, options: .numeric) == .orderedDescending
        }
        return ordered.map { (identity: $0, executable: folder.appendingPathComponent("\($0)/bin/java")) }
    }

    /// The first of them whose own properties say what its folder is called.
    static func verifiedStored(_ stored: [(identity: String, executable: URL)], runner: any ProcessRunner) async throws -> String? {
        for java in stored where FileManager.default.isExecutableFile(atPath: java.executable.path) {
            try Task.checkCancellation()
            do {
                if try await observe(executable: java.executable.path, directory: java.executable.deletingLastPathComponent(), runner: runner)?.identity == java.identity {
                    return java.identity
                }
            } catch is ProcessError { continue }  // One broken JDK does not hide the others.
        }
        return nil
    }
}
