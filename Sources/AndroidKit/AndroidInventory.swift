import Core
import Foundation

/// Reads the machine's Android Emulators and installed AVDs for the device list.
/// Read-only: it never boots, creates or removes an AVD, and needs no Java or build-tools.
public struct AndroidInventory: Sendable {
    private let runner: any ProcessRunner
    private let environment: AndroidEnvironment

    public init(runner: any ProcessRunner, environment: [String: String]) {
        self.runner = runner
        self.environment = AndroidEnvironment(values: environment)
    }

    public func observe() async throws -> (devices: [ObservedDevice], status: PlatformObservation) {
        func unavailable(_ reason: String) -> ([ObservedDevice], PlatformObservation) {
            ([], PlatformObservation(platform: .android, status: .unavailable, reason: reason))
        }
        guard let home = environment.values["ANDROID_HOME"], home.hasPrefix("/") else {
            return unavailable("ANDROID_HOME must name the installed Android SDK.")
        }
        let sdk = URL(fileURLWithPath: home).standardizedFileURL.resolvingSymlinksInPath()
        if let other = environment.values["ANDROID_SDK_ROOT"],
           URL(fileURLWithPath: other).standardizedFileURL.resolvingSymlinksInPath() != sdk {
            return unavailable("ANDROID_SDK_ROOT disagrees with ANDROID_HOME.")
        }
        let adb = sdk.appendingPathComponent("platform-tools/adb")
        guard FileManager.default.isExecutableFile(atPath: adb.path) else {
            return unavailable("The SDK has no platform-tools/adb, so running Emulators cannot be read.")
        }
        do {
            let attached = try await runner.run(ProcessCommand(adb.path, ["devices", "-l"], timeout: .seconds(30)))
            guard attached.terminationStatus.isSuccess, attached.standardOutput.contains("List of devices attached") else {
                return unavailable("adb could not list connected Emulators.")
            }
            var gaps: [String] = []
            // AVD name → whether adb reports its Emulator as ready.
            var running: [String: DeviceRunState] = [:]
            for line in attached.standardOutput.split(whereSeparator: \.isNewline) {
                let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
                guard fields.count >= 2, fields[0].range(of: #"^emulator-[0-9]+$"#, options: .regularExpression) != nil else { continue }
                let identity = try await runner.run(ProcessCommand(adb.path, ["-s", fields[0], "emu", "avd", "name"], timeout: .seconds(30)))
                guard identity.terminationStatus.isSuccess, let name = androidAVDName(from: identity.standardOutput),
                      Self.isAVDName(name) else {
                    gaps.append("\(fields[0]) did not report its AVD name")
                    continue
                }
                running[name] = fields[1] == "device" ? .running : .transitioning
            }
            var names = Set(running.keys)
            let emulator = sdk.appendingPathComponent("emulator/emulator")
            if FileManager.default.isExecutableFile(atPath: emulator.path),
               case let listed = try await runner.run(ProcessCommand(emulator.path, ["-list-avds"], timeout: .seconds(30))),
               listed.terminationStatus.isSuccess {
                names.formUnion(listed.standardOutput.split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(Self.isAVDName))
            } else {
                gaps.append("installed AVDs could not be listed")
            }
            let devices = environment.avds(names: names.sorted(), sdk: sdk).map { avd in
                ObservedDevice(platform: .android, id: "avd:" + avd.name, name: avd.name,
                    os: avd.apiLevel.map { "API \($0)" } ?? "unknown", model: avd.deviceProfile,
                    state: running[avd.name] ?? .stopped, directory: avd.directory)
            }
            return (devices, gaps.isEmpty
                ? PlatformObservation(platform: .android, status: .observed)
                : PlatformObservation(platform: .android, status: .partial,
                    reason: "Some devices may be missing: " + gaps.joined(separator: "; ") + "."))
        } catch let error as CancellationError {
            throw error
        } catch {
            return unavailable("The Android tools could not be run: \(error)")
        }
    }

    private static func isAVDName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil
    }
}
