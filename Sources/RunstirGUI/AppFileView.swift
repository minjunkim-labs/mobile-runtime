#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// An app file window, laid out like `ProjectView`: the device choice and the steps until the app runs on top, what to
/// do now below, and the approval or the running task at the bottom. Opening the file checks it and lists devices only;
/// nothing is booted, installed or run before the shown plan is approved.
struct AppFileView: View {
    private enum Field: Hashable { case recheck, device, plan, risk, approve }
    private enum Region: Hashable { case headline }
    let file: URL
    let session: GUIOperationSession
    @State private var result: AppFileResult?
    @State private var device = ""
    /// The device `result` was made for. A result for another device is not shown as the current one.
    @State private var resultDevice = ""
    @State private var activity: AppFileHeadline.Activity?
    @State private var events: [WorkflowEvent] = []
    @State private var executionID: UUID?
    @State private var downgradeAcknowledged = false
    @FocusState private var focus: Field?
    /// Controls stay disabled until the session ends, so focus moves only once the window is idle.
    @State private var nextFocus: Field?
    @AccessibilityFocusState private var resultFocus: Region?
    /// Scrolls back to the headline once a result arrives, so the new state is never off screen.
    @State private var reveal = false
    private var busy: Bool { session.task != nil || !session.acceptsNewOperations }

    private var operation: AppFileOperation? { result?.operation }
    private var candidate: AppFileDevice? { operation?.devices.first { $0.id == device } }
    private var selectedDevice: String? { device.isEmpty ? nil : device }

    /// What the window may claim now: a check that runs replaces the result it started from.
    private var shown: AppFileOperation? { activity == .checking ? nil : operation }
    private var current: Bool { resultDevice == device && activity != .planning }
    private var progress: AppFileProgress { AppFileProgress(shown, current: current) }
    private var mainAction: AppFileMainAction { AppFileMainAction(operation: shown, device: selectedDevice, current: current) }

    private var track: StepTrack {
        let progress = progress
        let results: [TrackStep: CheckStatus?] = [.checkFile: progress.file, .chooseDevice: progress.device,
                                                  .install: progress.install, .run: progress.run]
        return StepTrack(.appFile, results: results.compactMapValues { $0.map(Self.stepResult) })
    }

