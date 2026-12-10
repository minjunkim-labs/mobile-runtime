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
            // simctl keeps listing a device whose runtime was removed. It cannot run, so it is not offered.
            let devices = list.simulators.filter(\.isAvailable).map { simulator in
                ObservedDevice(platform: .ios, id: simulator.udid, name: simulator.name,
                    os: "iOS \(simulator.runtimeText)",
                    model: simulator.deviceTypeIdentifier.map { names[$0] ?? Self.model(fromIdentifier: $0) },
                    state: simulator.isBooted ? .running : simulator.isShutdown ? .stopped : .transitioning)
            }
            return (devices, PlatformObservation(platform: .ios, status: .observed))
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
