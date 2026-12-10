import ArgumentParser
import Core
import EnvironmentKit
import Foundation

struct Devices: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List this machine's iOS Simulators and Android AVDs with OS, model, origin, run state and the project using each. Read-only."
    )

    @Flag(name: .long, help: "Emit a JSON document on stdout. Notes stay on stderr.")
    var json = false

    @Option(name: .long, help: "Only list this platform: ios or android.")
    var platform: MobilePlatform?

    func run() async throws {
        bootstrapLogging(verbose: false)
        let environment = ProcessInfo.processInfo.environment
        let only = platform.flatMap { ProjectPlatform(rawValue: $0.rawValue) }
        let list: DeviceList
        do {
            list = try await cancellingOnSignals {
                try await DeviceListing.run(environment: environment, platform: only)
            }
        } catch is CancellationError {
            throw ExitCode(130)
        }
        let lines = DeviceListHumanOutput.lines(list)
        lines.errors.forEach { writeError($0) }
        if json {
            print(try DeviceListJSONDocument(list: list, toolVersion: Tool.version).encoded())
        } else {
            lines.output.forEach { print($0) }
        }
        // Nothing could be read: a script must not take that for "no devices".
        if list.state == .unavailable { throw ExitCode(1) }
    }
}
