#if os(macOS)
import AppKit
import EnvironmentKit
import SwiftUI

/// Opens a log in the app this Mac reads logs with. Two logs are a menu, so the button stays one.
struct LogButton: View {
    let logs: [FailureSummary.Log]

    var body: some View {
        if logs.count == 1 {
            Button("로그 보기") { open(logs[0]) }.accessibilityLabel("\(logs[0].label) 보기")
        } else if !logs.isEmpty {
            Menu("로그 보기") {
                ForEach(logs, id: \.path) { log in Button(log.label) { open(log) } }
            }.fixedSize()
        }
    }

    private func open(_ log: FailureSummary.Log) {
        let file = URL(fileURLWithPath: log.path)
        // No app may be set for the file; it can still be found.
        if !NSWorkspace.shared.open(file) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}
#endif
