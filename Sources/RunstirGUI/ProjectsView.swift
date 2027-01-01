#if os(macOS)
import AppKit
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The first screen: each project on one row with its state and one button. Nothing is checked or run until a row is used.
struct ProjectsView: View {
    let model: WorkspaceModel
    let addFolder: () -> Void
    let openAppFile: () -> Void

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
            if model.projects.isEmpty, model.files.isEmpty {
                Text("프로젝트 폴더를 추가하세요").font(RunstirFont.heading)
                Text("폴더를 추가하는 것만으로는 설치하거나 바꾸지 않습니다.").foregroundStyle(RunstirPalette.textSecondary.color)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.projects) { entry in
                        if entry.id != model.projects.first?.id { Divider() }
                        ProjectRowView(entry: entry, model: model)
                    }
                    if !model.files.isEmpty {
                        Text("앱 파일").font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
                            .padding(.top, RunstirMetrics.padding).padding(.bottom, 4)
                        ForEach(model.files) { entry in
                            if entry.id != model.files.first?.id { Divider() }
                            AppFileRowView(entry: entry, model: model)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
    }
}

private struct ProjectRowView: View {
    let entry: ProjectEntry
    let model: WorkspaceModel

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
                        Image(systemName: entry.item.isFound ? "folder" : "questionmark.folder").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(RunstirFont.emphasis)
                        Text(GUIText.projectRow(framework: entry.framework, isFound: entry.item.isFound, status: status))
                            .foregroundStyle(RunstirPalette.textSecondary.color).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!entry.item.isFound).help(entry.item.path)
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

    var body: some View {
        let name = entry.file.lastPathComponent, busy = entry.session.task != nil
        HStack(spacing: RunstirMetrics.spacing) {
            Button { model.page = .appFile(entry.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "shippingbox").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(RunstirFont.emphasis)
                        if busy { Text(entry.session.statusText).foregroundStyle(RunstirPalette.textSecondary.color).lineLimit(2) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(entry.file.path).accessibilityHint("이 앱 파일의 화면을 엽니다.")
            Button("목록에서 빼기") { model.remove(entry) }.disabled(busy).accessibilityLabel("\(name) 목록에서 빼기").accessibilityHint("파일과 설치한 앱은 그대로 둡니다.")
        }.padding(.vertical, 10)
    }
}
#endif
