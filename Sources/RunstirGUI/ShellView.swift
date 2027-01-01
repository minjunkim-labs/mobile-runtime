#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The one window: the sidebar and the screen it chose. Every project and app file that was opened stays in place behind it,
/// so its task, choices and result go on while another one is on screen.
struct ShellView: View {
    let version: String
    let model: WorkspaceModel
    let addFolder: () -> Void
    let openAppFile: () -> Void
    @State private var devices = DevicesModel()
    @State private var power = DevicePowerModel()
    /// The devices that were named on screen when the drag came in. A drop approves an install on those only.
    @State private var named: [ProjectPlatform: AppFileDrop.Target] = [:]
    @State private var isTargeted = false
    /// Keeps keyboard focus on the chosen row; the screen change itself is announced.
    @FocusState private var focus: SidebarItem?

    var body: some View {
        HStack(spacing: 0) {
            // Tab passes the whole menu before the screen beside it.
            sidebar.frame(width: RunstirMetrics.sidebarWidth).focusSection()
            Rectangle().fill(RunstirPalette.border.color).frame(width: 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    home
                    ForEach(model.projects.filter(\.isOpen)) { entry in
                        let isShown = model.page == .project(entry.id)
                        detail(isShown: isShown) { ProjectView(entry: entry, isShown: isShown,
                            voice: ScreenVoice(name: entry.item.name) { model.isOnScreen(.project(entry.id)) }) }
                    }
                    ForEach(model.files.filter(\.isOpen)) { entry in
                        let isShown = model.page == .appFile(entry.id)
                        detail(isShown: isShown) { AppFileView(entry: entry, isShown: isShown,
                            voice: ScreenVoice(name: entry.file.lastPathComponent) { model.isOnScreen(.appFile(entry.id)) }, suggested: {
                                await devices.settled()
                                return dropTargets
                            }) }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if case .home = model.page { footer }
            }.focusSection()
        }.runstirTheme().onAppear { focus = model.page.sidebar }
            .dropDestination(for: URL.self) { urls, _ in
                let named = named
                self.named = [:]
                // Elsewhere than on the list the devices may be read long ago. They are only suggested then.
                if model.page != .home(.projects) { devices.load(announcing: false) }
                return model.drop(urls, targets: named)
            } isTargeted: { targeted in
                if targeted, !isTargeted { named = model.page == .home(.projects) ? dropTargets : [:] }
                isTargeted = targeted
            }
            .onChange(of: model.page) { _, page in
                // The button that was pressed is gone. An opened screen takes the focus itself.
                if case .home = page, model.leftPage == nil { focus = page.sidebar }
                // The focus move speaks first and would cut a plain announcement off.
                announceAfterFocus(title(of: page))
            }
    }

    private var dropTargets: [ProjectPlatform: AppFileDrop.Target] {
        if case .loaded(let list) = devices.phase { AppFileDrop.targets(in: list) } else { [:] }
    }

    private func title(of page: ShellPage) -> String {
        switch page {
        case .home(let item): "\(item.title) 화면"
        case .project(let id): "\(model.projects.first { $0.id == id }?.item.name ?? "") 프로젝트"
        case .appFile(let id): "\(model.files.first { $0.id == id }?.file.lastPathComponent ?? "") 앱 파일"
        }
    }

    @ViewBuilder private var home: some View {
        switch model.page {
        case .home(.projects): ProjectsView(model: model, devices: devices,
            // What a drop approves stays on screen as it was when the drag came in, also when a newer list arrives meanwhile.
            targets: isTargeted ? named : dropTargets, isTargeted: isTargeted, addFolder: addFolder, openAppFile: openAppFile)
        case .home(.devices): DevicesView(model: devices, power: power, session: model.deviceSession, openProject: addFolder)
        case .home(.tools): ToolsView(model: model.tools, session: model.toolSession,
            voice: ScreenVoice(name: SidebarItem.tools.title) { model.isOnScreen(.home(.tools)) })
        case .project, .appFile: EmptyView()
        }
    }

    /// A view that is not on screen takes no click, focus or shortcut, and VoiceOver passes it.
    private func detail(isShown: Bool, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.showList() } label: { Label("프로젝트 목록", systemImage: "chevron.left") }
                .buttonStyle(.plain).keyboardShortcut("[", modifiers: .command)
                .padding(.horizontal, RunstirMetrics.padding).padding(.top, RunstirMetrics.spacing)
                .accessibilityHint("진행 중인 작업은 계속합니다.")
            content()
        }.opacity(isShown ? 1 : 0).allowsHitTesting(isShown).disabled(!isShown).accessibilityHidden(!isShown)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                RunstirMark(size: 26)
                Text("Runstir").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
            }.padding(.bottom, RunstirMetrics.spacing)
            ForEach(SidebarItem.allCases, id: \.self) { item in
                Button { focus = item; model.page = .home(item) } label: { row(item) }
                    .buttonStyle(.plain).focused($focus, equals: item)
                    .accessibilityAddTraits(model.page.sidebar == item ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }.padding(RunstirMetrics.spacing)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(RunstirPalette.panel.color)
    }

    private func row(_ item: SidebarItem) -> some View {
        let selected = model.page.sidebar == item
        return HStack(spacing: 8) {
            Image(systemName: item.symbol).frame(width: 18).accessibilityHidden(true)
            Text(item.title)
            Spacer(minLength: 0)
        }.font(RunstirFont.body)
            .foregroundStyle((selected ? RunstirPalette.onAccent : RunstirPalette.text).color)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(selected ? RunstirPalette.accent.color : .clear,
                        in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("버전 \(version)")
            // Underlined: the tint alone looks like the text beside it.
            Link(destination: runstirDownloadURL) { Text("공식 다운로드").underline() }
            Text("업데이트는 설치한 방법(Homebrew 또는 DMG)으로 합니다.").foregroundStyle(RunstirPalette.textSecondary.color)
            Spacer(minLength: 0)
        }.font(RunstirFont.caption).padding(.horizontal, RunstirMetrics.padding).padding(.vertical, 10)
            .background(RunstirPalette.panel.color)
    }
}
#endif
