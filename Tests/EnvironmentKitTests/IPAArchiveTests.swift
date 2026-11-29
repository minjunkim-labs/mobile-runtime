import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("IPA extraction validates every archive entry before writing")
struct IPAArchiveTests {
    @Test("one Payload app keeps its bytes, modes and inner links; entries outside Payload stay unextracted")
    func extractsPayloadApp() throws {
        let repo = try FixtureRepo()
        let ipa = try repo.ipa([
            .directory("Payload/"), .directory("Payload/X.app/", mode: 0o750), .directory("Payload/X.app/Frameworks/", mode: 0o750),
            .file("Payload/X.app/Info.plist", "plist bytes", deflate: true),
            .file("Payload/X.app/X", "executable", mode: 0o755),
            { var tool = TestZip.Entry.file("Payload/X.app/Tool", "macOS-made", mode: 0o750); tool.madeBy = 0x1314; return tool }(),
            // ditto stores UTF-8 names without the UTF-8 flag.
            { var image = TestZip.Entry.file("Payload/X.app/이미지.png", "image"); image.flags = 0; return image }(),
            .file("Payload/X.app/Frameworks/F.framework/F", "framework", deflate: true),
            .link("Payload/X.app/Current", "Frameworks/F.framework/F"),
            .file("Symbols/X.symbols", "outside payload"),
        ])
        let before = try Data(contentsOf: ipa)
        let app = try IPAArchive.extract(ipa, into: repo.url("out"))

        #expect(app.path == repo.url("out/Payload/X.app").path)
        #expect(try String(contentsOf: app.appendingPathComponent("Info.plist"), encoding: .utf8) == "plist bytes")
        #expect(try String(contentsOf: app.appendingPathComponent("Current"), encoding: .utf8) == "framework")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: app.appendingPathComponent("Current").path) == "Frameworks/F.framework/F")
        let mode = try FileManager.default.attributesOfItem(atPath: app.appendingPathComponent("X").path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
        // Writing into a directory keeps its archived mode.
        for directory in [app, app.appendingPathComponent("Frameworks")] {
            #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o750)
        }
        let macOSMode = try FileManager.default.attributesOfItem(atPath: app.appendingPathComponent("Tool").path)[.posixPermissions] as? Int
        #expect(macOSMode == 0o750)
        let root = try FileManager.default.attributesOfItem(atPath: repo.url("out").path)[.posixPermissions] as? Int
        #expect(root == 0o700)
        #expect(try String(contentsOf: app.appendingPathComponent("이미지.png"), encoding: .utf8) == "image")
        #expect(!FileManager.default.fileExists(atPath: repo.url("out/Symbols").path))
        #expect(try Data(contentsOf: ipa) == before)
    }

    @Test("a name the volume merges with an extracted link is refused even when the collision key keeps them apart")
    func volumeCollision() throws {
        let repo = try FixtureRepo()
        let probe = try repo.directory("probe")
        try Data().write(to: probe.appendingPathComponent("\u{1C80}"))
        // A case-sensitive volume keeps both names apart, so nothing collides there.
        guard FileManager.default.fileExists(atPath: probe.appendingPathComponent("\u{0412}").path) else { return }
        let app = "Payload/X.app/"
        let ipa = try repo.ipa([.file(app + "Info.plist", "plist"), .directory(app + "t/"),
                                .link(app + "\u{0412}", "t"), .link(app + "\u{1C80}/escape", "../t")])
        let error = #expect(throws: DomainError.self) { try IPAArchive.extract(ipa, into: repo.url("out")) }
        #expect(error?.message.contains("collid") == true, "\(error?.message ?? "no error")")
        #expect(!FileManager.default.fileExists(atPath: repo.url("out/Payload/X.app/t/escape").path))
    }

    @Test("unsafe or ambiguous archives are rejected without writing outside the extraction root", arguments: [
        "traversal", "absolute", "backslash", "escaping-link", "absolute-link", "chained-escape", "duplicate", "case-collision",
        "below-link", "below-file", "two-apps", "no-app", "payload-extra", "app-is-link", "special-file", "encrypted",
        "lying-size", "oversized", "overlap", "crc", "not-zip", "zip64", "name-mismatch", "unsupported-method",
        "control-character", "colon", "payload-case", "local-size", "too-deep", "byte-order-mark",
        "stored-size-mismatch", "encrypted-strong", "encrypted-masked", "link-too-long", "name-too-long", "component-too-long",
        "dot-component", "empty-component", "regular-with-slash", "link-with-slash", "empty-app", "app-is-file", "dot-app",
        "directory-trailing-data", "directory-gap", "directory-too-large", "multi-part", "zip64-locator", "trailing-bytes",
    ])
    func rejected(_ defect: String) throws {
        let repo = try FixtureRepo()
        let app = "Payload/X.app/"
        var entries: [TestZip.Entry] = [.file(app + "Info.plist", "plist")]
        var layout = TestZip.Layout()
        switch defect {
        case "traversal": entries.append(.file(app + "../../../escaped", "x"))
        case "absolute": entries.append(.file("/tmp/escaped", "x"))
        case "backslash": entries.append(.file(app + "..\\..\\escaped", "x"))
        case "escaping-link": entries.append(.link(app + "link", "../../../escaped"))
        case "absolute-link": entries.append(.link(app + "link", repo.url("escaped").path))
        case "chained-escape":
            // Each link stays inside lexically; resolving the chain leaves the app.
            entries += [.directory(app + "t/"), .link(app + "d1/d2/d3/d4/L1", "../../../../t"),
                        .link(app + "L2", "d1/d2/d3/d4/L1/../../../escaped")]
        case "duplicate": entries.append(.file(app + "Info.plist", "second"))
        case "case-collision": entries.append(.file(app + "info.PLIST", "second"))
        case "below-link": entries += [.link(app + "dir", "Frameworks"), .file(app + "dir/x", "x")]
        case "below-file": entries.append(.file(app + "Info.plist/x", "x"))
        case "two-apps": entries.append(.file("Payload/Y.app/Info.plist", "plist"))
        case "no-app": entries = [.directory("Payload/"), .file("Other/X.app/Info.plist", "plist")]
        case "payload-extra": entries.append(.file("Payload/.DS_Store", "x"))
        case "app-is-link": entries = [.link("Payload/X.app", "../Other.app")]
        case "special-file": entries.append(.file(app + "fifo", "", mode: 0o010_644))
        case "encrypted": entries[0].flags |= 0x1
        case "lying-size": entries[0] = .file(app + "Info.plist", String(repeating: "A", count: 100_000), deflate: true); entries[0].declaredSize = 10
        case "oversized":
            for index in 0..<3 { var entry = TestZip.Entry.file(app + "big\(index)", "x"); entry.declaredSize = 0xFFFF_FFF0; entry.declaredCompressed = 0xFFFF_FFF0; entries.append(entry) }
        case "overlap": entries[0].declaredCompressed = 200; entries[0].declaredSize = 200; entries.append(.file(app + "next", String(repeating: "B", count: 300)))
        case "crc": entries[0].crc = 0xDEAD_BEEF
        case "not-zip": layout.raw = Data("not a zip archive".utf8)
        case "zip64": layout.entryCount = 0xFFFF
        case "name-mismatch": entries[0].localName = app + "Other.plist"
        case "unsupported-method": entries[0].method = 12
        case "control-character": entries.append(.file(app + "\u{1b}[2J", "x"))
        case "colon": entries.append(.file(app + "a:b", "x"))
        case "payload-case": entries.append(.file("payload/Y.app/Info.plist", "plist"))
        case "local-size": entries[0].localSize = 1
        case "byte-order-mark": entries.append(.file("\u{FEFF}" + app + "bom", "x"))
        case "too-deep": entries.append(.file(app + Array(repeating: "d", count: 70).joined(separator: "/"), "x"))
        case "stored-size-mismatch": entries[0].declaredCompressed = 3
        case "encrypted-strong": entries[0].flags |= 0x40
        case "encrypted-masked": entries[0].flags |= 0x2000
        case "link-too-long": entries.append(.link(app + "long", String(repeating: "a", count: 1_025)))
        case "name-too-long": entries.append(.file(app + (0..<5).map { _ in String(repeating: "a", count: 250) }.joined(separator: "/"), "x"))
        case "component-too-long": entries.append(.file(app + String(repeating: "a", count: 256), "x"))
        case "dot-component": entries.append(.file(app + "./x", "x"))
        case "empty-component": entries.append(.file(app + "a//b", "x"))
        case "regular-with-slash": entries.append(.file(app + "dir/", ""))
        case "link-with-slash": entries.append(.link(app + "link/", "Info.plist"))
        case "empty-app": entries = [.directory("Payload/"), .directory(app)]
        case "app-is-file": entries = [.file("Payload/X.app", "x")]
        case "dot-app": entries = [.file("Payload/.app/Info.plist", "plist")]
        case "directory-trailing-data":
            layout.raw = try TestZip.patchingEnd(entries) { data, end in
                let size = data.u32(at: end + 12)
                data.insert(contentsOf: [0, 0, 0, 0], at: end)
                data.poke(size + 4, at: end + 4 + 12)
            }
        case "directory-gap":
            layout.raw = try TestZip.patchingEnd(entries) { data, end in data.poke(data.u32(at: end + 16) + 1, at: end + 16) }
        case "directory-too-large":
            layout.raw = try TestZip.patchingEnd(entries) { data, end in data.poke(UInt32(70_000_000), at: end + 12) }
        case "multi-part":
            layout.raw = try TestZip.patchingEnd(entries) { data, end in data.poke(UInt16(1), at: end + 4) }
        case "zip64-locator":
            layout.raw = try TestZip.patchingEnd(entries) { data, end in
                var locator = Data()
                locator.le(UInt32(0x0706_4b50))
                locator.append(Data(count: 16))
                data.insert(contentsOf: locator, at: end)
            }
        case "trailing-bytes":
            layout.raw = try TestZip.patchingEnd(entries) { data, _ in data.append(contentsOf: [0, 0, 0, 0]) }
        default: Issue.record("unknown defect \(defect)")
        }
        let ipa = try repo.ipa(entries, layout: layout)
        let before = try Data(contentsOf: ipa)
        let error = #expect(throws: DomainError.self) { try IPAArchive.extract(ipa, into: repo.url("out")) }
        let reason = [
            "traversal": "absolute, escaping or malformed", "absolute": "absolute, escaping or malformed",
            "backslash": "absolute, escaping or malformed", "control-character": "absolute, escaping or malformed",
            "colon": "absolute, escaping or malformed", "escaping-link": "escaping symbolic link",
            "absolute-link": "escaping symbolic link", "chained-escape": "escaping or dangling symbolic link",
            "duplicate": "colliding", "case-collision": "colliding", "below-link": "below a file or link",
            "below-file": "below a file or link", "two-apps": "exactly one .app", "no-app": "no Payload",
            "payload-extra": "exactly one .app", "app-is-link": "not a directory", "special-file": "special",
            "encrypted": "encrypted", "lying-size": "past its declared size", "oversized": "extraction limit",
            "overlap": "overlap", "crc": "CRC", "not-zip": "not a complete zip", "zip64": "ZIP64",
            "name-mismatch": "local header", "unsupported-method": "unsupported compression",
            "payload-case": "ambiguous payload", "local-size": "local header", "too-deep": "absolute, escaping or malformed", "byte-order-mark": "not exact UTF-8",
            "stored-size-mismatch": "stored entry sizes disagree", "encrypted-strong": "encrypted", "encrypted-masked": "encrypted",
            "link-too-long": "too long", "name-too-long": "absolute, escaping or malformed",
            "component-too-long": "absolute, escaping or malformed", "dot-component": "absolute, escaping or malformed",
            "empty-component": "absolute, escaping or malformed", "regular-with-slash": "special", "link-with-slash": "special",
            "empty-app": "not a directory with contents", "app-is-file": "not a directory with contents", "dot-app": "exactly one .app",
            "directory-trailing-data": "trailing data", "directory-gap": "does not end at its end record",
            "directory-too-large": "directory data", "multi-part": "ZIP64", "zip64-locator": "ZIP64", "trailing-bytes": "not a complete zip",
        ][defect]
        #expect(reason != nil && error?.message.contains(reason!) == true, "\(defect): \(error?.message ?? "no error")")
        #expect(!FileManager.default.fileExists(atPath: repo.url("escaped").path))
        #expect(!FileManager.default.fileExists(atPath: "/tmp/escaped"))
        #expect(try Data(contentsOf: ipa) == before)
    }

    @Test("setuid, setgid and sticky bits are dropped, and entries without a Unix mode get 0644 and 0755")
    func normalizedModes() throws {
        let repo = try FixtureRepo()
        let app = "Payload/X.app/"
        // A DOS-made entry carries no Unix mode, so the mode stored beside it must be ignored.
        var plainFile = TestZip.Entry.file(app + "Plain", "plain", mode: 0o100_600)
        plainFile.madeBy = 0x0014
        var plainDirectory = TestZip.Entry.directory(app + "PlainDirectory/", mode: 0o700)
        plainDirectory.madeBy = 0x0014
        let ipa = try repo.ipa([
            .directory("Payload/"), .directory(app), .file(app + "Info.plist", "plist"),
            .file(app + "setuid", "x", mode: 0o104_755), .file(app + "setgid", "x", mode: 0o102_755),
            .directory(app + "Sticky/", mode: 0o1755), .file(app + "Sticky/file", "x"), plainFile, plainDirectory,
        ])
        let extracted = try IPAArchive.extract(ipa, into: repo.url("out"))
        func mode(_ name: String) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: extracted.appendingPathComponent(name).path)[.posixPermissions] as? Int
        }
        #expect(try mode("setuid") == 0o755)
        #expect(try mode("setgid") == 0o755)
        #expect(try mode("Sticky") == 0o755)
        #expect(try mode("Plain") == 0o644)
        #expect(try mode("PlainDirectory") == 0o755)
    }

    @Test("a cancelled extraction throws before it writes anything")
    func cancelled() async throws {
        let repo = try FixtureRepo()
        let ipa = try repo.ipa([.file("Payload/X.app/Info.plist", "plist")])
        let output = repo.url("out")
        let task = Task { () throws -> URL in
            // Start only once the cancellation is visible, so the result does not depend on scheduling.
            while !Task.isCancelled { await Task.yield() }
            return try IPAArchive.extract(ipa, into: output)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // Reading through `repo` keeps the fixture directory alive until the extraction has refused.
        #expect(!FileManager.default.fileExists(atPath: repo.url("out").path))
    }
}

