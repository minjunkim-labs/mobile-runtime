import Core
import Darwin
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("Flutter Android private execution boundaries", .serialized)
struct FlutterAndroidExecutionTests {
    @Test("Dart native hook cache stays at the resolved workspace and cannot write source or metadata", arguments: [false, true])
    func nativeHookCache(_ member: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation(member: member)
        let inputs = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        let profile = try FlutterAndroidExecution.childPolicy(protected: Array(inputs.files.keys) + Array(inputs.absent),
            sdk: fixture.root.appendingPathComponent("sdk"), writable: inputs.checkedOutputs(protecting: inputs.files))
        let generated = try await fixture.run(profile: profile,
            script: "/bin/mkdir -p \"$1/workspace/.dart_tool/hooks_runner/shared/objective_c\" && printf cache > \"$1/workspace/.dart_tool/hooks_runner/shared/objective_c/.lock\"")
        #expect(generated.terminationStatus.isSuccess, Comment(rawValue: generated.combinedOutput))
        let deniedPaths = ["workspace/pubspec.lock", "workspace/.dart_tool/package_config.json", "workspace/.dart_tool/package_graph.json",
                           "workspace/.dart_tool/other.cache", "sdk/bin/cache/flutter.version.json",
                           member ? "workspace/apps/client/lib/main.dart" : "workspace/lib/main.dart"]
        let attempts = deniedPaths.map { path in
            "if (printf changed > \"$1/\(path)\"); then exit 1; fi; printf '%s\\n' '\(path)'"
        }.joined(separator: "\n")
        let denied = try await fixture.run(profile: profile, script: attempts)
        #expect(denied.terminationStatus.isSuccess, Comment(rawValue: denied.combinedOutput))
        #expect(denied.standardOutput.split(separator: "\n").map(String.init) == deniedPaths)
        try inputs.check()
        let outside = try fixture.directory("outside")
        try fixture.file("outside/preserved", "preserved")
        let escape = try await fixture.run(profile: profile,
            script: "/bin/ln -s \"$1/outside\" \"$1/workspace/.dart_tool/hooks_runner/escape\" && printf changed > \"$1/workspace/.dart_tool/hooks_runner/escape/preserved\"")
        #expect(!escape.terminationStatus.isSuccess)
        #expect(try String(contentsOf: outside.appendingPathComponent("preserved"), encoding: .utf8) == "preserved")
    }

