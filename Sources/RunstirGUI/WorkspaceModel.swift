#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import Foundation
import RunstirDesign
import SwiftUI

/// Everything the one window holds: the list, what was opened from it and each one's task. It outlives the window, so
/// closing the window stops nothing (ADR-0050 decision 11).
@MainActor @Observable
final class WorkspaceModel {
    private(set) var projects: [ProjectEntry] = []
    private(set) var files: [AppFileEntry] = []
    /// The list could not be read or written. What is on screen stays usable.
    private(set) var listError: String?
    /// What could not be taken from the last drop.
    private(set) var dropError: String?
    var page: ShellPage = .home(.projects)
    /// The opened screen that `프로젝트 목록` left, whose row takes the focus.
    var leftPage: ShellPage?
    /// False while the window is closed. Its tasks go on.
    var windowIsOpen = true
    /// The device screen's start and stop run in this one.
    let deviceSession = GUIOperationSession()
    /// The tools screen's check and removal run in this one.
    let toolSession = GUIOperationSession()
    let tools = ToolsModel()
    /// Its folders are read without the main thread waiting for a disk that macOS still asks about (#546).
    private let list = ShownProjectList()
    /// False once Runstir waits to quit: a project or file that comes in then would start a task nobody waits for.
    private var acceptsWork = true

    init() {
        list.onChange = { [weak self] in self?.reload() }
        reload()
    }

    /// The name and the session of each task that runs now, in the order of the screens.
    var active: [(name: String, session: GUIOperationSession)] {
        projects.filter { $0.session.task != nil }.map { (name: $0.item.name, session: $0.session) } + activeOutsideProjects
    }

    /// The running tasks that belong to no project of the list.
    var activeOutsideProjects: [(name: String, session: GUIOperationSession)] {
        (files.map { ($0.file.lastPathComponent, $0.session) } + [("기기", deviceSession), ("도구 정리", toolSession)])
            .filter { $0.1.task != nil }
    }

    func showList() {
        leftPage = page
        page = .home(.projects)
    }

    func isOnScreen(_ page: ShellPage) -> Bool { windowIsOpen && self.page == page }

    func stopAcceptingNewOperations() {
        acceptsWork = false
        (projects.map(\.session) + files.map(\.session) + [deviceSession, toolSession]).forEach { $0.stopAcceptingNewOperations() }
    }

    /// Entries that are listed already keep their session and what they show. One that left the list file while its task runs
    /// comes last, because the file gives it no place.
    func reload() {
        do {
            let items = try list.items()
            let kept = ProjectList.kept(projects, besides: items) { $0.session.task != nil }
            projects = items.map { item -> ProjectEntry in
                let entry = projects.first { $0.id == item.id } ?? ProjectEntry(item)
                entry.item = item
                return entry
            } + kept
            // The screen of an entry that is gone would stay empty.
            if case .project(let id) = page, !projects.contains(where: { $0.id == id }) { page = .home(.projects) }
            listError = nil
        } catch { fail(error) }
        projects.forEach { $0.readFramework() }
    }

    /// Adds the folder and opens its view. Nothing in it runs before the person allows it there.
    func open(folder: URL) {
        guard acceptsWork else { return }
        do {
            let item = try list.add(folder)
            reload()
            if let entry = projects.first(where: { $0.id == item.id }) { show(entry) }
        } catch {
            fail(error)
            NSAlert(error: error).runModal()
        }
    }

    func show(_ entry: ProjectEntry) {
        reload()
        guard entry.item.isFound, projects.contains(where: { $0.id == entry.id }) else { return }
        entry.isOpen = true
        page = .project(entry.id)
    }

    /// Its own view goes on from here: it shows the permission, the approval and the result.
    func request(_ request: ProjectRequest, of entry: ProjectEntry) {
        show(entry)
        guard entry.item.isFound else { return }
        entry.request = request
    }

    /// The folder and what runs from it stay as they are.
    func remove(_ entry: ProjectEntry) {
        guard entry.session.task == nil else { return }
        do {
            try list.remove(entry.item)
            if page == .project(entry.id) { page = .home(.projects) }
            projects.removeAll { $0.id == entry.id }
            entry.session.onIdle = nil
            listError = nil
        } catch { fail(error) }
    }

    /// Folders and files only join the list. An app file that came alone is opened and goes on to its install when its device was
    /// on screen before the drop (`targets`). False when there was nothing that can be taken.
    func drop(_ urls: [URL], targets: [ProjectPlatform: AppFileDrop.Target]) -> Bool {
        guard acceptsWork, !urls.isEmpty else { return false }
        let contents = DropContents(urls)
        dropError = contents.unknown.isEmpty ? nil : GUIText.dropUnknown(contents.unknown)
        if let file = contents.single { open(file: file, drop: AppFileDrop(targets: targets)); return true }
        var failed: [String] = []
        for folder in contents.folders {
            do { try list.add(folder) } catch { failed.append("\(folder.lastPathComponent): \(GUIText.projectText((error as? DomainError)?.message ?? error.localizedDescription))") }
        }
        if !contents.folders.isEmpty { reload() }
        for file in contents.appFiles {
            do { _ = try add(file) } catch { failed.append("\(file.lastPathComponent): \(error.localizedDescription)") }
        }
        if !failed.isEmpty { dropError = ([dropError].compactMap { $0 } + ["목록에 더하지 못했습니다: " + failed.joined(separator: ", ")]).joined(separator: "\n") }
        page = .home(.projects)
        return !contents.folders.isEmpty || !contents.appFiles.isEmpty
    }

