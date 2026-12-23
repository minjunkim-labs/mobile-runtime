#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// Expo managed prebuild in a project window: Core's plan, one exact approval, then the before/after
/// difference. The same `ExpoPrebuildExecution` as `mobile prebuild`; nothing runs before approval.
struct ExpoPrebuildSection: View {
    private enum Field: Hashable { case plan, trust, approve }
    private enum Region: Hashable { case plan, result }
    let directory: URL
    let app: String?
    let session: GUIOperationSession
    let busy: Bool
    /// What the window's headline says while this section works.
    @Binding var activity: ProjectHeadline.Activity?
    @Binding var trusted: Bool
    @Binding var result: ExpoPrebuildResult?
    /// Called once a prebuild ran, so the window checks its environment again.
    let onFinished: @MainActor () -> Void
    @State private var generation: UUID?
    @State private var nextFocus: Field?
    @FocusState private var focus: Field?
    @AccessibilityFocusState private var region: Region?

    private var state: String? { result?.operation.state }
    private var secondary: Color { RunstirPalette.textSecondary.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Expo prebuild").font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
            if result?.operation.changes == nil {
                Text("이 Expo 앱에는 ios·android 폴더가 없습니다. 공식 expo prebuild로 만들어야 기기에서 실행할 수 있습니다. 승인하기 전에는 아무것도 바뀌지 않습니다.")
                    .foregroundStyle(secondary)
            }
            Button(result?.plan == nil ? "prebuild 계획 확인" : "prebuild 계획 다시 확인") { plan() }
                .disabled(busy).focused($focus, equals: .plan).accessibilityIdentifier("prebuild.plan")
                .accessibilityHint("만들 폴더와 실행할 명령을 확인합니다. 변경하지 않습니다.")
            if let plan = result?.plan, ["needs-approval", "waiting-manual"].contains(state) { planView(plan) }
            if let result { resultView(result) }
        }.textSelection(.enabled)
            .onChange(of: busy) { _, busy in
                guard !busy, let next = nextFocus else { return }
                nextFocus = nil
                focus = next
            }
    }

    private func planView(_ plan: ExpoPrebuildPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("prebuild 변경 계획").font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                .accessibilityFocused($region, equals: .plan)
            Text("승인 대상 plan-id: \(plan.id)").font(RunstirFont.caption)
            Text("작업 폴더: \(plan.directory)")
            Text("만들 폴더: \(plan.creates.joined(separator: ", ")) (.expo/는 Expo의 로컬 캐시입니다)")
            Text("바뀔 수 있는 파일: \(plan.mayModify.isEmpty ? "없음" : plan.mayModify.joined(separator: ", "))")
            Text("실행할 명령: \(plan.command.joined(separator: " "))").font(RunstirFont.mono)
            Text("이 프로젝트에 설치된 expo만 실행합니다. CocoaPods와 npm 설치는 하지 않습니다(--no-install). Pods는 실행 때 의존성 단계가 설치합니다.")
                .foregroundStyle(secondary)
            Toggle("저장소 스크립트 실행 허용", isOn: $trusted).disabled(busy).focused($focus, equals: .trust)
                .accessibilityIdentifier("prebuild.trust")
                .help("prebuild는 이 저장소의 Expo 설정과 플러그인을 실행합니다. 변경 계획의 승인과 별도입니다.")
            Button("계획 승인하고 prebuild 실행") { execute(approvedPlanID: plan.id) }.buttonStyle(RunstirPrimaryButtonStyle())
                .disabled(busy).focused($focus, equals: .approve).accessibilityIdentifier("prebuild.approve")
                .accessibilityHint("plan-id \(plan.id)만 승인합니다. 저장소 스크립트 실행 허용은 별도입니다.")
        }
    }

    @ViewBuilder private func resultView(_ result: ExpoPrebuildResult) -> some View {
        // The plan above already says what to do while it waits for approval or trust.
        if result.operation.changes != nil || result.plan == nil || result.operation.error != nil || !result.operation.requiredInput.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("prebuild: \(GUIText.state(result.operation.state))").help("종료 코드: \(result.exitCode)")
                    .font(RunstirFont.heading).accessibilityAddTraits(.isHeader).accessibilityFocused($region, equals: .result)
                if let error = result.operation.error {
                    Text("\(outcomeLabel(result.operation.state)): \(error)").foregroundStyle(RunstirPalette.danger.color)
                }
                if let changes = result.operation.changes {
                    ForEach(GUIText.prebuildChanges(changes), id: \.self) { Text($0) }
                }
                if let next = result.operation.nextAction { Text("다음 단계: \(next)") }
                if let log = result.operation.log { Text("prebuild 로그: \(log)") }
            }
        }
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
            region = output.plan == nil ? .result : .plan
            announceAfterFocus(GUIText.spoken("prebuild: \(GUIText.state(output.operation.state))",
                [output.operation.error, output.plan == nil ? output.operation.nextAction : nil]))
        }
    }

    /// Runs only after the user approved this exact plan-id.
    @MainActor private func execute(approvedPlanID: String) {
        guard !busy else { return }
        let input = input
        let trust = trusted
        let id = UUID()
        generation = id
        session.progress = "prebuild 조건 확인"
        activity = .prebuild
        session.start {
            defer { activity = nil }
            let output = await ExpoPrebuildExecution.run(input: input, approvedPlanID: approvedPlanID, trustRepository: trust) { event in
                Task { @MainActor in if generation == id { session.record(event) } }
            }
            guard generation == id else { return }
            result = output
            switch output.operation.state {
            case "waiting-manual" where output.operation.requiredInput.contains("--trust-repository"): nextFocus = .trust
            case "needs-approval" where output.plan != nil: nextFocus = .approve
            default: nextFocus = .plan
            }
            region = .result
            announceAfterFocus(GUIText.spoken("prebuild: \(GUIText.state(output.operation.state))",
                [output.operation.error, output.operation.nextAction]))
            if output.operation.changes != nil { onFinished() }
        }
    }
}
#endif
