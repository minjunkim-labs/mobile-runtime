#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// A project's view: the run controls and the steps until the app runs on top, what to do now below, and the approval
/// or the running task at the bottom. The change plan opens by itself only when something must change.
/// Opening the folder runs the environment check only; nothing is built, installed or run.
struct ProjectView: View {
    enum Field: Hashable { case app, platform, device, scheme, configuration, module, variant, entrypoint, port, trust, recheck, preparedDependencies, run, down, more, build }
    enum Region: Hashable { case readiness, plan, preparation, workflow }
    /// Its row in the list. It carries the task and what the row says.
    let entry: ProjectEntry
    /// On screen now. The view also stays while another one is, and its task goes on.
    let isShown: Bool
    let voice: ScreenVoice
    private var session: GUIOperationSession { entry.session }
    /// Read from the row each time: the folder may have been moved and added again while this view is kept.
    private var directory: URL { URL(fileURLWithPath: entry.item.path) }
    @State private var app = ""
    @State private var platform = ""
    /// What the window chose while `platform` is empty and the app has both.
    @State private var automatic: PlatformSelection?
    /// The platform that the run settings on screen were read for.
    @State private var settingsPlatform: ProjectPlatform?
    /// The platform of the last run this window started, also one that failed: that is what 종료 stops.
    @State private var startedPlatform: ProjectPlatform?
    @State private var result: EnvironmentInspection?
    @State private var error: String?
    @State private var checking = false
    /// Set by an approval that goes on to the run, until that run starts or something stops it.
    @State private var continuation: RunContinuation?
    /// A run that was started and waits only for a choice of the person. Any other work drops it.
    @State private var waitingRun: RunContinuation?
    /// Taken while nobody picked or declared one.
    @State private var automaticScheme: String?
    /// The app runs, but its Simulator could not be brought to the front.
    @State private var windowFailed = false
    /// `result` describes the current selection: false while a check runs and after one that failed or was cancelled.
    @State private var checked = false
    @State private var checkFailed = false
    @State private var device = ""
    /// The device the person picked. It is never replaced by another one: when it is gone, the window asks.
    @State private var pickedDevice: String?
    @State private var automaticDevice: DeviceSelection?
    /// The port the window chose for the run on screen, because the default one was taken.
    @State private var automaticPort: Int?
    @State private var scheme = ""
    @State private var configuration = ""
    @State private var module = ""
    @State private var variant = ""
    @State private var entrypoint = ""
    @State private var port = ""
    @State private var preparedDependencies = false
    @State private var targets: WorkflowOperation?
    @State private var workflow: WorkflowResult?
    private var running: Task<Void, Never>? { session.task }
    @State private var events: [WorkflowEvent] = []
    private var cancelling: Bool { session.cancelling }
    /// The build, run, stop, approved preparation or prebuild that runs now.
    @State private var activity: ProjectHeadline.Activity?
    /// The header from before a task that clears what it was read from.
    @State private var headerBefore: ProjectHeaderCommands?
    /// No check or preparation started and no prebuild ended after `workflow`.
    @State private var runIsLatest = false
    @State private var executionID: UUID?
    @State private var devices: [RuntimeDeviceCandidate] = []
    /// The ones that were on at the last check, and the one that a run used.
    @State private var runningDevices: Set<String> = []
    /// The latest plan-only result: what the environment still needs.
    @State private var preparation: PreparationResult?
    /// The Android SDK licenses that the plan waits for, in full. Read with the plan.
    @State private var licenseReading: AndroidLicenseConsent.Reading?
    /// What is approved together with the folder's permission, or goes on after the tools of the plan on screen.
    @State private var forecast: ApprovalForecast?
    /// The one on screen when the person allowed the folder. It approves the next plan, once.
    @State private var approvedForecast: ApprovalForecast?
    /// A consent that could not be recorded.
    @State private var licenseError: String?
    private var licenses: [AndroidLicenseConsent.Document] { licenseReading?.documents(for: shownPlan) ?? [] }
    /// The last approved preparation, kept so its outcome stays readable after the plan is checked again.
    @State private var applied: AppliedPreparation?
    /// The dependency input an approval or a run already settled for this selection.
    @State private var aligned: DependencyInput?
    /// The person allowed this folder's code. Read from the record at each check, and again before each command.
    @State private var allowed = false
    private let permissions = RepositoryPermissionStore.user
    @State private var detailsOpen = false
    /// What a run folds while it goes on and once its app is up.
    @State private var settingsOpen = false
    /// The plan of a project that can already run (dependency alignment only) stays folded until it is asked for.
    @State private var planOpen = false
    @State private var refreshAfterIdle = false
    /// The latest Expo prebuild plan or result; a success is kept after the folders exist so the difference stays readable.
    /// One that stopped goes once the user checks again or starts something (`lasting`), unless it lists changes outside the plan.
    @State private var prebuild: ExpoPrebuildResult?
    @FocusState private var focus: Field?
    /// Controls stay disabled until the session ends, so focus moves only once the window is idle.
    @State private var nextFocus: Field?
    @AccessibilityFocusState private var resultFocus: Region?
    /// What the body scrolls to: the headline once a result arrives, so the new state is never off screen, or a field that
    /// takes the focus. Scrolling itself moves no focus.
    @State private var reveal: AnyHashable?
    private var busy: Bool { checking || running != nil || !session.acceptsNewOperations }

    /// An approval that did not succeed describes the state better than the plan it started from.
    private var readiness: ProjectReadiness? {
        if let result, !allowed, result.selection.error == nil, !result.selection.candidates.isEmpty { return .needsPermission }
        let source = applied?.stopped ?? preparation
        if let source { return ProjectReadiness.judge(source, requiredInput: requiredInput, report: result?.report, aligned: aligned) }
        // Opening a folder runs the environment check. Its plan waits for 다시 확인, unless the check found errors.
        return result.map { opened($0) }
    }

    /// The check without a plan. A selection that no longer fits the folder is not a check without errors.
    private func opened(_ inspection: EnvironmentInspection) -> ProjectReadiness {
        if let error = inspection.selection.error { return .failed(error) }
        return ProjectReadiness.judge(report: inspection.report, requiredInput: requiredInput)
    }

    /// What the window may claim now. An outdated result is not shown as the current one.
    private var shownReadiness: ProjectReadiness? { checked || (!checking && readiness == .needsPermission) ? readiness : nil }

    /// The last check failed or was cancelled, so only a new one can say what is next.
    private var needsCheck: Bool { !checked && !checking }

    private var track: StepTrack {
        let progress = ProjectProgress(readiness: shownReadiness, report: result?.report,
                                       checkFailed: checkFailed || (checked && result?.selection.error != nil),
                                       applied: applied?.stopped, workflow: workflow, runIsLatest: runIsLatest,
                                       chosen: runDevice, action: mainAction, activity: currentActivity)
        let results: [TrackStep: CheckStatus?] = [.checkEnvironment: progress.check, .installTools: progress.install,
                                                  .manualWork: progress.manual, .chooseDevice: progress.device, .run: progress.run]
        return StepTrack(.project, results: results.compactMapValues { $0.map(StepResult.init) },
                         left: progress.left.map { [.checkEnvironment: StepResult($0)] } ?? [:],
                         stand: progress.stand.map(TrackStep.init))
    }