    func open(file: URL, drop: AppFileDrop? = nil) {
        guard acceptsWork else { return }
        do {
            let entry = try add(file)
            if entry.session.task == nil { entry.drop = drop }
            show(entry)
        } catch { NSAlert(error: error).runModal() }
    }

    /// Its view checks the file once it is on screen for the first time.
    func show(_ entry: AppFileEntry) {
        entry.isOpen = true
        page = .appFile(entry.id)
    }

    private func add(_ file: URL) throws -> AppFileEntry {
        let identity = try AppFileIdentity(url: file)
        // Each listed path is read again: an atomic replacement must not leave a stale mapping that merges two now-distinct files.
        if let existing = files.first(where: { $0.id == identity.path }) ?? files.first(where: { (try? AppFileIdentity(url: $0.file)) == identity }) { return existing }
        let entry = AppFileEntry(URL(fileURLWithPath: identity.path))
        files.insert(entry, at: 0)
        return entry
    }

    func remove(_ entry: AppFileEntry) {
        guard entry.session.task == nil else { return }
        if page == .appFile(entry.id) { page = .home(.projects) }
        entry.session.onIdle = nil
        files.removeAll { $0.id == entry.id }
    }

    private func fail(_ error: any Error) {
        let reason = GUIText.projectText((error as? DomainError)?.message ?? error.localizedDescription)
        listError = "프로젝트 목록을 읽거나 쓰지 못했습니다. \(reason) \(list.file.deletingLastPathComponent().path) 폴더의 기록 파일을 확인하세요. Runstir는 읽지 못한 파일을 고치거나 덮어쓰지 않습니다."
    }
}

/// Names the screen while another one is in front. Its task may have started while it was still shown, so it asks at that moment.
@MainActor struct ScreenVoice {
    private let name: @MainActor () -> String
    private let isShown: @MainActor () -> Bool

    /// The name is read when something is said: a folder may be renamed while its task goes on.
    init(name: @autoclosure @escaping @MainActor () -> String, isShown: @escaping @MainActor () -> Bool) { self.name = name; self.isShown = isShown }

    func say(_ text: String) { if isShown() { announceAfterFocus(text) } else { announce("\(name()): \(text)") } }
}

/// What a row asks of the project's own view.
enum ProjectRequest: Equatable { case run, stop }

@MainActor @Observable
final class ProjectEntry: Identifiable {
    var item: ProjectList.Item
    let session = GUIOperationSession()
    /// Its view was opened and is kept, so its choices and results stay until it leaves the list.
    var isOpen = false
    private(set) var framework: ProjectFramework?
    /// What its view says now. nil until it was opened.
    var status: String?
    var tone: ProjectHeadline.Tone = .pending
    /// The last run from this window is up and was not stopped since.
    var isRunning = false
    var request: ProjectRequest?
    nonisolated let id: String

    init(_ item: ProjectList.Item) { self.item = item; id = item.id }

    var action: ProjectRowAction {
        ProjectRowAction(isFound: item.isFound, isBusy: session.task != nil, isCancelling: session.cancelling, isRunning: isRunning)
    }

    /// The second line of its row, also in the menu bar. A task says its own step; a folder that is gone says so and nothing else.
    var rowText: String {
        GUIText.projectRow(framework: framework, isFound: item.isFound, isRead: item.isRead, status: session.task == nil ? status : session.statusText)
    }

    /// Reads declarations only. Nothing of the folder runs.
    func readFramework() {
        guard framework == nil, item.isFound else { return }
        let directory = URL(fileURLWithPath: item.path)
        Task {
            framework = await Task.detached {
                let candidates = (try? ProjectInspectionInput(directory: directory, environment: [:]).selection())?.candidates ?? []
                let frameworks = Set(candidates.map(\.framework.rawValue))
                return frameworks.count == 1 ? candidates.first?.framework : nil
            }.value
        }
    }
}

@MainActor @Observable
final class AppFileEntry: Identifiable {
    let file: URL
    let session = GUIOperationSession()
    /// Its view was opened and is kept.
    var isOpen = false
    /// The file was dropped, and this is what the drop approved. Used once, by its view.
    var drop: AppFileDrop?
    nonisolated let id: String
    init(_ file: URL) { self.file = file; id = file.path }
}
#endif
