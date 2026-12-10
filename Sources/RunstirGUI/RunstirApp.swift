#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import SwiftUI

@main
struct RunstirApp {
    @MainActor static func main() {
        FlutterAndroidChildClient.runIfRequested()
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var windows: [FolderIdentity: NSWindow] = [:]
    private var fileWindows: [String: NSWindow] = [:]
    private var sessions: [ObjectIdentifier: GUIOperationSession] = [:]
    private var terminating = false
    private var welcome: NSWindow?

    private let recentMenu = NSMenu(title: "최근 항목")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Runstir 정보", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "프로젝트 열기…", action: #selector(openProject), keyEquivalent: "o").target = self
        appMenu.addItem(withTitle: "앱 파일 열기…", action: #selector(openAppFile), keyEquivalent: "O").target = self
        let recent = NSMenuItem(title: "최근 항목", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recent.submenu = recentMenu
        appMenu.addItem(recent)
        // The key window receives performClose, so Cmd-W reaches the same close sheet as the title bar.
        appMenu.addItem(withTitle: "창 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Runstir 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        menu.addItem(item)
        // Without an Edit menu Cmd-C, Cmd-V and Cmd-A do not reach text fields or selectable text.
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let edit = NSMenuItem()
        edit.submenu = editMenu
        menu.addItem(edit)
        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let window = NSMenuItem()
        window.submenu = windowMenu
        menu.addItem(window)
        NSApplication.shared.windowsMenu = windowMenu
        NSApplication.shared.mainMenu = menu
        let welcomeWindow = makeWindow(title: "Runstir")
        welcome = welcomeWindow
        refreshWelcome()
        welcomeWindow.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func refreshWelcome() {
        welcome?.contentView = NSHostingView(rootView: WelcomeView(
            projects: RecentItems.paths(.project), files: RecentItems.paths(.file),
            openProject: { self.openProject() }, openAppFile: { self.openAppFile() },
            openRecentProject: { self.open(directory: URL(fileURLWithPath: $0)) },
            openRecentFile: { self.open(file: URL(fileURLWithPath: $0)) }))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        func add(_ paths: [String], _ action: Selector) {
            for path in paths {
                let item = menu.addItem(withTitle: URL(fileURLWithPath: path).lastPathComponent, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = path
                item.toolTip = path
            }
        }
        let projects = RecentItems.paths(.project), files = RecentItems.paths(.file)
        add(projects, #selector(openRecentProject(_:)))
        if !projects.isEmpty && !files.isEmpty { menu.addItem(.separator()) }
        add(files, #selector(openRecentFile(_:)))
        if projects.isEmpty && files.isEmpty {
            menu.addItem(withTitle: "최근 항목 없음", action: nil, keyEquivalent: "").isEnabled = false
        } else {
            menu.addItem(.separator())
            menu.addItem(withTitle: "목록 지우기", action: #selector(clearRecent), keyEquivalent: "").target = self
        }
    }

    @objc private func openRecentProject(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { open(directory: URL(fileURLWithPath: path)) }
    }

    @objc private func openRecentFile(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { open(file: URL(fileURLWithPath: path)) }
    }

    @objc private func clearRecent() {
        RecentItems.clear()
        refreshWelcome()
    }

    @objc func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.applicationVersion: runstirProductVersion])
    }

    @objc func openProject() {
        guard !terminating else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        open(directory: directory)
    }

    private func open(directory: URL) {
        guard !terminating else { return }
        do {
            let identity = try FolderIdentity(directory: directory)
            if let existing = windows[identity] { existing.makeKeyAndOrderFront(nil); return }
            let window = makeWindow(title: "Runstir — \(directory.lastPathComponent)")
            let session = GUIOperationSession()
            sessions[ObjectIdentifier(window)] = session
            window.delegate = self
            window.contentView = NSHostingView(rootView: InspectionView(directory: URL(fileURLWithPath: identity.path), session: session))
            windows[identity] = window
            window.makeKeyAndOrderFront(nil)
            RecentItems.note(identity.path, kind: .project)
            refreshWelcome()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    @objc func openAppFile() {
        guard !terminating else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Simulator .app, 실기기 Development·Ad Hoc .app·.ipa 또는 단일 APK를 선택하세요. 파일 선택으로 설치하지 않습니다."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        open(file: file)
    }

    private func open(file: URL) {
        guard !terminating else { return }
        do {
            let identity = try AppFileIdentity(url: file)
            // Re-read each window's selected path: an atomic replacement must not
            // leave a stale inode mapping that merges two now-distinct files.
            if let existing = fileWindows[identity.path] ?? fileWindows.first(where: {
                (try? AppFileIdentity(url: URL(fileURLWithPath: $0.key))) == identity
            })?.value { existing.makeKeyAndOrderFront(nil); return }
            let window = makeWindow(title: "Runstir — \(file.lastPathComponent)")
            let session = GUIOperationSession()
            sessions[ObjectIdentifier(window)] = session
            window.delegate = self
            window.contentView = NSHostingView(rootView: AppFileView(file: URL(fileURLWithPath: identity.path), session: session))
            fileWindows[identity.path] = window
            window.makeKeyAndOrderFront(nil)
            RecentItems.note(identity.path, kind: .file)
            refreshWelcome()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let session = sessions[ObjectIdentifier(sender)], session.task != nil else { return true }
        guard sender.attachedSheet == nil else { return false }
        // A requested cancellation cannot be withdrawn, so a second close only waits for it.
        if session.cancelling {
            session.cancel { sender.close() }
            announce("취소가 끝나면 창을 닫습니다. \(session.activity.isEmpty ? "작업" : session.activity)을 취소하는 중입니다.")
            return false
        }
        let alert = NSAlert()
        alert.messageText = "이 창에서 작업이 진행 중입니다."
        alert.informativeText = """
            현재 작업: \(session.activity.isEmpty ? "작업" : session.activity)
            작업 계속은 창과 작업을 그대로 둡니다. 취소 후 닫기는 새 단계를 막고 실행 중인 도구가 반환된 뒤 창을 닫습니다.
            완료한 설치, 실행한 모바일 앱과 기기는 창을 닫아도 종료하지 않습니다. 프로젝트 앱은 프로젝트 창의 종료(down)로만 종료합니다.
            Return 키는 "작업 계속"을 선택합니다.
            """
        alert.addButton(withTitle: "작업 계속")
        alert.addButton(withTitle: "취소 후 닫기")
        alert.beginSheetModal(for: sender) { response in
            Task { @MainActor in
                if response == .alertSecondButtonReturn { session.cancel { sender.close() } }
            }
        }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateLater }
        let active = sessions.values.filter { $0.task != nil }
        guard !active.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "\(active.count)개 작업이 진행 중입니다."
        let lines = sender.windows.compactMap { window in
            sessions[ObjectIdentifier(window)].flatMap {
                $0.task == nil ? nil : GUIText.activeTask(window: window.title, activity: $0.activity, cancelling: $0.cancelling)
            }
        }
        alert.informativeText = lines.joined(separator: "\n")
            + "\n작업 계속은 Runstir와 모든 작업을 유지합니다. 모두 취소 후 종료는 새 단계를 막고 모든 도구가 반환될 때까지 창을 유지한 뒤 종료합니다. 실행을 마친 모바일 앱과 기기는 종료하지 않습니다.\nReturn 키는 \"작업 계속\"을 선택합니다."
        alert.addButton(withTitle: "작업 계속")
        alert.addButton(withTitle: "모두 취소 후 종료")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        terminating = true
        sessions.values.forEach { $0.stopAcceptingNewOperations() }
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                for session in active { group.addTask { await session.cancelAndWait() } }
                await group.waitForAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func makeWindow(title: String) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 480)
        window.center()
        return window
    }
}

extension GUIOperationSession {
    /// Cancellation names the step still returning instead of claiming a stop it cannot force.
    var statusText: String {
        guard cancelling else { return progress }
        return "취소하는 중입니다. 실행 중인 도구가 끝날 때까지 기다려 주세요."
            + (progress.isEmpty ? "" : " 현재 단계: \(progress)")
    }
}

/// Cancellation and missing input are not labeled as failures.
func outcomeLabel(_ state: String) -> String {
    switch state {
    case "cancelled": "취소됨"
    case "needs-selection": "선택 필요"
    case "needs-approval": "승인 필요"
    case "waiting-manual": "직접 준비 필요"
    default: "실패"
    }
}

/// VoiceOver hears results and state changes without moving the keyboard focus.
@MainActor func announce(_ text: String) {
    AccessibilityNotification.Announcement(text).post()
}

@MainActor private var pendingAnnouncement = 0

/// A keyboard focus move speaks its own caption and cuts off an announcement made in the same moment,
/// so a result that also moves focus is announced once that caption is done. A newer one replaces it.
@MainActor func announceAfterFocus(_ text: String) {
    pendingAnnouncement += 1
    let generation = pendingAnnouncement
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(700))
        guard generation == pendingAnnouncement else { return }
        announce(text)
    }
}

struct InspectionView: View {
    private enum Field: Hashable { case app, platform, device, scheme, configuration, module, variant, entrypoint, port, trust, recheck, plan, approve, preparedDependencies }
    private enum Region: Hashable { case inspection, preparation, workflow }
    let directory: URL
    let session: GUIOperationSession
    @State private var app = ""
    @State private var platform = ""
    @State private var result: EnvironmentInspection?
    @State private var error: String?
    @State private var checking = false
    @State private var device = ""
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
    @State private var executionID: UUID?
    @State private var devices: [RuntimeDeviceCandidate] = []
    @State private var preparation: PreparationResult?
    @State private var repositoryTrusted = false
    @FocusState private var focus: Field?
    /// Controls stay disabled until the session ends, so focus moves only once the window is idle.
    @State private var nextFocus: Field?
    @AccessibilityFocusState private var resultFocus: Region?
    private var busy: Bool { checking || running != nil || !session.acceptsNewOperations }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(directory.path).font(.headline).textSelection(.enabled)
                    if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    targetSection
                    inspectionSection
                    preparationSection
                    workflowSection
                    if !events.isEmpty {
                        DisclosureGroup("실행 상세") {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(events, id: \.sequence) { event in
                                        Text("\(event.stageId ?? event.kind): \(event.state)\(event.detail.map { " — \($0)" } ?? "")")
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }.frame(maxHeight: 130)
                        }
                    }
                }.padding(20)
            }
            Divider()
            actionBar.padding(12)
        }.task { inspect() }
            .onChange(of: platform) { _, _ in
                device = ""; devices = []; targets = nil; workflow = nil
                preparation = nil; repositoryTrusted = false
                scheme = ""; configuration = ""; module = ""; variant = ""
                port = ""
                preparedDependencies = false
                inspect()
            }
            .onChange(of: app) { _, _ in
                platform = ""
                device = ""; devices = []; targets = nil; workflow = nil
                preparation = nil; repositoryTrusted = false
                scheme = ""; configuration = ""; module = ""; variant = ""
                entrypoint = ""; port = ""
                preparedDependencies = false
                inspect()
            }
            .onChange(of: scheme) { _, _ in configuration = ""; refreshTargets() }
            .onChange(of: module) { _, _ in variant = ""; refreshTargets() }
            .onChange(of: configuration) { _, _ in refreshTargets() }
            .onChange(of: variant) { _, _ in refreshTargets() }
            .onChange(of: preparedDependencies) { _, _ in
                // Only Flutter inspection depends on this choice; RN keeps its selected device.
                if result?.selection.selected?.framework == .flutter { refreshTargets() }
            }
            .onChange(of: busy) { _, busy in
                if !busy, let nextFocus { focus = nextFocus; self.nextFocus = nil }
            }
            .onDisappear { session.cancel() }
    }

