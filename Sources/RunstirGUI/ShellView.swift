#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The start window: sidebar (기기 / 프로젝트 / 앱 파일, then post-1.0 placeholders) and one body per row.
struct ShellView: View {
    let version: String
    let openProject: () -> Void
    let openAppFile: () -> Void
    /// The window's one task slot: a device start or stop shows in the close and quit sheets.
    let session: GUIOperationSession
    @State private var state = ShellState()
    @State private var devices = DevicesModel()
    @State private var power = DevicePowerModel()
    /// Keeps keyboard focus on the chosen row; the screen change itself is announced.
    @FocusState private var focus: SidebarItem?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: RunstirMetrics.sidebarWidth)
            Rectangle().fill(RunstirPalette.border.color).frame(width: 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footer
            }
        }.runstirTheme().onAppear { focus = state.selection }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                RunstirMark(size: 26)
                Text("Runstir").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
            }.padding(.bottom, RunstirMetrics.spacing)
            ForEach(SidebarItem.available, id: \.self) { item in
                Button { choose(item) } label: { row(item) }
                    .buttonStyle(.plain).focused($focus, equals: item)
                    .accessibilityAddTraits(state.selection == item ? .isSelected : [])
            }
            Spacer().frame(height: RunstirMetrics.spacing)
            ForEach(SidebarItem.later, id: \.self) { item in
                // Not a Button: nothing to click, and no handler that could change state.
                row(item).accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title), 1.0 이후 제공, 지금은 사용할 수 없음")
            }
            Spacer(minLength: 0)
        }.padding(RunstirMetrics.padding)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(RunstirPalette.panel.color)
    }

    private func row(_ item: SidebarItem) -> some View {
        let selected = state.selection == item
        return HStack(spacing: 8) {
            Image(systemName: item.symbol).frame(width: 18).accessibilityHidden(true)
            Text(item.title)
            Spacer(minLength: 0)
            // Text beside the row, not just its dimmed color, says it is unavailable.
            if let tag = item.tag { Text(tag).font(RunstirFont.caption) }
        }.font(RunstirFont.body)
            .foregroundStyle((selected ? RunstirPalette.onAccent : item.isAvailable ? RunstirPalette.text : RunstirPalette.textSecondary).color)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(selected ? RunstirPalette.accent.color : .clear,
                        in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var content: some View {
        if state.selection == .devices {
            DevicesView(model: devices, power: power, session: session)
        } else {
            otherContent
        }
    }

    private var otherContent: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            switch state.selection {
            case .devices:
                EmptyView() // Drawn by `content`.
            case .projects:
                Text("프로젝트").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Text("프로젝트의 iOS·Android 환경을 확인하세요. 폴더를 고르는 것만으로 바뀌는 것은 없습니다.")
                    .foregroundStyle(RunstirPalette.textSecondary.color)
                Button("프로젝트 열기…", action: openProject).buttonStyle(RunstirPrimaryButtonStyle())
            case .appFiles:
                Text("앱 파일").font(RunstirFont.title).accessibilityAddTraits(.isHeader)
                Text("받은 .app·.ipa·.apk 파일을 기기에 설치해 실행합니다. 파일을 고르는 것만으로 설치하지 않습니다.")
                    .foregroundStyle(RunstirPalette.textSecondary.color)
                Button("앱 파일 열기…", action: openAppFile).buttonStyle(RunstirPrimaryButtonStyle())
            case .appCenter, .testTools, .logs:
                EmptyView() // ShellState never selects a post-1.0 row.
            }
        }.font(RunstirFont.body).padding(RunstirMetrics.padding * 1.5)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("버전 \(version)")
            // Underlined: the tint alone looks like the text beside it.
            Link(destination: runstirDownloadURL) { Text("공식 다운로드").underline() }
            Text("업데이트하려면 새 DMG의 Runstir.app으로 교체하세요. 별도 CLI는 유지됩니다.")
                .foregroundStyle(RunstirPalette.textSecondary.color)
            Spacer(minLength: 0)
        }.font(RunstirFont.caption).padding(.horizontal, RunstirMetrics.padding).padding(.vertical, 10)
            .background(RunstirPalette.panel.color)
    }

    private func choose(_ item: SidebarItem) {
        guard state.select(item) else { return }
        focus = item
        // The focus move speaks first and would cut a plain announcement off.
        announceAfterFocus("\(item.title) 화면")
    }
}
#endif
