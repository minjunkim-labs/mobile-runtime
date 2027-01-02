#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

@main
struct RunstirApp {
    @MainActor static func main() {
        // First, while nothing else has read the environment: every later command starts from this process's own.
        for (name, value) in LocaleDefault.additions(to: ProcessInfo.processInfo.environment) { setenv(name, value, 1) }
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
    private let model = WorkspaceModel()
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var terminating = false
    private var hidesAfterFullScreen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        installStatusItem()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: RunstirMetrics.windowWidth, height: RunstirMetrics.windowHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Runstir"
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self
        let content = NSHostingView(rootView: ShellView(version: runstirProductVersion, model: model,
            addFolder: { self.openProject() }, openAppFile: { self.openAppFile() }))
        // As the window's own content view it would set the smallest size by itself, which is too small for the list. Inside a
        // plain view it leaves the window alone, and the constraints hold the size for every way to resize.
        content.sizingOptions = []
        content.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor), content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor), content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: RunstirMetrics.windowMinWidth),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: RunstirMetrics.windowMinHeight),
        ])
        window.contentView = container
        window.contentMinSize = NSSize(width: RunstirMetrics.windowMinWidth, height: RunstirMetrics.windowMinHeight)
        self.window = window
        showWindow()
    }

    @objc private func showWindow() {
        hidesAfterFullScreen = false
        model.windowIsOpen = true
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return true
    }

    /// Closing only hides the window. Its tasks go on, and the menu bar shows them (ADR-0050 decision 11).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        model.windowIsOpen = false
        // A full screen window that is ordered out leaves its empty Space behind.
        if sender.styleMask.contains(.fullScreen) { hidesAfterFullScreen = true; sender.toggleFullScreen(nil) } else { sender.orderOut(nil) }
        return false
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard hidesAfterFullScreen else { return }
        hidesAfterFullScreen = false
        window?.orderOut(nil)
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        hidesAfterFullScreen = false
        model.windowIsOpen = true
    }

    // MARK: Menu bar

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        showActivity()
    }

    /// The symbol and its name say whether something runs, also while the menu is closed.
    private func showActivity() {
        let count = withObservationTracking { model.active.count } onChange: { [weak self] in
            Task { @MainActor in self?.showActivity() }
        }
        let name = count == 0 ? "Runstir" : "Runstir, 작업 \(count)개 진행 중"
        statusItem?.button?.image = NSImage(systemSymbolName: count == 0 ? "play.circle" : "play.circle.fill", accessibilityDescription: name)
        statusItem?.button?.toolTip = name
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // A folder may have gone or come back, with its disk, since the list was read.
        // One that was not found before is read in the background, so this menu still shows it as it was.
        model.reload()
        let projects = ProjectMenuEntry.listed(model.projects) { $0.session.task != nil }
        let others = model.activeOutsideProjects
        if projects.isEmpty, others.isEmpty { menu.addItem(withTitle: "진행 중인 작업 없음", action: nil, keyEquivalent: "").isEnabled = false }
        for (project, name) in zip(projects, ProjectMenuEntry.names(projects.map(\.item.path))) { addProject(project, name: name, to: menu) }
        let more = model.projects.count - projects.count
        if more > 0 {
            menu.addItem(.separator())
            let list = menu.addItem(withTitle: GUIText.projectMenuMore(more), action: #selector(showScreen), keyEquivalent: "")
            list.target = self
            list.representedObject = SidebarItem.projects.rawValue
        }
        for task in others {
            addHeader("\(task.name): \(task.session.statusText)", to: menu)
            let cancel = menu.addItem(withTitle: "작업 취소", action: #selector(cancelTask), keyEquivalent: "")
            cancel.setAccessibilityLabel("\(task.name) 작업 취소")
            cancel.target = self
            cancel.representedObject = task.session
            cancel.isEnabled = !task.session.cancelling
        }
        menu.autoenablesItems = false
        menu.addItem(.separator())
        menu.addItem(withTitle: "Runstir 열기", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Runstir 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApplication.shared
    }

    /// What the command under it belongs to. A line keeps it apart from the one before.
    @discardableResult private func addHeader(_ title: String, to menu: NSMenu) -> NSMenuItem {
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        let header = NSMenuItem.sectionHeader(title: title)
        menu.addItem(header)
        return header
    }

    private func addProject(_ project: ProjectEntry, name: String, to menu: NSMenu) {
        let action = project.action
        let entry = ProjectMenuEntry(name: name, row: project.rowText, action: action, isCancelling: project.session.cancelling)
        addHeader(entry.state, to: menu).toolTip = project.item.path
        let command = menu.addItem(withTitle: entry.command, action: nil, keyEquivalent: "")
        command.setAccessibilityLabel(entry.spokenCommand)
        command.toolTip = project.item.path
        command.target = self
        // What the title said is done, also when the project's state changed while the menu was open.
        switch action {
        case .run: command.action = #selector(runProject); command.representedObject = project
        case .stop: command.action = #selector(stopProject); command.representedObject = project
        case .cancel: command.action = #selector(cancelTask); command.representedObject = project.session
        case .none: break
        }
        // While Runstir asks about quitting or waits for it, a new task would be one that nobody waits for.
        let startsWork = action == .run || action == .stop
        command.isEnabled = entry.isEnabled && !(startsWork && (terminating || NSApplication.shared.modalWindow != nil))
    }

    @objc private func runProject(_ sender: NSMenuItem) { request(.run, from: sender) }
    @objc private func stopProject(_ sender: NSMenuItem) { request(.stop, from: sender) }

    /// The project's own view serves the request, and a closed window may not update its views. So the window comes to the front,
    /// where a permission, an approval or a choice that is asked for is seen.
    private func request(_ request: ProjectRequest, from sender: NSMenuItem) {
        guard let project = sender.representedObject as? ProjectEntry else { return }
        model.request(request, of: project)
        // The folder went away since the list was read. Its row says so.
        if !project.item.isFound { model.page = .home(.projects) }
        showWindow()
    }

    @objc private func cancelTask(_ sender: NSMenuItem) {
        (sender.representedObject as? GUIOperationSession)?.cancel()
    }

    // MARK: Main menu

    private func installMainMenu() {
        let main = NSMenu()
        func addMenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }

        let app = addMenu("Runstir")
        app.addItem(withTitle: "Runstir에 관하여", action: #selector(showAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Runstir 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "기타 가리기", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "모두 보기", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Runstir 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = addMenu("파일")
        file.addItem(withTitle: "프로젝트 폴더 추가…", action: #selector(openProject), keyEquivalent: "o").target = self
        file.addItem(withTitle: "앱 파일 열기…", action: #selector(openAppFile), keyEquivalent: "O").target = self
        file.addItem(.separator())
        // The key window receives performClose, so Cmd-W hides it like the title bar's button.
        file.addItem(withTitle: "윈도우 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // No target: each command goes to the focused text field through the responder chain.
        let edit = addMenu("편집")
        edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "실행 복귀", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = addMenu("보기")
        for item in SidebarItem.allCases {
            let entry = view.addItem(withTitle: item.title, action: #selector(showScreen), keyEquivalent: item.key)
            entry.target = self
            entry.representedObject = item.rawValue
        }

        let window = addMenu("윈도우")
        window.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "모두 앞으로 가져오기", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")

        let help = addMenu("도움말")
        help.addItem(withTitle: "공식 다운로드", action: #selector(openDownloads), keyEquivalent: "").target = self

        NSApplication.shared.mainMenu = main
        NSApplication.shared.windowsMenu = window // AppKit lists the open windows here.
        NSApplication.shared.helpMenu = help
    }

    @objc func openDownloads() { NSWorkspace.shared.open(runstirDownloadURL) }

    @objc func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.applicationVersion: runstirProductVersion])
    }

    @objc func showScreen(_ sender: NSMenuItem) {
        guard let item = (sender.representedObject as? String).flatMap(SidebarItem.init) else { return }
        model.page = .home(item)
        showWindow()
    }

    @objc func openProject() {
        guard !terminating else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        model.open(folder: directory)
        showWindow()
    }

    @objc func openAppFile() {
        guard !terminating else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "시뮬레이터 .app, 실기기 .app/.ipa(Development·Ad Hoc), 단일 .apk를 열 수 있습니다. 승인하기 전에는 설치하지 않습니다."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        model.open(file: file)
        showWindow()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateLater }
        let active = model.active
        guard !active.isEmpty else { return .terminateNow }
        // The menu bar can ask while another app is in front.
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "작업 \(active.count)개를 취소하고 종료할까요?"
        let lines = active.map { "\($0.name) — \($0.session.statusText)" }
        alert.informativeText = lines.joined(separator: "\n")
            + "\n실행 중인 도구가 모두 끝나야 종료됩니다. 완료한 설치와 실행한 앱·기기는 그대로 둡니다."
        alert.addButton(withTitle: "작업 계속")
        alert.addButton(withTitle: "모두 취소 후 종료")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        terminating = true
        model.stopAcceptingNewOperations()
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                for session in active.map(\.session) { group.addTask { await session.cancelAndWait() } }
                await group.waitForAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// The one official download page, linked from the start window and the Help menu.
let runstirDownloadURL = URL(string: "https://github.com/minjunkim-labs/mobile-runtime/releases")!

/// Cancellation and missing input are not labeled as failures.
func outcomeLabel(_ state: String) -> String { GUIText.outcomeLabel(state) }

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
#else
@main struct RunstirApp {
    static func main() { print("Runstir GUI requires macOS.") }
}
#endif