/// Writes zip bytes directly so tests can express headers that real tools refuse to produce.
enum TestZip {
    struct Entry {
        var name: String
        var data: Data
        var mode: UInt32
        var deflate = false
        var flags: UInt16 = 0x800
        var method: UInt16?
        var declaredSize: UInt32?
        var declaredCompressed: UInt32?
        var crc: UInt32?
        var localName: String?
        var localSize: UInt32?
        var madeBy: UInt16 = 0x0314

        static func file(_ name: String, _ text: String, mode: UInt32 = 0o100_644, deflate: Bool = false) -> Entry {
            Entry(name: name, data: Data(text.utf8), mode: mode & 0o170_000 == 0 ? mode | 0o100_000 : mode, deflate: deflate)
        }
        static func directory(_ name: String, mode: UInt32 = 0o755) -> Entry { Entry(name: name, data: Data(), mode: 0o040_000 | mode) }
        static func link(_ name: String, _ target: String) -> Entry { Entry(name: name, data: Data(target.utf8), mode: 0o120_777) }
    }

    struct Layout {
        var raw: Data?
        var entryCount: UInt16?
    }

    /// Builds the archive, then lets `change` edit it. The end record has no comment, so it starts 22 bytes before the end.
    static func patchingEnd(_ entries: [Entry], _ change: (inout Data, Int) -> Void) throws -> Data {
        var data = try archive(entries)
        change(&data, data.count - 22)
        return data
    }