    private static func stepResult(_ status: CheckStatus) -> StepResult {
        switch status {
        case .pass: .succeeded
        case .warning: .warning
        case .unknown: .unknown
        case .error: .failed
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, RunstirMetrics.padding).padding(.vertical, RunstirMetrics.spacing)
            StepTrackView(track).padding(.horizontal, RunstirMetrics.padding).padding(.bottom, RunstirMetrics.spacing)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: RunstirMetrics.padding) {
                        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                            headlineLines
                            // Right under the headline that points at it, so the smallest window shows it too.
                            warningList(planWarnings.filter(GUIText.isAppFileRisk))
                        }.id(Region.headline)
                        outcome
                        openConditions
                        runFacts
                        appFacts
                        if operation?.artifact != nil { warningList(planWarnings.filter { !GUIText.isAppFileRisk($0) }) }
                        technicalDetails
                        progressLog
                    }.padding(RunstirMetrics.padding)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }.onChange(of: reveal) { _, wanted in
                    guard wanted else { return }
                    proxy.scrollTo(Region.headline, anchor: .top)
                    reveal = false
                }
            }
            actionBar
        }.font(RunstirFont.body).task { execute(.checking) }
            .onChange(of: device) { _, _ in downgradeAcknowledged = false }
            .onChange(of: busy) { _, busy in
                if !busy, let nextFocus { focus = nextFocus; self.nextFocus = nil }
            }
    }

    private var secondary: Color { RunstirPalette.textSecondary.color }

    // MARK: Header

    private var header: some View {
        HStack(spacing: RunstirMetrics.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.lastPathComponent).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                Text(operation?.artifact.map { "\(GUIText.appFileKind($0.metadata)) · \(file.path)" } ?? file.path)
                    .font(RunstirFont.caption).foregroundStyle(secondary)
                    .truncationMode(.middle).help(file.path).textSelection(.enabled)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Picker("실행 기기", selection: $device) {
                Text("기기를 선택하세요").tag("")
                ForEach(operation?.devices ?? [], id: \.id) { candidate in
                    Text(GUIText.deviceChoice(candidate)).tag(candidate.id)
                }
            }.labelsHidden().frame(minWidth: 160, maxWidth: 360, alignment: .trailing).layoutPriority(1)
                .help(candidate.map(GUIText.deviceChoice) ?? "")
                .disabled(busy || operation?.devices.isEmpty != false)
                .focused($focus, equals: .device).accessibilityLabel("실행 기기")
            Button("다시 확인") { execute(.checking) }.keyboardShortcut("r").primary(mainAction == .recheck, enabled: !busy)
                .focused($focus, equals: .recheck).accessibilityIdentifier("appfile.recheck")
                .accessibilityHint("파일과 기기를 다시 확인합니다. 기기를 골랐으면 변경 계획도 다시 만듭니다. 설치하지 않습니다.")
            if [.plan, .done].contains(mainAction) {
                Button("변경 계획 확인") { checkPlan() }.primary(mainAction == .plan, enabled: !busy)
                    .focused($focus, equals: .plan).accessibilityIdentifier("appfile.plan")
                    .accessibilityHint("선택한 기기에 무엇을 설치할지 확인합니다. 설치하지 않습니다. 기기를 고르지 않았다면 기기 목록으로 이동합니다.")
            }
        }
    }

    // MARK: Headline

    private var headline: AppFileHeadline {
        AppFileHeadline(activity: activity, operation: shown, device: selectedDevice, current: current)
    }

    private var headlineLines: some View {
        let headline = headline
        // A plan that only waits for approval is an offer, not an unknown.
        let mark = headline.tone == .pending && progress.plan != nil && activity == nil
            ? ("arrow.down.circle.fill", RunstirPalette.accentSoft) : Self.mark(headline.tone)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: mark.0).foregroundStyle(mark.1.color).accessibilityHidden(true)
                Text(headline.title).accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: .headline)
                    .accessibilityIdentifier("appfile.headline")
            }.font(RunstirFont.title)
            if let detail = headline.detail { Text(detail).foregroundStyle(secondary) }
        }.textSelection(.enabled)
    }

    private static func mark(_ tone: ProjectHeadline.Tone) -> (String, AdaptiveRGB) {
        switch tone {
        case .success: ("checkmark.circle.fill", RunstirPalette.success)
        case .warning: ("exclamationmark.triangle.fill", RunstirPalette.warning)
        case .unknown: ("questionmark.circle", RunstirPalette.textSecondary)
        case .failed: ("xmark.octagon.fill", RunstirPalette.danger)
        case .cancelled: ("minus.circle.fill", RunstirPalette.textSecondary)
        case .pending: ("ellipsis.circle", RunstirPalette.textSecondary)
        }
    }

    // MARK: Result

    /// The latest result while it still describes the selection.
    private var settled: AppFileOperation? { current ? shown : nil }

    /// Why it stopped and what to do. A choice or an approval that waits is the headline's to say.
    @ViewBuilder private var outcome: some View {
        if let settled, settled.error != nil || settled.conflict != nil {
            let failed = GUIText.outcome(settled.state) == .failed
            group(failed ? "원인" : outcomeLabel(settled.state), symbol: failed ? "xmark.octagon" : "minus.circle") {
                if let reason = GUIText.appFileReason(settled) { Text(reason) }
                if let conflict = settled.conflict {
                    Text("충돌: \(conflict.key.rawValue)")
                    if let owner = conflict.owner { Text("소유 작업: \(owner.command) / \(owner.project)") }
                }
                if let next = settled.nextAction { Text("다음 단계: \(GUIText.appFileSentences(next))").foregroundStyle(secondary) }
            }
        }
    }

    /// Conditions of a physical device that only the person can meet.
    @ViewBuilder private var openConditions: some View {
        let open = (settled?.prerequisites ?? []).filter { $0.state != "satisfied" }
        if !open.isEmpty {
            group("직접 맞춰야 할 조건 \(open.count)개", symbol: "person.fill.checkmark") {
                ForEach(open, id: \.id) { check in
                    if check.id != open.first?.id { Divider() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(GUIText.state(check.state)): \(check.id)")
                        Text(check.observed).foregroundStyle(secondary)
                        if let action = check.action { Text("할 일: \(GUIText.appFileSentences(action))") }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Booting, installing, starting and running are separate observations; one never stands for another.
    @ViewBuilder private var runFacts: some View {
        if let settled, settled.deviceBoot != nil || settled.installation != "not-requested" {
            group("설치와 실행", symbol: "arrow.down.app") {
                if let boot = settled.deviceBoot {
                    row("기기 부팅", GUIText.state(boot.state))
                    Text("Runstir가 부팅한 기기는 끄지 않고 그대로 둡니다. 필요 없으면 직접 종료하세요.")
                        .font(RunstirFont.caption).foregroundStyle(secondary)
                    Divider()
                }
                row("설치", GUIText.state(settled.installation))
                if let installed = settled.installed { row("지금 설치된 앱", GUIText.existingApp(installed)) }
                Divider()
                row("실행 요청", GUIText.state(settled.launch))
                row("앱 실행 상태", GUIText.appRunning(settled.running))
                Text("개발 서버는 자동으로 시작하거나 연결하지 않습니다. 필요하면 따로 준비하세요.")
                    .font(RunstirFont.caption).foregroundStyle(secondary)
            }
        }
    }

    // MARK: App and plan

    @ViewBuilder private var appFacts: some View {
        if let metadata = operation?.artifact?.metadata {
            group("앱", symbol: "shippingbox") {
                row("이름", metadata.name ?? "확인 불가")
                Divider()
                row("앱 ID", metadata.appID)
                Divider()
                row("버전", "\(metadata.version ?? "확인 불가") (\(metadata.build))")
                Divider()
                row(metadata.platform == .ios ? "필요한 iOS" : "필요한 Android API", "\(metadata.minimumOS) 이상")
                Divider()
                row("서명", GUIText.appFileSignature(metadata))
                if let plan = progress.plan {
                    Divider()
                    row("기기에 있는 앱", GUIText.existingApp(plan.installed))
                }
            }
        }
    }

    /// Every warning of the plan that waits for approval, or what holds for the file before there is one.
    private var planWarnings: [String] { progress.plan?.warnings ?? [GUIText.unknownProducer] }

    @ViewBuilder private func warningList(_ warnings: [String]) -> some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(warnings, id: \.self) { warning in
                    Label { Text(GUIText.appFileWarning(warning)) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(RunstirPalette.warning.color)
                    }
                }
            }.textSelection(.enabled)
        }
    }

    // MARK: Collapsed areas

    @ViewBuilder private var technicalDetails: some View {
        let artifact = operation?.artifact
        let original = settled.flatMap(GUIText.appFileOriginalError)
        // A file that could not be read has no facts, but its error still has to be reachable.
        if artifact != nil || original != nil {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    if let original { Text("원본 오류: \(original)").font(RunstirFont.mono) }
                    if let artifact { fileDetails(artifact) }
                    if let candidate { deviceDetails(candidate) }
                    if let settled {
                        ForEach((settled.prerequisites ?? []).filter { $0.state == "satisfied" }, id: \.id) { check in
                            Text("조건 \(check.id): \(GUIText.state(check.state)) / \(check.observed)")
                        }
                        if let boot = settled.deviceBoot { Text("기기 부팅: \(boot.device)\(boot.handle.map { " · \($0)" } ?? "") · \(boot.detail)") }
                        if let log = settled.deviceBoot?.log { Text("에뮬레이터 로그: \(log)").font(RunstirFont.mono) }
                        if let detail = settled.installed?.detail { Text(detail) }
                        if !settled.completed.isEmpty { Text("완료 단계: \(settled.completed.joined(separator: ", "))") }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.top, 6)
            } label: { Text(artifact == nil ? "기술 정보: 원본 오류" : "기술 정보: \(original == nil ? "" : "원본 오류, ")파일 해시, plan-id").accessibilityIdentifier("appfile.details") }
        }
    }

    @ViewBuilder private func fileDetails(_ artifact: AppFileArtifact) -> some View {
        if let plan = progress.plan { Text("plan-id: \(plan.id)").font(RunstirFont.mono) }
        Text("\(artifact.contentIdentityAlgorithm): \(artifact.contentIdentity)").font(RunstirFont.mono)
        Text("아키텍처: \(artifact.metadata.architectures.joined(separator: ", "))")
        Text(artifact.metadata.signatureCondition)
        if let signer = artifact.metadata.signingIdentity { Text("서명 인증서 SHA-256: \(signer)").font(RunstirFont.mono) }
    }

    @ViewBuilder private func deviceDetails(_ device: AppFileDevice) -> some View {
        Text("실행 기기: \(device.name) / \(device.id)")
        if let source = device.architectureSource {
            Text("기기에서 지원하는 아키텍처: \(device.architectures.joined(separator: ", "))")
            if device.pairing == nil {
                Text("런타임: \(device.runtimeIdentifier ?? "확인 불가") · 빌드: \(device.runtimeBuild ?? "확인 불가") · \(device.runtimeAvailable.map { $0 ? "사용 가능" : "사용 불가" } ?? "확인 불가")")
            }
            Text("근거: \(source). 실제 기기 CPU: 미측정.")
        }
    }

    @ViewBuilder private var progressLog: some View {
        if !events.isEmpty {
            DisclosureGroup("진행 기록") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events, id: \.sequence) { event in
                        Text(GUIText.appFileProgress(event))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.top, 6)
            }
        }
    }

    // MARK: Bottom bar: the running task and the approval

    @ViewBuilder private var actionBar: some View {
        let plan = progress.plan
        if session.task != nil || plan != nil {
            Divider()
            VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                // Next to the approval it unlocks, so it is on screen when it takes the focus.
                if let plan, plan.requiresRiskApproval {
                    Toggle("이전 또는 비교 불가 빌드의 위험을 확인했습니다. 설치 성공과 데이터 보존은 보장하지 않습니다.", isOn: $downgradeAcknowledged)
                        .disabled(busy).focused($focus, equals: .risk).accessibilityIdentifier("appfile.risk")
                }
                HStack(spacing: RunstirMetrics.spacing) {
                    if session.task != nil {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        // Before the growing status text, so the button does not move while it is aimed at.
                        Button("작업 취소") { session.cancel(); announce(session.statusText) }.disabled(session.cancelling)
                            .accessibilityHint("이 창의 새 단계를 막습니다. 완료한 설치와 다른 창의 작업은 보존합니다.")
                        Text(session.statusText).lineLimit(2).help(session.statusText)
                            .accessibilityLabel("작업 상태").accessibilityValue(session.statusText)
                    } else if let plan {
                        Text(GUIText.appFileApproval(plan))
                            .font(RunstirFont.caption).foregroundStyle(secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let plan {
                        Button(plan.device.boot == "required" ? "승인하고 부팅·설치·실행 요청" : "승인하고 설치·실행 요청") {
                            execute(.installing, approval: plan.approval)
                        }.primary(true, enabled: !busy && (!plan.requiresRiskApproval || downgradeAcknowledged))
                            .focused($focus, equals: .approve).accessibilityIdentifier("appfile.approve")
                            .accessibilityHint("\(plan.device.name)에 대한 plan-id \(plan.id.prefix(12))만 승인합니다. 기존 앱 데이터를 지우지 않습니다.")
                    }
                }
            }.padding(.horizontal, RunstirMetrics.padding).padding(.vertical, RunstirMetrics.spacing)
        }
    }

    // MARK: Parts

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
            Spacer(minLength: RunstirMetrics.spacing)
            Text(value).foregroundStyle(secondary)
        }.accessibilityElement(children: .combine)
    }

    private func group(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(6)
        } label: {
            Label(title, systemImage: symbol).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Actions

    @MainActor private func checkPlan() {
        guard device.isEmpty else { execute(.planning); return }
        focus = .device
        announceAfterFocus(headline.title)
    }

    @MainActor private func execute(_ kind: AppFileHeadline.Activity, approval: String? = nil) {
        guard !busy else { return }
        let input = AppFileInput(file: file, environment: ProcessInfo.processInfo.environment, device: selectedDevice)
        let generation = UUID()
        executionID = generation
        events = []
        activity = kind
        session.progress = kind.title
        session.start {
            defer { activity = nil }
            let output = await AppFileExecution.run(input: input, inspectOnly: kind == .checking,
                planOnly: kind == .planning, approvedPlanID: approval) { event in
                    Task { @MainActor in
                        guard executionID == generation else { return }
                        events.append(event)
                        if events.count > 100 { events.removeFirst(events.count - 100) }
                        // A check and a plan stay named as the headline names them; only a run has steps worth following.
                        if kind == .installing { session.progress = GUIText.appFileProgress(event) }
                    }
                }
            guard executionID == generation else { return }
            let operation = output.operation
            if result?.operation.plan?.id != operation.plan?.id { downgradeAcknowledged = false }
            result = output
            // A device that is gone is never replaced by another one: the person chooses again.
            if !operation.devices.contains(where: { $0.id == device }) { device = "" }
            resultDevice = device
            // Only a plan that waits for approval earns approval focus; a finished run must not be one key from a repeat.
            if let plan = AppFileProgress(operation, current: true).plan {
                nextFocus = plan.requiresRiskApproval ? .risk : .approve
            } else {
                nextFocus = device.isEmpty && !operation.devices.isEmpty ? .device : .recheck
            }
            reveal = true
            resultFocus = .headline
            let headline = AppFileHeadline(operation: operation, device: selectedDevice, current: true)
            announceAfterFocus(GUIText.spoken(headline.title, [headline.detail, GUIText.appFileReason(operation),
                                                               operation.error == nil ? nil : operation.nextAction.map(GUIText.appFileSentences)]))
        }
    }
}

private extension View {
    /// The screen's one filled button when `filled`; a plain system button otherwise.
    @ViewBuilder func primary(_ filled: Bool, enabled: Bool) -> some View {
        if filled {
            buttonStyle(RunstirPrimaryButtonStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.5)
        } else {
            disabled(!enabled)
        }
    }
}
#endif
