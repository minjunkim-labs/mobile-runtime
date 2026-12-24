#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import RunstirDesign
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [FolderIdentity: NSWindow] = [:]
    private var fileWindows: [String: NSWindow] = [:]
    private var sessions: [ObjectIdentifier: GUIOperationSession] = [:]
    private var terminating = false
    private var welcome: NSWindow?
    /// Set once a project or an app file opened in a window. Until then the start window opens on 프로젝트.
    private static let hasOpenedItemKey = "hasOpenedItem"

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let window = makeWindow(title: "Runstir")
        // The device home's start and stop run in this session, so the close and quit sheets list them.
        let session = GUIOperationSession()
        sessions[ObjectIdentifier(window)] = session
        window.delegate = self
        window.contentView = NSHostingView(rootView: ShellView(version: runstirProductVersion,
            openProject: { self.openProject() }, openAppFile: { self.openAppFile() }, session: session,
            state: ShellState(selection: UserDefaults.standard.bool(forKey: Self.hasOpenedItemKey) ? .devices : .projects)))
        welcome = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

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
        file.addItem(withTitle: "프로젝트 폴더 열기…", action: #selector(openProject), keyEquivalent: "o").target = self
        file.addItem(withTitle: "앱 파일 열기…", action: #selector(openAppFile), keyEquivalent: "O").target = self
        file.addItem(.separator())
        // The key window receives performClose, so Cmd-W reaches the same close sheet as the title bar.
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

    @objc func openProject() {
        guard !terminating else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            let identity = try FolderIdentity(directory: directory)
            if let existing = windows[identity] { existing.makeKeyAndOrderFront(nil); return }
            let window = makeWindow(title: "Runstir — \(directory.lastPathComponent)")
            let session = GUIOperationSession()
            sessions[ObjectIdentifier(window)] = session
            window.delegate = self
            window.contentView = NSHostingView(rootView: ProjectView(directory: URL(fileURLWithPath: identity.path), session: session).runstirTheme())
            windows[identity] = window
            UserDefaults.standard.set(true, forKey: Self.hasOpenedItemKey)
            window.makeKeyAndOrderFront(nil)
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
        panel.message = "시뮬레이터 .app · 실기기 .app/.ipa(Development·Ad Hoc) · 단일 .apk — 확인만 하고, 설치하지 않습니다."
        guard panel.runModal() == .OK, let file = panel.url else { return }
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
            window.contentView = NSHostingView(rootView: AppFileView(file: URL(fileURLWithPath: identity.path), session: session).runstirTheme())
            fileWindows[identity.path] = window
            UserDefaults.standard.set(true, forKey: Self.hasOpenedItemKey)
            window.makeKeyAndOrderFront(nil)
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
            announce("취소가 끝나면 창을 닫습니다. \(session.statusText)")
            return false
        }
        let alert = NSAlert()
        alert.messageText = "이 창에서 작업이 진행 중입니다."
        alert.informativeText = """
            현재 상태: \(session.statusText)
            작업 계속은 창과 작업을 그대로 둡니다. 취소 후 닫기는 새 단계를 막고 실행 중인 도구가 반환된 뒤 창을 닫습니다.
            완료한 설치, 실행한 모바일 앱과 기기는 창을 닫아도 종료하지 않습니다. 프로젝트 앱은 프로젝트 창의 종료(down)로만 종료합니다.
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
            sessions[ObjectIdentifier(window)].flatMap { $0.task == nil ? nil : "\(window.title) — \($0.statusText)" }
        }
        alert.informativeText = lines.joined(separator: "\n")
            + "\n작업 계속은 Runstir와 모든 작업을 유지합니다. 모두 취소 후 종료는 새 단계를 막고 모든 도구가 반환될 때까지 창을 유지한 뒤 종료합니다. 실행을 마친 모바일 앱과 기기는 종료하지 않습니다."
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: RunstirMetrics.windowWidth, height: RunstirMetrics.windowHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.contentMinSize = NSSize(width: RunstirMetrics.windowMinWidth, height: RunstirMetrics.windowMinHeight)
        window.isReleasedWhenClosed = false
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