    static func archive(_ entries: [Entry], layout: Layout = Layout()) throws -> Data {
        if let raw = layout.raw { return raw }
        var body = Data()
        var directory = Data()
        for entry in entries {
            var crc = CRC32()
            crc.update(entry.data)
            let payload = entry.deflate ? try (entry.data as NSData).compressed(using: .zlib) as Data : entry.data
            let method = entry.method ?? (entry.deflate ? 8 : 0)
            let compressed = entry.declaredCompressed ?? UInt32(payload.count)
            let size = entry.declaredSize ?? UInt32(entry.data.count)
            let checksum = entry.crc ?? crc.value
            let name = Data(entry.name.utf8)
            let localName = Data((entry.localName ?? entry.name).utf8)
            let offset = UInt32(body.count)
            body.le(UInt32(0x0403_4b50)); body.le(UInt16(20)); body.le(entry.flags); body.le(method)
            body.le(UInt32(0)); body.le(checksum); body.le(compressed); body.le(entry.localSize ?? size)
            body.le(UInt16(localName.count)); body.le(UInt16(0)); body.append(localName); body.append(payload)
            directory.le(UInt32(0x0201_4b50)); directory.le(entry.madeBy); directory.le(UInt16(20)); directory.le(entry.flags)
            directory.le(method); directory.le(UInt32(0)); directory.le(checksum); directory.le(compressed); directory.le(size)
            directory.le(UInt16(name.count)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0))
            directory.le(entry.mode << 16); directory.le(offset); directory.append(name)
        }
        let count = layout.entryCount ?? UInt16(entries.count)
        var end = Data()
        end.le(UInt32(0x0605_4b50)); end.le(UInt16(0)); end.le(UInt16(0)); end.le(count); end.le(count)
        end.le(UInt32(directory.count)); end.le(UInt32(body.count)); end.le(UInt16(0))
        return body + directory + end
    }
}

extension FixtureRepo {
    func ipa(_ entries: [TestZip.Entry], layout: TestZip.Layout = TestZip.Layout(), name: String = "Input.ipa") throws -> URL {
        let file = url(name)
        try TestZip.archive(entries, layout: layout).write(to: file)
        return file
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }

    func u32(at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for index in 0..<4 { value |= UInt32(self[startIndex + offset + index]) << UInt32(8 * index) }
        return value
    }

    mutating func poke<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        let bytes = Swift.withUnsafeBytes(of: value.littleEndian) { Array($0) }
        for (index, byte) in bytes.enumerated() { self[startIndex + offset + index] = byte }
    }
}
