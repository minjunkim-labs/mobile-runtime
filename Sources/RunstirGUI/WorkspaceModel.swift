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
    /// The device screen's start and stop run in this one.
    let deviceSession = GUIOperationSession()
    private let list = ProjectList.user

    init() { reload() }

    /// The name and the session of each task that runs now, in the order of the screens.
    var active: [(name: String, session: GUIOperationSession)] {
        (projects.map { ($0.item.name, $0.session) } + files.map { ($0.file.lastPathComponent, $0.session) } + [("기기", deviceSession)])
            .filter { $0.1.task != nil }
    }

    func stopAcceptingNewOperations() {
        (projects.map(\.session) + files.map(\.session) + [deviceSession]).forEach { $0.stopAcceptingNewOperations() }
    }

    /// Entries that are listed already keep their session and what they show.
    func reload() {
        do {
            let items = try list.items()
            projects = items.map { item in
                let entry = projects.first { $0.id == item.id } ?? ProjectEntry(item)
                entry.item = item
                return entry
            }
            listError = nil
        } catch { fail(error) }
        projects.forEach { $0.readFramework() }
    }

    /// Adds the folder and opens its view. Nothing in it runs before the person allows it there.
    func open(folder: URL) {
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
        guard entry.item.isFound else { return }
        entry.isOpen = true
        page = .project(entry.id)
    }

    /// Its own view goes on from here: it shows the permission, the approval and the result.
    func request(_ request: ProjectRequest, of entry: ProjectEntry) {
        show(entry)
        guard entry.isOpen else { return }
        entry.request = request
    }

    /// The folder and what runs from it stay as they are.
    func remove(_ entry: ProjectEntry) {
        guard entry.session.task == nil else { return }
        do {
            try list.remove(entry.item)
            if page == .project(entry.id) { page = .home(.projects) }
            projects.removeAll { $0.id == entry.id }
            listError = nil
        } catch { fail(error) }
    }

    /// Folders only join the list. One app file alone goes on to its install when the devices were on screen before the drop
    /// (`targets`); several are listed and opened one by one.
    func drop(_ urls: [URL], targets: [ProjectPlatform: AppFileDrop.Target]) {
        let items = urls.map(DroppedItem.init)
        var unknown: [String] = [], appFiles: [URL] = []
        for item in items {
            switch item {
            case .folder(let url): do { try list.add(url) } catch { fail(error) }
            case .appFile(let url): appFiles.append(url)
            case .other(let url): unknown.append(url.lastPathComponent)
            }
        }
        if items.contains(where: { if case .folder = $0 { true } else { false } }), listError == nil { reload() }
        dropError = unknown.isEmpty ? nil : GUIText.dropUnknown(unknown)
        appFiles.forEach { open(file: $0, drop: appFiles.count == 1 ? AppFileDrop(targets: targets) : nil) }
        if appFiles.count != 1 { page = .home(.projects) }
    }

    func open(file: URL, drop: AppFileDrop? = nil) {
        do {
            let identity = try AppFileIdentity(url: file)
            // Each listed path is read again: an atomic replacement must not leave a stale mapping that merges two now-distinct files.
            let existing = files.first { $0.id == identity.path } ?? files.first { (try? AppFileIdentity(url: $0.file)) == identity }
            let entry = existing ?? AppFileEntry(URL(fileURLWithPath: identity.path))
            if existing == nil { files.insert(entry, at: 0) }
            if entry.session.task == nil { entry.drop = drop }
            page = .appFile(entry.id)
        } catch { NSAlert(error: error).runModal() }
    }

    func remove(_ entry: AppFileEntry) {
        guard entry.session.task == nil else { return }
        if page == .appFile(entry.id) { page = .home(.projects) }
        files.removeAll { $0.id == entry.id }
    }

    private func fail(_ error: any Error) {
        listError = "프로젝트 목록을 읽거나 쓰지 못했습니다. \(list.file.path)을 확인하세요. Runstir는 이 파일을 고치거나 덮어쓰지 않았습니다."
    }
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
    /// The file was dropped, and this is what the drop approved. Used once, by its view.
    var drop: AppFileDrop?
    nonisolated let id: String
    init(_ file: URL) { self.file = file; id = file.path }
}
#endif