    private var targetSection: some View {
        StepSection(title: "1. 대상 선택") {
            HStack {
                Picker("앱", selection: $app) {
                    Text("자동 선택").tag("")
                    ForEach(result?.selection.candidates ?? [], id: \.id) { candidate in
                        Text("\(candidate.id) · \(candidate.framework.displayName)").tag(candidate.id)
                    }
                }.disabled(busy).focused($focus, equals: .app)
                Picker("플랫폼", selection: $platform) {
                    Text("자동 선택").tag("")
                    ForEach(selectedCandidate?.platforms ?? [], id: \.rawValue) { candidate in
                        Text(candidate == .ios ? "iOS" : "Android").tag(candidate.rawValue)
                    }
                }.disabled(busy || selectedCandidate == nil).focused($focus, equals: .platform)
            }
            Picker("기기", selection: $device) {
                Text("기기를 선택하세요").tag("")
                ForEach(devices, id: \.id) { candidate in
                    Text("\(candidate.name) / \(candidate.detail)\(candidate.origin.map { " / " + $0.displayName } ?? "")\(candidate.avdDirectory.map { " / " + $0 } ?? "")").tag(candidate.id)
                }
            }.disabled(busy || devices.isEmpty).focused($focus, equals: .device)
            HStack {
                if platform == "android" || (platform.isEmpty && result?.selection.platform == .android) {
                    choicePicker("모듈", selection: $module, options: targets?.modules ?? [], defaultValue: targets?.module, field: .module)
                    choicePicker("빌드 변형", selection: $variant, options: targets?.variants ?? [], defaultValue: targets?.variant, field: .variant)
                } else {
                    choicePicker("Scheme", selection: $scheme, options: targets?.schemes ?? [], defaultValue: targets?.scheme, field: .scheme)
                    choicePicker("빌드 구성", selection: $configuration, options: targets?.configurations ?? [], defaultValue: targets?.configuration, field: .configuration)
                }
            }.disabled(busy)
            if let action = targets?.nextAction { Text("선택 항목을 확인하지 못했습니다: \(action)").foregroundStyle(.secondary) }

            if result?.selection.selected?.framework == .reactNative {
                TextField("Metro 포트 (기본값: 8081)", text: $port).disabled(busy).focused($focus, equals: .port)
                    .accessibilityLabel("Metro 포트").help("1부터 65535까지 입력하세요. 비워 두면 8081을 사용합니다.")
            } else if result?.selection.selected?.framework == .flutter {
                HStack {
                    TextField("실행 파일 경로 (기본값: lib/main.dart)", text: $entrypoint)
                        .focused($focus, equals: .entrypoint).accessibilityLabel("Flutter 실행 파일 경로")
                        .help("선택한 Flutter 앱 안에 있는 Dart 파일의 상대 경로를 입력하세요.")
                    TextField("VM 서비스 포트 (자동 할당)", text: $port).focused($focus, equals: .port)
                        .accessibilityLabel("Flutter VM 서비스 포트").help("1부터 65535까지 입력하세요. 비워 두면 사용 가능한 포트를 할당합니다.")
                }.disabled(busy)
            }
            if result?.selection.selected?.framework == .reactNative || result?.selection.selected?.framework == .flutter {
                Toggle("미리 준비한 의존성 사용", isOn: $preparedDependencies)
                    .disabled(busy).focused($focus, equals: .preparedDependencies)
                    .accessibilityIdentifier("project.prepared-dependencies")
                    .accessibilityHint("RN·Flutter의 빌드와 실행, Flutter 환경 확인에 적용합니다. 의존성 재설치와 lock 정렬·Flutter 플러그인 정합성 재검증을 생략합니다. Flutter 파일 링크는 Git에 기록된 프로젝트 내부 소스만 허용합니다.")
                Text("의존성 재설치와 lock 정렬·Flutter 플러그인 정합성 재검증을 생략합니다. Flutter는 환경 확인에도 적용합니다. 준비 상태를 직접 확인한 경우에 선택하세요. Flutter 파일 링크는 Git에 기록된 프로젝트 내부 소스만 허용합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var inspectionSection: some View {
        StepSection(title: "2. 환경 확인") {
            Button(result == nil ? "환경 확인" : "환경 다시 확인") { inspect() }.keyboardShortcut("r").disabled(busy)
                .focused($focus, equals: .recheck)
                .accessibilityHint("선택한 앱과 플랫폼의 현재 상태를 다시 확인합니다. 변경하지 않습니다.")
            if let result {
                Text(inspectionSummary(result)).font(.headline)
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: .inspection)
                if let selected = result.selection.selected {
                    Text("검사 대상: \(selected.id) / \(result.selection.platform?.rawValue ?? "플랫폼 선택 필요")")
                }
                if let selectionError = result.selection.error { Text("실패: \(selectionError)").foregroundStyle(.red) }
                if !result.selection.requiredInput.isEmpty {
                    Text("선택 필요: \(result.selection.requiredInput.map(GUIText.field).joined(separator: ", "))")
                }
                if result.selection.candidates.isEmpty { Text("프로젝트를 찾지 못했습니다. 호스트 검사만 표시합니다.") }
                let checks = result.report.checks
                // Problems first, in severity order. Passing checks fold away but are never dropped.
                ForEach([CheckStatus.error, .warning, .unknown], id: \.self) { status in
                    ForEach(checks.filter { $0.status == status }, id: \.id) { CheckRow(check: $0) }
                }
                let passed = checks.filter { $0.status == .pass }
                if !passed.isEmpty {
                    DisclosureGroup("확인됨 \(passed.count)개") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(passed, id: \.id) { CheckRow(check: $0) }
                        }.padding(.top, 4)
                    }
                }
            }
        }.textSelection(.enabled)
    }

