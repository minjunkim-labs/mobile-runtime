#if os(macOS)
import Core
import EnvironmentKit
import Foundation
import RunstirDesign
import SwiftUI

/// The device home's start and stop. The judgement and the lease live in EnvironmentKit's
/// `DevicePower`; this only runs it in the window's session and keeps the last result per device.
@MainActor @Observable
final class DevicePowerModel {
    /// Kept with its action: a refresh during the run lists the device as held, so the row's button no longer names it.
    private(set) var inFlight: (id: String, action: DevicePowerAction)?
    private(set) var results: [String: DevicePowerResult] = [:]
    /// The device whose action ended last, and a count that changes each time one ends.
    private(set) var lastFinished: String?
    private(set) var finishCount = 0
    @ObservationIgnored private var announcedCount = 0

    /// The device whose result has not been spoken yet, at most once; a view gone when it ended asks on return.
    func takeUnannounced() -> String? {
        guard finishCount != announcedCount else { return nil }
        announcedCount = finishCount
        return lastFinished
    }

    func run(_ action: DevicePowerAction, _ device: DeviceListEntry, session: GUIOperationSession, devices: DevicesModel) {
        let progress = GUIText.devicePowerProgress(action, name: device.name)
        let environment = ProcessInfo.processInfo.environment
        let started = session.start { [self] in
            session.progress = progress
            inFlight = (device.id, action)
            results[device.id] = nil
            let result = await DevicePower.run(action, device: device, environment: environment)
            // The run ends only once the new list is in, or the row and focused button would still show the old state.
            // The reload stays quiet: the view announces the result after focus returns.
            await devices.load(announcing: false).value
            inFlight = nil
            results[device.id] = result
            lastFinished = device.id
            finishCount += 1
        }
        if started { announce(progress) }
    }
}

extension DevicesView {
    func powerControl(_ device: DeviceListEntry) -> some View {
        let button = GUIText.devicePowerButton(device)
        // A session that stopped accepting work (Runstir is quitting) would refuse the press silently.
        let busy = session.task != nil || !session.acceptsNewOperations
        let result = power.results[device.id].map { GUIText.devicePowerResult($0, name: device.name) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    if let action = button.action { power.run(action, device, session: session, devices: model) }
                } label: { Label(button.title, systemImage: button.symbol) }
                    .disabled(!button.enabled || busy)
                    // Without this the button is skipped by Tab unless Full Keyboard Access is on.
                    .focusable().focused($focus, equals: .power(device.id))
                    .onMoveCommand { move(from: device.id, $0) }
                    .accessibilityLabel("\(device.name) \(button.title)")
                    .accessibilityHint(button.refusal ?? (button.action == .stop
                        ? "기기를 끕니다. 기기와 데이터는 지우지 않습니다."
                        : "기기를 켭니다. 앱은 설치하지 않습니다."))
                if let running = power.inFlight, running.id == device.id {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(session.cancelling ? "취소하는 중" : GUIText.devicePowerProgress(running.action, name: device.name))
                        .foregroundStyle(RunstirPalette.textSecondary.color)
                }
            }
            if let refusal = button.refusal {
                Label(refusal, systemImage: "hand.raised").foregroundStyle(RunstirPalette.textSecondary.color)
            }
            if let result {
                Label(result.text, systemImage: result.symbol).font(RunstirFont.caption)
            }
        }
    }

    /// Focus goes back to the button that was pressed, then the result is spoken.
    func returnFocusAfterPower() {
        guard let id = power.takeUnannounced(), let result = power.results[id] else { return }
        focus = .power(id)
        let name = model.phase.loadedName(id) ?? id
        announceAfterFocus(GUIText.devicePowerResult(result, name: name).text)
    }
}

private extension DevicesModel.Phase {
    func loadedName(_ id: String) -> String? {
        guard case .loaded(let list) = self else { return nil }
        return list.devices.first { $0.id == id }?.name
    }
}
#endif