    /// The device is a choice for the run, not a mismatch of the environment: 실행 asks for it.
    private var requiredInput: [String] {
        ProjectReadiness.requiredInput((result?.selection.requiredInput ?? []) + (result?.targets?.requiredInput ?? []), prebuildOffered: prebuildIsOffered)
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
                            readinessHeadline.id(Region.readiness)
                            if let startedAt = session.startedAt { runningProgress(since: startedAt) }
                            if shownReadiness == .needsPermission, !permissionFollows { permissionSection }
                            if !resultLeads { nextSteps }
                        }
                        if let error, error != Self.portError || !detailsOpen || (foldsSettings && !settingsOpen) { errorLabel(error) }
                        workflowResult
                        if resultLeads, hasNextSteps {
                            VStack(alignment: .leading, spacing: RunstirMetrics.spacing) { nextSteps }
                        }
                        if let heldDevice { Text(heldDevice).textSelection(.enabled) }
                        if let applied, !foldsPreparation { preparationResult(applied) }
                        if allowed, prebuild != nil || prebuildIsOffered {
                            ExpoPrebuildSection(directory: directory, app: app.isEmpty ? nil : app, session: session, busy: busy, offered: prebuildIsOffered, leads: mainAction == .prebuild, titled: headline.source == .prebuild, activity: $activity, voice: voice, isShown: isShown,
                                                isAllowed: { confirmAllowed() }, result: $prebuild) { checks in
                                runIsLatest = false
                                refreshAfterIdle = checks
                            }
                        }
                        if !planLeads, !(foldsSettings && planIsOptional) { changePlan }
                        if foldsSettings {
                            DisclosureGroup(isExpanded: $settingsOpen) {
                                VStack(alignment: .leading, spacing: RunstirMetrics.padding) {
                                    runFacts
                                    if let applied, foldsPreparation { preparationResult(applied) }
                                    if planIsOptional { changePlan }
                                    settings
                                }.padding(.top, 6)
                            } label: { Text("실행 설정과 기록").accessibilityIdentifier("project.settings") }
                        } else {
                            settings
                        }
                    }.padding(RunstirMetrics.padding)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }.onChange(of: reveal) { _, target in
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: target == AnyHashable(Region.readiness) ? .top : nil)
                    reveal = nil
                }
            }
            actionBar
        }.font(RunstirFont.body)
            // Once: the view may come back on screen with a result or a task of its own.
            .task {
                session.onIdle = { goOn() }
                if entry.request != nil { serveRequest() } else if result == nil { inspect(withPlan: false) }
            }
            .onChange(of: entry.request) { _, request in if request != nil { serveRequest() } }
            .onChange(of: headline.title, initial: true) { _, title in entry.status = title; entry.tone = headline.tone }
            .onChange(of: headline.tone) { _, tone in entry.tone = tone }
            .onChange(of: platform) { _, _ in
                automatic = nil; pickedDevice = nil; automaticDevice = nil
                device = ""; devices = []; targets = nil; workflow = nil
                preparation = nil; applied = nil; aligned = nil
                scheme = ""; configuration = ""; module = ""; variant = ""
                port = ""
                preparedDependencies = false
                // The device on screen was of the other choice.
                if waitingRun != nil { waitingRun = RunContinuation(device: "") }
                inspectAfterChoice()
            }
            .onChange(of: app) { _, _ in
                platform = ""; automatic = nil; settingsPlatform = nil; startedPlatform = nil; pickedDevice = nil; automaticDevice = nil
                prebuild = nil
                device = ""; devices = []; targets = nil; workflow = nil
                preparation = nil; applied = nil; aligned = nil
                scheme = ""; configuration = ""; module = ""; variant = ""
                entrypoint = ""; port = ""
                preparedDependencies = false
                // The device on screen was of the other choice.
                if waitingRun != nil { waitingRun = RunContinuation(device: "") }
                inspectAfterChoice()
            }
            // The only error that choosing a device settles.
            .onChange(of: device) { _, device in if !device.isEmpty, error == RunDevice.open.title { error = nil } }
            // Nothing says that the new port is wrong until it is used.
            .onChange(of: port) { _, _ in if error == Self.portError { error = nil } }
            .onChange(of: scheme) { _, _ in configuration = ""; refreshTargets() }
            .onChange(of: module) { _, _ in variant = ""; refreshTargets() }
            .onChange(of: configuration) { _, _ in refreshTargets() }
            .onChange(of: variant) { _, _ in refreshTargets() }
            .onChange(of: preparedDependencies) { _, _ in
                // Only Flutter inspection depends on this choice; RN keeps its selected device.
                if result?.selection.selected?.framework == .flutter { refreshTargets() }
            }
            .onChange(of: leadField) { old, _ in
                // The button that had the focus is gone. What a task asked for when it ended comes first, so this stands before `busy`.
                guard old != .more, focus == old, nextFocus == nil else { return }
                nextFocus = old
                takeFocus()
            }
            .onChange(of: busy) { _, _ in takeFocus() }
            .onChange(of: isShown) { _, shown in
                guard shown else { return }
                // The prebuild section takes the focus itself when its result leads the screen.
                if nextFocus == nil, !busy, headline.source != .prebuild { nextFocus = .recheck }
                takeFocus()
            }
    }

    /// The session calls it, not a change of the view: a hidden window may not update its views, and the run must still go on.
    @MainActor private func goOn() {
        if session.wasCancelled { continuation = nil }
        let approved = approvedForecast, plan = planApprovedAhead, started = continuation
        approvedForecast = nil
        if let plan, let approved { prepare(plan, thenRun: true, forecast: approved, continuing: started); return }
        if refreshAfterIdle { refreshAfterIdle = false; inspect(keepApplied: true, withPlan: true); return }
        let goesOn = continuation?.runs(mainAction) == true
        // A run that stopped to ask something waits for that answer in the same way.
        let asked = runIsLatest && workflow?.operation.kind == .up && workflow?.operation.state == "needs-selection"
        waitingRun = goesOn ? nil : (continuation ?? (asked ? RunContinuation(device: device) : nil)).flatMap {
            $0.waitsForChoice(mainAction, requiredInput: requiredInput + (asked ? workflow?.operation.requiredInput ?? [] : [])) ? $0 : nil
        }
        continuation = nil
        if goesOn { execute(.up) }
    }

    /// The plan that the permission already approved: it installs nothing that was not shown there, and leads to the run.
    private var planApprovedAhead: PreparationPlan? {
        guard continuation != nil, let plan = approvablePlan, leadsToRun(plan), approvedForecast?.covers(plan) == true else { return nil }
        return plan
    }

    /// A control takes no focus while it is disabled or its screen is hidden, so the focus waits for both.
    private func takeFocus() {
        guard isShown, !busy, let next = nextFocus else { return }
        nextFocus = nil
        moveFocus(to: next)
    }

    /// What the list's row asked for. A run starts only where 실행 would be the filled button; anything else that comes first is
    /// on screen now.
    @MainActor private func serveRequest() {
        guard let request = entry.request else { return }
        entry.request = nil
        guard !busy else { return }
        switch request {
        case .stop: execute(.down)
        case .run where result == nil || needsCheck:
            continuation = RunContinuation(device: pickedDevice ?? "")
            inspect(withPlan: false)
        case .run: if mainAction == .run { execute(.up) } else { waitForChoice() }
        }
    }

    /// A run was asked for, but something must be chosen before it can start.
    private func waitForChoice() {
        let run = RunContinuation(device: pickedDevice ?? "")
        waitingRun = run.waitsForChoice(mainAction, requiredInput: requiredInput) ? run : nil
    }

    @MainActor private func say(_ text: String) { voice.say(text) }

    /// Stands under its field, where the focus goes.
    private static let portError = "포트는 1부터 65535까지의 정수로 입력하세요."

    private func errorLabel(_ error: String) -> some View {
        Label("\(statusMark("error").word): \(error)", systemImage: statusMark("error").symbol)
            .foregroundStyle(RunstirPalette.danger.color).textSelection(.enabled)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: RunstirMetrics.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(directory.lastPathComponent).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                Text(selectedCandidate.map { "\(GUIText.framework($0.framework)) · \(directory.path)" } ?? directory.path)
                    .font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
                    .truncationMode(.middle).help(directory.path).textSelection(.enabled)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            devicePicker
            if let lead = commands.lead {
                commandButton(lead, leads: true).primary(commands.isFilled, enabled: !busy).focused($focus, equals: leadField)
            }
            Menu {
                ForEach(commands.menu, id: \.self) { command in
                    commandButton(command, leads: false)
                    // A menu has no room for a hint, so what it leaves alone stands in it.
                    if command == .stop { Text("다른 프로젝트의 자원은 유지합니다.") }
                }
            } label: { Image(systemName: "ellipsis").accessibilityLabel("\(entry.item.name) 더 보기") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().focused($focus, equals: .more)
        }.background {
            // A closed menu may not listen for the shortcut of its item, and a `hidden()` button takes no interaction.
            if commands.lead != .recheck {
                commandButton(.recheck, leads: false).focusable(false).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    /// Which command is the header's button, and which stand in its menu.
    private var commands: ProjectHeaderCommands {
        let settled = ProjectHeaderCommands(action: mainAction, isRunning: entry.isRunning, canRun: canRun, latestRun: runIsLatest ? workflow : nil)
        let task: ProjectHeadline.Activity? = checking ? .checking : activity
        return task.map { (headerBefore ?? settled).during($0) } ?? settled
    }

    @ViewBuilder private func commandButton(_ command: ProjectHeaderCommands.Command, leads: Bool) -> some View {
        switch command {
        case .recheck:
            Button("다시 확인") { inspect(withPlan: true) }.keyboardShortcut("r").disabled(busy)
                .accessibilityHint("선택한 앱과 플랫폼의 현재 상태와 필요한 변경 계획을 다시 확인합니다. 변경하지 않습니다.")
        case .stop:
            Button("종료") { execute(.down) }.disabled(busy)
                .accessibilityHint("이 프로젝트가 실행한 앱과 개발 서버를 종료합니다. 다른 프로젝트의 자원은 유지합니다.")
        case .run:
            // Not while a tool install waits for its first approval. After a stopped one it can be used again.
            Button { execute(.up) } label: {
                if leads { Label("실행", systemImage: "play.fill").padding(.horizontal, 10) } else { Text("실행") }
            }.disabled(busy || !canRun).accessibilityIdentifier("project.run")
                .accessibilityHint("선택한 기기에 앱을 설치하고 실행합니다. 기기를 고르지 않았다면 실행하지 않고 무엇이 필요한지 알립니다.")
        }
    }

    private var leadField: Field { Self.field(of: commands.lead) }

    /// nil is the menu, which is never disabled.
    private static func field(of command: ProjectHeaderCommands.Command?) -> Field {
        switch command {
        case .recheck: .recheck
        case .stop: .down
        case .run: .run
        case nil: .more
        }
    }

    private var devicePicker: some View {
        fitted(devices.first { $0.id == device }.map(deviceTitle)) {
            Picker("기기", selection: Binding(get: { device }, set: { picked in
                device = picked; pickedDevice = picked.isEmpty ? nil : picked; automaticDevice = nil
                guard waitingRun != nil else { return }
                waitingRun = RunContinuation(device: picked)
                if mainAction == .run { execute(.up) }
            })) {
                Text("기기를 선택하세요").tag("")
                ForEach(devices, id: \.id) { Text(deviceTitle($0)).tag($0.id) }
            }.disabled(busy || devices.isEmpty).focused($focus, equals: .device).accessibilityLabel("기기")
        }
    }

    private func deviceTitle(_ candidate: RuntimeDeviceCandidate) -> String {
        GUIText.deviceTitle(candidate, among: devices, running: runningDevices)
    }

    /// The person's choice, else the window's, else the only one the app has.
    private var runPlatform: ProjectPlatform? { ProjectPlatform(rawValue: platform) ?? automatic?.platform ?? result?.selection.platform }
    /// The app's other platform. Nothing on screen is about it.
    private var otherPlatform: ProjectPlatform? {
        guard let runPlatform, let platforms = selectedCandidate?.platforms, platforms.contains(runPlatform) else { return nil }
        return platforms.first { $0 != runPlatform }
    }

    private var canRun: Bool { allowed && readiness?.allowsRun ?? true }

    /// The one filled button of the header, the bottom bar and the Expo section.
    private var mainAction: ProjectMainAction {
        ProjectMainAction(readiness: readiness, applied: applied?.stopped, approvable: approvablePlan != nil, needsCheck: needsCheck,
                          prebuildWaits: prebuild?.waitsForApproval == true, prebuildOffered: prebuildIsOffered,
                          runnable: result.map { !$0.report.hasToolFailure && selectedCandidate != nil } ?? true, device: runDevice,
                          latestRun: runIsLatest ? workflow : nil, portInvalid: error == Self.portError,
                          consentWaits: !licenses.isEmpty)
    }

    private var runDevice: RunDevice { RunDevice(id: device, targets: targets) }

    /// Where a run starts: its button, or the device it lacks.
    private var runFocus: Field {
        switch mainAction {
        case .device(.open): .device
        case .device: .recheck
        default: .run
        }
    }

    // MARK: Permission

    /// Never folded: it says what will run on this Mac before anything of the folder does.
    @ViewBuilder private var permissionSection: some View {
        if headline.asksPermission {
            group { permissionRows }
        } else {
            group("이 폴더의 코드 실행 허용", symbol: "lock") { permissionRows }
        }
    }

    @ViewBuilder private var permissionRows: some View {
        Label("이 폴더의 스크립트와 빌드 설정이 이 Mac에서 실행되니 믿을 수 있는 폴더만 허용하세요.", systemImage: "exclamationmark.shield").font(RunstirFont.emphasis)
        FactRows([.init(name: "폴더", value: directory.path, mono: true)])
        Text("코드 실행 허용은 한 번만 묻고 이 폴더에만 적용합니다.").foregroundStyle(RunstirPalette.textSecondary.color)
        Text("실행할 때 이 폴더의 의존성을 잠금 파일에 맞춰 설치할 수 있습니다.")
        if let forecast, !allowed {
            Divider()
            Text(GUIText.forecastTitle(forecast)).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
            InstallRows(installs: forecast.installs)
            FollowUpRows(followUps: forecast.followUps)
            Text(GUIText.forecastNote)
        }
        Button("허용하고 실행") { setAllowed(true, thenRun: true) }.primary(mainAction == .allow, enabled: !busy)
            .focused($focus, equals: .trust).id(Field.trust).accessibilityIdentifier("project.permission.allow")
            // The group's title, where it has one, would stand for it.
            .accessibilityLabel("허용하고 실행")
            .accessibilityHint((forecast == nil ? "" : "위 목록의 설치를 함께 승인합니다. ") + "허용한 뒤 환경을 확인합니다. 바로 실행할 수 있으면 기기를 골라 켜고, 앱을 빌드해 설치하고 실행합니다. 아니면 멈추고 할 일을 보입니다.")
    }

    /// `thenRun`: after the check the window goes on as if `실행` were pressed. What was listed beside the button is installed first; another install waits for its own approval.
    @MainActor private func setAllowed(_ allow: Bool, thenRun: Bool = false) {
        guard !busy else { return }
        do {
            if allow { try permissions.allow(entry.item) } else { try permissions.forget(entry.item) }
        } catch {
            self.error = "허용 기록을 바꾸지 못했습니다. \(GUIText.projectText((error as? DomainError)?.message ?? error.localizedDescription))"
            say(self.error ?? "")
            return
        }
        preparation = nil
        approvedForecast = allow && thenRun ? forecast : nil
        // The choice of the person only: the platform, and with it the device, is chosen after the folder is allowed.
        continuation = thenRun ? RunContinuation(device: pickedDevice ?? "") : nil
        inspect(withPlan: allow)
    }

    /// The record may have changed since the last check: another Runstir, or the folder at this path.
    @MainActor private func confirmAllowed() -> Bool {
        allowed = permissions.isAllowed(directory)
        if !allowed {
            preparation = nil
            // An earlier result is no longer what to look at, and the button that was pressed is gone.
            runIsLatest = false
            applied = nil
            error = nil
            reveal = Region.readiness
            // The permission's button may only now come on screen.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                moveFocus(to: mainAction == .allow ? .trust : .recheck)
            }
            say(headline(during: nil).spoken)
        }
        return allowed
    }

    /// The native folders are missing, also after a prebuild that failed to make them.
    private var prebuildIsOffered: Bool { ExpoPrebuildExecution.isOffered(result?.selection) }

    // MARK: Readiness

    private var currentActivity: ProjectHeadline.Activity? { checking ? .checking : activity }

    private var headline: ProjectHeadline { headline(during: currentActivity) }

    private func headline(during activity: ProjectHeadline.Activity?) -> ProjectHeadline {
        ProjectHeadline(activity: activity, readiness: shownReadiness, report: checked ? result?.report : nil,
                        applied: applied?.stopped, latestRun: runIsLatest ? workflow : nil, action: mainAction,
                        prebuildWaits: prebuild?.waitsForApproval == true, portInvalid: error == Self.portError,
                        latestPrebuild: prebuild, notChecked: otherPlatform)
    }

    private var readinessHeadline: some View {
        let headline = headline
        let mark = headline.tone.mark
        // The section whose result the headline reports hides its own heading, so its focus lands here.
        let region: Region = switch headline.source {
        case .run: .workflow
        case .preparation: .preparation
        case .activity, .prebuild, .readiness: .readiness
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: mark.symbol).foregroundStyle(mark.color.color).accessibilityHidden(true)
                Text(headline.title).accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: region)
                    .accessibilityIdentifier("project.readiness").help(headline.exitCode.map { "종료 코드: \($0)" } ?? "")
            }.font(RunstirFont.title)
            if let detail = headline.detail { Text(detail).foregroundStyle(RunstirPalette.textSecondary.color) }
        }.textSelection(.enabled)
    }

    /// What runs now, right under the headline: the lines before it, its own line unless the headline says the same, and how long
    /// the task has run. It announces nothing by itself, as the status in the bottom bar.
    private func runningProgress(since startedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(session.recent.enumerated()), id: \.offset) { _, line in
                Text(line).lineLimit(1).truncationMode(.middle).help(line)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let status = session.status(under: headline.title) { Text(status).font(RunstirFont.emphasis).lineLimit(2).help(status) }
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let elapsed = GUIText.elapsed(context.date.timeIntervalSince(startedAt))
                    Text(elapsed).font(RunstirFont.body.monospacedDigit()).foregroundStyle(RunstirPalette.textSecondary.color).fixedSize()
                        .accessibilityLabel("경과 시간").accessibilityValue(elapsed).accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        // An approval is pressed further down. Scrolling moves no focus.
        .onChange(of: startedAt, initial: true) { _, _ in reveal = Region.readiness }
    }

    // MARK: Change plan (only when something must change)

    private var pendingPlan: PreparationPlan? { ProjectReadiness.approvalSteps(preparation) > 0 ? preparation?.plan : nil }

    /// Not a plan that a stopped preparation outdated: its installs may be done, and approving it would only be refused.
    /// Nor one from before a check that failed or was cancelled, nor one that only lists warnings, which stand under the headline.
    private var shownPlan: PreparationPlan? {
        guard !needsCheck, applied?.stopped?.outdatesPlan != true, let plan = pendingPlan else { return nil }
        return planIsOptional && !EnvironmentInstallPlan(plan).isApprovable ? nil : plan
    }

    private var planIsOptional: Bool { if case .ready? = readiness { true } else { false } }
    /// A run is allowed without the approval, and the plan says so.
    private var runNeedsNoApproval: Bool { if case .alignment? = readiness { true } else { planIsOptional } }

    /// An optional plan has its own fold, which a run puts inside the one of the settings.
    private var planIsUnfolded: Bool { !planIsOptional || planOpen && (!foldsSettings || settingsOpen) }

    /// Only a plan that is on screen can be approved.
    private var approvablePlan: PreparationPlan? {
        guard let plan = shownPlan, planIsUnfolded, EnvironmentInstallPlan(plan).isApprovable else { return nil }
        return plan
    }

    /// The plan on screen is the one being applied, until the check after it makes a new one.
    private var planIsApproved: Bool { activity == .preparing || (checking && applied?.isDone == true) }

    /// The approval is what to do next, so what it changes stands right under the headline and the checks follow it (#561).
    private var planLeads: Bool { mainAction == .approve && !planIsOptional && shownPlan != nil }

    /// Why the last run, build or stop needs a look is read before what to do next. The result keeps its place in the view and the
    /// others move, so that the focus stays on it when a new plan arrives.
    private var resultLeads: Bool { runIsLatest && workflow?.leavesCause == true }

    private var hasNextSteps: Bool {
        let rows = openRows
        return planLeads || !rows.causes.isEmpty || !rows.waiting.isEmpty || permissionFollows
    }

    /// The headline is about the result alone. One that asks for the permission keeps it right below.
    private var permissionFollows: Bool { shownReadiness == .needsPermission && resultLeads && !headline.asksPermission }

    @ViewBuilder private var nextSteps: some View {
        if permissionFollows { permissionSection }
        if planLeads { changePlan.padding(.top, resultLeads ? 0 : RunstirMetrics.spacing) }
        CheckRows(rows: openRows, planShows: planShows)
    }

    @ViewBuilder private var changePlan: some View {
        if let preparation, let plan = shownPlan {
            if planIsOptional {
                DisclosureGroup(isExpanded: $planOpen) {
                    planSection(preparation, plan).padding(.top, 6)
                } label: { Text("의존성 정렬 계획").accessibilityIdentifier("project.plan") }
            } else {
                planSection(preparation, plan)
            }
        }
    }

    private func planSection(_ preparation: PreparationResult, _ plan: PreparationPlan) -> some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if let error = preparation.operation.error {
                Text("\(outcomeLabel(preparation.operation.state)): \(GUIText.projectText(error))").font(RunstirFont.emphasis).foregroundStyle(RunstirPalette.warning.color)
            }
            // An approval that stopped for a new plan shows what it finished beside that plan.
            if !preparation.operation.completed.isEmpty {
                FactRows([.init(name: "완료", value: GUIText.projectItems(preparation.operation.completed), help: preparation.operation.completed.joined(separator: ", "))])
            }
            if runNeedsNoApproval, !planIsApproved { Text(GUIText.alignmentNote) }
            ForEach(licenseReading?.failures(for: plan) ?? [], id: \.packages) { failure in
                Text("\(failure.packages.joined(separator: ", ")): \(Self.sentence(failure.error))").foregroundStyle(RunstirPalette.warning.color)
            }
            if let licenseError { Text(licenseError).foregroundStyle(RunstirPalette.warning.color) }
            if !licenses.isEmpty { LicenseSection(documents: licenses, busy: busy) { accept($0) } }
            EnvironmentInstallPlanView(source: plan, forecast: forecast, shown: openChecks, prebuildOffered: prebuildIsOffered,
                                       consents: licenses.reduce(into: []) { $0.formUnion($1.steps) }, busy: busy, headingFocus: $resultFocus)
        }.textSelection(.enabled)
    }

    // MARK: Bottom bar: the running task and the approval

    @ViewBuilder private var actionBar: some View {
        let plan = approvablePlan
        let thenRuns = plan.map { leadsToRun($0) } ?? false
        if running != nil || plan != nil {
            Divider()
            HStack(spacing: RunstirMetrics.spacing) {
                if running != nil {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    // Before the growing status text, so the button does not move while it is aimed at.
                    Button("작업 취소") { cancel() }.disabled(cancelling)
                        .accessibilityHint("이 프로젝트의 작업에서 새 단계를 시작하지 않습니다. 완료한 변경과 다른 프로젝트의 작업은 유지합니다.")
                    Text(session.statusText).lineLimit(2).help(session.statusText)
                        .accessibilityLabel("작업 상태").accessibilityValue(session.statusText)
                } else if let plan {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GUIText.approvalScope(EnvironmentInstallPlan(plan, forecast: forecast), thenRuns: thenRuns)).font(RunstirFont.emphasis)
                        if thenRuns { Text(GUIText.runDevice(devices.first { $0.id == device }.map(deviceTitle))) }
                    }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let plan {
                    Button(thenRuns ? "승인하고 실행" : "승인하고 준비") { prepare(plan, thenRun: thenRuns, forecast: forecast) }
                        .primary(mainAction == .approve, enabled: !busy)
                        .accessibilityHint(GUIText.approvalScope(EnvironmentInstallPlan(plan, forecast: forecast), thenRuns: thenRuns) + " " + GUIText.approvalLimits)
                }
            }.padding(.horizontal, RunstirMetrics.padding).padding(.vertical, RunstirMetrics.spacing)
        }
    }

    private func leadsToRun(_ plan: PreparationPlan) -> Bool {
        // What is still to be chosen would stop it, so the button does not promise the run.
        !prebuildIsOffered && requiredInput.isEmpty && runDevice != .open && EnvironmentInstallPlan(plan, forecast: forecast, shown: openChecks).leadsToRun
    }

    private func preparationResult(_ applied: AppliedPreparation) -> some View {
        let preparation = applied.result
        // The plan below keeps the manual steps, so they stand on screen once.
        let plan = planIsOptional ? nil : shownPlan.map { EnvironmentInstallPlan($0, shown: openChecks, prebuildOffered: prebuildIsOffered) }
        let failure = applied.summary?.beside(plan, shown: openChecks, prebuildOffered: prebuildIsOffered)
        return VStack(alignment: .leading, spacing: 4) {
            if headline.source != .preparation {
                resultHeading(failure?.headline ?? "환경 준비: \(GUIText.state(preparation.operation.state))",
                              failure?.tone ?? Self.tone(preparation.operation.state), exitCode: preparation.exitCode, region: .preparation)
            }
            // A failure, a manual wait and a cancellation share one screen; every other result keeps its lines.
            if let failure {
                FailureView(summary: failure)
            } else {
                if let error = preparation.operation.error { Text("\(outcomeLabel(preparation.operation.state)): \(GUIText.projectText(error))").foregroundStyle(RunstirPalette.danger.color) }
                ResultRows([preparation.operation.completed.isEmpty ? nil : .init(name: "완료", value: GUIText.projectItems(preparation.operation.completed), help: preparation.operation.completed.joined(separator: ", ")),
                            // What the check shows under the headline or in its plan does not stand here again.
                            preparation.operation.remaining.isEmpty || (applied.leavesRestToCheck && !needsCheck) ? nil : .init(name: "남음", value: GUIText.projectItems(preparation.operation.remaining), help: preparation.operation.remaining.joined(separator: ", "))]
                    + preparation.operation.changedFiles.map { .init(name: "변경 파일", value: $0) }
                    + [applied.leavesRestToCheck ? nil : preparation.operation.nextAction.map { .init(name: "다음 단계", value: GUIText.projectText($0), kept: true) },
                       preparation.operation.log.map { .init(name: "설치 로그", value: $0, mono: true, oneLine: true) }],
                           folds: preparation.folds(during: currentActivity))
            }
        }.textSelection(.enabled)
    }

    private static func tone(_ state: String) -> ProjectHeadline.Tone {
        switch state {
        case "succeeded": .success
        case "partial": .warning
        default: .pending
        }
    }

    private func resultHeading(_ title: String, _ tone: ProjectHeadline.Tone, exitCode: Int32, region: Region) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: tone.mark.symbol).foregroundStyle(tone.mark.color.color).accessibilityHidden(true)
            Text(title).help("종료 코드: \(exitCode)").accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: region)
        }.font(RunstirFont.heading)
    }

    // MARK: Run and stop result

    @ViewBuilder private var workflowResult: some View {
        if let workflow {
            // The failure screen carries the stopped stage, reason, next step, remaining work and logs.
            let failure = FailureSummary(workflow: workflow)
            // The headline names the choice the run waits for, so neither a heading nor an error says it again.
            let asked = headline.asks(for: workflow), titled = asked || headline.source == .run
            let errors = failure == nil && !asked ? workflowErrors(workflow) : []
            let lines = workflowLines(workflow, failed: failure != nil, asked: asked)
            // Nothing is left to show under a headline that already gives a clean result.
            let summary = runSummary
            if !titled || failure != nil || !errors.isEmpty || !lines.isEmpty || summary?.line != nil || summary?.logs.isEmpty == false {
                VStack(alignment: .leading, spacing: 4) {
                    // A success with a warning or unknown left must not read "완료" in the heading the focus lands on.
                    if !titled {
                        resultHeading(failure?.headline ?? "\(GUIText.operation(workflow.operation.kind)): \(GUIText.state(workflow.operation.state))",
                                      failure?.tone ?? Self.tone(workflow.operation.state), exitCode: workflow.exitCode, region: .workflow)
                    }
                    if let summary {
                        HStack(alignment: .firstTextBaseline, spacing: RunstirMetrics.spacing) {
                            if let line = summary.line { Text(line).font(RunstirFont.emphasis) }
                            // A result that left something to look at lists its logs itself.
                            if failure == nil { LogButton(logs: summary.logs) }
                        }
                    }
                    if let failure { FailureView(summary: failure) }
                    ForEach(Array(errors.enumerated()), id: \.offset) {
                        Label($0.element, systemImage: statusMark("error").symbol).foregroundStyle(RunstirPalette.danger.color)
                    }
                    if !lines.isEmpty { FactRows(lines).padding(.top, failure == nil ? 0 : 8) }
                }.textSelection(.enabled)
            }
        }
    }

    private func workflowErrors(_ workflow: WorkflowResult) -> [String] {
        let message = workflow.up?.failure?.message ?? workflow.down?.failure?.message
        return (message.map { ["\(outcomeLabel(workflow.operation.state)): \(GUIText.projectText($0))"] } ?? [])
            + (workflow.down?.toolFailures ?? []).map { "\(statusMark("error").word): \(GUIText.projectText($0))" }
    }

    private func workflowLines(_ workflow: WorkflowResult, failed: Bool, asked: Bool) -> [FactRows.Fact] {
        let operation = workflow.operation
        // A stop names what it left alone as a finding; why another item had nothing to stop is only here.
        let items = (workflow.down?.items ?? []).filter { !failed || operation.state == "succeeded" && $0.status == .skipped }
        var lines: [FactRows.Fact] = items.map {
            .init(name: GUIText.projectItem($0.id), value: GUIText.state($0.status.rawValue) + ($0.detail.map { " — \(GUIText.projectText($0))" } ?? ""), help: $0.id)
        }
        // The choices stand here only while the pickers of 실행 설정 do not offer them.
        let settings = selectedCandidate == nil ? nil : targets
        let ios = settingsAreAndroid ? nil : settings, android = settingsAreAndroid ? settings : nil
        for (title, values, offered) in [("선택 필요", asked ? [] : workflow.unsaidInput.map(GUIText.field), nil), ("Scheme 선택지", operation.schemes, ios?.schemes),
                                         ("빌드 구성 선택지", operation.configurations, ios?.configurations),
                                         ("모듈 선택지", operation.modules, android?.modules), ("빌드 변형 선택지", operation.variants, android?.variants)]
        where !values.isEmpty && !Set(values).isSubset(of: offered ?? []) { lines.append(.init(name: title, value: values.joined(separator: ", "))) }
        if !failed {
            if let next = workflow.unsaidNextAction { lines.append(.init(name: "다음 단계", value: GUIText.projectText(next))) }
            lines += operation.remaining.map { .init(name: "남음", value: GUIText.projectItem($0), help: $0) }
        }
        if windowFailed { lines.append(.init(name: "Simulator", value: GUIText.simulatorWindowFailed)) }
        if let automaticPort, runSummary == nil { lines.append(.init(name: "Metro 포트", value: GUIText.automaticPort(automaticPort))) }
        if let uri = operation.developmentServiceURI { lines.append(.init(name: "Flutter VM 서비스", value: uri, mono: true)) }
        if operation.preparedDependencies == true { lines.append(.init(name: "직접 준비한 의존성 사용", value: "재설치와 정합성 검증 생략")) }
        if !failed, runSummary == nil, let log = workflow.up?.context.buildLog { lines.append(.init(name: "빌드 로그", value: log, mono: true, oneLine: true)) }
        return lines
    }

    // MARK: Run settings

    @ViewBuilder private var settings: some View {
        if selectedCandidate != nil { runSettings }
        detailSelection
        checkDetails
        progressLog
    }

    private var foldsSettings: Bool {
        ProjectHeadline.foldsSettings(activity: checking ? .checking : activity, latestRun: runIsLatest ? workflow : nil, readiness: readiness, targets: targets)
    }

    /// The run that followed it says more, but only once that run has a result.
    private var foldsPreparation: Bool { foldsSettings && activity == nil && applied?.isDone == true }

    private var runSummary: RunSummary? {
        RunSummary(runIsLatest ? workflow : nil, device: devices.first { $0.id == workflow?.operation.device }.map { GUIText.deviceTitle($0, among: devices) })
    }

    /// A device that was passed over for another project's. The settings say it too, so only while they are folded.
    private var heldDevice: String? { foldsSettings && automaticDevice?.held != nil ? GUIText.deviceNotes(automaticDevice).last : nil }

    /// The same run's paths and the port's reason, for who looks for them.
    @ViewBuilder private var runFacts: some View {
        let port = automaticPort.map { FactRows.Fact(name: "Metro 포트", value: GUIText.automaticPort($0)) }
        let logs: [FactRows.Fact?] = (runSummary?.logs ?? []).map { FactRows.Fact(name: $0.label, value: $0.path, mono: true) }
        if automaticPort != nil || !logs.isEmpty { FactRows([port] + logs).textSelection(.enabled) }
    }

    private var settingsAreAndroid: Bool { runPlatform == .android }

    private var runSettings: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if waitingRun != nil, !busy { Text(GUIText.choiceGoesOn).font(RunstirFont.emphasis) }
                if let platforms = selectedCandidate?.platforms, platforms.count > 1 { platformPicker(platforms) }
                ForEach(device.isEmpty || pickedDevice == nil ? GUIText.deviceNotes(automaticDevice) : [], id: \.self) {
                    Text($0).font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
                }
                if settingsAreAndroid {
                    choicePicker("모듈", selection: $module, options: targets?.modules ?? [], defaultValue: targets?.module, field: .module)
                    choicePicker("빌드 변형", selection: $variant, options: targets?.variants ?? [], defaultValue: targets?.variant, field: .variant)
                } else {
                    choicePicker("Scheme", selection: $scheme, options: targets?.schemes ?? [], defaultValue: targets?.scheme, field: .scheme)
                    choicePicker("빌드 구성", selection: $configuration, options: targets?.configurations ?? [], defaultValue: targets?.configuration, field: .configuration)
                }
                // A check that says the same stands right under the headline.
                if let action = targets?.nextAction, result?.report.says(action) != true {
                    let said = ToolText(action)
                    Label("선택 항목을 확인하지 못했습니다: \(said.summary)", systemImage: statusMark("unknown").symbol)
                    OriginalText(said.original)
                }
            }.disabled(busy).frame(maxWidth: .infinity, alignment: .leading).padding(6)
        } label: { Text("실행 설정").font(RunstirFont.heading).accessibilityAddTraits(.isHeader) }
    }

    /// The run prepares this platform only, so it stands unfolded and can be changed at any time.
    private func platformPicker(_ platforms: [ProjectPlatform]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Picker("플랫폼", selection: $platform) {
                Text(GUIText.automaticPlatform(allowed ? automatic?.platform : nil, needed: readiness)).tag("")
                ForEach(platforms, id: \.rawValue) { Text(GUIText.platformName($0)).tag($0.rawValue) }
            }.focused($focus, equals: .platform).id(Field.platform).accessibilityLabel("플랫폼")
                .accessibilityHint("고른 플랫폼만 확인하고 준비합니다.")
            // A choice from before the folder's permission was taken back is not one the window makes now.
            if platform.isEmpty, allowed, let reason = automatic?.reason {
                Text(GUIText.platformReason(reason)).font(RunstirFont.caption).foregroundStyle(RunstirPalette.textSecondary.color)
            }
        }
    }

    // MARK: Collapsed areas

    private var detailSelection: some View {
        DisclosureGroup(isExpanded: $detailsOpen) {
            VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                Picker("앱", selection: $app) {
                    Text(GUIText.automaticChoice("--app", needed: readiness)).tag("")
                    ForEach(result?.selection.candidates ?? [], id: \.id) { candidate in
                        Text("\(candidate.id) · \(GUIText.framework(candidate.framework))").tag(candidate.id)
                    }
                }.disabled(busy).focused($focus, equals: .app).accessibilityLabel("앱")
                if result?.selection.selected?.framework == .reactNative {
                    inputField("Metro 포트", prompt: "기본값: 8081", text: $port, field: .port)
                        .help("1부터 65535까지 입력하세요. 비워 두면 8081을 사용하고, 다른 작업이 쓰고 있으면 빈 포트를 고릅니다.")
                } else if result?.selection.selected?.framework == .flutter {
                    inputField("Flutter 실행 파일 경로", prompt: "기본값: lib/main.dart", text: $entrypoint, field: .entrypoint)
                        .help("선택한 Flutter 앱 안에 있는 Dart 파일의 상대 경로를 입력하세요.")
                    inputField("Flutter VM 서비스 포트", prompt: "자동 할당", text: $port, field: .port)
                        .help("1부터 65535까지 입력하세요. 비워 두면 사용 가능한 포트를 할당합니다.")
                }
                if error == Self.portError { errorLabel(Self.portError) }
                if result?.selection.selected?.framework == .reactNative || result?.selection.selected?.framework == .flutter {
                    Toggle("직접 준비한 의존성 사용", isOn: $preparedDependencies)
                        .disabled(busy).focused($focus, equals: .preparedDependencies)
                        .accessibilityIdentifier("project.prepared-dependencies")
                        .accessibilityHint("RN·Flutter의 빌드와 실행, Flutter 환경 확인에 적용합니다. 의존성 재설치와 잠금 파일 정렬·Flutter 플러그인 정합성 재검증을 생략합니다. Flutter 파일 링크는 Git에 기록된 프로젝트 내부 소스만 허용합니다.")
                    Text("재설치와 정합성 검증을 생략합니다. 직접 확인한 경우에만 켜세요.")
                }
                if allowed {
                    Button("이 폴더 허용 취소") { setAllowed(false) }.disabled(busy).accessibilityIdentifier("project.permission.forget")
                        .accessibilityHint("이 폴더의 코드를 실행하기 전에 다시 묻습니다. 이미 설치하거나 실행한 것은 그대로 둡니다.")
                } else if shownReadiness == .needsPermission {
                    Button("실행하지 않고 허용만 하기") { setAllowed(true) }.disabled(busy).accessibilityIdentifier("project.permission.only")
                        .accessibilityHint("허용한 뒤 환경과 필요한 변경 계획을 확인합니다. 설치, 빌드, 실행은 시작하지 않습니다.")
                }
                Button("준비만 하기") { if let plan = approvablePlan { prepare(plan, thenRun: false, forecast: forecast) } }.disabled(busy || approvablePlan == nil)
                    .accessibilityHint("화면에 보이는 변경 계획을 승인하고 환경만 준비합니다. 앱을 빌드하거나 실행하지 않습니다.")
                Button("빌드만 하기") { execute(.build) }.disabled(busy || !allowed).focused($focus, equals: .build)
                    .accessibilityHint("앱을 빌드합니다. 기기에 설치하거나 실행하지 않습니다.")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: { Text("세부 선택").accessibilityIdentifier("project.details") }
    }

    /// What the check left, with its cause, right under the headline that counts it.
    private var openChecks: [CheckResult] {
        guard checked, let report = result?.report else { return [] }
        return report.openChecks(plan: planIsOptional ? nil : pendingPlan, run: runIsLatest ? workflow.flatMap { FailureSummary(workflow: $0) } : nil,
                                 asksPermission: shownReadiness == .needsPermission)
    }

    private var openRows: OpenCheckRows { OpenCheckRows(openChecks, plan: planIsOptional ? nil : pendingPlan) }

    @ViewBuilder private var checkDetails: some View {
        if let result {
            let shown = openRows.shownInFull
            let rest = result.report.checks.filter { !shown.contains($0.id) }
            let count = { (status: CheckStatus) in rest.filter { $0.status == status }.count }
            let left = GUIText.problemCounts(errors: count(.error), unknown: count(.unknown))
            DisclosureGroup {
                VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                    if let selectionError = result.selection.error { Text("실패: \(GUIText.projectText(selectionError))").foregroundStyle(RunstirPalette.danger.color) }
                    ForEach(rest, id: \.id) { CheckRow(check: $0, planShows: planShows) }
                }.textSelection(.enabled).padding(.top, 6)
            } label: { Text(left.isEmpty ? "환경 확인 상세" : "환경 확인 상세 · \(left)").accessibilityIdentifier("project.checks") }
        }
    }

    private func planShows(_ command: String) -> Bool {
        guard let plan = shownPlan, planIsUnfolded else { return false }
        return EnvironmentInstallPlan(plan).aligns(with: command)
    }

    @ViewBuilder private var progressLog: some View {
        if !events.isEmpty {
            DisclosureGroup("진행 기록") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events, id: \.sequence) { event in
                        Text(GUIText.progress(event))
                    }
                    // One approval can go on with later plans. Each one it started stays on record.
                    if let started = (applied?.result ?? preparation)?.startedPlanIDs, started.count > 1 {
                        FactRows([.init(name: "이번 승인으로 이어 간 계획", value: started.joined(separator: "\n"), mono: true)])
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.top, 6)
            }
        }
    }

    // MARK: Actions

    private var selectedCandidate: ProjectCandidate? {
        app.isEmpty ? result?.selection.selected : result?.selection.candidates.first { $0.id == app }
    }

    private func choicePicker(_ title: String, selection: Binding<String>, options: [String], defaultValue: String?, field: Field) -> some View {
        Picker(title, selection: selection) {
            Text(defaultValue.map { "기본값: \($0)" } ?? (options.isEmpty ? GUIText.emptyChoice(checked: checked, targets: targets, platformKnown: result?.selection.platform != nil) : "선택하세요")).tag("")
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }.disabled(options.isEmpty).focused($focus, equals: field).accessibilityLabel(title).id(field)
            .accessibilityHint("프로젝트에서 확인한 항목 중에서 선택하세요.")
    }

    /// The system draws the placeholder and the field's edge too faintly, and may ignore a color set on `prompt`, so both
    /// are drawn here with a readable token. The binding stays empty while an input method composes (e.g. Hangul), so the
    /// placeholder also hides on focus, or the composed text would be drawn over it.
    private func inputField(_ title: String, prompt: String, text: Binding<String>, field: Field) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text(verbatim: ""))
                .textFieldStyle(.roundedBorder)
                .overlay(alignment: .leading) {
                    if text.wrappedValue.isEmpty, focus != field {
                        Text(prompt).foregroundStyle(RunstirPalette.textSecondary.color).lineLimit(1).padding(.horizontal, 8)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(RunstirPalette.textSecondary.color.opacity(0.7)).allowsHitTesting(false))
                .disabled(busy).focused($focus, equals: field).accessibilityLabel(title).accessibilityHint(prompt)
        }.id(field)
    }

    private func refreshTargets() {
        device = ""; devices = []; targets = nil; workflow = nil
        inspectAfterChoice()
    }

    /// A run that waited for this choice goes on. A check with errors makes a plan, which is approved first as always.
    private func inspectAfterChoice() {
        guard !busy else { return }
        continuation = waitingRun
        inspect(withPlan: false)
    }

    /// A control inside the collapsed 세부 선택, or inside the settings that a run folds, exists only once it is open. The body scrolls to a field that is in it.
    /// A header command that is in the menu now gives the focus to the header's button, or to the menu.
    private func moveFocus(to target: Field) {
        let field: Field = switch target {
        case .recheck: Self.field(of: commands.focus(for: .recheck))
        case .down: Self.field(of: commands.focus(for: .stop))
        case .run: Self.field(of: commands.focus(for: .run))
        default: target
        }
        let inDetails: Set<Field> = [.app, .entrypoint, .port, .preparedDependencies, .build]
        let inSettings = inDetails.union([.platform, .scheme, .configuration, .module, .variant])
        let isFolded = foldsSettings && !settingsOpen && inSettings.contains(field)
        guard isFolded || inDetails.contains(field) && !detailsOpen else { reveal = field; focus = field; return }
        if isFolded { settingsOpen = true }
        if inDetails.contains(field) { detailsOpen = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            reveal = field
            focus = field
        }
    }

    /// Only `withPlan`, a choice of platform and a check with errors run the planning tools. Once the folder is allowed, the environment check runs its build tools too
    /// (doctor's offline Gradle model). Before that it runs no code of the folder and makes no plan.
    /// `keepsPlatform`: the person just agreed to a license of the platform on screen.
    @MainActor private func inspect(keepApplied: Bool = false, withPlan: Bool, keepsPlatform: Bool = false) {
        guard !busy else { return }
        let permitted = permissions.isAllowed(directory)
        allowed = permitted
        checking = true
        runIsLatest = false
        checked = false
        checkFailed = false
        error = nil
        if applied?.stopped?.outdatesPlan == true { preparation = nil }
        if !keepApplied {
            applied = nil
            // A choice checks without a plan, and the headline may have asked for it: what the prebuild changed stays readable.
            if withPlan { prebuild = prebuild?.lasting }
        }
        // A new plan may find the other platform prepared. A lighter check, and the one right after an approval, keep the
        // platform: what was approved for one is not followed by a plan for the other.
        if withPlan, !keepApplied, !keepsPlatform { automatic = nil }
        let environment = ProcessInfo.processInfo.environment
        let kept = automatic
        let chosen = ProjectPlatform(rawValue: platform)
        // Inspect the same Flutter inputs that build/up will accept with this toggle.
        let prepared = result?.selection.selected?.framework == .flutter && preparedDependencies
        let planModule = module.isEmpty ? nil : module
        let planVariant = variant.isEmpty ? nil : variant
        let generation = UUID()
        executionID = generation
        session.progress = "환경 확인 중"
        session.start {
            defer { checking = false; reveal = Region.readiness }
            do {
                automaticScheme = nil
                if scheme.isEmpty { automaticScheme = await Self.defaultScheme(ProjectInspectionInput(directory: directory, environment: environment, app: app.isEmpty ? nil : app)) }
                let planScheme = scheme.isEmpty ? automaticScheme : scheme
                @MainActor func projectInput(_ platform: ProjectPlatform?) -> ProjectInspectionInput {
                    ProjectInspectionInput(directory: directory, environment: environment, app: app.isEmpty ? nil : app, platform: platform,
                                           entrypoint: entrypoint.isEmpty ? nil : entrypoint, scheme: planScheme, choosesDevice: true)
                }
                var selected = kept
                if permitted, chosen == nil, kept == nil {
                    // Nothing runs in the folder before it is allowed, so until then no platform is chosen either.
                    session.progress = "실행할 플랫폼 확인 중"
                    selected = try await PlatformSelection.run(input: projectInput(nil), module: planModule, variant: planVariant)
                    session.progress = "환경 확인 중"
                    // What was chosen for the other platform is not a choice for this one.
                    if let platform = selected?.platform, let before = settingsPlatform, platform != before {
                        scheme = ""; configuration = ""; module = ""; variant = ""
                        device = ""; pickedDevice = nil; automaticDevice = nil
                        targets = nil; workflow = nil; aligned = nil
                    }
                }
                // Choosing takes time, and the folder or its permission may have changed meanwhile.
                let checksCode = permitted && permissions.isAllowed(directory)
                let input = projectInput(chosen ?? selected?.platform)
                let inspection = try await EnvironmentInspection.run(input: input,
                    configuration: configuration.isEmpty ? nil : configuration,
                    module: module.isEmpty ? nil : module, variant: variant.isEmpty ? nil : variant, includeTargets: true,
                    preparedDependencies: prepared, allowsRepositoryCode: checksCode) { detail in
                    Task { @MainActor in if executionID == generation, session.task != nil { session.progress = "환경 확인 중: \(GUIText.projectText(detail))" } }
                }
                var running: Set<String> = []
                if inspection.targets?.devices.isEmpty == false, let platform = inspection.selection.platform {
                    running = await DeviceListing.running(environment: environment, platform: platform)
                }
                automatic = selected
                result = inspection
                // What the tools left is judged by the check after them, not by the one from before they were there.
                if keepApplied, let earlier = applied, !earlier.isDone, earlier.result.operation.state == "partial", earlier.result.operation.error == nil {
                    let again = AppliedPreparation(earlier.result, report: inspection.report, isRechecked: true)
                    applied = again
                    if let settled = again.settledInput { aligned = settled }
                }
                if let platform = inspection.selection.platform { settingsPlatform = platform }
                targets = inspection.targets
                devices = inspection.targets?.devices ?? []
                runningDevices = running
                chooseDevice(inspection)
                if let continuation {
                    let kept = continuation.device(in: devices, chosen: device)
                    if kept != device { device = kept; automaticDevice = nil }
                }
                if let targets = inspection.targets {
                    if !scheme.isEmpty && !targets.schemes.contains(scheme) { scheme = "" }
                    if !configuration.isEmpty && !targets.configurations.contains(configuration) { configuration = "" }
                    if !module.isEmpty && !targets.modules.contains(module) { module = "" }
                    if !variant.isEmpty && !targets.variants.contains(variant) { variant = "" }
                }
                let state: ProjectReadiness
                // The folder or its permission may have changed while the check ran.
                let stillPermitted = checksCode && permissions.isAllowed(directory)
                allowed = stillPermitted
                // The choice already made the plan of its platform. Without a choice the person is asked before any plan.
                let made = kept == nil ? selected?.preparation : nil
                if stillPermitted, made != nil || withPlan || opened(inspection).needsPlan, selected == nil || selected?.platform != nil {
                    let plan: PreparationResult
                    if let made { plan = made } else {
                        session.progress = "필요한 변경 계획 확인 중"
                        // Plan only: the same read-only plan that `mobile setup --plan` returns, for the platform to run.
                        let platform = inspection.selection.platform
                        plan = await PreparationExecution.run(input: input, planOnly: true, module: platform == .ios ? nil : planModule,
                                                              variant: platform == .ios ? nil : planVariant, only: platform)
                        try Task.checkCancellation()
                    }
                    preparation = plan
                    try await readLicenses(plan.plan, input: input)
                    forecast = nil
                    if let made = plan.plan { forecast = try await ApprovalForecast.read(after: made, input: input) }
                    state = ProjectReadiness.judge(plan, requiredInput: requiredInput, report: inspection.report, aligned: aligned)
                } else {
                    preparation = nil
                    forecast = nil
                    // The platform is chosen after the folder is allowed. Until then the iOS side says the most.
                    if !stillPermitted, let candidate = inspection.selection.selected,
                       let platform = inspection.selection.platform ?? [.ios, .android].first(where: candidate.platforms.contains) {
                        session.progress = "설치할 것 확인 중"
                        forecast = try await ApprovalForecast.read(input: projectInput(platform), platform: platform)
                    }
                    state = stillPermitted || inspection.selection.error != nil ? opened(inspection) : .needsPermission
                }
                checked = true
                switch state {
                case .ready: nextFocus = runFocus
                case _ where continuation != nil && !requiredInput.isEmpty: nextFocus = field(for: requiredInput) ?? .recheck
                case _ where runFocus == .device: nextFocus = .device
                case .needsSelection(let fields): nextFocus = field(for: fields) ?? .recheck
                // Also with a plan to approve: focus starts at the top, so the plan is passed before its approval.
                default: nextFocus = .recheck
                }
                resultFocus = .readiness
                say(planApprovedAhead == nil ? headline(during: nil).spoken : "허용할 때 함께 승인한 설치를 시작합니다.")
            } catch is CancellationError {
                self.error = nil
                nextFocus = .recheck
                say("환경 확인 취소됨. 변경하지 않았습니다.")
            } catch {
                let reason = GUIText.projectText(error.localizedDescription)
                self.error = reason
                checkFailed = true
                nextFocus = .recheck
                say("환경 확인 실패: \(reason)")
            }
        }
    }

    @MainActor private func chooseDevice(_ inspection: EnvironmentInspection) {
        automaticDevice = nil
        if let pickedDevice {
            device = devices.contains { $0.id == pickedDevice } ? pickedDevice : ""
        } else if let app = inspection.selection.selected, let platform = inspection.selection.platform {
            let selection = DeviceSelection.run(devices, declared: inspection.targets?.device, app: app, directory: directory, platform: platform)
            automaticDevice = selection
            device = selection.device ?? ""
        } else {
            device = ""
        }
    }

    /// Only reads. Without the text the step stays in the list of what the person does by hand.
    @MainActor private func readLicenses(_ plan: PreparationPlan?, input: ProjectInspectionInput) async throws {
        licenseError = nil
        guard let plan, plan.steps.contains(where: AndroidLicenseConsent.isWaiting) else { licenseReading = nil; return }
        session.progress = "Android SDK 라이선스 전문 확인 중"
        licenseReading = try await AndroidLicenseConsent.read(for: plan, runner: SystemProcessRunner(environment: input.environment))
    }

    /// The person's own press for this one text. Its packages can be approved after the next check.
    @MainActor private func accept(_ document: AndroidLicenseConsent.Document) {
        guard !busy else { return }
        do { try AndroidLicenseConsent.accept(document) } catch {
            licenseError = Self.sentence(error)
            say(licenseError ?? "")
            return
        }
        inspect(withPlan: true, keepsPlatform: true)
    }

    /// Not on the main thread: it reads files of a folder that may be large.
    private static func defaultScheme(_ input: ProjectInspectionInput) async -> String? {
        await Task.detached { SchemeDefault.choose(input) }.value
    }

    private static func sentence(_ error: any Error) -> String {
        guard let error = (error as? ResourceConflict)?.domainError ?? (error as? DomainError) else { return error.localizedDescription }
        return "\(GUIText.projectText(error.message)) \(GUIText.projectText(error.remediation.summary))"
    }

    private func field(for input: [String]) -> Field? {
        let fields: [String: Field] = ["--app": .app, "--platform": .platform, "--device": .device, "--scheme": .scheme,
            "--configuration": .configuration, "--entrypoint": .entrypoint, "--port": .port, "--module": .module, "--variant": .variant, "--trust-repository": .trust]
        return input.lazy.compactMap { fields[$0] }.first
    }

    @MainActor private func cancel() {
        session.cancel()
        say(session.statusText)
    }

    @MainActor private func execute(_ kind: WorkflowKind) {
        guard !busy, kind == .down || confirmAllowed() else { return }
        // Another button was pressed since, also when it stops below before it starts.
        if kind != .up { waitingRun = nil }
        // What is stopped is the last run, also when the window has chosen the other platform since.
        let ran = kind == .down && platform.isEmpty
            ? startedPlatform ?? selectedCandidate.flatMap { LastRunStore.user.platform(of: directory, app: $0.id) } : nil
        let selectedPlatform = ran ?? runPlatform
        let usesPort = kind == .up || (kind == .build && result?.selection.selected?.framework == .reactNative)
        if (kind == .up || (kind == .build && selectedPlatform == .ios && selectedCandidate?.framework == .flutter)), device.isEmpty {
            // First, because a port error is the main action. The headline already says it while the device is all that is missing.
            error = nil
            if kind == .up { waitForChoice() }
            switch mainAction { case .device: break; default: error = runDevice.title }
            moveFocus(to: runDevice == .open ? .device : .recheck)
            say(runDevice.title ?? "")
            return
        }
        if usesPort, !port.isEmpty, Int(port).map({ (1...65535).contains($0) }) != true {
            error = Self.portError
            moveFocus(to: .port)
            say(Self.portError)
            return
        }
        headerBefore = commands
        error = nil
        workflow = nil
        automaticPort = nil
        windowFailed = false
        prebuild = prebuild?.lasting
        events = []
        session.progress = "선택과 환경 확인"
        let generation = UUID()
        executionID = generation
        let typedPort = usesPort && !port.isEmpty ? Int(port) : nil
        let project = ProjectInspectionInput(directory: directory, environment: ProcessInfo.processInfo.environment, app: app.isEmpty ? nil : app,
            platform: selectedPlatform, entrypoint: entrypoint.isEmpty ? nil : entrypoint)
        let input = WorkflowInput(project: project,
            device: (kind == .up || (kind == .build && selectedPlatform == .ios)) && !device.isEmpty ? device : nil,
            scheme: kind != .down && !scheme.isEmpty ? scheme : nil,
            configuration: kind != .down && !configuration.isEmpty ? configuration : nil,
            module: kind != .down && !module.isEmpty ? module : nil,
            variant: kind != .down && !variant.isEmpty ? variant : nil,
            port: typedPort,
            preparedDependencies: kind != .down && (result?.selection.selected?.framework == .reactNative || result?.selection.selected?.framework == .flutter) && preparedDependencies)
        if kind == .up { startedPlatform = selectedPlatform }
        activity = .workflow(kind)
        session.start {
            defer { activity = nil; headerBefore = nil }
            let selected = kind == .up ? result?.selection.selected : nil
            var dependencies: DependencyInput?
            if let selected { dependencies = await PreparationExecution.dependencyInput(of: selected) }
            var input = input
            // Read again: `mobile.yml` may declare one since the check, and that comes first.
            if kind != .down, selectedPlatform == .ios, input.scheme == nil { input.scheme = await Self.defaultScheme(project) }
            input.choosesPort = kind == .up && input.port == nil
            if input.choosesPort, let free = try? await PortSelection.run(input: project) {
                input.port = free
                automaticPort = free
            }
            let output = await WorkflowExecution.run(kind, input: input) { event in
                Task { @MainActor in
                    guard executionID == generation else { return }
                    events.append(event)
                    if events.count > 30 { events.removeFirst(events.count - 30) }
                    session.record(event)
                }
            }
            workflow = output
            applied = applied?.followed(by: output)
            runIsLatest = true
            if output.operation.state == "succeeded", kind != .build { entry.isRunning = kind == .up }
            if output.operation.state == "succeeded", kind == .up, let device = output.operation.device { runningDevices.insert(device) }
            if kind == .up, selectedPlatform == .ios, output.operation.state == "succeeded", let device = output.operation.device {
                session.progress = "시뮬레이터 창을 여는 중"
                let shown = await SimulatorWindow.show(device: device, environment: project.environment)
                windowFailed = !shown && !Task.isCancelled
            }
            if let selected, output.operation.state == "succeeded" {
                aligned = dependencies?.settled(leaving: await PreparationExecution.dependencyInput(of: selected))
            }
            // Also a run that failed once its app had a device. Only the default of a later choice, so a record that cannot be
            // written changes nothing here.
            if let selected, let selectedPlatform, output.operation.state == "succeeded" || output.deviceApp != nil {
                try? LastRunStore.user.record(selectedPlatform, device: output.operation.device, appID: output.deviceApp,
                                                scheme: selectedPlatform == .ios ? input.scheme ?? output.operation.scheme : nil, of: directory, app: selected.id)
            }
            if kind != .down {
                targets = WorkflowOperation.guiTargets(targets, after: output.operation, devicesLoaded: output.devicesLoaded)
                devices = targets?.devices ?? []
                // Clearing a project target would refresh and hide this result; execution already rejects an unlisted one.
                if !device.isEmpty && !devices.contains(where: { $0.id == device }) { device = "" }
            }
            switch output.operation.state {
            case "needs-selection": nextFocus = field(for: output.operation.requiredInput) ?? .recheck
            case "succeeded": nextFocus = kind == .up ? .down : runFocus
            default: nextFocus = .recheck
            }
            reveal = Region.readiness
            resultFocus = headline(during: nil).asks(for: output) ? .readiness : .workflow
            let spoken = FailureSummary(workflow: output)?.spoken ?? GUIText.spoken("\(GUIText.operation(output.operation.kind)): \(GUIText.state(output.operation.state))",
                [(output.up?.failure?.message ?? output.down?.failure?.message).map { "\(outcomeLabel(output.operation.state)): \(GUIText.projectText($0))" },
                 output.unsaidNextAction.map(GUIText.projectText)])
            say(windowFailed ? "\(spoken) \(GUIText.simulatorWindowFailed)" : spoken)
        }
    }

    /// Runs only after the user approved this exact plan-id. Later plans run only within what its approval showed.
    /// `thenRun`: once it is done and checked again, the window goes on as if `실행` were pressed.
    /// `forecast`: what was shown and approved beside this plan.
    /// `continuing`: the permission that approved it ahead. Only a device that the person picked there is kept.
    @MainActor private func prepare(_ plan: PreparationPlan, thenRun: Bool, forecast: ApprovalForecast?, continuing: RunContinuation? = nil) {
        guard !busy else { return }
        guard confirmAllowed() else { continuation = nil; return }
        let forecast = forecast.flatMap { $0.applies(to: plan) ? $0 : nil }
        continuation = thenRun ? continuing ?? RunContinuation(device: device) : nil
        let input = ProjectInspectionInput(directory: directory, environment: ProcessInfo.processInfo.environment,
            app: app.isEmpty ? nil : app, platform: runPlatform,
            entrypoint: entrypoint.isEmpty ? nil : entrypoint, scheme: scheme.isEmpty ? automaticScheme : scheme, choosesDevice: true)
        let trust = allowed, only = runPlatform
        let module = module.isEmpty || only == .ios ? nil : module
        let variant = variant.isEmpty || only == .ios ? nil : variant
        let generation = UUID()
        executionID = generation
        headerBefore = commands
        error = nil
        applied = nil // An earlier outcome is not this run's.
        runIsLatest = false
        prebuild = prebuild?.lasting
        activity = .preparing
        events = []; session.progress = "준비 조건 확인"
        session.start {
            defer { activity = nil; headerBefore = nil }
            let output = await PreparationExecution.runApproved(plan, input: input, trustRepository: trust, module: module, variant: variant, only: only, forecast: forecast) { event in
                Task { @MainActor in
                    guard executionID == generation else { return }
                    events.append(event)
                    if events.count > 30 { events.removeFirst(events.count - 30) }
                    session.record(event)
                }
            }
            guard executionID == generation else { return }
            let outcome = AppliedPreparation(output, report: result?.report)
            if let settled = outcome.settledInput { aligned = settled }
            if outcome.goesOnToCheck(thenRun: thenRun) {
                applied = outcome
                refreshAfterIdle = true
                say("환경 준비: \(GUIText.state(output.operation.state))")
                return
            }
            // A changed plan replaces the one shown; any other outcome is shown beside the plan it came from.
            let replanned = outcome.isReplanned
            if replanned, let plan = output.plan {
                // Cancelled while it read: the plan is shown with what is missing.
                do { try await readLicenses(plan, input: input) } catch { licenseReading = AndroidLicenseConsent.unread(for: plan) }
                self.forecast = try? await ApprovalForecast.read(after: plan, input: input)
            }
            if replanned { preparation = output; planOpen = true } else { applied = outcome }
            switch output.operation.state {
            case "needs-selection": nextFocus = field(for: output.operation.requiredInput) ?? .recheck
            case "waiting-manual": nextFocus = field(for: output.operation.requiredInput) ?? .recheck
            case "succeeded": refreshAfterIdle = true; nextFocus = runFocus
            default: nextFocus = .recheck
            }
            if !refreshAfterIdle { continuation = nil }
            reveal = Region.readiness
            // The license texts stand above the plan, and the headline names them.
            if replanned, !licenses.isEmpty {
                resultFocus = .readiness
                say(headline(during: nil).spoken)
                return
            }
            resultFocus = replanned ? .plan : .preparation
            say(FailureSummary(preparation: output)?.beside(nil, prebuildOffered: prebuildIsOffered).spoken ?? GUIText.spoken("환경 준비: \(GUIText.state(output.operation.state))",
                [output.operation.state == "waiting-manual" ? GUIText.manualPreparationGuidance : nil,
                 output.operation.error.map(GUIText.projectText), output.operation.nextAction.map(GUIText.projectText)]))
        }
    }
}
#endif
