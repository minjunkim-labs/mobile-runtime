#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// Expo managed prebuild in a project window: Core's plan, one exact approval, then the before/after
/// difference. The same `ExpoPrebuildExecution` as `mobile prebuild`; nothing runs before approval.
struct ExpoPrebuildSection: View {
    private enum Field: Hashable { case plan, approve }
    let directory: URL
    let app: String?
    let session: GUIOperationSession
    let busy: Bool
    /// The native folders are missing, as the last check saw it.
    let offered: Bool
    /// This section holds the window's filled button.
    let leads: Bool
    /// The window's headline gives the result, so it needs no heading here.
    let titled: Bool
    /// What the window's headline says while this section works.
    @Binding var activity: ProjectHeadline.Activity?
    let voice: ScreenVoice
    let isShown: Bool
    /// The person allowed this folder's code, read again right before the prebuild.
    let isAllowed: () -> Bool
    @Binding var result: ExpoPrebuildResult?
    /// Called once a prebuild or its plan ended without waiting for approval. True: it may have changed files, so the window checks its environment again.
    let onFinished: @MainActor (Bool) -> Void
    @State private var generation: UUID?
    @State private var nextFocus: Field?
    @FocusState private var focus: Field?
    /// The window's regions, but this section's own focus: `.plan` is its heading and `.preparation` its result.
    @AccessibilityFocusState private var region: ProjectView.Region?

    private var waits: Bool { result?.waitsForApproval == true }
    private var secondary: Color { RunstirPalette.textSecondary.color }

    var body: some View {
        group("Expo prebuild", symbol: "folder.badge.plus", focus: $region) {
            if result?.plan == nil, result?.operation.changes == nil {
                Text("prebuild로 ios·android 폴더를 만들어야 실행할 수 있습니다.").foregroundStyle(secondary)
            }
            if waits, let plan = result?.plan { planView(plan) }
            if let result { resultView(result) }
            // Once the folders are made, the window's own check is next.
            if !waits, offered || result?.operation.state != "succeeded" { planButton }
        }.onChange(of: busy) { _, _ in takeFocus() }
            .onChange(of: isShown) { _, shown in
                if shown, titled, !busy, nextFocus == nil { nextFocus = waits ? .approve : .plan }
                takeFocus()
            }
    }

    private func takeFocus() {
        guard isShown, !busy, let next = nextFocus else { return }
        nextFocus = nil
        focus = next
    }

    private var planButton: some View {
        Button("prebuild 계획 확인") { plan() }
            .primary(leads && !waits, enabled: !busy).focused($focus, equals: .plan).accessibilityIdentifier("prebuild.plan")
            .accessibilityHint("만들 폴더와 실행할 명령을 확인합니다. 변경하지 않습니다.")
    }

