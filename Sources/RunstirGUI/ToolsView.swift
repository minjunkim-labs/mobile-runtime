#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import Foundation
import RunstirDesign
import SwiftUI

/// What the tools screen shows. It outlives the screen, so a check or a removal goes on while another one is in front.
@MainActor @Observable
final class ToolsModel {
    private(set) var survey: ToolCleanup.Survey?
    private(set) var error: String?
    private(set) var outcomes: [ToolCleanup.Outcome] = []
    /// Picked by the person. Nothing is picked beforehand.
    var picked: Set<String> = []

    var pickedItems: [ToolCleanup.Item] { survey?.items.filter { $0.kept == nil && picked.contains($0.id) } ?? [] }

    /// Changes nothing.
    func check(_ projects: [ProjectList.Item], session: GUIOperationSession, say: @escaping @MainActor (String) -> Void) {
        session.progress = "안 쓰는 항목 찾는 중"
        session.start { [self] in
            outcomes = []
            await read(projects, session: session)
            guard let survey else { say(error ?? "확인을 취소했습니다."); return }
            say("지울 수 있는 항목 \(survey.items.filter { $0.kept == nil }.count)개를 찾았습니다.")
        }
    }

    /// Only after the person confirmed these items.
    func remove(_ items: [ToolCleanup.Item], projects: [ProjectList.Item], session: GUIOperationSession, say: @escaping @MainActor (String) -> Void) {
        session.progress = "지우기 전에 다시 확인하는 중"
        session.start { [self] in
            outcomes = []
            error = nil
            let note = note(session)
            do {
                outcomes = try await ToolCleanup.remove(items, projects: projects, environment: ProcessInfo.processInfo.environment, note: note)
            } catch is CancellationError {
                say("지우기 전에 취소했습니다.")
                return
            } catch {
                self.error = Self.text(error)
                say(self.error ?? "")
                return
            }
            say(outcomes.map(GUIText.cleanupOutcome).joined(separator: " "))
            // What is left is judged again. After a cancellation the old list would offer what is gone.
            survey = nil
            picked = []
            if !Task.isCancelled { await read(projects, session: session) }
        }
    }

    private func read(_ projects: [ProjectList.Item], session: GUIOperationSession) async {
        error = nil
        survey = nil
        picked = []
        do {
            survey = try await ToolCleanup.survey(projects: projects, environment: ProcessInfo.processInfo.environment, note: note(session))
        } catch is CancellationError { return } catch { self.error = Self.text(error) }
    }

    private func note(_ session: GUIOperationSession) -> @Sendable (String) -> Void {
        { text in Task { @MainActor in if session.task != nil { session.progress = text } } }
    }

    private static func text(_ error: any Error) -> String { GUIText.projectText((error as? DomainError)?.message ?? error.localizedDescription) }
}

/// 도구: what Runstir installed or made and no listed project needs. The person picks and confirms each removal.
struct ToolsView: View {
    let model: ToolsModel
    let projects: [ProjectList.Item]
    let session: GUIOperationSession
    let voice: ScreenVoice
    private var busy: Bool { session.task != nil || !session.acceptsNewOperations }
    private var secondary: Color { RunstirPalette.textSecondary.color }

