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
}
