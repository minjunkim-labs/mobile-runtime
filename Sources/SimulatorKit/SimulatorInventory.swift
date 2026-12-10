import Core
import Foundation

/// Reads the machine's iOS Simulators for the device list. Read-only: it never boots,
/// creates or removes a device.
public struct SimulatorInventory: Sendable {
    private let runner: any ProcessRunner
    private let locator: XcodeLocator

    public init(runner: any ProcessRunner, environment: [String: String]) {
        self.runner = runner
        locator = XcodeLocator(runner: runner, developerDirOverride: environment["DEVELOPER_DIR"])
    }

    public func observe() async throws -> (devices: [ObservedDevice], status: PlatformObservation) {
        func unavailable(_ reason: String) -> ([ObservedDevice], PlatformObservation) {
            ([], PlatformObservation(platform: .ios, status: .unavailable, reason: reason))
        }
        do {
            _ = try await locator.locate()
            let environment = await locator.pinnedEnvironment()
            let result = try await runner.run(SimctlDeviceList.command(environment: environment))
            guard result.terminationStatus.isSuccess, let list = SimctlDeviceList.decode(result.standardOutput) else {
                return unavailable("`xcrun simctl list devices` did not return a device list.")
            }
            // Only the model name depends on this list, so a failure degrades to the identifier.
            let types = (try? await runner.run(SimctlDeviceTypeList.command(environment: environment)))
                .flatMap { $0.terminationStatus.isSuccess ? SimctlDeviceTypeList.decode($0.standardOutput) : nil }
            let names = Dictionary(types?.devicetypes.map { ($0.identifier, $0.name) } ?? [],
                uniquingKeysWith: { first, _ in first })
            var devices: [ObservedDevice] = []
            var skipped: [String] = []
            for (identifier, simulators) in list.devices.sorted(by: { $0.key < $1.key }) {
                // simctl keeps listing a device whose runtime was removed. It cannot run, so it is not offered.
                let available = simulators.filter(\.isAvailable)
                guard let runtime = SimctlDeviceList.listedRuntime(identifier) else {
                    if identifier.contains("SimRuntime.iOS"), !available.isEmpty { skipped.append(identifier) }
                    continue
                }
                let os = "iOS " + runtime.version + (runtime.variant.map { " (\($0))" } ?? "")
                devices += available.map { simulator in
                    ObservedDevice(platform: .ios, id: simulator.udid, name: simulator.name, os: os,
                        model: simulator.deviceTypeIdentifier.map { names[$0] ?? Self.model(fromIdentifier: $0) },
                        state: simulator.state.caseInsensitiveCompare("Booted") == .orderedSame ? .running
                            : simulator.state.caseInsensitiveCompare("Shutdown") == .orderedSame ? .stopped : .transitioning)
                }
            }
            // A runtime this reader does not understand hides its devices; say so rather than list fewer.
            return (devices, skipped.isEmpty ? PlatformObservation(platform: .ios, status: .observed)
                : PlatformObservation(platform: .ios, status: .partial,
                    reason: "Some Simulators may be missing: runtime \(skipped.joined(separator: ", ")) is not understood."))
        } catch let error as CancellationError {
            throw error
        } catch let error as DomainError {
            return unavailable(error.summary)
        } catch {
            return unavailable("The Simulator tools could not be run: \(error)")
        }
    }

    /// `com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro` → `iPhone 16 Pro`.
    private static func model(fromIdentifier identifier: String) -> String {
        let marker = "SimDeviceType."
        let tail = identifier.range(of: marker).map { String(identifier[$0.upperBound...]) } ?? identifier
        return tail.replacingOccurrences(of: "-", with: " ")
    }
}