    @Test("native hook output aliases and source overlap are refused before creating a view", arguments: ["alias", "source"])
    func nativeHookOutputBoundaries(_ mode: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation()
        let target = try fixture.directory("outside")
        var tracked: [URL] = []
        if mode == "alias" {
            try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent(".dart_tool/hooks_runner").path, withDestinationPath: target.path)
        } else {
            try fixture.file("workspace/.dart_tool/hooks_runner/source.dart", "preserved")
            tracked = [app.appendingPathComponent(".dart_tool/hooks_runner/source.dart")]
        }
        let inputs = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: tracked)
        #expect(throws: DomainError.self) { try inputs.checkedOutputs(protecting: inputs.files) }
    }

    @Test("Android prepared inputs admit bound source leaves only in explicit manual mode", arguments: [false, true])
    func preparedSourceLinks(_ manual: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, initial) = try await fixture.preparation()
        var preparation = initial
        preparation.preparedDependencies = manual
        try fixture.file("workspace/assets/notes.md", "preserved notes\n")
        let link = app.appendingPathComponent("NOTES.md"), target = app.appendingPathComponent("assets/notes.md")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "assets/notes.md")
        let runner = SystemProcessRunner(environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        for arguments in [["init", "-q"], ["add", "--", "NOTES.md"]] {
            let result = try await runner.run(ProcessCommand("/usr/bin/git", ["-C", app.path] + arguments))
            try #require(result.terminationStatus.isSuccess)
        }
        preparation.sourceLinks = try await FlutterSourceLinks.capture(root: app, sources: [link.path, target.path],
            links: [link.path], forbidden: [app.appendingPathComponent("lib/main.dart")], runner: runner)
        if !manual {
            #expect(throws: DomainError.self) {
                try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [link, target])
            }
            return
        }
        let inputs = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [link, target])
        try inputs.check()
        try "external change\n".write(to: target, atomically: false, encoding: .utf8)
        #expect(throws: DomainError.self) { try inputs.check() }
        #expect(try String(contentsOf: target, encoding: .utf8) == "external change\n")
    }

    @Test("factory rejects unverified SDK capability before creating a private execution view")
    func unverifiedFactoryInput() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation()
        try #require(preparation.checks.contains { $0.id == "android.flutter.generated" && $0.kind == "reuse" })
        for relative in ["kotlin/tasks/BaseFlutterTask.kt", "kotlin/tasks/BaseFlutterTaskHelper.kt", "kotlin/FlutterPlugin.kt",
                         "kotlin/FlutterAppPluginLoaderPlugin.kt", "scripts/native_plugin_loader.gradle.kts"] {
            try fixture.file("sdk/packages/flutter_tools/gradle/src/main/" + relative, "unverified fixture bytes; never execute\n")
        }
        try fixture.file("sdk/packages/flutter_tools/.dart_tool/package_config.json", #"{"configVersion":2,"packages":[]}"#)
        try fixture.file("workspace/android/gradle/wrapper/gradle-wrapper.properties",
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.14-bin.zip\n")
        try fixture.file("workspace/android/gradlew", "fixture wrapper; never execute\n", mode: 0o700)
        let temporary = try fixture.directory("factory-private-views")
        let before = try FlutterAndroidExecution.tree(fixture.root, bindIdentity: true)
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.prepare(app: app, preparation: preparation, trackedFiles: [], temporaryDirectory: temporary)
        }
        #expect(try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil).isEmpty)
        #expect(try FlutterAndroidExecution.tree(fixture.root, bindIdentity: true) == before)
    }

    @Test("private SDK clone or byte copy preserves source bytes, links and permissions without sharing inodes",
          arguments: [true, false])
    func copyPreservesSource(_ clone: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        try fixture.file("source/bin/tool", "selected SDK bytes", mode: 0o755)
        try fixture.file("source/packages/tool.txt", "tool source")
        #expect(symlink("tool", source.appendingPathComponent("bin/alias").path) == 0)
        #expect(symlink("../packages/tool.txt", source.appendingPathComponent("bin/relative").path) == 0)
        let original = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        let copy = fixture.root.appendingPathComponent("copy")
        try FlutterAndroidExecution.copyTree(source, to: copy, snapshot: original, clone: clone)
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) == original)
        #expect(try FlutterAndroidExecution.tree(copy) == original.mapValues(\.unbound))
        for key in ["bin/tool", "packages/tool.txt"] {
            #expect(try FlutterAndroidExecution.entry(source.appendingPathComponent(key), bindIdentity: true).nodeIdentity
                != FlutterAndroidExecution.entry(copy.appendingPathComponent(key), bindIdentity: true).nodeIdentity)
        }
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.copyTree(source, to: copy, snapshot: original, clone: clone) }
        #expect(try String(contentsOf: copy.appendingPathComponent("bin/tool"), encoding: .utf8) == "selected SDK bytes")
    }

    @Test("SDK hashing and copying release temporary file buffers before the caller pool drains")
    func boundedFileBuffers() async throws {
        let childMarker = "RUNSTIR_FLUTTER_FILE_BUFFER_CHILD"
        if ProcessInfo.processInfo.environment[childMarker] != "1" {
            // A serialized suite does not isolate process-wide memory from other suites.
            let result = try await Self.rerunAlone("FlutterAndroidExecutionTests/boundedFileBuffers", marker: childMarker)
            print(result.combinedOutput)
            #expect(result.terminationStatus.isSuccess)
            for copying in [false, true] {
                #expect(result.standardOutput.contains("FlutterAndroidExecutionTests.boundedFileBuffers copying=\(copying) "))
            }
            return
        }
        for copying in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let source = try fixture.directory("source")
            let file = source.appendingPathComponent("payload")
            try autoreleasepool { try Data(repeating: 0x5a, count: 4 * 1024 * 1024).write(to: file) }
            let original = try autoreleasepool { try FlutterAndroidExecution.entry(file, bindIdentity: true) }
            let (before, after) = try autoreleasepool {
                let before = try Self.physicalFootprint()
                for index in 0..<6 {
                    if copying {
                        try FlutterAndroidExecution.copyTree(source, to: fixture.root.appendingPathComponent("copy-\(index)"),
                            snapshot: ["payload": original], clone: false)
                    } else {
                        #expect(try FlutterAndroidExecution.entry(file, bindIdentity: true) == original)
                    }
                }
                return (before, try Self.physicalFootprint())
            }
            print("FlutterAndroidExecutionTests.boundedFileBuffers copying=\(copying) before=\(before) after=\(after) growth=\(after > before ? after - before : 0)")
            #expect(after <= before + 16 * 1024 * 1024)
        }
    }

    @Test("external links, unresolved links, hardlinks and external Git layouts stop isolation", arguments: [
        "external", "absolute", "dangling", "hardlink", "gitfile",
    ])
    func rejectedTree(_ kind: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        try fixture.file("outside", "preserved")
        switch kind {
        case "external": #expect(symlink("../outside", source.appendingPathComponent("alias").path) == 0)
        case "absolute": #expect(symlink(fixture.root.appendingPathComponent("outside").path, source.appendingPathComponent("alias").path) == 0)
        case "dangling": #expect(symlink("missing", source.appendingPathComponent("alias").path) == 0)
        case "hardlink": #expect(link(fixture.root.appendingPathComponent("outside").path, source.appendingPathComponent("alias").path) == 0)
        default: try fixture.file("source/.git", "gitdir: ../other/.git")
        }
        #expect(throws: (any Error).self) { try FlutterAndroidExecution.tree(source) }
        #expect(try String(contentsOf: fixture.root.appendingPathComponent("outside"), encoding: .utf8) == "preserved")
    }

    @Test("changed SDK input is retained and cannot become a successful copy")
    func changedInput() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        try fixture.file("source/tool", "before")
        let original = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        try Data("changed bytes".utf8).write(to: source.appendingPathComponent("tool"))
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.copyTree(source, to: fixture.root.appendingPathComponent("partial"), snapshot: original)
        }
        #expect(try String(contentsOf: source.appendingPathComponent("tool"), encoding: .utf8) == "changed bytes")
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("partial").path))
    }

    @Test("input identity changes are distinct from equal bytes")
    func sameBytesReplacement() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("source/tool", "same")
        let source = fixture.root.appendingPathComponent("source")
        let before = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        try FileManager.default.moveItem(at: source.appendingPathComponent("tool"), to: fixture.root.appendingPathComponent("old-tool"))
        try fixture.file("source/tool", "same")
        #expect(try FlutterAndroidExecution.tree(source) == before.mapValues(\.unbound))
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) != before)
    }

    @Test("after the one content hash, metadata catches rewrites, replacements, permission, link and entry changes without reading bytes",
          arguments: ["rewrite", "replace", "chmod", "directory", "add", "remove", "hardlink", "retarget"])
    func metadataSnapshot(_ change: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        try fixture.file("source/bin/tool", "selected SDK bytes", mode: 0o755)
        try fixture.file("source/bin/unreadable", "never read", mode: 0o000)
        try fixture.file("source/cache/lockfile", "mutable")
        let alias = source.appendingPathComponent("bin/alias")
        #expect(symlink("tool", alias.path) == 0)
        let excluded = ["cache", "bin/.gradle"]
        let before = try FlutterAndroidExecution.nodes(source, excluding: excluded)
        try Data("written by the selected tool".utf8).write(to: source.appendingPathComponent("cache/lockfile"))
        // Like Gradle's cache inside a tracked directory: the parent's own times move, its entries do not.
        try fixture.file("source/bin/.gradle/state", "excluded cache")
        #expect(try FlutterAndroidExecution.nodes(source, excluding: excluded) == before)
        let tool = source.appendingPathComponent("bin/tool")
        switch change {
        case "rewrite":
            // Same size and a restored mtime still move ctime, which an unprivileged process cannot set back.
            var info = stat()
            #expect(lstat(tool.path, &info) == 0)
            let handle = try FileHandle(forWritingTo: tool)
            try handle.write(contentsOf: Data("selected SDK BYTES".utf8))
            try handle.close()
            let times = [info.st_atimespec, info.st_mtimespec]
            #expect(utimensat(AT_FDCWD, tool.path, times, 0) == 0)
        case "replace":
            try FileManager.default.moveItem(at: tool, to: fixture.root.appendingPathComponent("old-tool"))
            try fixture.file("source/bin/tool", "selected SDK bytes", mode: 0o755)
        case "chmod": #expect(chmod(tool.path, 0o700) == 0)
        case "directory": #expect(chmod(source.appendingPathComponent("bin").path, 0o755) == 0)
        case "add": try fixture.file("source/bin/new", "added")
        case "remove": #expect(unlink(alias.path) == 0)
        case "hardlink": #expect(link(tool.path, fixture.root.appendingPathComponent("outside").path) == 0)
        case "retarget":
            #expect(unlink(alias.path) == 0)
            #expect(symlink("unreadable", alias.path) == 0)
        default: Issue.record("unknown change \(change)")
        }
        #expect(try FlutterAndroidExecution.nodes(source, excluding: excluded) != before)
    }

    @Test("a host flutter rewriting the original SDK's lock and engine stamps with the same bytes is not a change; new bytes, a missing or a new file are")
    func originalRewrittenFiles() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        try fixture.file("source/bin/tool", "selected SDK bytes", mode: 0o755)
        try fixture.file("source/bin/cache/lockfile", "")
        try fixture.file("source/bin/cache/engine.stamp", "42d3d75a\n")
        let rewritten = ["bin/cache/lockfile", "bin/cache/engine.stamp", "bin/cache/engine.realm"]
        let (snapshot, content) = try FlutterAndroidExecution.snapshot(source, rewritten: rewritten)
        #expect(snapshot.content == nil)
        #expect(content["bin/cache/engine.stamp"] != nil)
        let lockfile = source.appendingPathComponent("bin/cache/lockfile")
        let stamp = source.appendingPathComponent("bin/cache/engine.stamp")
        // Cache.lock() opens with FileMode.write and update_engine_version.sh echoes the same SHA: both move ctime.
        close(open(lockfile.path, O_WRONLY | O_TRUNC))
        let handle = try FileHandle(forWritingTo: stamp)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("42d3d75a\n".utf8))
        try handle.close()
        #expect(try snapshot.unchanged())
        try fixture.file("source/bin/cache/engine.realm", "\n")
        #expect(try !snapshot.unchanged())
        #expect(unlink(source.appendingPathComponent("bin/cache/engine.realm").path) == 0)
        #expect(try snapshot.unchanged())
        try Data("pid".utf8).write(to: lockfile)
        #expect(try !snapshot.unchanged())
        #expect(unlink(lockfile.path) == 0)
        #expect(try !snapshot.unchanged())
    }

    @Test("cancellation preserves a partial owned copy and original SDK")
    func cancelledCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("source/tool", "original")
        let source = fixture.root.appendingPathComponent("source")
        let before = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        let gate = Gate()
        let task = Task {
            await gate.wait()
            try FlutterAndroidExecution.copyTree(source, to: fixture.root.appendingPathComponent("partial"), snapshot: before)
        }
        task.cancel()
        await gate.release()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) == before)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("partial").path))
    }

    @Test("a private root is removed when its owner is released after use, a failure or a cancelled copy",
          arguments: ["used", "failed", "cancelled"])
    func ownedRootRemoval(_ exit: String) async throws {
        struct Failure: Error {}
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("source/tool", "original")
        let source = fixture.root.appendingPathComponent("source")
        let before = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        let scratch = try fixture.directory("scratch")
        let gate = Gate()
        let task = Task {
            let owner = try FlutterAndroidExecution.OwnedRoot(in: scratch)
            if exit == "cancelled" { await gate.wait() }
            try FlutterAndroidExecution.copyTree(source, to: owner.url.appendingPathComponent("sdk"), snapshot: before)
            #expect(FileManager.default.fileExists(atPath: owner.url.appendingPathComponent("sdk/tool").path))
            if exit == "failed" { throw Failure() }
        }
        switch exit {
        case "used": try await task.value
        case "failed": await #expect(throws: Failure.self) { try await task.value }
        default:
            task.cancel()
            await gate.release()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) == before)
    }

    @Test("a root still owned at process exit is removed by the exit cleanup, and its later release is harmless")
    func exitCleanupRemovesLiveRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        var owner: FlutterAndroidExecution.OwnedRoot? = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        try FlutterAndroidExecution.write(Data("held".utf8), to: try #require(owner?.url).appendingPathComponent("held"))
        FlutterAndroidExecution.OwnedRoot.removeLive()
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
        owner = nil
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    @Test("a released owner leaves a replaced root in place")
    func replacedRootRetained() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        var owner: FlutterAndroidExecution.OwnedRoot? = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        let root = try #require(owner?.url)
        try FileManager.default.moveItem(at: root, to: scratch.appendingPathComponent("moved"))
        #expect(mkdir(root.path, 0o700) == 0)
        owner = nil
        #expect(FileManager.default.fileExists(atPath: root.path))
        #expect(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("moved").path))
    }

    @Test("private roots use the configured scratch, then an attached SSD scratch, then TMPDIR; only private owned directories")
    func scratchSelection() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let chosen = try fixture.directory("chosen")
        let shared = try fixture.directory("shared")
        #expect(chmod(shared.path, 0o777) == 0)
        let ssd = try fixture.directory("ssd")
        let temporary = FileManager.default.temporaryDirectory.path
        #expect(FlutterAndroidExecution.scratchDirectory(["RUNSTIR_SCRATCH_DIR": chosen.path, "DEVSSD_ROOT": ssd.path]).path == chosen.path)
        // A real directory reached through a symbolic ancestor would be refused later by preparedPath.
        let link = fixture.root.appendingPathComponent("link")
        #expect(symlink(fixture.root.path, link.path) == 0)
        for unusable in [shared.path, fixture.root.appendingPathComponent("missing").path, "chosen", "",
                         link.appendingPathComponent("chosen").path] {
            #expect(FlutterAndroidExecution.scratchDirectory(["RUNSTIR_SCRATCH_DIR": unusable]).path == temporary)
        }
        #expect(FlutterAndroidExecution.scratchDirectory(["DEVSSD_ROOT": ssd.path]).path == temporary)
        try fixture.directory("ssd/scratch")
        #expect(FlutterAndroidExecution.scratchDirectory(["DEVSSD_ROOT": ssd.path]).path == ssd.appendingPathComponent("scratch").path)
        #expect(FlutterAndroidExecution.scratchDirectory([:]).path == temporary)
        // `<root>/s` must still fit the child broker's Unix socket address.
        let long = try fixture.directory(String(repeating: "d", count: 80))
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.OwnedRoot(in: long) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: long.path).isEmpty)
        // The length is measured on the physical /private path the root will use, not its /tmp spelling.
        let physical = try fixture.directory(String(repeating: "a", count: 30))
        let alias = URL(fileURLWithPath: "/tmp/" + physical.path.dropFirst("/private/tmp/".count), isDirectory: true)
        let suffix = "/runstir-flutter-android-XXXXXX/s".utf8.count
        try #require(alias.path.utf8.count + suffix < 104 && physical.path.utf8.count + suffix >= 104)
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.OwnedRoot(in: alias) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: physical.path).isEmpty)
    }

    @Test("removal unlinks links inside the root, empties read-only directories and keeps link targets")
    func removalKeepsLinkTargets() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        try fixture.file("protected/input", "preserved")
        let protected = fixture.root.appendingPathComponent("protected")
        let owner = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        #expect(symlink(protected.path, owner.url.appendingPathComponent("directory-link").path) == 0)
        #expect(symlink(protected.appendingPathComponent("input").path, owner.url.appendingPathComponent("file-link").path) == 0)
        let locked = owner.url.appendingPathComponent("sdk/locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FlutterAndroidExecution.write(Data("copied".utf8), to: locked.appendingPathComponent("tool"))
        #expect(chmod(locked.path, 0o555) == 0)
        try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity)
        #expect(!FileManager.default.fileExists(atPath: owner.url.path))
        #expect(try String(contentsOf: protected.appendingPathComponent("input"), encoding: .utf8) == "preserved")
    }

    @Test("a directory a descendant made unopenable is not chmodded by name; the root is kept and reported", arguments: [0o000, 0o300])
    func unopenableDirectoryKeepsRoot(_ mode: Int) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        let owner = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        let closed = owner.url.appendingPathComponent("app/android/build/closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try FlutterAndroidExecution.write(Data("generated".utf8), to: closed.appendingPathComponent("output"))
        try FlutterAndroidExecution.write(Data("generated".utf8), to: owner.url.appendingPathComponent("removable"))
        #expect(chmod(closed.path, mode_t(mode)) == 0)
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity) }
        var info = stat()
        #expect(lstat(closed.path, &info) == 0 && info.st_mode & 0o777 == mode_t(mode))
        #expect(!FileManager.default.fileExists(atPath: owner.url.appendingPathComponent("removable").path))
        #expect(chmod(closed.path, 0o700) == 0)
        try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity)
        #expect(!FileManager.default.fileExists(atPath: owner.url.path))
    }

    @Test("a missing root is quietly done, while a root that cannot be opened is reported and kept")
    func removalReportsUnopenableRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        let owner = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        try FileManager.default.moveItem(at: owner.url, to: scratch.appendingPathComponent("moved"))
        try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity)
        try FlutterAndroidExecution.write(Data("not a directory".utf8), to: owner.url)
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity) }
        #expect(FileManager.default.fileExists(atPath: owner.url.path))
        try FileManager.default.removeItem(at: owner.url)
    }

    @Test("a root that cannot be removed when released stays live for the exit cleanup's retry")
    func failedReleaseRetriedAtExit() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        var owner: FlutterAndroidExecution.OwnedRoot? = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        let root = try #require(owner?.url)
        let pinned = root.appendingPathComponent("pinned")
        try FlutterAndroidExecution.write(Data("still in use".utf8), to: pinned)
        #expect(chflags(pinned.path, UInt32(UF_IMMUTABLE)) == 0)
        owner = nil
        #expect(FileManager.default.fileExists(atPath: pinned.path))
        #expect(chflags(pinned.path, 0) == 0)
        FlutterAndroidExecution.OwnedRoot.removeLive()
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("a very deep tree is removed on a 512 KB worker stack; past the descriptor limit it is kept without a crash")
    func deepTreeRemoval() async throws {
        let marker = "RUNSTIR_FLUTTER_DEEP_TREE_CHILD"
        if ProcessInfo.processInfo.environment[marker] != "1" {
            // Descriptor limits are process-wide, so they change only in a child test process.
            let result = try await Self.rerunAlone("FlutterAndroidExecutionTests/deepTreeRemoval", marker: marker)
            print(result.combinedOutput)
            #expect(result.terminationStatus.isSuccess)
            #expect(result.standardOutput.contains("FlutterAndroidExecutionTests.deepTreeRemoval removed=true kept=true"))
            return
        }
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        func remove(_ owner: FlutterAndroidExecution.OwnedRoot, descriptors: rlim_t) throws -> Bool {
            var limit = rlimit()
            try #require(getrlimit(RLIMIT_NOFILE, &limit) == 0 && limit.rlim_max >= descriptors)
            limit.rlim_cur = descriptors
            try #require(setrlimit(RLIMIT_NOFILE, &limit) == 0)
            // Swift concurrency and Dispatch worker threads, where deinit can run, have 512 KB stacks.
            return Self.onSmallStack { try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity) } == nil
        }
        // Recursive removal overflowed a 512 KB stack from about 600 levels. Deeper trees only cost kernel time:
        // each operation slows with depth (2,000 levels take about 30 s to make and remove).
        let deep = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        try Self.deepTree(under: deep.url, levels: 1_000)
        let removed = try remove(deep, descriptors: 4_096)
        #expect(removed)
        #expect(!FileManager.default.fileExists(atPath: deep.url.path))
        let limited = try FlutterAndroidExecution.OwnedRoot(in: scratch)
        // Deeper than the descriptor limit, but shallow enough not to slow the suites running beside it.
        try Self.deepTree(under: limited.url, levels: 400)
        let kept = try !remove(limited, descriptors: 256)
        #expect(kept)
        #expect(FileManager.default.fileExists(atPath: limited.url.path))
        #expect(try remove(limited, descriptors: 4_096))
        print("FlutterAndroidExecutionTests.deepTreeRemoval removed=\(removed) kept=\(kept)")
    }

    @Test("removal never follows a subdirectory a surviving descendant keeps swapping for a link outside the root")
    func removalIgnoresSwappedLinks() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = try fixture.directory("scratch")
        let protected = try fixture.directory("protected")
        for index in 0..<20 { try fixture.file("protected/input-\(index)", "preserved") }
        for _ in 0..<60 {
            let owner = try FlutterAndroidExecution.OwnedRoot(in: scratch)
            let build = owner.url.appendingPathComponent("app/android/build")
            // The same names as the protected files: a path resolved through the swapped link would hit them.
            try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
            for name in (0..<20).map({ "input-\($0)" }) + (0..<200).map({ "pad-\($0)" }) {
                try FlutterAndroidExecution.write(Data("generated".utf8), to: build.appendingPathComponent(name))
            }
            let swapper = Swapper(directory: build, target: protected)
            swapper.start()
            try? FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity)
            swapper.stop()
            // Whatever the swapper re-created is removed once it has stopped, as the exit cleanup's retry does.
            try FlutterAndroidExecution.removeTree(owner.url, identity: owner.identity)
            #expect(!FileManager.default.fileExists(atPath: owner.url.path))
            for index in 0..<20 {
                #expect(FileManager.default.fileExists(atPath: protected.appendingPathComponent("input-\(index)").path))
            }
        }
    }

    @Test("canonical templates accept version and root name changes, preserving the original bytes", arguments: [false, true])
    func canonicalSettings(_ kotlin: Bool) throws {
        let original = kotlin ? Self.kotlin : Self.groovy
        for version in ["8.11.1", "8.13.2", "8.14.0-rc-1"] {
            let changed = original.replacingOccurrences(of: "8.12.1", with: version)
                + "\nrootProject.name = \"customer app \(version)\"\n"
            let bytes = Data(changed.utf8)
            try FlutterAndroidExecution.validateSettings(bytes)
            #expect(bytes == Data(changed.utf8))
        }
    }

    @Test("additional relative settings logic is rejected before execution", arguments: [
        "apply from: '../other.gradle'", "includeBuild('../other')", "include(':another')",
        "dependencyResolutionManagement { versionCatalogs { create('libs') } }",
        "file('local.properties').text = 'changed'",
    ])
    func customSettings(_ extra: String) {
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.validateSettings(Data((Self.groovy + "\n" + extra).utf8))
        }
    }

    @Test("wrapper selection remains Gradle 8 and rejects ambiguous Java Properties inputs")
    func wrapperSelection() throws {
        for version in ["8.13", "8.14.3"] {
            try FlutterAndroidExecution.validateWrapper("distributionUrl=https\\://services.gradle.org/distributions/gradle-\(version)-all.zip\nnetworkTimeout=10000\n")
        }
        for source in [
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-7.5-all.zip",
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.0-all.zip",
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.13-all.zip\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-9.0-all.zip",
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.13-all.zip\ndistribution\\u0055rl=https\\://services.gradle.org/distributions/gradle-9.0-all.zip",
            "distributionUrl=https\\://services.gradle.org/distributions/\\\ngradle-8.13-all.zip",
        ] {
            #expect(throws: DomainError.self) { try FlutterAndroidExecution.validateWrapper(source) }
        }
    }

    @Test("exclusive private files reject existing files and symlinks without changing targets")
    func exclusiveWrites() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("owned", "existing")
        let existing = fixture.root.appendingPathComponent("owned")
        #expect(symlink("owned", fixture.root.appendingPathComponent("alias").path) == 0)
        for path in [existing, fixture.root.appendingPathComponent("alias")] {
            #expect(throws: DomainError.self) { try FlutterAndroidExecution.write(Data("replace".utf8), to: path) }
        }
        #expect(try String(contentsOf: existing, encoding: .utf8) == "existing")
        let created = fixture.root.appendingPathComponent("new")
        try FlutterAndroidExecution.write(Data("private".utf8), to: created)
        #expect(try FlutterAndroidExecution.entry(created).mode == 0o600)
        #expect(try FlutterAndroidExecution.Identity(fixture.root).uid == getuid())
    }

    @Test("four shadow inputs preserve original local property bytes including escapes and duplicate keys")
    func shadowInputs() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try fixture.directory("selected-app")
        let local = "# user-owned\nflutter.sdk=/selected/sdk\nsdk.dir=/existing/android\nsecret\\ key: preserved\\ value\nflutter.sdk=/last/sdk\n"
        try fixture.file("selected-app/android/settings.gradle", Self.groovy)
        try fixture.file("selected-app/android/gradle.properties", "org.gradle.jvmargs=-Xmx4G\n")
        try fixture.file("selected-app/android/local.properties", local)
        try fixture.file("selected-app/.flutter-plugins-dependencies", "{\"version\":\"3.41.9\",\"plugins\":{\"android\":[]}}")
        let before = try FlutterAndroidExecution.tree(app, bindIdentity: true)
        let owned = try FlutterAndroidExecution.makeRoot(in: fixture.root)
        let settings = try FlutterAndroidExecution.makeShadow(app: app, settingsFile: app.appendingPathComponent("android/settings.gradle"), ownedRoot: owned)
        #expect(try FlutterAndroidExecution.tree(app, bindIdentity: true) == before)
        #expect(try Data(contentsOf: settings) == Data(Self.groovy.utf8))
        #expect(try String(contentsOf: settings.deletingLastPathComponent().appendingPathComponent("local.properties"), encoding: .utf8) == local)
        for file in [settings, settings.deletingLastPathComponent().appendingPathComponent("gradle.properties"),
                     settings.deletingLastPathComponent().appendingPathComponent("local.properties"),
                     settings.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".flutter-plugins-dependencies")] {
            #expect(try FlutterAndroidExecution.entry(file).mode == 0o600)
        }
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.makeShadow(app: app, settingsFile: app.appendingPathComponent("android/settings.gradle"), ownedRoot: owned)
        }
    }

    @Test("preparation's verified no-plugin absence remains absent in the private settings")
    func noPluginMetadataAbsence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation()
        #expect(preparation.checks.contains { $0.id == "android.flutter.generated" && $0.kind == "reuse" })
        let prepared = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        #expect(prepared.metadata == nil)
        let before = try FlutterAndroidExecution.tree(app, bindIdentity: true)
        let owned = try FlutterAndroidExecution.makeRoot(in: fixture.root)
        let settings = try FlutterAndroidExecution.makeShadow(app: app, settingsFile: app.appendingPathComponent("android/settings.gradle"), ownedRoot: owned)
        #expect(!FileManager.default.fileExists(atPath: settings.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".flutter-plugins-dependencies").path))
        #expect(try FlutterAndroidExecution.tree(app, bindIdentity: true) == before)
        try prepared.check()
        try fixture.file("workspace/.flutter-plugins-dependencies", "unexpected new metadata")
        #expect(throws: DomainError.self) { try prepared.check() }
        #expect(try String(contentsOf: app.appendingPathComponent(".flutter-plugins-dependencies"), encoding: .utf8) == "unexpected new metadata")
    }

    @Test("reachable plugin metadata failure is not reclassified as no-plugin absence")
    func missingReachablePlugin() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation(reachablePlugin: true)
        #expect(preparation.checks.contains { $0.id == "android.flutter.generated" && $0.kind != "reuse" })
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        }
    }

    @Test("deleting reachable-plugin metadata after successful preparation rejects stale reuse")
    func deletedPreparedPluginMetadata() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation(reachablePlugin: true, metadataForPlugin: true)
        #expect(preparation.checks.contains { $0.id == "android.flutter.generated" && $0.kind == "reuse" })
        let prepared = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        let metadata = app.appendingPathComponent(".flutter-plugins-dependencies")
        #expect(prepared.metadata?.path == metadata.path)
        let unchanged = try FlutterAndroidExecution.tree(fixture.root, excluding: ["workspace/.flutter-plugins-dependencies"], bindIdentity: true)
        try FileManager.default.removeItem(at: metadata)
        #expect(throws: DomainError.self) { try prepared.check() }
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        }
        #expect(!FileManager.default.fileExists(atPath: metadata.path))
        #expect(try FlutterAndroidExecution.tree(fixture.root, bindIdentity: true) == unchanged)
    }

    @Test("workspace member uses shared root lock/config and preserves sibling workspace inputs")
    func sharedWorkspaceInputs() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation(member: true)
        let workspace = fixture.root.appendingPathComponent("workspace")
        let lockfile = workspace.appendingPathComponent("pubspec.lock")
        let config = workspace.appendingPathComponent(".dart_tool/package_config.json")
        let shared = workspace.appendingPathComponent("packages/shared/lib/shared.dart")
        let prepared = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation,
            trackedFiles: [lockfile, shared])
        for file in [lockfile, config, shared] { #expect(prepared.files.keys.contains { $0.path == file.path }) }
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("pubspec.lock").path))
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent(".dart_tool/package_config.json").path))
        try prepared.check()
        try Data("changed root lock preserved".utf8).write(to: lockfile)
        #expect(throws: DomainError.self) { try prepared.check() }
        #expect(try String(contentsOf: lockfile, encoding: .utf8) == "changed root lock preserved")
    }

    @Test("workspace member's newly introduced stray lock remains a migration failure")
    func strayMemberLock() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation(member: true)
        let prepared = try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        try fixture.file("workspace/apps/client/pubspec.lock", "user lock retained")
        #expect(throws: DomainError.self) { try prepared.check() }
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.preparedInputs(app: app, preparation: preparation, trackedFiles: [])
        }
        #expect(try String(contentsOf: app.appendingPathComponent("pubspec.lock"), encoding: .utf8) == "user lock retained")
    }

    @Test("prepared private TMP aliases bind the same physical app while custom aliases are rejected")
    func preparedPathAliases() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (app, preparation) = try await fixture.preparation()
        let tmpAlias = URL(fileURLWithPath: app.path.replacingOccurrences(of: "/private/tmp/", with: "/tmp/"))
        let prepared = try FlutterAndroidExecution.preparedInputs(app: tmpAlias, preparation: preparation, trackedFiles: [])
        #expect(prepared.entrypoint.path == app.appendingPathComponent("lib/main.dart").path)
        #expect(symlink("workspace", fixture.root.appendingPathComponent("custom-alias").path) == 0)
        let custom = fixture.root.appendingPathComponent("custom-alias")
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.preparedInputs(app: custom, preparation: preparation, trackedFiles: [])
        }
        #expect(throws: DomainError.self) { try FlutterAndroidExecution.makeRoot(in: custom) }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: custom.path) == "workspace")
    }

    @Test("a directory URL spelling cannot turn the whole private SDK root into a write exception")
    func wholeRootException() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let view = try fixture.directory("view")
        let samePath = URL(fileURLWithPath: view.path, isDirectory: false)
        #expect(throws: DomainError.self) {
            try FlutterAndroidExecution.parentPolicy(protected: [], privateRoot: view, writable: [samePath])
        }
    }

    @Test("parent policy inventory stays out of command descriptions and timeout diagnostics")
    func privateParentPolicy() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let inventory = "/private-source-inventory/customer-secret.swift"
        try fixture.file("parent.sb", "(version 1)(allow default)(deny file-write* (literal \"\(inventory)\"))")
        let original = ProcessCommand("/selected/android/gradlew", ["help", "--offline"],
            environment: ["JAVA_HOME": "/selected/jdk"], workingDirectory: fixture.root,
            timeout: .seconds(5), output: .streamed(to: fixture.root.appendingPathComponent("output.log")))
        let wrapped = try FlutterAndroidExecution.policyCommand(original, file: fixture.root.appendingPathComponent("parent.sb"))
        #expect(wrapped.executable == "/usr/bin/sandbox-exec")
        #expect(Array(wrapped.arguments.prefix(2)) == ["-f", fixture.root.appendingPathComponent("parent.sb").path])
        #expect(!wrapped.description.contains(inventory))
        #expect(!wrapped.description.contains("deny file-write"))
        let error = ProcessError.timedOut(command: wrapped.description, timeout: .seconds(5))
        #expect(!String(describing: error).contains(inventory))
        #expect(wrapped.environment == original.environment)
        #expect(wrapped.workingDirectory == original.workingDirectory)
        #expect(wrapped.timeout == original.timeout)
        #expect(wrapped.output == original.output)
    }

    @Test("workspace generated parent can be created while member package config remains absent")
    func workspaceGeneratedParent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = try fixture.directory("app")
        let sdk = try fixture.directory("sdk")
        let absentConfig = app.appendingPathComponent(".dart_tool/package_config.json")
        let output = app.appendingPathComponent(".dart_tool/flutter_build")
        let profile = try FlutterAndroidExecution.childPolicy(protected: [absentConfig], sdk: sdk, writable: [output])
        let generated = try await fixture.run(profile: profile,
            script: "/bin/mkdir -p \"$1/app/.dart_tool/flutter_build\" && printf generated > \"$1/app/.dart_tool/flutter_build/artifact\"")
        #expect(generated.terminationStatus.isSuccess)
        let stray = try await fixture.run(profile: profile, script: "printf stray > \"$1/app/.dart_tool/package_config.json\"")
        #expect(!stray.terminationStatus.isSuccess)
        #expect(!FileManager.default.fileExists(atPath: absentConfig.path))
    }

    @Test("child sandbox allows selected output and cache lock while refusing source, artifact and ancestor mutation")
    func childSandbox() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        let sdk = try fixture.directory("view")
        let output = try fixture.directory("output")
        try fixture.file("source/lock", "source lock")
        try fixture.file("view/bin/cache/artifacts/engine", "engine")
        try fixture.file("view/bin/cache/lockfile", "old lock")
        let before = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        let engine = try FlutterAndroidExecution.entry(sdk.appendingPathComponent("bin/cache/artifacts/engine"), bindIdentity: true)
        let profile = try FlutterAndroidExecution.childPolicy(protected: [source], sdk: sdk, writable: [output])
        for script in [
            "printf changed > \"$1/source/lock\"",
            "printf changed > \"$1/view/bin/cache/artifacts/engine\"",
            "/bin/mv \"$1/source\" \"$1/moved\"",
            "/bin/mv \"$1/view/bin\" \"$1/output/stolen\"",
            "/bin/ln \"$1/source/lock\" \"$1/output/hardlink\"",
        ] {
            let result = try await fixture.run(profile: profile, script: script)
            #expect(!result.terminationStatus.isSuccess)
        }
        let accepted = try await fixture.run(profile: profile,
            script: "printf output > \"$1/output/generated\" && printf locked > \"$1/view/bin/cache/lockfile\"")
        #expect(accepted.terminationStatus.isSuccess)
        #expect(try String(contentsOf: output.appendingPathComponent("generated"), encoding: .utf8) == "output")
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) == before)
        #expect(try FlutterAndroidExecution.entry(sdk.appendingPathComponent("bin/cache/artifacts/engine"), bindIdentity: true) == engine)
    }

    @Test("parent sandbox permits private Gradle and Kotlin generated files and protects adjacent inputs")
    func parentSandbox() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.directory("source")
        let view = try fixture.directory("view")
        let cache = try fixture.directory("view/gradle-cache")
        try fixture.directory("view/app/android")
        try fixture.directory("view/sdk/packages/flutter_tools/gradle")
        try fixture.directory("ordinary-cache")
        try fixture.file("source/file", "source")
        try fixture.file("view/tool", "tool")
        try fixture.file("view/sdk/packages/flutter_tools/gradle/src/main/plugin.kt", "plugin source")
        let before = try FlutterAndroidExecution.tree(source, bindIdentity: true)
        let profile = try FlutterAndroidExecution.parentPolicy(protected: [source], privateRoot: view, writable: [cache])
        for script in ["printf bad > \"$1/source/file\"", "printf bad > \"$1/view/tool\"",
                       "printf bad > \"$1/view/app/android/local.properties\"",
                       "/bin/mkdir -p \"$1/view/app/android/.gradle-other/8.14/fileHashes\"",
                       "/bin/mkdir -p \"$1/view/app/android/build-other/reports\"",
                       "/bin/mkdir -p \"$1/view/sdk/packages/flutter_tools/gradle/.kotlin-other/sessions\"",
                       "printf bad > \"$1/view/sdk/packages/flutter_tools/gradle/src/main/plugin.kt\"",
                       "/bin/mv \"$1\" \"$1-moved\""] {
            #expect(try await !fixture.run(profile: profile, script: script).terminationStatus.isSuccess)
        }
        let accepted = try await fixture.run(profile: profile,
            script: "/bin/mkdir -p \"$1/view/app/android/.gradle/8.14/fileHashes\" && printf project-cache > \"$1/view/app/android/.gradle/8.14/fileHashes/cache.bin\" && printf compiled > \"$1/view/gradle-cache/output\" && printf dependency > \"$1/ordinary-cache/dependency\"")
        #expect(accepted.terminationStatus.isSuccess, Comment(rawValue: accepted.combinedOutput))
        if accepted.terminationStatus.isSuccess {
            #expect(try String(contentsOf: view.appendingPathComponent("app/android/.gradle/8.14/fileHashes/cache.bin"), encoding: .utf8) == "project-cache")
        }
        for relative in ["sdk/packages/flutter_tools/gradle/.kotlin/sessions", "app/android/build/reports/problems"] {
            let generated = try await fixture.run(profile: profile,
                script: "/bin/mkdir -p \"$1/view/\(relative)\" && printf generated > \"$1/view/\(relative)/output\"")
            #expect(generated.terminationStatus.isSuccess, Comment(rawValue: generated.combinedOutput))
            if generated.terminationStatus.isSuccess {
                #expect(try String(contentsOf: view.appendingPathComponent(relative + "/output"), encoding: .utf8) == "generated")
            }
        }
        #expect(try FlutterAndroidExecution.tree(source, bindIdentity: true) == before)
        #expect(try String(contentsOf: view.appendingPathComponent("tool"), encoding: .utf8) == "tool")
        #expect(try String(contentsOf: view.appendingPathComponent("sdk/packages/flutter_tools/gradle/src/main/plugin.kt"), encoding: .utf8) == "plugin source")
    }

    @Test("child network denial is observed against an open owned loopback listener")
    func childNetwork() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sdk = try fixture.directory("sdk")
        let output = try fixture.directory("output")
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        #expect(descriptor >= 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        #expect(bound == 0)
        #expect(listen(descriptor, 4) == 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let queried = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        #expect(queried == 0)
        let port = UInt16(bigEndian: address.sin_port)
        let runner = SystemProcessRunner(environment: ["PATH": "/usr/bin:/bin"], workingDirectory: fixture.root)
        let baseline = try await runner.run(ProcessCommand("/usr/bin/nc", ["-z", "-w", "1", "127.0.0.1", String(port)], timeout: .seconds(60)))
        #expect(baseline.terminationStatus.isSuccess)
        let profile = try FlutterAndroidExecution.childPolicy(protected: [], sdk: sdk, writable: [output])
        let rejected = try await runner.run(ProcessCommand("/usr/bin/sandbox-exec",
            ["-p", profile, "/usr/bin/nc", "-z", "-w", "1", "127.0.0.1", String(port)], timeout: .seconds(60)))
        #expect(!rejected.terminationStatus.isSuccess)
        let after = try await runner.run(ProcessCommand("/usr/bin/nc", ["-z", "-w", "1", "127.0.0.1", String(port)], timeout: .seconds(60)))
        #expect(after.terminationStatus.isSuccess)
        print("FlutterAndroidExecutionTests.childNetwork before=\(baseline.terminationStatus) rejected=\(rejected.terminationStatus) after=\(after.terminationStatus)")
    }

    private static let groovy = #"""
    pluginManagement {
        def flutterSdkPath = {
            def properties = new Properties()
            file("local.properties").withInputStream { properties.load(it) }
            def flutterSdkPath = properties.getProperty("flutter.sdk")
            assert flutterSdkPath != null, "flutter.sdk not set in local.properties"
            return flutterSdkPath
        }()
        includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")
        repositories { google(); mavenCentral(); gradlePluginPortal() }
    }
    plugins {
        id "dev.flutter.flutter-plugin-loader" version "1.0.0"
        id "com.android.application" version "8.12.1" apply false
        id "org.jetbrains.kotlin.android" version "2.2.0" apply false
    }
    include ":app"
    """#.replacingOccurrences(of: ";", with: "")

    private static let kotlin = #"""
    pluginManagement {
        val flutterSdkPath = run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }
        includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")
        repositories { google(); mavenCentral(); gradlePluginPortal() }
    }
    plugins {
        id("dev.flutter.flutter-plugin-loader") version "1.0.0"
        id("com.android.application") version "8.12.1" apply false
        id("org.jetbrains.kotlin.android") version "2.2.0" apply false
    }
    include(":app")
    """#.replacingOccurrences(of: ";", with: "")

    private static func physicalFootprint() throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        try #require(result == KERN_SUCCESS)
        return info.phys_footprint
    }

    private struct Fixture: Sendable {
        let root: URL
        let identity: FlutterAndroidExecution.Identity
        init() throws {
            root = try FlutterAndroidExecution.makeRoot(in: URL(fileURLWithPath: "/private/tmp", isDirectory: true))
            identity = try FlutterAndroidExecution.Identity(root)
        }
        @discardableResult func directory(_ relative: String) throws -> URL {
            let path = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return path
        }
        func file(_ relative: String, _ contents: String, mode: mode_t = 0o600) throws {
            let path = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FlutterAndroidExecution.write(Data(contents.utf8), to: path, mode: mode)
        }
        /// The full suite can delay delivery of an exit past a short deadline, and a refused write that exits
        /// nonzero is then reported as a timeout. No caller tests the deadline.
        func run(profile: String, script: String) async throws -> ProcessResult {
            try await SystemProcessRunner(environment: ["PATH": "/usr/bin:/bin"], workingDirectory: root).run(
                ProcessCommand("/usr/bin/sandbox-exec", ["-p", profile, "/bin/sh", "-c", script, "fixture", root.path], timeout: .seconds(60)))
        }
        func preparation(member: Bool = false, reachablePlugin: Bool = false, metadataForPlugin: Bool = false) async throws -> (URL, FlutterPreparation) {
            let workspace = try directory("workspace")
            try directory("workspace/.git")
            try directory("home")
            let appRelative = member ? "workspace/apps/client" : "workspace"
            let app = root.appendingPathComponent(appRelative)
            let appName = member ? "client" : "example"
            let sdk = try directory("sdk")
            let version = #"{"frameworkVersion":"3.41.9","channel":"stable","dartSdkVersion":"3.11.5","frameworkRevision":"00b0c91f06209d9e4a41f71b7a512d6eb3b9c694"}"#
            for (relative, contents) in [
                ("bin/cache/flutter.version.json", version), ("bin/cache/dart-sdk/version", "3.11.5\n"),
                ("bin/cache/flutter_tools.snapshot", "fixture snapshot"), ("bin/flutter", "fixture wrapper; never execute"),
                ("packages/flutter/pubspec.yaml", "name: flutter\ndependencies: {}\n"),
                ("bin/cache/artifacts/engine/android-arm64/flutter.jar", "fixture engine marker"),
            ] { try file("sdk/" + relative, contents, mode: relative == "bin/flutter" ? 0o700 : 0o600) }
            try directory("sdk/bin/cache/dart-sdk/bin")
            try FlutterAndroidExecution.write(Data([0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1]),
                to: sdk.appendingPathComponent("bin/cache/dart-sdk/bin/dart"), mode: 0o700)
            let manifest = "environment:\n  sdk: ^3.6.0\ndependencies:\n  flutter:\n    sdk: flutter\n"
            var appManifest = "name: \(appName)\n" + (member ? "resolution: workspace\n" : "") + manifest
            if member { appManifest += "  shared:\n    path: ../../packages/shared\n" }
            if reachablePlugin { appManifest += "  fixture_plugin:\n    path: ../plugin\n" }
            try file(appRelative + "/pubspec.yaml", appManifest)
            if member {
                try file("workspace/pubspec.yaml", "name: example\n" + manifest + "workspace:\n  - apps/client\n  - packages/shared\n")
                try file("workspace/packages/shared/pubspec.yaml", "name: shared\nresolution: workspace\nenvironment:\n  sdk: ^3.6.0\ndependencies: {}\n")
                try file("workspace/packages/shared/lib/shared.dart", "void shared() {}\n")
            }
            try file("workspace/pubspec.lock", "packages: {}\n")
            try file(appRelative + "/lib/main.dart", "void main() {}\n")
            try file(appRelative + "/android/settings.gradle", FlutterAndroidExecutionTests.groovy)
            try file(appRelative + "/android/gradle.properties", "org.gradle.jvmargs=-Xmx2G\n")
            try file(appRelative + "/android/local.properties", "flutter.sdk=\(sdk.path)\n")
            var packages: [(String, URL)] = [("example", workspace)]
            if member { packages += [("client", app), ("shared", root.appendingPathComponent("workspace/packages/shared"))] }
            var configured = packages + [("flutter", sdk.appendingPathComponent("packages/flutter"))]
            if reachablePlugin {
                try file("plugin/pubspec.yaml", "name: fixture_plugin\ndependencies: {}\nflutter:\n  plugin:\n    platforms:\n      android:\n        pluginClass: FixturePlugin\n")
                configured.append(("fixture_plugin", root.appendingPathComponent("plugin")))
                if metadataForPlugin {
                    let metadata = try JSONSerialization.data(withJSONObject: ["version": "3.41.9", "plugins": [
                        "android": [["name": "fixture_plugin", "path": root.appendingPathComponent("plugin").path,
                                     "native_build": true, "shared_darwin_source": false] as [String: Any]],
                        "ios": []
                    ]] as [String: Any])
                    try FlutterAndroidExecution.write(metadata, to: app.appendingPathComponent(".flutter-plugins-dependencies"))
                }
            }
            let config = try JSONSerialization.data(withJSONObject: ["configVersion": 2,
                "packages": configured.map { ["name": $0.0, "rootUri": $0.1.absoluteString] }])
            let graph = try JSONSerialization.data(withJSONObject: ["configVersion": 1, "roots": packages.map { $0.0 },
                "packages": configured.map { pair -> [String: Any] in
                    let name = pair.0
                    var dependencies = ["example", "client"].contains(name) ? ["flutter"] : []
                    if name == "client" { dependencies.append("shared") }
                    if name == appName && reachablePlugin { dependencies.append("fixture_plugin") }
                    return ["name": name, "dependencies": dependencies, "devDependencies": []]
                }])
            try directory("workspace/.dart_tool")
            try FlutterAndroidExecution.write(config, to: workspace.appendingPathComponent(".dart_tool/package_config.json"))
            try FlutterAndroidExecution.write(graph, to: workspace.appendingPathComponent(".dart_tool/package_graph.json"))
            let resolver = try JSONSerialization.data(withJSONObject: ["packages": packages.map { ["path": $0.1.path] }])
            let command = sdk.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent("bin/cache/dart-sdk/bin/dart").path + " pub --suppress-analytics workspace list --json"
            let runner = FakeProcessRunner(responses: [
                FlutterRelease.command.description: .ok(String(decoding: try FlutterFixture.releaseMetadata(), as: UTF8.self)),
                command: .ok(String(decoding: resolver, as: UTF8.self)),
            ])
            let preparation = try await FlutterPreparation.inspect(directory: app,
                environment: ["HOME": root.appendingPathComponent("home").path, "FLUTTER_ROOT": sdk.path],
                runner: runner, installationRoot: root.appendingPathComponent("managed"))
            return (app, preparation)
        }
        func remove() {
            // The fixture owns this exclusive root; no product SDK is ever read or removed.
            guard (try? FlutterAndroidExecution.Identity(root)) == identity else { return }
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Re-runs one test alone in a child test process, marked by `marker`.
    private static func rerunAlone(_ test: String, marker: String) async throws -> ProcessResult {
        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        let length = path.withUnsafeMutableBytes { proc_pidpath(getpid(), $0.baseAddress, UInt32($0.count)) }
        try #require(length > 0)
        let executable = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var arguments = ["--testing-library", "swift-testing", "--no-parallel", "--filter", test]
        if URL(fileURLWithPath: executable).lastPathComponent == "swiftpm-testing-helper" {
            let index = try #require(CommandLine.arguments.firstIndex(of: "--test-bundle-path"))
            try #require(index + 1 < CommandLine.arguments.count)
            let bundle = CommandLine.arguments[index + 1]
            arguments.insert(contentsOf: ["--test-bundle-path", bundle, bundle], at: 0)
        }
        return try await SystemProcessRunner().run(ProcessCommand(executable, arguments,
            environment: [marker: "1"], timeout: .seconds(60)))
    }

    /// `levels` nested directories, made through descriptors since the path outgrows PATH_MAX.
    private static func deepTree(under root: URL, levels: Int) throws {
        var directory = open(root.path, O_RDONLY | O_DIRECTORY)
        try #require(directory >= 0)
        for _ in 0..<levels {
            let made = mkdirat(directory, "d", 0o700) == 0
            let next = made ? openat(directory, "d", O_RDONLY | O_DIRECTORY | O_NOFOLLOW) : -1
            close(directory)
            try #require(next >= 0)
            directory = next
        }
        let leaf = openat(directory, "leaf", O_WRONLY | O_CREAT | O_EXCL, 0o600)
        close(directory)
        try #require(leaf >= 0)
        close(leaf)
    }

    private static func onSmallStack(_ body: @escaping @Sendable () throws -> Void) -> (any Error)? {
        final class Outcome: @unchecked Sendable { var error: (any Error)? }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do { try body() } catch { outcome.error = error }
            done.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        done.wait()
        return outcome.error
    }

    /// Repeatedly swaps `directory` for a link to `target` and back, like a surviving sandboxed descendant.
    private final class Swapper: @unchecked Sendable {
        let directory: URL
        let target: URL
        private let lock = NSLock()
        private var stopped = false
        private let done = DispatchSemaphore(value: 0)
        init(directory: URL, target: URL) { self.directory = directory; self.target = target }
        func start() {
            Thread {
                let real = self.directory.path + ".real"
                while !self.lock.withLock({ self.stopped }) {
                    guard rename(self.directory.path, real) == 0 else { continue }
                    _ = symlink(self.target.path, self.directory.path)
                    _ = unlink(self.directory.path)
                    _ = rename(real, self.directory.path)
                }
                self.done.signal()
            }.start()
        }
        func stop() {
            lock.withLock { stopped = true }
            done.wait()
        }
    }

    private actor Gate {
        var continuation: CheckedContinuation<Void, Never>?
        var released = false
        func wait() async {
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { released = true; continuation?.resume(); continuation = nil }
    }
}
