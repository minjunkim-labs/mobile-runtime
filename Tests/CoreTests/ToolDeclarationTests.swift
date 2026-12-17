import Foundation
import TestSupport
import Testing

@testable import Core

/// The one reader doctor and setup share (#471).
@Suite("tool declarations")
struct ToolDeclarationTests {
    @Test("reads every file in order and labels the workspace root")
    func everyFileInOrder() throws {
        let app = try FixtureRepo()
        let workspace = try FixtureRepo()
        try app.write(".nvmrc", "20\n")
        try app.write(".tool-versions", "ruby 3.2.2\nnodejs 20.11.1 # team pin\n")
        try app.write(".mise.toml", "[tools]\n\"node\" = '20'\n")
        try workspace.write(".node-version", "20.11.0")

        let found = ToolDeclaration.read(.node, roots: [app.root, workspace.root])

        #expect(found == [
            ToolDeclaration(value: "20", origin: ".nvmrc"),
            ToolDeclaration(value: "20.11.1", origin: ".tool-versions nodejs"),
            ToolDeclaration(value: "20", origin: ".mise.toml tools.node"),
            ToolDeclaration(value: "20.11.0", origin: "workspace/.node-version"),
        ])
    }

    @Test("a blank one-line file declares nothing")
    func blankFile() throws {
        let repo = try FixtureRepo()
        try repo.write(".ruby-version", "\n")

        #expect(ToolDeclaration.read(.ruby, roots: [repo.root]).isEmpty)
    }

    @Test("syntax mobile does not read stays unsupported, quoted as written")
    func unsupportedSyntax() throws {
        let repo = try FixtureRepo()
        try repo.write("mise.toml", "[tools]\nnode = { version = \"20\" }\n[tools.java]\nversion = \"17\"\n")
        try repo.write(".nvmrc", "lts/*\n")

        let found = ToolDeclaration.read(.node, roots: [repo.root])
            + ToolDeclaration.read(.java, roots: [repo.root])

        #expect(found == [
            ToolDeclaration(value: "lts/*", origin: ".nvmrc", isSupported: false),
            ToolDeclaration(value: "{ version = \"20\" }", origin: "mise.toml tools.node", isSupported: false),
            ToolDeclaration(value: "[tools.java]", origin: "mise.toml tools.java", isSupported: false),
        ])
    }

    @Test("an unreadable shared file blocks but does not name the tool; workspace origins keep their prefix")
    func unreadableAndWorkspace() throws {
        let app = try FixtureRepo()
        let workspace = try FixtureRepo()
        try Data([0xFF, 0xFE]).write(to: app.root.appendingPathComponent(".tool-versions"))
        try workspace.write("mise.toml", "[tools]\nruby = [\"3.2\"]\n")

        let found = ToolDeclaration.read(.ruby, roots: [app.root, workspace.root])

        #expect(found == [
            ToolDeclaration(value: "", origin: ".tool-versions", isSupported: false, namesTool: false),
            ToolDeclaration(value: "[\"3.2\"]", origin: "workspace/mise.toml tools.ruby", isSupported: false),
        ])
    }

    @Test("one command only for pins that accept one version and are plain text")
    func agreedPin() {
        #expect(VersionPin.agreed(["v20.11.1", "20"]) == "v20.11.1")
        #expect(VersionPin.agreed(["20", "22"]) == nil)
        #expect(VersionPin.agreed(["3.2.2-$(touch x)"]) == nil)
        #expect(VersionPin.agreed(["20.*"]) == nil)
    }

    @Test("doctor has no pin to judge in a shared file it could not read")
    func unreadableSharedFileIsNoPin() throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies": {"react-native": "0.76.5"}}"#)
        try Data([0xFF, 0xFE]).write(to: repo.root.appendingPathComponent("mise.toml"))

        let anchor = try #require(ProjectAnchor.detect(from: repo.root))

        #expect(anchor.nodePins.isEmpty)
        #expect(anchor.rubyPins.isEmpty)
    }
}