    var body: some View {
        @Bindable var model = model
        let picked = model.pickedItems
        return VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            HStack(spacing: RunstirMetrics.spacing) {
                Text("도구").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("안 쓰는 항목 찾기") { model.check(projects, session: session, say: voice.say) }.primary(model.survey == nil, enabled: !busy)
                    .accessibilityIdentifier("tools.check").accessibilityHint("목록의 프로젝트가 쓰는 도구와 비교합니다. 지우지 않습니다.")
            }
            Text("Runstir가 설치한 도구와 만든 가상 기기 중에서 목록의 어떤 프로젝트도 쓰지 않는 것을 골라 지웁니다. 스스로 지우지 않습니다.").foregroundStyle(secondary)
            if let error = model.error { Label(error, systemImage: statusMark("error").symbol).foregroundStyle(RunstirPalette.danger.color).textSelection(.enabled) }
            ForEach(model.outcomes) { outcome in
                Label(GUIText.cleanupOutcome(outcome), systemImage: outcome.state == .removed ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle((outcome.state == .removed ? RunstirPalette.text : RunstirPalette.warning).color).textSelection(.enabled)
            }
            if let survey = model.survey { ScrollView { list(survey, picked: $model.picked).frame(maxWidth: .infinity, alignment: .leading) } } else { Spacer(minLength: 0) }
            if session.task != nil {
                Divider()
                HStack(spacing: RunstirMetrics.spacing) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Button("작업 취소") { session.cancel(); voice.say(session.statusText) }.disabled(session.cancelling).accessibilityHint("지운 항목은 돌아오지 않습니다. 다음 항목부터 멈춥니다.")
                    Text(session.statusText).lineLimit(2)
                }
            } else if !picked.isEmpty {
                Divider()
                HStack(spacing: RunstirMetrics.spacing) {
                    Text("고른 항목 \(picked.count)개 · \(GUIText.cleanupSize(picked.contains { $0.bytes == nil } ? nil : picked.compactMap(\.bytes).reduce(0, +)))")
                    Spacer(minLength: 0)
                    Button("고른 항목 지우기…") { confirm(picked) }.primary(true, enabled: !busy).accessibilityIdentifier("tools.remove")
                        .accessibilityHint("지울 항목과 크기를 보이고 한 번 더 묻습니다.")
                }
            }
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
    }

    private func list(_ survey: ToolCleanup.Survey, picked: Binding<Set<String>>) -> some View {
        let free = survey.items.filter { $0.kept == nil }, kept = survey.items.filter { $0.kept != nil }
        return VStack(alignment: .leading, spacing: RunstirMetrics.padding) {
            ForEach(survey.warnings, id: \.self) { Label($0, systemImage: "questionmark.circle").foregroundStyle(secondary).textSelection(.enabled) }
            if !survey.unread.isEmpty {
                group("쓰는 도구를 다 읽지 못한 프로젝트 \(survey.unread.count)개", symbol: "questionmark.circle") {
                    Text("무엇을 쓰는지 몰라 아무 항목도 지우지 않습니다. 그 프로젝트를 준비하거나 목록에서 뺀 뒤 다시 찾으세요.").foregroundStyle(secondary)
                    ForEach(survey.unread, id: \.self) { Text($0) }
                }
            }
            group("지울 수 있는 항목 \(free.count)개", symbol: "trash") {
                if free.isEmpty { Text("안 쓰는 항목을 찾지 못했습니다.").foregroundStyle(secondary) }
                ForEach(free) { item in
                    Toggle(isOn: Binding { picked.wrappedValue.contains(item.id) } set: { on in
                        if on { picked.wrappedValue.insert(item.id) } else { picked.wrappedValue.remove(item.id) }
                    }) { row(item, note: nil) }.toggleStyle(.checkbox).disabled(busy)
                }
            }
            if !kept.isEmpty {
                group("남겨 두는 항목 \(kept.count)개", symbol: "lock") { ForEach(kept) { item in row(item, note: item.kept.map(GUIText.cleanupReason)) } }
            }
            if !survey.others.isEmpty {
                DisclosureGroup("Runstir가 설치하지 않은 것 \(survey.others.count)개") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("여기서 지우지 않습니다. 설치한 도구에서 지우세요.").foregroundStyle(secondary)
                        ForEach(survey.others) { Text("\($0.name) · \(GUIText.cleanupSize($0.bytes))") }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
        }
    }

    private func row(_ item: ToolCleanup.Item, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(GUIText.cleanupName(item)).font(RunstirFont.emphasis)
                Text(GUIText.cleanupSize(item.bytes))
            }
            if let path = item.path { Text(path).font(RunstirFont.mono).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true) }
            if let note { Text(note).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true) }
        }.accessibilityElement(children: .combine)
    }

    /// The button that removes is not the default one: Return keeps everything.
    private func confirm(_ items: [ToolCleanup.Item]) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "고른 항목 \(items.count)개를 지울까요?"
        alert.informativeText = GUIText.cleanupConfirmation(items)
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "지우기").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        model.remove(items, projects: projects, session: session, say: voice.say)
    }
}
#endif
