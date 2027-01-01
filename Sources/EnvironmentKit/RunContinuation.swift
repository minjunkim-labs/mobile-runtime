import Core
import Foundation
import SimulatorKit

/// One approval in the window goes on until the app is up (ADR-0050 decision 5): it prepares, checks again and runs.
/// Nothing new is allowed by it: the run starts only where `실행` would be the filled button.
public struct RunContinuation: Equatable, Sendable {
    /// The device on screen when the person approved. nil when none could be chosen yet; then the approval says so.
    let device: String?

    public init(device: String) { self.device = device.isEmpty ? nil : device }

    /// The device after the preparation. One that was on screen is never replaced by another: when it is gone, the person is asked.
    public func device(in candidates: [RuntimeDeviceCandidate], chosen: String) -> String {
        guard let device else { return chosen }
        return candidates.contains { $0.id == device } ? device : ""
    }

    public func runs(_ action: ProjectMainAction) -> Bool { action == .run }

    /// Only a choice of the person is missing, so the run goes on once it is made. `requiredInput`: what must be chosen.
    public func waitsForChoice(_ action: ProjectMainAction, requiredInput: [String]) -> Bool {
        // A folder that is not allowed yet needs its button first.
        action != .allow && (!requiredInput.isEmpty || action == .choose || action == .device(.open))
    }
}

/// The simulator's own window, in front once the app runs (ADR-0050 decision 9). Only the window asks for it; the CLI never does.
public enum SimulatorWindow {
    /// False when the window could not be shown. The app runs either way.
    /// It starts only after the device is booted: the Simulator app would boot another one by itself.
    public static func show(device: String, environment: [String: String], runner supplied: (any ProcessRunner)? = nil) async -> Bool {
        let runner = supplied ?? SystemProcessRunner(environment: environment)
        // The same Xcode as the run.
        guard let xcode = try? await XcodeLocator(runner: runner, developerDirOverride: environment["DEVELOPER_DIR"]).locate() else { return false }
        // `DEVELOPER_DIR` may name the app itself.
        let selected = URL(fileURLWithPath: xcode.developerDirectory).path
        let developer = selected.hasSuffix(".app") ? selected + "/Contents/Developer" : selected
        // Xcode 27 has Device Hub in place of the Simulator app, beside the developer folder. Only its link brings one device to
        // the front; the app alone shows the last one.
        let hub = URL(fileURLWithPath: developer).deletingLastPathComponent().path + "/Applications/DeviceHub.app"
        let isOlder = SemanticVersion(xcode.version).map { $0.major < 27 } ?? false
        let attempts = isOlder ? [["-a", developer + "/Applications/Simulator.app", "--args", "-CurrentDeviceUDID", device]]
            : [["-a", hub, "devices://device/open?id=\(device)"], ["-a", hub]]
        for arguments in attempts {
            let opened = try? await runner.run(ProcessCommand("/usr/bin/open", arguments, timeout: .seconds(30)))
            if opened?.terminationStatus.isSuccess == true { return true }
        }
        return false
    }
}

public extension GUIText {
    /// Beside an approval that goes on to the run: where the app will be installed.
    static func runDevice(_ name: String?) -> String { "실행할 기기: " + (name ?? "준비한 뒤 고릅니다") }
    /// Above the choices that a started run waits for.
    static let choiceGoesOn = "고르면 이어서 확인하고 실행합니다."
    static let simulatorWindowFailed = "시뮬레이터 창을 앞으로 가져오지 못했습니다. 앱은 실행 중입니다. Xcode의 Device Hub나 Simulator를 직접 여세요."
}
