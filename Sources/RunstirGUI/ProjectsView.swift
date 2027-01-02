#if os(macOS)
import AppKit
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The first screen: each project on one row with its state and one button. Nothing is checked or run until a row is used.
struct ProjectsView: View {
    let model: WorkspaceModel
    let devices: DevicesModel
    /// Where a dropped app file goes. Named here before the drop, because the drop is the approval.
    let targets: [ProjectPlatform: AppFileDrop.Target]
    let isTargeted: Bool
    let addFolder: () -> Void
    let openAppFile: () -> Void
    @FocusState private var row: ShellPage?

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            HStack(spacing: RunstirMetrics.spacing) {
                Text("프로젝트").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("앱 파일 열기…", action: openAppFile)
                    .accessibilityHint(".app, .ipa, .apk 파일을 확인합니다. 승인하기 전에는 설치하지 않습니다.")
                Button { addFolder() } label: { Label("폴더 추가…", systemImage: "plus") }.primary(model.projects.isEmpty, enabled: true)
                    .accessibilityIdentifier("projects.add").accessibilityHint("폴더를 목록에 넣고 환경을 확인합니다. 폴더의 코드는 허용하기 전에 실행하지 않습니다.")
            }
            if let error = model.listError {
                Label(error, systemImage: statusMark("error").symbol).foregroundStyle(RunstirPalette.danger.color).textSelection(.enabled)
            }
            if let error = model.dropError {
                Label(error, systemImage: statusMark("warning").symbol).foregroundStyle(RunstirPalette.warning.color)
            }
            if model.projects.isEmpty, model.files.isEmpty {
                Text("프로젝트 폴더를 추가하세요").font(RunstirFont.heading)
                Text("폴더를 추가하는 것만으로는 설치하거나 바꾸지 않습니다.").foregroundStyle(RunstirPalette.textSecondary.color)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.projects) { entry in
                        if entry.id != model.projects.first?.id { Divider() }
                        ProjectRowView(entry: entry, model: model, row: $row)
                    }
                    if !model.files.isEmpty {
                        Text("앱 파일").font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                            .padding(.top, RunstirMetrics.padding).padding(.bottom, 4)
                        ForEach(model.files) { entry in
                            if entry.id != model.files.first?.id { Divider() }
                            AppFileRowView(entry: entry, model: model, row: $row)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            dropArea
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
            .task {
                devices.load(announcing: false)
                guard let left = model.leftPage else { return }
                model.leftPage = nil
                // A row takes the focus only once it is on screen.
                try? await Task.sleep(for: .milliseconds(150))
                row = left
            }
    }

    /// Never scrolled away: a drop on a device that is not on screen would be no approval.
    private var dropArea: some View {
        let lines = GUIText.dropTargets(targets)
        return VStack(alignment: .leading, spacing: 4) {
            Label("앱 파일 놓기", systemImage: "arrow.down.app").font(RunstirFont.emphasis)
            Text(lines.isEmpty ? GUIText.dropWithoutTarget : GUIText.dropRule)
            ForEach(lines, id: \.self) { Text($0) }
            Text("폴더를 놓으면 목록에 더하기만 합니다.").foregroundStyle(RunstirPalette.textSecondary.color)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(RunstirMetrics.spacing)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius)
                .strokeBorder((isTargeted ? RunstirPalette.accent : RunstirPalette.border).color, style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [5, 4])))
            .accessibilityElement(children: .combine)
    }
}

private struct ProjectRowView: View {
    let entry: ProjectEntry
    let model: WorkspaceModel
    let row: FocusState<ShellPage?>.Binding

    /// A task says its own step; a folder that is gone says so and nothing else.
    private var status: String? { entry.session.task == nil ? entry.status : entry.session.statusText }

    var body: some View {
        let name = entry.item.name, action = entry.action
        HStack(spacing: RunstirMetrics.spacing) {
            Button { model.show(entry) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if entry.status != nil, entry.item.isFound {
                        Image(systemName: entry.tone.mark.symbol).foregroundStyle(entry.tone.mark.color.color).accessibilityHidden(true)
                    } else {
                        Image(systemName: entry.item.isFound || !entry.item.isRead ? "folder" : "questionmark.folder").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(RunstirFont.emphasis)
                        Text(GUIText.projectRow(framework: entry.framework, isFound: entry.item.isFound, isRead: entry.item.isRead, status: status))
                            .foregroundStyle(RunstirPalette.textSecondary.color).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!entry.item.isFound).help(entry.item.path)
                .focused(row, equals: .project(entry.id)).onKeyPress(.return) { model.show(entry); return .handled }
                .accessibilityHint("이 프로젝트의 화면을 엽니다.")
            if let title = action.title {
                Button(title) { press(action) }.accessibilityLabel("\(name) \(title)")
            }
            Menu {
                Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.item.path)]) }.disabled(!entry.item.isFound)
                Button("목록에서 빼기") { model.remove(entry) }.disabled(entry.session.task != nil)
                // A menu has no room for a hint, so what it also changes stands in it.
                Text("폴더는 그대로 두고, 코드 실행 허용은 지웁니다.")
            } label: { Image(systemName: "ellipsis").accessibilityLabel("\(name) 더 보기") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.padding(.vertical, 10)
    }

    private func press(_ action: ProjectRowAction) {
        switch action {
        case .run: model.request(.run, of: entry)
        case .stop: model.request(.stop, of: entry)
        case .cancel: entry.session.cancel(); announce(entry.session.statusText)
        case .none: break
        }
    }
}

private struct AppFileRowView: View {
    let entry: AppFileEntry
    let model: WorkspaceModel
    let row: FocusState<ShellPage?>.Binding

    var body: some View {
        let name = entry.file.lastPathComponent, busy = entry.session.task != nil
        HStack(spacing: RunstirMetrics.spacing) {
            Button { model.show(entry) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "shippingbox").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(RunstirFont.emphasis)
                        if busy { Text(entry.session.statusText).foregroundStyle(RunstirPalette.textSecondary.color).lineLimit(2) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(entry.file.path)
                .focused(row, equals: .appFile(entry.id)).onKeyPress(.return) { model.show(entry); return .handled }
                .accessibilityHint("이 앱 파일의 화면을 엽니다.")
            Button("목록에서 빼기") { model.remove(entry) }.disabled(busy).accessibilityLabel("\(name) 목록에서 빼기").accessibilityHint("파일과 설치한 앱은 그대로 둡니다.")
        }.padding(.vertical, 10)
    }
}
#endif
