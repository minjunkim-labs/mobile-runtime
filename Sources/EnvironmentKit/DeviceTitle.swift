import Core
import Foundation

public extension DeviceListing {
    /// The virtual devices of `platform` that are on, by the id the device picker uses. Empty when it cannot be read: a picker
    /// without the mark still names every device.
    static func running(environment: [String: String], platform: ProjectPlatform, runner: (any ProcessRunner)? = nil) async -> Set<String> {
        let list = try? await run(environment: environment, platform: platform, runner: runner)
        return Set(list?.devices.filter { $0.state == .running }.map(\.id) ?? [])
    }
}

public extension GUIText {
    /// One row of the project window's device picker: the name and the OS, `Pixel 10 · API 37`. The ABI and the AVD's folder
    /// tell nobody which device it is (#559). Devices that would read the same also say whose they are, then part of their id.
    static func deviceTitle(_ device: RuntimeDeviceCandidate, among devices: [RuntimeDeviceCandidate], running: Set<String> = []) -> String {
        let short = shortTitle(device)
        let alike = devices.filter { $0.id != device.id && shortTitle($0) == short }
        var parts = [short]
        if !alike.isEmpty, let origin = device.origin { parts.append(origin.displayName) }
        if alike.contains(where: { $0.origin == device.origin }) { parts.append(String(device.id.prefix(8))) }
        if running.contains(device.id) { parts.append("켜짐") }
        return parts.joined(separator: " · ")
    }

    private static func shortTitle(_ device: RuntimeDeviceCandidate) -> String {
        "\(device.name) · \(device.detail.components(separatedBy: " / ")[0])"
    }
}

extension DoctorReport {
    /// The window has a device picker, so that several AVDs fit is no open question there, and no reason to edit `mobile.yml`.
    func whereDeviceIsPicked() -> Self {
        Self(checks: checks.map { check in
            guard check.status == .warning, let observed = check.outcome.observed, observed.hasPrefix("multiple compatible "),
                  check.outcome.required == "android.avd in mobile.yml" else { return check }
            return CheckResult(id: check.id, category: check.category, title: check.title, outcome: .pass(observed: observed, source: check.outcome.source))
        }, toolFailures: toolFailures)
    }
}
