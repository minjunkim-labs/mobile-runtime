#if os(macOS)
import Core
import EnvironmentKit
import Foundation
import SwiftUI

/// Paths the user opened before, newest first. Missing files drop out of the list on read.
enum RecentItems {
    enum Kind: String { case project, file }
    private static let limit = 8

    private static func key(_ kind: Kind) -> String { "runstir.recent.\(kind.rawValue)" }

    static func paths(_ kind: Kind) -> [String] {
        (UserDefaults.standard.stringArray(forKey: key(kind)) ?? []).filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func note(_ path: String, kind: Kind) {
        let list = [path] + paths(kind).filter { $0 != path }
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key(kind))
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key(.project))
        UserDefaults.standard.removeObject(forKey: key(.file))
    }
}

struct WelcomeView: View {
    let projects: [String]
    let files: [String]
    let openProject: () -> Void
    let openAppFile: () -> Void
    let openRecentProject: (String) -> Void
    let openRecentFile: (String) -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("Runstir").font(.largeTitle)
                Text("프로젝트의 iOS·Android 환경을 확인하세요.").foregroundStyle(.secondary)
            }
            HStack {
                Button("프로젝트 열기…") { openProject() }.keyboardShortcut("o").buttonStyle(.borderedProminent)
                Button("앱 파일 열기…") { openAppFile() }
            }
            if !projects.isEmpty || !files.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("최근 항목").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(projects, id: \.self) { recent($0, symbol: "folder", action: openRecentProject) }
                    ForEach(files, id: \.self) { recent($0, symbol: "app.dashed", action: openRecentFile) }
                }.frame(maxWidth: 480, alignment: .leading)
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Text("버전 \(runstirProductVersion)")
                Link("공식 다운로드", destination: URL(string: "https://github.com/minjunkim-labs/mobile-runtime/releases")!)
                Text("업데이트하려면 새 DMG의 Runstir.app으로 교체하세요. 별도 CLI는 유지됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func recent(_ path: String, symbol: String, action: @escaping (String) -> Void) -> some View {
        let url = URL(fileURLWithPath: path)
        return Button { action(path) } label: {
            HStack {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(url.lastPathComponent)
                Text(url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        }.buttonStyle(.link).help(path).accessibilityLabel("\(url.lastPathComponent) 열기")
    }
}
#endif
