#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// An app file's view, laid out like `ProjectView`: the device choice and the steps until the app runs on top, what to
/// do now below, and the approval or the running task at the bottom. Opening the file checks it and lists devices only;
/// nothing is booted, installed or run before the shown plan is approved. A dropped file may have been approved by the drop
/// (`AppFileDrop`).
struct AppFileView: View {
    private enum Field: Hashable { case recheck, device, plan, risk, approve }
    private enum Region: Hashable { case headline }
    let entry: AppFileEntry
    private var file: URL { entry.file }
    private var session: GUIOperationSession { entry.session }
    /// On screen now. The view also stays while another one is.
    let isShown: Bool
    let voice: ScreenVoice
    /// The devices that would be named for a drop now. One of them is shown and asked about when none was named before the drop.
    let suggested: @MainActor () async -> [ProjectPlatform: AppFileDrop.Target]
    /// The plan for the dropped file's device was asked for, so the next result is that plan.
    @State private var dropIsPlanned = false
    @State private var dropSuggestion: [ProjectPlatform: AppFileDrop.Target] = [:]
    /// The app runs, but its Simulator could not be brought to the front.
    @State private var windowFailed = false
    @State private var result: AppFileResult?
    @State private var device = ""
    /// The last devices that were read, so a chosen one keeps its name after a check that read none.
    @State private var devices: [AppFileDevice] = []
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
    private var candidate: AppFileDevice? { devices.first { $0.id == device } }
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
        return StepTrack(.appFile, results: results.compactMapValues { $0.map(StepResult.init) })
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, RunstirMetrics.padding).padding(.vertical, RunstirMetrics.spacing)
            StepTrackView(track).padding(.horizontal, RunstirMetrics.padding).padding(.bottom, RunstirMetrics.spacing)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: RunstirMetrics.padding) {
                        let warnings = GUIText.appFileWarnings(progress.plan)
                        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                            headlineLines
                            // Right under the headline that leaves them out, so the smallest window shows them too.
                            warningList(warnings.decision)
                        }.id(Region.headline)
                        outcome
                        openConditions
                        runFacts
                        appFacts
                        if operation?.artifact != nil { warningList(warnings.unchecked) }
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
        }.font(RunstirFont.body).task {
            // The session calls it, not a change of the view: a hidden window may not update its views.
            session.onIdle = { continueDrop() }
            if result == nil, !busy { execute(.checking) }
        }
            .onChange(of: device) { _, _ in downgradeAcknowledged = false }
            .onChange(of: entry.drop) { _, drop in if drop != nil, result != nil { execute(.checking) } }
            .onChange(of: busy) { _, _ in takeFocus() }
            .onChange(of: isShown) { _, shown in
                guard shown else { return }
                if nextFocus == nil { nextFocus = .recheck }
                takeFocus()
            }
    }

    /// A control takes no focus while it is disabled or its screen is hidden, so the focus waits for both.
    private func takeFocus() {
        guard isShown, !busy, let next = nextFocus else { return }
        nextFocus = nil
        focus = next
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
            devicePicker
            Button("다시 확인") { execute(.checking) }.keyboardShortcut("r").primary(mainAction == .recheck, enabled: !busy)
                .focused($focus, equals: .recheck).accessibilityIdentifier("appfile.recheck")
                .accessibilityHint("파일과 기기를 다시 확인합니다. 기기를 골랐으면 변경 계획도 다시 만듭니다. 설치하지 않습니다.")
            if [.plan, .done].contains(mainAction) {
                Button(device.isEmpty ? "기기 선택" : "변경 계획 확인") { checkPlan() }.primary(mainAction == .plan, enabled: !busy)
                    .focused($focus, equals: .plan).accessibilityIdentifier("appfile.plan")
                    .accessibilityHint(device.isEmpty ? "기기 목록으로 이동합니다." : "선택한 기기에 무엇을 설치할지 확인합니다. 설치하지 않습니다.")
            }
        }
    }

    private var devicePicker: some View {
        fitted(candidate.map(GUIText.deviceChoice)) {
            Picker("실행 기기", selection: $device) {
                Text("기기를 선택하세요").tag("")
                ForEach(devices, id: \.id) { candidate in
                    Text(GUIText.deviceChoice(candidate)).tag(candidate.id)
                }
            }.disabled(busy || operation?.devices.isEmpty != false)
                .focused($focus, equals: .device).accessibilityLabel("실행 기기")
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
            ? ("arrow.down.circle.fill", RunstirPalette.accentSoft) : headline.tone.mark
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: mark.0).foregroundStyle(mark.1.color).accessibilityHidden(true)
                Text(headline.title).accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: .headline)
                    .accessibilityIdentifier("appfile.headline")
            }.font(RunstirFont.title)
            if let detail = headline.detail { Text(detail).foregroundStyle(secondary) }
        }.textSelection(.enabled)
    }

    // MARK: Result

    /// The latest result while it still describes the selection.
    private var settled: AppFileOperation? { current ? shown : nil }

    /// Why it stopped and what to do. A choice or an approval that waits is the headline's to say.
    @ViewBuilder private var outcome: some View {
        if let settled, settled.error != nil || settled.conflict != nil {
            let failed = GUIText.outcome(settled.state) == .failed
            group(failed ? "원인" : outcomeLabel(settled.state), symbol: failed ? "xmark.octagon" : "minus.circle") {
                if let reason = GUIText.appFileReason(settled) { Text(reason).font(RunstirFont.emphasis) }
                FactRows([settled.conflict.map { .init(name: "충돌", value: $0.key.rawValue) },
                          settled.conflict?.owner.map { .init(name: "소유 작업", value: "\($0.command) / \($0.project)") },
                          GUIText.appFileNextStep(settled).map { .init(name: "다음 단계", value: $0) }])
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
                        let status = statusMark(check.state)
                        let condition = GUIText.appFileCondition(check)
                        Label("\(status.word): \(condition.name)", systemImage: status.symbol).foregroundStyle(status.color.color)
                        Text(condition.observed).foregroundStyle(secondary)
                        if let action = check.action { Text("할 일: \(GUIText.appFileSentences(action))") }
                    }.help(check.id).accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Booting, installing, starting and running are separate observations; one never stands for another.
    @ViewBuilder private var runFacts: some View {
        if let settled, settled.deviceBoot != nil || settled.installation != "not-requested" {
            group("설치와 실행", symbol: "arrow.down.app") {
                FactRows([settled.deviceBoot.map { .init(name: "기기 부팅", value: $0.state == "started" ? "완료 · 계속 켜 둠" : "\(GUIText.state($0.state)) · 끄지 않음") },
                          .init(name: "설치", value: GUIText.state(settled.installation)),
                          settled.installed.map { .init(name: "지금 설치된 앱", value: GUIText.existingApp($0)) },
                          .init(name: "실행 요청", value: GUIText.state(settled.launch)),
                          .init(name: "앱 실행 상태", value: GUIText.appRunning(settled.running)),
                          windowFailed ? .init(name: "Simulator", value: GUIText.simulatorWindowFailed) : nil])
                Text("개발 서버는 연결하지 않습니다.")
                    .font(RunstirFont.caption).foregroundStyle(secondary)
            }
        }
    }

    // MARK: App and plan

    @ViewBuilder private var appFacts: some View {
        if let metadata = operation?.artifact?.metadata {
            let version = GUIText.appFileVersion(metadata, plan: progress.plan)
            group("앱", symbol: "shippingbox") {
                FactRows([.init(name: "이름", value: metadata.name ?? "확인 불가"),
                          .init(name: "앱 ID", value: metadata.appID),
                          .init(name: "버전", value: version.value, spoken: version.spoken),
                          progress.plan.flatMap { $0.installed.state == "installed" ? nil : .init(name: "기기에 있는 앱", value: GUIText.existingApp($0.installed)) },
                          .init(name: metadata.platform == .ios ? "필요한 iOS" : "필요한 Android API", value: "\(metadata.minimumOS) 이상"),
                          .init(name: "서명", value: GUIText.appFileSignature(metadata))])
            }
        }
    }

    @ViewBuilder private func warningList(_ warnings: [String]) -> some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(warnings, id: \.self) { warning in
                    let kind = GUIText.appFileWarningKind(warning)
                    let symbol = switch kind {
                    case .risk, .other: "exclamationmark.triangle.fill"
                    case .boot: "power"
                    case .replace: "arrow.triangle.2.circlepath"
                    case .unchecked: "questionmark.circle.fill"
                    }
                    Label { Text(GUIText.appFileWarning(warning)).font(kind == .risk ? RunstirFont.emphasis : RunstirFont.body) } icon: {
                        Image(systemName: symbol).foregroundStyle(RunstirPalette.warning.color)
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
            } label: { Text(original == nil ? "기술 정보" : "기술 정보 · 원본 오류").accessibilityIdentifier("appfile.details") }
        }
    }

    @ViewBuilder private func fileDetails(_ artifact: AppFileArtifact) -> some View {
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
                    Toggle("설치 성공과 데이터 보존이 보장되지 않음을 확인했습니다.", isOn: $downgradeAcknowledged)
                        .disabled(busy).focused($focus, equals: .risk).accessibilityIdentifier("appfile.risk")
                }
                HStack(spacing: RunstirMetrics.spacing) {
                    if session.task != nil {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        // Before the growing status text, so the button does not move while it is aimed at.
                        Button("작업 취소") { session.cancel(); announce(session.statusText) }.disabled(session.cancelling)
                            .accessibilityHint("이 앱 파일의 새 단계를 막습니다. 완료한 설치와 다른 작업은 보존합니다.")
                        Text(session.statusText).lineLimit(2).help(session.statusText)
                            .accessibilityLabel("작업 상태").accessibilityValue(session.statusText)
                    } else if let plan {
                        let approval = GUIText.appFileApproval(plan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(approval.target).font(RunstirFont.emphasis)
                            Text(approval.device).font(RunstirFont.mono)
                            Text(approval.plan).font(RunstirFont.mono)
                        }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let plan {
                        Button(plan.device.boot == "required" ? "승인하고 부팅·설치·실행 요청" : "승인하고 설치·실행 요청") {
                            execute(.installing, approval: plan.approval)
                        }.primary(true, enabled: !busy && (!plan.requiresRiskApproval || downgradeAcknowledged))
                            .focused($focus, equals: .approve).accessibilityIdentifier("appfile.approve")
                            .accessibilityHint("\(plan.device.name)에 대한 plan-id \(plan.id.prefix(12))만 승인합니다. 설치 직전에 계획이 달라지면 다시 승인받습니다. 기존 앱 데이터를 지우지 않습니다.")
                    }
                }
            }.padding(.horizontal, RunstirMetrics.padding).padding(.vertical, RunstirMetrics.spacing)
        }
    }

    // MARK: Actions

    private enum DropStep { case plan(String), install(String) }

    /// A dropped file: its check, then the plan for the device that was named, then the install only when the drop approved
    /// exactly that plan. nil: the plan stays on screen with its device and waits, as for a chosen file.
    private var dropStep: DropStep? {
        guard let drop = entry.drop, !session.wasCancelled, let operation else { return nil }
        if !dropIsPlanned { return drop.device(for: operation, suggested: dropSuggestion).map(DropStep.plan) }
        guard let plan = AppFileProgress(operation, current: true).plan, drop.approves(plan) else { return nil }
        return .install(plan.approval)
    }

    @MainActor private func continueDrop() {
        let step = dropStep
        switch step {
        case .plan(let target)?:
            dropIsPlanned = true
            device = target
            execute(.planning)
        case .install(let approval)?:
            entry.drop = nil
            dropIsPlanned = false
            execute(.installing, approval: approval)
        case nil:
            entry.drop = nil
            dropIsPlanned = false
        }
    }

    @MainActor private func checkPlan() {
        guard device.isEmpty else { execute(.planning); return }
        focus = .device
        voice.say(headline.title)
    }

    @MainActor private func execute(_ kind: AppFileHeadline.Activity, approval: String? = nil) {
        guard !busy else { return }
        let input = AppFileInput(file: file, environment: ProcessInfo.processInfo.environment, device: selectedDevice)
        let generation = UUID()
        executionID = generation
        events = []
        windowFailed = false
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
            // Only a file that was read, for a platform whose device had no name on screen, needs the list.
            if kind == .checking, !Task.isCancelled, let drop = entry.drop, let artifact = output.operation.artifact,
               drop.targets[artifact.metadata.platform] == nil, file.pathExtension.lowercased() != "ipa" {
                session.progress = "기기 목록 확인 중"
                dropSuggestion = await suggested()
            }
            let operation = output.operation
            if result?.operation.plan?.id != operation.plan?.id { downgradeAcknowledged = false }
            result = output
            device = AppFileProgress.selection(device, after: operation)
            if device.isEmpty || !operation.devices.isEmpty { devices = operation.devices }
            resultDevice = device
            if kind == .installing, operation.state == "succeeded", let target = operation.plan?.device, target.pairing == nil,
               operation.artifact?.metadata.platform == .ios {
                let shown = await SimulatorWindow.show(device: target.id, environment: input.environment)
                windowFailed = !shown && !Task.isCancelled
            }
            // Only a plan that waits for approval earns approval focus; a finished run must not be one key from a repeat.
            if let plan = AppFileProgress(operation, current: true).plan {
                nextFocus = plan.requiresRiskApproval ? .risk : .approve
            } else {
                nextFocus = device.isEmpty && !operation.devices.isEmpty ? .device : .recheck
            }
            // What goes on by itself asks for nothing, so only its last result is read out and takes the focus.
            if dropStep == nil {
                reveal = true
                resultFocus = .headline
                voice.say(GUIText.appFileSpoken(operation, device: selectedDevice))
            }
        }
    }
}
#endif