    private func planView(_ plan: ExpoPrebuildPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            FactRows([.init(name: "작업 폴더", value: plan.directory),
                      .init(name: "만들 폴더", value: plan.creates.joined(separator: ", "), help: ".expo/는 Expo의 로컬 캐시입니다."),
                      .init(name: "바뀔 수 있는 파일", value: plan.mayModify.isEmpty ? "없음" : plan.mayModify.joined(separator: ", ")),
                      .init(name: "실행할 명령", value: plan.command.joined(separator: " "), mono: true),
                      .init(name: "plan-id", value: plan.id, mono: true)])
            Text("CocoaPods와 npm은 설치하지 않습니다.").foregroundStyle(secondary)
            Text("Expo 설정과 플러그인을 실행합니다.")
            HStack(spacing: RunstirMetrics.spacing) {
                Button("계획 승인하고 prebuild 실행") { execute(approvedPlanID: plan.id) }
                    .primary(leads, enabled: !busy).focused($focus, equals: .approve).accessibilityIdentifier("prebuild.approve")
                    .accessibilityHint("plan-id \(plan.id.prefix(12))만 승인합니다.")
                planButton
            }
        }
    }

    @ViewBuilder private func resultView(_ result: ExpoPrebuildResult) -> some View {
        // The plan above already says what to do while it waits for approval.
        if result.operation.changes != nil || result.plan == nil || result.operation.error != nil || !result.operation.requiredInput.isEmpty {
            // The window's check saw the new folders, so the next step does not ask for it again.
            let checkedAfter = result.operation.state == "succeeded" && !offered
            VStack(alignment: .leading, spacing: 4) {
                let error = result.operation.error.map {
                    Text("\(outcomeLabel(result.operation.state)): \(GUIText.projectText($0))").foregroundStyle(RunstirPalette.danger.color)
                }
                if titled, let error {
                    error.accessibilityFocused($region, equals: .preparation)
                } else {
                    let heading = Text("prebuild: \(GUIText.state(result.operation.state))").help("종료 코드: \(result.exitCode)")
                        .font(RunstirFont.heading).accessibilityAddTraits(.isHeader).accessibilityFocused($region, equals: .preparation)
                    // While work runs, what ended well makes room for the progress above it.
                    if busy, result.endedCleanly {
                        DisclosureGroup { resultRows(result, checkedAfter: checkedAfter).padding(.top, 6) } label: { heading }
                    } else {
                        heading
                    }
                    if let error { error }
                }
                if !busy || !result.endedCleanly { resultRows(result, checkedAfter: checkedAfter) }
            }
        }
    }

    private func resultRows(_ result: ExpoPrebuildResult, checkedAfter: Bool) -> some View {
        FactRows((result.operation.changes.map(GUIText.prebuildChanges) ?? []).map {
            .init(name: $0.name, value: $0.value, warning: $0.warning, spoken: $0.spoken)
        } + [(checkedAfter ? GUIText.prebuildChecked : GUIText.prebuildNextStep(result.operation)).map { .init(name: "다음 단계", value: $0) },
             result.operation.log.map { .init(name: "prebuild 로그", value: $0, mono: true, oneLine: true) }])
    }

    private var input: ProjectInspectionInput {
        ProjectInspectionInput(directory: directory, environment: ProcessInfo.processInfo.environment, app: app)
    }

    /// Plan only: the same read-only plan that `mobile prebuild --plan` returns.
    @MainActor private func plan() {
        guard !busy else { return }
        let input = input
        let id = UUID()
        generation = id
        session.progress = "prebuild 계획 확인 중"
        activity = .prebuild
        session.start {
            defer { activity = nil }
            let output = await ExpoPrebuildExecution.run(input: input, planOnly: true)
            guard generation == id else { return }
            result = output
            nextFocus = output.plan == nil ? .plan : .approve
            region = output.plan == nil ? .preparation : .plan
            voice.say(GUIText.spoken("prebuild: \(GUIText.state(output.operation.state))",
                [output.operation.error, output.plan == nil ? output.operation.nextAction : nil].map { $0.map(GUIText.projectText) }))
            if !output.waitsForApproval { onFinished(false) }
        }
    }

    /// Runs only after the user approved this exact plan-id.
    @MainActor private func execute(approvedPlanID: String) {
        guard !busy, isAllowed() else { return }
        let input = input
        let id = UUID()
        generation = id
        session.progress = "prebuild 조건 확인"
        activity = .prebuild
        session.start {
            defer { activity = nil }
            let output = await ExpoPrebuildExecution.run(input: input, approvedPlanID: approvedPlanID, trustRepository: true) { event in
                Task { @MainActor in if generation == id { session.record(event) } }
            }
            guard generation == id else { return }
            result = output
            switch output.operation.state {
            case "needs-approval" where output.plan != nil: nextFocus = .approve
            case "succeeded": nextFocus = nil // The window checks again and moves the focus to 다시 확인.
            default: nextFocus = .plan
            }
            region = .preparation
            voice.say(GUIText.spoken("prebuild: \(GUIText.state(output.operation.state))",
                [output.operation.error.map(GUIText.projectText), GUIText.prebuildNextStep(output.operation)]))
            if !output.waitsForApproval { onFinished(output.operation.changes != nil) }
        }
    }
}
#endif
