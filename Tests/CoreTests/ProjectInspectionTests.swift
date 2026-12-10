import Core
import Foundation
import TestSupport
import Testing

@Suite("project inspection selection")
struct ProjectInspectionTests {
    @Test("symlink aliases share identity while separate worktrees remain distinct")
    func realFolderIdentity() throws {
        let repo = try FixtureRepo()
        let one = try repo.directory("one")
        let two = try repo.directory("two")
        try FileManager.default.createSymbolicLink(at: repo.url("alias"), withDestinationURL: one)
        #expect(try FolderIdentity(directory: one) == FolderIdentity(directory: repo.url("alias")))
        #expect(try FolderIdentity(directory: one) != FolderIdentity(directory: two))
    }

    @Test("invalid app and unavailable platform block selection; a single host selects itself")
    func invalidSelection() throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"react-native":"0.76.5"}}"#)
        try repo.directory("ios")
        let selected = try ProjectInspectionInput(directory: repo.root, environment: [:]).selection()
        #expect(selected.selected?.id == ".")
        #expect(selected.platform == .ios)
        let badApp = try ProjectInspectionInput(directory: repo.root, environment: [:], app: "missing").selection()
        #expect(badApp.error != nil)
        #expect(badApp.selected == nil)
        let badPlatform = try ProjectInspectionInput(directory: repo.root, environment: [:], platform: .android).selection()
        #expect(badPlatform.error != nil)
    }

    @Test("workspace candidates require an app and platform without changing files")
    func workspaceSelection() throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"workspaces":["packages/*"]}"#)
        for app in ["one", "two"] {
            try repo.write("packages/\(app)/package.json", #"{"dependencies":{"react-native":"0.76.5"}}"#)
            try repo.directory("packages/\(app)/ios")
            try repo.directory("packages/\(app)/android")
        }
        let selection = try ProjectInspectionInput(directory: repo.root, environment: [:]).selection()
        #expect(selection.candidates.map(\.id) == ["packages/one", "packages/two"])
        #expect(selection.requiredInput == ["--app"])
        let chosen = try ProjectInspectionInput(directory: repo.root, environment: [:], app: "packages/two").selection()
        #expect(chosen.requiredInput == ["--platform"])
        let ready = try ProjectInspectionInput(directory: repo.root, environment: [:], app: "packages/two", platform: .android).selection()
        #expect(ready.selected?.id == "packages/two")
        #expect(ready.requiredInput.isEmpty)
        #expect(ready.platform == .android)
        #expect(!FileManager.default.fileExists(atPath: repo.url("mobile.yml").path))
    }

    @Test("an Expo app is a React Native candidate that says it is Expo")
    func expoCandidate() throws {
        let repo = try FixtureRepo()
        try repo.write("package.json", #"{"dependencies":{"expo":"~54.0.0","react-native":"0.81.4"}}"#)
        let managed = try ProjectInspectionInput(directory: repo.root, environment: [:]).selection()
        #expect(managed.candidates.map(\.isExpo) == [true])
        #expect(managed.candidates.first?.framework == .reactNative)
        #expect(managed.candidates.first?.platforms == [])
        try repo.directory("ios")
        try repo.directory("android")
        let prebuilt = try ProjectInspectionInput(directory: repo.root, environment: [:]).selection()
        #expect(prebuilt.candidates.first?.platforms == [.ios, .android])

        let plain = try FixtureRepo()
        try plain.write("package.json", #"{"dependencies":{"react-native":"0.81.4"}}"#)
        let selection = try ProjectInspectionInput(directory: plain.root, environment: [:]).selection()
        #expect(selection.candidates.map(\.isExpo) == [false])
    }
}