    private var preparationSection: some View {
        StepSection(title: "3. 환경 준비") {
            HStack {
                Button("준비 계획 확인") { prepare() }.disabled(busy).focused($focus, equals: .plan)
                Toggle("저장소 스크립트 실행 허용", isOn: $repositoryTrusted)
                    .help("이 저장소의 준비 스크립트 실행을 허용합니다. 변경 계획의 승인과 라이선스 동의·관리자 권한은 각각 필요합니다.")
                    .disabled(busy).focused($focus, equals: .trust)
                Button("계획 승인하고 준비") { prepare(approvedPlanID: preparation?.plan?.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || preparation?.plan == nil).focused($focus, equals: .approve)
                    .accessibilityHint(preparation?.plan.map { "계획 식별자 \(GUIText.spokenPrefix($0.id))로 시작하는 계획만 승인합니다. 저장소 스크립트 실행 허용은 별도입니다." } ?? "먼저 준비 계획을 확인하세요.")
            }
            if let preparation {
                VStack(alignment: .leading, spacing: 4) {
                    Text("환경 준비: \(GUIText.state(preparation.operation.state))").help("종료 코드: \(preparation.exitCode)").font(.headline)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: .preparation)
                    if preparation.operation.state == "waiting-manual" {
                        Text(GUIText.manualPreparationGuidance)
                    }
                    if let plan = preparation.plan {
                        PlanIdentifierView(id: plan.id)
                        Text("\(plan.projectKind) 준비 대상: \(plan.platforms.map { $0.platform.rawValue }.joined(separator: ", "))")
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(plan.inspectionLines, id: \.self) { Text($0) }
                                ForEach(plan.steps, id: \.id) { step in
                                    Text("\(step.id) [\(step.kind)] → \(step.target)")
                                    if let required = step.required { Text("요구: \(required)") }
                                    if let command = step.command { Text("명령: \(command)") }
                                    if let advice = step.remediation { Text(advice.summary) }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 150)
                        Text(plan.platforms.map { "\($0.platform.rawValue): \(GUIText.state($0.state))" }.joined(separator: " / "))
                    }
                    if let error = preparation.operation.error { Text("\(outcomeLabel(preparation.operation.state)): \(error)").foregroundStyle(.red) }
                    if !preparation.operation.completed.isEmpty { Text("완료한 변경: \(preparation.operation.completed.joined(separator: ", "))") }
                    if !preparation.operation.remaining.isEmpty { Text("남은 작업: \(preparation.operation.remaining.joined(separator: ", "))") }
                    ForEach(preparation.operation.changedFiles, id: \.self) { Text("변경 파일: \($0)") }
                    if let next = preparation.operation.nextAction { Text("다음 단계: \(next)") }
                    if let log = preparation.operation.log { PathLine(label: "설치 로그", path: log) }
                }.textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var workflowSection: some View {
        if let workflow {
            StepSection(title: "실행 결과") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(GUIText.operation(workflow.operation.kind)): \(GUIText.state(workflow.operation.state))").help("종료 코드: \(workflow.exitCode)").font(.headline)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($resultFocus, equals: .workflow)
                    if let message = workflow.up?.failure?.message ?? workflow.down?.failure?.message { Text("\(outcomeLabel(workflow.operation.state)): \(message)").foregroundStyle(.red) }
                    ForEach(workflow.down?.toolFailures ?? [], id: \.self) { Text($0).foregroundStyle(.red) }
                    ForEach(workflow.down?.items ?? [], id: \.id) { item in
                        Text("\(item.id): \(item.status.rawValue)\(item.detail.map { " — \($0)" } ?? "")")
                    }
                    if !workflow.operation.requiredInput.isEmpty { Text("선택 필요: \(workflow.operation.requiredInput.map(GUIText.field).joined(separator: ", "))") }
                    if !workflow.operation.schemes.isEmpty { Text("Scheme 선택지: \(workflow.operation.schemes.joined(separator: ", "))") }
                    if !workflow.operation.configurations.isEmpty { Text("빌드 구성 선택지: \(workflow.operation.configurations.joined(separator: ", "))") }
                    if !workflow.operation.modules.isEmpty { Text("모듈 선택지: \(workflow.operation.modules.joined(separator: ", "))") }
                    if !workflow.operation.variants.isEmpty { Text("빌드 변형 선택지: \(workflow.operation.variants.joined(separator: ", "))") }
                    if let next = workflow.operation.nextAction { Text("다음 단계: \(next)") }
                    ForEach(workflow.operation.remaining, id: \.self) { Text("남은 작업: \($0)") }
                    if let uri = workflow.operation.developmentServiceURI { Text("Flutter VM 서비스: \(uri)") }
                    if workflow.operation.preparedDependencies == true { Text("미리 준비한 의존성 사용: 재설치·lock 정렬·Flutter 플러그인 정합성 재검증을 생략했습니다") }
                    if let log = workflow.up?.context.buildLog { PathLine(label: "빌드 로그", path: log) }
                }.textSelection(.enabled)
            }
        }
    }

    /// Stays below the scrolling content so the next action is always in the same place.
    private var actionBar: some View {
        HStack {
            Button("빌드") { execute(.build) }.disabled(busy)
            Button("실행") { execute(.up) }.buttonStyle(.borderedProminent).disabled(busy)
            Button("종료") { execute(.down) }.disabled(busy)
                .accessibilityHint("이 프로젝트가 실행한 앱과 개발 서버를 종료합니다. 다른 프로젝트의 자원은 유지합니다.")
            if running != nil {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                // Before the growing status text, so the button does not move while it is aimed at.
                Button("작업 취소") { cancel() }.disabled(cancelling)
                    .accessibilityHint("이 창의 작업에서 새 단계를 시작하지 않습니다. 완료한 변경과 다른 창의 작업은 유지합니다.")
                Text(session.statusText).accessibilityLabel("작업 상태").accessibilityValue(session.statusText)
            }
            Spacer(minLength: 0)
        }
    }

    private var selectedCandidate: ProjectCandidate? {
        app.isEmpty ? result?.selection.selected : result?.selection.candidates.first { $0.id == app }
    }

    private func choicePicker(_ title: String, selection: Binding<String>, options: [String], defaultValue: String?, field: Field) -> some View {
        Picker(title, selection: selection) {
            Text(defaultValue.map { "기본값: \($0)" } ?? (options.isEmpty ? "환경 확인이 필요합니다" : "선택하세요")).tag("")
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }.disabled(options.isEmpty).focused($focus, equals: field)
            .accessibilityHint("프로젝트에서 확인한 항목 중에서 선택하세요.")
    }

    private func refreshTargets() {
        device = ""; devices = []; targets = nil; workflow = nil
        inspect()
    }

    @MainActor private func inspect() {
        guard !busy else { return }
        checking = true
        error = nil
        let environment = ProcessInfo.processInfo.environment
        let input = ProjectInspectionInput(directory: directory, environment: environment,
                                           app: app.isEmpty ? nil : app, platform: ProjectPlatform(rawValue: platform),
                                           entrypoint: entrypoint.isEmpty ? nil : entrypoint)
        // Inspect the same Flutter inputs that build/up will accept with this toggle.
        let prepared = result?.selection.selected?.framework == .flutter && preparedDependencies
        let generation = UUID()
        executionID = generation
        session.progress = "환경 확인 중"
        session.activity = "환경 확인"
        session.start {
            defer { checking = false }
            do {
                let inspection = try await EnvironmentInspection.run(input: input,
                    scheme: scheme.isEmpty ? nil : scheme, configuration: configuration.isEmpty ? nil : configuration,
                    module: module.isEmpty ? nil : module, variant: variant.isEmpty ? nil : variant, includeTargets: true,
                    preparedDependencies: prepared) { detail in
                    Task { @MainActor in if executionID == generation, session.task != nil { session.progress = "환경 확인 중 — \(detail)" } }
                }
                result = inspection
                targets = inspection.targets
                devices = inspection.targets?.devices ?? []
                if !device.isEmpty && !devices.contains(where: { $0.id == device }) { device = "" }
                if let targets = inspection.targets {
                    if !scheme.isEmpty && !targets.schemes.contains(scheme) { scheme = "" }
                    if !configuration.isEmpty && !targets.configurations.contains(configuration) { configuration = "" }
                    if !module.isEmpty && !targets.modules.contains(module) { module = "" }
                    if !variant.isEmpty && !targets.variants.contains(variant) { variant = "" }
                }
                nextFocus = field(for: inspection.selection.requiredInput + (inspection.targets?.requiredInput ?? [])) ?? .recheck
                resultFocus = .inspection
                announceAfterFocus(inspectionSummary(inspection))
            } catch is CancellationError {
                self.error = nil
                nextFocus = .recheck
                announceAfterFocus("환경 확인 취소됨. 변경하지 않았습니다.")
            } catch {
                self.error = error.localizedDescription
                nextFocus = .recheck
                announceAfterFocus("환경 확인 실패: \(error.localizedDescription)")
            }
        }
    }

    private func inspectionSummary(_ result: EnvironmentInspection) -> String {
        if result.selection.error != nil { return "환경 확인: 선택 오류" }
        let required = result.selection.requiredInput + (result.targets?.requiredInput ?? [])
        if !required.isEmpty { return "환경 확인: \(required.map(GUIText.field).joined(separator: ", ")) 선택이 필요합니다" }
        let count = { (status: CheckStatus) in result.report.checks.filter { $0.status == status }.count }
        return "환경 확인: 오류 \(count(.error))개 · 주의 \(count(.warning))개 · 확인 불가 \(count(.unknown))개"
    }

    private func field(for input: [String]) -> Field? {
        let fields: [String: Field] = ["--app": .app, "--platform": .platform, "--device": .device, "--scheme": .scheme,
            "--configuration": .configuration, "--entrypoint": .entrypoint, "--port": .port, "--module": .module, "--variant": .variant, "--trust-repository": .trust]
        return input.lazy.compactMap { fields[$0] }.first
    }

    @MainActor private func cancel() {
        session.cancel()
        announce(session.statusText)
    }

    @MainActor private func execute(_ kind: WorkflowKind) {
        guard !busy else { return }
        let selectedPlatform = ProjectPlatform(rawValue: platform) ?? result?.selection.platform
        let usesPort = kind == .up || (kind == .build && result?.selection.selected?.framework == .reactNative)
        if (kind == .up || (kind == .build && selectedPlatform == .ios && selectedCandidate?.framework == .flutter)), device.isEmpty {
            let message = "실행할 기기를 선택하세요."
            error = message
            focus = .device
            announceAfterFocus(message)
            return
        }
        if usesPort, !port.isEmpty, Int(port).map({ (1...65535).contains($0) }) != true {
            let message = "포트는 1부터 65535까지의 정수로 입력하세요."
            error = message
            announceAfterFocus(message)
            return
        }
        error = nil
        workflow = nil
        events = []
        session.progress = "선택과 환경 확인"
        session.activity = GUIText.operation(kind)
        let generation = UUID()
        executionID = generation
        let input = WorkflowInput(project: ProjectInspectionInput(directory: directory,
            environment: ProcessInfo.processInfo.environment, app: app.isEmpty ? nil : app,
            platform: ProjectPlatform(rawValue: platform), entrypoint: entrypoint.isEmpty ? nil : entrypoint),
            device: (kind == .up || (kind == .build && selectedPlatform == .ios)) && !device.isEmpty ? device : nil,
            scheme: kind != .down && !scheme.isEmpty ? scheme : nil,
            configuration: kind != .down && !configuration.isEmpty ? configuration : nil,
            module: kind != .down && !module.isEmpty ? module : nil,
            variant: kind != .down && !variant.isEmpty ? variant : nil,
            port: usesPort && !port.isEmpty ? Int(port) : nil,
            preparedDependencies: kind != .down && (result?.selection.selected?.framework == .reactNative || result?.selection.selected?.framework == .flutter) && preparedDependencies)
        session.start {
            let output = await WorkflowExecution.run(kind, input: input) { event in
                Task { @MainActor in
                    guard executionID == generation else { return }
                    events.append(event)
                    if events.count > 30 { events.removeFirst(events.count - 30) }
                    session.record(event)
                }
            }
            workflow = output
            if kind != .down {
                targets = WorkflowOperation.guiTargets(targets, after: output.operation, devicesLoaded: output.devicesLoaded)
                devices = targets?.devices ?? []
                // Clearing a project target would refresh and hide this result; execution already rejects an unlisted one.
                if !device.isEmpty && !devices.contains(where: { $0.id == device }) { device = "" }
            }
            switch output.operation.state {
            case "needs-selection": nextFocus = field(for: output.operation.requiredInput) ?? .recheck
            case "succeeded": break
            default: nextFocus = .recheck
            }
            resultFocus = .workflow
            announceAfterFocus(GUIText.spoken("\(GUIText.operation(output.operation.kind)): \(GUIText.state(output.operation.state))",
                [(output.up?.failure?.message ?? output.down?.failure?.message).map { "\(outcomeLabel(output.operation.state)): \($0)" },
                 output.operation.nextAction]))
        }
    }

    @MainActor private func prepare(approvedPlanID: String? = nil) {
        guard !busy else { return }
        let input = ProjectInspectionInput(directory: directory, environment: ProcessInfo.processInfo.environment,
            app: app.isEmpty ? nil : app, platform: ProjectPlatform(rawValue: platform),
                                           entrypoint: entrypoint.isEmpty ? nil : entrypoint)
        let trust = repositoryTrusted
        let module = module.isEmpty ? nil : module
        let variant = variant.isEmpty ? nil : variant
        let generation = UUID()
        executionID = generation
        events = []; session.progress = "준비 조건 확인"
        session.activity = "환경 준비"
        session.start {
            let output = await PreparationExecution.run(input: input, planOnly: approvedPlanID == nil,
                approvedPlanID: approvedPlanID, trustRepository: trust, module: module, variant: variant) { event in
                Task { @MainActor in
                    guard executionID == generation else { return }
                    events.append(event)
                    if events.count > 30 { events.removeFirst(events.count - 30) }
                    session.record(event)
                }
            }
            guard executionID == generation else { return }
            preparation = output
            switch output.operation.state {
            case "needs-approval": nextFocus = output.plan == nil ? .recheck : .approve
            case "needs-selection": nextFocus = field(for: output.operation.requiredInput) ?? .recheck
            case "waiting-manual": nextFocus = field(for: output.operation.requiredInput) ?? .plan
            case "succeeded": break
            default: nextFocus = .recheck
            }
            resultFocus = .preparation
            announceAfterFocus(GUIText.spoken("환경 준비: \(GUIText.state(output.operation.state))",
                [output.operation.state == "waiting-manual" ? GUIText.manualPreparationGuidance : nil,
                 output.operation.error, output.operation.nextAction]))
        }
    }
}
#else
@main struct RunstirApp {
    static func main() { print("Runstir GUI requires macOS.") }
}
#endif
