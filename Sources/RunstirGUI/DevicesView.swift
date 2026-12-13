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
    private var task: Task<Void, Never>?
    private var generation = 0

    /// `announcing: false` when the caller announces its own result right after. The task ends when the list is in.
    @discardableResult
    func load(announcing: Bool = true) -> Task<Void, Never> {
        task?.cancel()
        generation += 1
        let mine = generation
        if case .loaded = phase {} else { phase = .loading }
        let environment = ProcessInfo.processInfo.environment
        let loading = Task {
            let result: Result<DeviceList, any Error>
            do { result = .success(try await DeviceListing.run(environment: environment)) } catch { result = .failure(error) }
            guard mine == generation, !Task.isCancelled else { return }
            switch result {
            case .success(let list):
                phase = .loaded(list)
                if announcing { announce(GUIText.deviceListAnnouncement(list)) }
            case .failure(let error):
                if error is CancellationError { return }
                phase = .failed(error.localizedDescription)
                announce("기기 목록을 읽지 못했습니다. \(error.localizedDescription)")
            }
        }
        task = loading
        return loading
    }

    /// A load cut off before its first result goes back to idle, so the next appearance reads again.
    func cancel() {
        task?.cancel(); generation += 1; task = nil
        if phase == .loading { phase = .idle }
    }
}

/// Each row's only control starts or stops that device (DevicePowerControl.swift); nothing here creates or deletes one.
struct DevicesView: View {
    let model: DevicesModel
    let power: DevicePowerModel
    let session: GUIOperationSession
    enum Focus: Hashable { case refresh, row(String), power(String) }
    @FocusState var focus: Focus?

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            HStack {
                Text("기기").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { model.load() } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    // Without this the button is skipped by Tab unless Full Keyboard Access is on.
                    .focusable().focused($focus, equals: .refresh)
                    .onMoveCommand { if $0 == .down, let first = orderedIDs.first { focus = .row(first) } }
                    .accessibilityHint("기기 목록을 다시 읽습니다. 기기는 바꾸지 않습니다.")
            }
            switch model.phase {
            case .idle, .loading:
                Label("기기를 확인하는 중", systemImage: "hourglass").foregroundStyle(RunstirPalette.textSecondary.color)
            case .failed(let message):
                Label("기기 목록을 읽지 못했습니다", systemImage: "exclamationmark.triangle").foregroundStyle(RunstirPalette.warning.color)
                Text(message).foregroundStyle(RunstirPalette.textSecondary.color)
            case .loaded(let list):
                loaded(list)
            }
            Spacer(minLength: 0)
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
            .task { if model.phase == .idle { model.load() } }
            // `initial`: a result that ended while another screen was shown is spoken on return.
            .onChange(of: power.finishCount, initial: true) { _, _ in returnFocusAfterPower() }
            .onDisappear { model.cancel() }
    }

    @ViewBuilder private func loaded(_ list: DeviceList) -> some View {
        Text(GUIText.deviceListHeadline(list)).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
        if let guidance = GUIText.deviceListGuidance(list) {
            Text(guidance).foregroundStyle(RunstirPalette.textSecondary.color)
        }
        ForEach(GUIText.platformNotices(list), id: \.self) { notice in
            Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(RunstirPalette.warning.color)
        }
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
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(text.title).font(RunstirFont.heading)
                    Spacer(minLength: 0)
                    Label(text.stateText, systemImage: text.stateSymbol)
                }
                Text(text.detail).foregroundStyle(RunstirPalette.textSecondary.color)
                Text("\(text.origin) · \(text.usage)").font(RunstirFont.caption)
                if let directory = text.directory {
                    Text(directory).font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color)
                        .lineLimit(1).truncationMode(.middle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .accessibilityElement(children: .ignore).accessibilityLabel(text.spoken)
                .focusable().focused($focus, equals: .row(text.id)).focusEffectDisabled()
                .onMoveCommand { direction in move(from: text.id, direction) }
            powerControl(device)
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
