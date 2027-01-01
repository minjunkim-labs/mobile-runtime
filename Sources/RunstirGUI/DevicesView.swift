#if os(macOS)
import Core
import EnvironmentKit
import Foundation
import RunstirDesign
import SwiftUI

/// Loads the machine's device list off the main actor. A newer load cancels the one in flight.
@MainActor @Observable
final class DevicesModel {
    enum Phase: Equatable { case idle, loading, loaded(DeviceList), failed(String) }
    private(set) var phase: Phase = .idle
    /// A list is being read, also while the last one stays on screen.
    private(set) var reading = false
    private var task: Task<Void, Never>?
    private var generation = 0
    /// The screen that asked for the list is gone, so the result is not read out.
    private var isSilent = false

    /// `announcing: false` when the caller announces its own result right after. The task ends when the list is in.
    @discardableResult
    func load(announcing: Bool = true) -> Task<Void, Never> {
        task?.cancel()
        generation += 1
        let mine = generation
        reading = true
        isSilent = false
        if case .loaded = phase {} else { phase = .loading }
        let environment = ProcessInfo.processInfo.environment
        let loading = Task {
            let result: Result<DeviceList, any Error>
            do { result = .success(try await DeviceListing.settled(environment: environment)) } catch { result = .failure(error) }
            guard mine == generation, !Task.isCancelled else { return }
            reading = false
            switch result {
            case .success(let list):
                phase = .loaded(list)
                if announcing, !isSilent { announce(GUIText.deviceListAnnouncement(list)) }
            case .failure(let error):
                if error is CancellationError { return }
                phase = .failed(error.localizedDescription)
                if !isSilent { announce("기기 목록을 읽지 못했습니다. \(error.localizedDescription)") }
            }
        }
        task = loading
        return loading
    }

    /// The list goes on: the first screen and a dropped file use it too.
    func silence() { isSilent = true }

    /// Returns once a list that is being read, or was never read, is in or failed. A newer read may take the place of the one
    /// it began to wait for, and who waits may be cancelled while the read goes on.
    func settled() async {
        if case .loaded = phase {} else if !reading { load(announcing: false) }
        while reading, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }
}

/// Each row's only control starts or stops that device (DevicePowerControl.swift); nothing here creates or deletes one.
struct DevicesView: View {
    let model: DevicesModel
    let power: DevicePowerModel
    let session: GUIOperationSession
    let openProject: () -> Void
    enum Focus: Hashable { case refresh, row(String), power(String) }
    @FocusState var focus: Focus?

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            HStack {
                Text("기기").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                if case .loaded(let list) = model.phase, list.state == .devices {
                    Text("\(list.devices.count)대").foregroundStyle(RunstirPalette.textSecondary.color)
                        .accessibilityLabel(GUIText.deviceListHeadline(list))
                }
                if model.reading, model.phase != .loading { readingLabel }
                Spacer(minLength: 0)
                Button { model.load() } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command).primary(refreshLeads, enabled: true)
                    // Without this the button is skipped by Tab unless Full Keyboard Access is on.
                    .focusable().focused($focus, equals: .refresh)
                    .onMoveCommand { if $0 == .down, let first = orderedIDs.first { focus = .row(first) } }
                    .accessibilityHint("기기 목록을 다시 읽습니다. 기기는 바꾸지 않습니다.")
            }
            switch model.phase {
            case .idle, .loading: readingLabel
            case .failed(let message):
                Label("기기 목록을 읽지 못함", systemImage: "exclamationmark.triangle").foregroundStyle(RunstirPalette.warning.color)
                Text(message).foregroundStyle(RunstirPalette.textSecondary.color)
            case .loaded(let list):
                loaded(list)
            }
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
            .task { if model.phase == .idle { model.load() } }
            // `initial`: a result that ended while another screen was shown is spoken on return.
            .onChange(of: power.finishCount, initial: true) { _, _ in returnFocusAfterPower() }
            .onDisappear { model.silence() }
    }

    private var readingLabel: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text("기기 확인 중").foregroundStyle(RunstirPalette.textSecondary.color)
        }
    }

    private var refreshLeads: Bool {
        switch model.phase {
        case .failed: GUIText.refreshLeads(nil, failed: true)
        case .loaded(let list): GUIText.refreshLeads(list, failed: false)
        case .idle, .loading: GUIText.refreshLeads(nil, failed: false)
        }
    }

    @ViewBuilder private func loaded(_ list: DeviceList) -> some View {
        if list.state == .unavailable {
            Text(GUIText.deviceListHeadline(list)).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
            if let guidance = GUIText.deviceListGuidance(list) { Text(guidance) }
        }
        ForEach(GUIText.platformNotices(list), id: \.self) { notice in
            Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(RunstirPalette.warning.color)
        }
        switch list.state {
        case .empty:
            emptyState(GUIText.deviceListHeadline(list), symbol: "iphone", detail: GUIText.deviceListGuidance(list) ?? "",
                       button: "프로젝트 폴더 열기…", action: openProject)
        case .unavailable: EmptyView()
        case .devices: rows(list)
        }
    }

    private func rows(_ list: DeviceList) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                    ForEach([ProjectPlatform.ios, .android], id: \.self) { platform in
                        let rows = list.devices.filter { $0.platform == platform }
                        if !rows.isEmpty {
                            Text(GUIText.platformTitle(platform)).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                            ForEach(rows, id: \.id) { row($0) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.onChange(of: focus) { _, new in
                if case .row(let id) = new { withAnimation { proxy.scrollTo(id) } }
                if case .power(let id) = new { withAnimation { proxy.scrollTo(id) } }
            }
        }
    }

    /// Rows in the order shown: the iOS section, then Android.
    private var orderedIDs: [String] {
        guard case .loaded(let list) = model.phase else { return [] }
        return [ProjectPlatform.ios, .android].flatMap { platform in list.devices.filter { $0.platform == platform }.map(\.id) }
    }

    private func row(_ device: DeviceListEntry) -> some View {
        let text = GUIText.deviceRow(device)
        let button = GUIText.devicePowerButton(device)
        // A free device says so to VoiceOver only; the note under the row starts with the usage of a held one.
        let usage = device.usage.status == .free || button.note?.hasPrefix(text.usage) == true ? nil : text.usage
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: RunstirMetrics.spacing) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(text.title).font(RunstirFont.emphasis)
                    Text([text.detail, text.origin, usage].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(RunstirPalette.textSecondary.color)
                    if let directory = text.directory {
                        Text(directory).font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color)
                            .lineLimit(1).truncationMode(.middle).help(directory)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .accessibilityElement(children: .ignore).accessibilityLabel(text.spoken)
                    .focusable().focused($focus, equals: .row(text.id)).focusEffectDisabled()
                    .onMoveCommand { direction in move(from: text.id, direction) }
                // The row's own sentence says the state.
                Label(text.stateText, systemImage: text.stateSymbol).accessibilityHidden(true)
                powerButton(device, button)
            }
            powerStatus(device, button)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius)
                .stroke(RunstirPalette.accentSoft.color, lineWidth: focus == .row(text.id) ? 2 : 0))
            .id(text.id)
    }

    /// Arrow keys walk the rows in the order shown; Up from the first row returns to 새로고침.
    func move(from id: String, _ direction: MoveCommandDirection) {
        let ids = orderedIDs
        guard let index = ids.firstIndex(of: id) else { return }
        switch direction {
        case .down: if index + 1 < ids.count { focus = .row(ids[index + 1]) }
        case .up: focus = index > 0 ? .row(ids[index - 1]) : .refresh
        default: break
        }
    }
}
#endif
