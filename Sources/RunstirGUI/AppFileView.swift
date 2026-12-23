#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

struct AppFileView: View {
    private enum Field: Hashable { case recheck, device, plan, risk, approve }
    private enum Step: Hashable { case file, install }
    let file: URL
    let session: GUIOperationSession
    @State private var result: AppFileResult?
    @State private var device = ""
    @State private var events: [WorkflowEvent] = []
    @State private var executionID: UUID?
    @State private var downgradeAcknowledged = false
    @FocusState private var focus: Field?
    /// Controls stay disabled until the session ends, so focus moves only once the window is idle.
    @State private var nextFocus: Field?
    @AccessibilityFocusState private var stateFocused: Bool
    /// The panel to scroll into view once a result arrives, so a focused control is never off screen.
    @State private var reveal: Step?
    /// The panel the latest result belongs to: a file check is shown in 1, a plan or run in 3.
    @State private var resultStep: Step = .file
    private var busy: Bool { session.task != nil || !session.acceptsNewOperations }

    private var operation: AppFileOperation? { result?.operation }
    private var candidate: AppFileDevice? { operation?.devices.first(where: { $0.id == device }) }

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            VStack(alignment: .leading, spacing: 4) {
                Text(file.lastPathComponent).font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Text(file.path).font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color).textSelection(.enabled)
                Text("파일을 확인하고 실행할 기기를 선택하세요. 변경 계획을 승인하면 설치 후 실행을 요청합니다.")
                Text("소스 빌드와 환경 준비를 자동으로 시작하지 않습니다.")
                    .font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
            }
            ScrollViewReader { proxy in ScrollView {
                VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                    fileStep.id(Step.file)
                    deviceStep
                    installStep.id(Step.install)
                    DisclosureGroup("실행 상세") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(events, id: \.sequence) { event in
                                Text("\(event.stageId ?? event.kind): \(event.state)\(event.detail.map { " — \($0)" } ?? "")")
                            }
                        }.font(RunstirFont.mono).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }
            }.onChange(of: reveal) { _, step in
                guard let step else { return }
                proxy.scrollTo(step, anchor: .top)
                reveal = nil
            } }
            if session.task != nil {
                HStack {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Button("이 작업 취소") { session.cancel(); announce(session.statusText) }.disabled(session.cancelling)
                        .accessibilityHint("이 창의 새 단계를 막습니다. 완료한 설치와 다른 창의 작업은 보존합니다.")
                    Text(session.statusText).accessibilityLabel("작업 상태").accessibilityValue(session.statusText)
                }
            }
        }.font(RunstirFont.body).padding(RunstirMetrics.padding).task { execute(inspectOnly: true) }
            .onChange(of: device) { _, _ in downgradeAcknowledged = false }
            .onChange(of: busy) { _, busy in
                if !busy, let nextFocus { focus = nextFocus; self.nextFocus = nil }
            }
    }

    // MARK: Step 1 — 파일 확인

    private var fileStep: some View {
        step(1, "파일 확인", status: operation?.artifact == nil
            ? (operation == nil ? ("arrow.triangle.2.circlepath", "확인 중", RunstirPalette.textSecondary)
                                : ("exclamationmark.triangle.fill", "확인하지 못함", RunstirPalette.warning))
            : ("checkmark.circle.fill", "확인됨", RunstirPalette.success)) {
            if let artifact = operation?.artifact {
                Text(artifact.metadata.name ?? "앱 이름 확인 불가").font(RunstirFont.heading)
                Text("\(artifact.metadata.platform.rawValue) · 앱 ID: \(artifact.metadata.appID)")
                Text("표시 버전: \(artifact.metadata.version ?? "확인 불가") · 빌드: \(artifact.metadata.build)")
                Text("아키텍처: \(artifact.metadata.architectures.joined(separator: ", ")) · 최소 OS: \(artifact.metadata.minimumOS)")
                Text("출처: 사용자 선택 파일 · 제작자 신뢰와 안전성은 확인하지 않았습니다.")
                Text("\(artifact.contentIdentityAlgorithm): \(artifact.contentIdentity)").font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color)
                Text(artifact.metadata.signatureCondition)
                if let signer = artifact.metadata.signingIdentity {
                    Text("서명 인증서 SHA-256: \(signer)").font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color)
                }
            } else if operation == nil {
                Text("파일과 기기 후보를 확인하는 중입니다.").foregroundStyle(RunstirPalette.textSecondary.color)
            }
            if let operation, resultStep == .file { resultBlock(operation, full: false) }
            Button("파일 다시 확인") { execute(inspectOnly: true) }.keyboardShortcut("r")
                .focused($focus, equals: .recheck).disabled(busy)
                .accessibilityHint("파일과 기기 후보를 다시 확인합니다. 설치하지 않습니다.")
        }
    }

    // MARK: Step 2 — 실행 기기 선택

    private var deviceStep: some View {
        // A stale selection that is no longer a current candidate is not "selected".
        step(2, "실행 기기 선택", status: candidate == nil
            ? ("circle.dashed", "선택 필요", RunstirPalette.warning)
            : ("checkmark.circle.fill", "선택됨", RunstirPalette.success)) {
            HStack {
                Picker("실행 기기", selection: $device) {
                    Text("기기를 선택하세요").tag("")
                    ForEach(operation?.devices ?? [], id: \.id) { candidate in
                        Text(GUIText.deviceChoice(candidate)).tag(candidate.id)
                    }
                }.labelsHidden().focused($focus, equals: .device)
                Button("변경 계획 확인") { execute(planOnly: true) }.disabled(device.isEmpty)
                    .focused($focus, equals: .plan)
            }.disabled(busy)
            if let candidate, let source = candidate.architectureSource {
                Text("기기에서 지원하는 아키텍처: \(candidate.architectures.joined(separator: ", "))")
                if candidate.pairing == nil {
                    Text("런타임: \(candidate.runtimeIdentifier ?? "확인 불가") · 빌드: \(candidate.runtimeBuild ?? "확인 불가") · \(candidate.runtimeAvailable.map { $0 ? "사용 가능" : "사용 불가" } ?? "확인 불가")")
                }
                Text("근거: \(source). 실제 기기 CPU: 미측정.").font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
            }
            ForEach(operation?.prerequisites ?? [], id: \.id) { check in
                Text("조건 \(check.id): \(GUIText.state(check.state)) / \(check.observed)")
                if let action = check.action { Text("수동 조치: \(action)") }
            }
        }
    }

    // MARK: Step 3 — 설치·실행

    private var installStep: some View {
        step(3, "설치·실행", status: nil) {
            if let operation, resultStep == .install {
                if let plan = operation.plan, plan.device.id == device { planBlock(plan) }
                resultBlock(operation, full: true)
            } else {
                Text("기기를 고르고 변경 계획을 확인하면 이곳에서 승인합니다.").foregroundStyle(RunstirPalette.textSecondary.color)
            }
        }
    }

    @ViewBuilder private func planBlock(_ plan: AppFilePlan) -> some View {
        Text("승인 대상: \(plan.device.name) / \(plan.device.id)").font(RunstirFont.heading)
        Text("기존 앱: \(plan.installed.state) · 표시 버전 \(plan.installed.version ?? "확인 불가") · 빌드 \(plan.installed.build ?? "확인 불가")")
        Text(plan.replacement ? "같은 앱을 데이터 보존 방식으로 교체합니다. 자동 삭제와 초기화는 하지 않습니다." : "선택한 앱을 설치하고 실행을 요청합니다.")
        ForEach(plan.warnings, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(RunstirPalette.warning.color)
        }
        if plan.requiresRiskApproval {
            Toggle("이전 또는 비교 불가 빌드의 위험을 확인했습니다. 설치 성공과 데이터 보존은 보장하지 않습니다.", isOn: $downgradeAcknowledged)
                .disabled(session.task != nil).focused($focus, equals: .risk)
        }
        Text("plan-id: \(plan.id)").font(RunstirFont.mono).foregroundStyle(RunstirPalette.textSecondary.color)
        let canApprove = !(busy || (plan.requiresRiskApproval && !downgradeAcknowledged))
        Button(plan.device.boot == "required" ? "승인하고 부팅·설치·실행 요청" : "승인하고 설치·실행 요청") { execute(approval: plan.approval) }
            .buttonStyle(RunstirPrimaryButtonStyle()).opacity(canApprove ? 1 : 0.5)
            .disabled(!canApprove)
            .focused($focus, equals: .approve)
            .accessibilityHint("plan-id \(plan.id)만 승인합니다. 기존 앱 데이터를 지우지 않습니다.")
        Text(plan.device.boot == "required"
            ? "실행 직전에 파일·기기를 다시 확인하고 이 기기만 부팅합니다. 부팅 뒤 기존 앱이 있으면 다시 승인받습니다."
            : "실행 직전에 파일·기기·기존 앱 상태를 다시 확인합니다.").font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
        Divider().overlay(RunstirPalette.border.color)
    }

    @ViewBuilder private func resultBlock(_ operation: AppFileOperation, full: Bool) -> some View {
        let tone = Self.tone(operation.state)
        Label((full ? "작업 상태: " : "파일 확인 결과: ") + GUIText.state(operation.state), systemImage: tone.symbol)
            .font(RunstirFont.heading).foregroundStyle(tone.color.color)
            .accessibilityAddTraits(.isHeader).accessibilityFocused($stateFocused)
        if full { installFacts(operation) }
        outcomeLines(operation)
    }

    @ViewBuilder private func installFacts(_ operation: AppFileOperation) -> some View {
        if let boot = operation.deviceBoot {
            Text("기기 부팅: \(GUIText.state(boot.state)) · \(boot.device)\(boot.handle.map { " · \($0)" } ?? "")")
            Text("Runstir가 부팅한 기기는 끄지 않고 그대로 둡니다. 필요 없으면 직접 종료하세요. \(boot.detail)")
        }
        Text("설치 상태: \(GUIText.state(operation.installation))")
        Text("실행 요청: \(GUIText.state(operation.launch))")
        Text("앱 실행 상태: \(GUIText.appRunning(operation.running))")
        Text("앱 화면은 기기에서 직접 확인하세요.")
        Text("개발 서버는 자동으로 시작하거나 연결하지 않습니다. 필요한 경우 별도로 준비하세요.")
            .font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
        if let installed = operation.installed {
            Text("현재 설치 상태: \(GUIText.state(installed.state)) · 빌드 \(installed.build ?? "확인 불가")")
            if let detail = installed.detail { Text(detail) }
        }
    }

    @ViewBuilder private func outcomeLines(_ operation: AppFileOperation) -> some View {
        if let error = operation.error {
            let tone = Self.outcomeTone(operation.state)
            Label("\(outcomeLabel(operation.state)): \(error)", systemImage: tone.symbol).foregroundStyle(tone.color.color)
        }
        if let conflict = operation.conflict {
            Text("충돌: \(conflict.key.rawValue)")
            if let owner = conflict.owner { Text("소유 작업: \(owner.command) / \(owner.project)") }
        }
        if let next = operation.nextAction { Text("다음 단계: \(next)") }
        if !operation.completed.isEmpty { Text("완료 단계: \(operation.completed.joined(separator: ", "))") }
    }

    // MARK: Frame

    /// A numbered panel of the flow. The status is an icon plus words, never color alone.
    private func step<Content: View>(_ number: Int, _ title: String, status: (symbol: String, text: String, tone: AdaptiveRGB)?,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            HStack(spacing: 8) {
                Text("\(number). \(title)").font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let status {
                    Label(status.text, systemImage: status.symbol).font(RunstirFont.caption)
                        .foregroundStyle(status.tone.color)
                }
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            .padding(RunstirMetrics.padding)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius).stroke(RunstirPalette.border.color))
    }

    /// Icon and color for a non-success outcome; the label beside it says which kind it is.
    private static func outcomeTone(_ state: String) -> (symbol: String, color: AdaptiveRGB) {
        switch GUIText.outcome(state) {
        case .cancelled: ("minus.circle.fill", RunstirPalette.textSecondary)
        case .needsInput: ("exclamationmark.triangle.fill", RunstirPalette.warning)
        case .failed: ("xmark.octagon.fill", RunstirPalette.danger)
        }
    }

    /// Icon and color for an operation state. The label beside it carries the same meaning in words.
    private static func tone(_ state: String) -> (symbol: String, color: AdaptiveRGB) {
        switch state {
        case "succeeded": ("checkmark.circle.fill", RunstirPalette.success)
        case "failed", "error", "blocked": ("xmark.octagon.fill", RunstirPalette.danger)
        case "cancelled": ("minus.circle.fill", RunstirPalette.textSecondary)
        case "needs-selection", "needs-approval", "waiting-manual", "partially-completed", "partial", "warning":
            ("exclamationmark.triangle.fill", RunstirPalette.warning)
        case "running", "inspecting": ("arrow.triangle.2.circlepath", RunstirPalette.accentSoft)
        default: ("circle.dashed", RunstirPalette.textSecondary)
        }
    }

    @MainActor private func execute(inspectOnly: Bool = false, planOnly: Bool = false, approval: String? = nil) {
        guard !busy else { return }
        let input = AppFileInput(file: file, environment: ProcessInfo.processInfo.environment,
            device: device.isEmpty ? nil : device)
        let generation = UUID()
        executionID = generation
        events = []
        session.progress = "파일과 기기 확인"
        session.start {
            let output = await AppFileExecution.run(input: input, inspectOnly: inspectOnly,
                planOnly: planOnly, approvedPlanID: approval) { event in
                    Task { @MainActor in
                        guard executionID == generation else { return }
                        events.append(event)
                        if events.count > 100 { events.removeFirst(events.count - 100) }
                        session.record(event)
                    }
                }
            guard executionID == generation else { return }
            if result?.operation.plan?.id != output.operation.plan?.id { downgradeAcknowledged = false }
            result = output
            let plan = output.operation.plan.flatMap { $0.device.id == device ? $0 : nil }
            switch output.operation.state {
            // Only an unexecuted plan earns approval focus; a finished run must not be one key from a repeat.
            case "planned" where plan != nil, "needs-approval" where plan != nil: nextFocus = plan?.requiresRiskApproval == true ? .risk : .approve
            case _ where device.isEmpty && !output.operation.devices.isEmpty: nextFocus = .device
            case "succeeded", "partially-completed": break
            default: nextFocus = .recheck
            }
            resultStep = inspectOnly ? .file : .install
            // Scroll to the panel that holds the focus target; the spoken result is the same either way.
            let focusPanel: Step = nextFocus.map { [.recheck, .device].contains($0) ? .file : .install } ?? resultStep
            reveal = focusPanel
            stateFocused = focusPanel == resultStep
            announceAfterFocus(GUIText.spoken("앱 파일 작업: \(GUIText.state(output.operation.state)), 설치 \(GUIText.state(output.operation.installation)), 실행 요청 \(GUIText.state(output.operation.launch))",
                [output.operation.error, output.operation.nextAction]))
        }
    }
}
#endif
