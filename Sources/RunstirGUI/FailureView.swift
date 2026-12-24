#if os(macOS)
import AppKit
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// One screen for a run that stopped: where, why, what to do next and where the log is. A step only the user can
/// do is shown apart from a failure, and neither is a success. The judgement is `FailureSummary`; this view only
/// draws it with the shell tokens. The heading above it names the kind with an icon and a word.
struct FailureView: View {
    let summary: FailureSummary

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            switch summary.kind {
            case .failed: failedBody
            case .manual: manualBody
            case .cancelled, .caution: neutralBody
            }
            logSection
        }.frame(maxWidth: .infinity, alignment: .leading).padding(RunstirMetrics.padding)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius).stroke(RunstirPalette.border.color))
            .textSelection(.enabled)
    }

    // MARK: Kinds

    @ViewBuilder private var failedBody: some View {
        FactRows([.init(name: "멈춘 단계", value: summary.stageText, help: summary.stage)])
        if let reason = summary.reason.map(GUIText.projectText) { Text(reason).font(RunstirFont.emphasis).accessibilityLabel("원인, \(reason)") }
        findings
        manualTasks
        nextStep
        progress
    }

    @ViewBuilder private var manualBody: some View {
        manualTasks
        if !summary.requiredInput.isEmpty {
            Text(summary.requiredInput.map(GUIText.field).joined(separator: ", ") + "을 켜세요. 승인과 별개입니다.").font(RunstirFont.emphasis)
        }
        nextStep
        progress
    }

    @ViewBuilder private var neutralBody: some View {
        if summary.kind == .caution {
            section("성공으로 확인되지 않은 항목 \(summary.findings.count)개") { findingRows }
        } else {
            if !summary.saysChangesStay { Text("완료한 변경은 그대로 있습니다.") }
            findings
            manualTasks
        }
        nextStep
        progress
    }

    // MARK: Parts

    @ViewBuilder private var manualTasks: some View {
        if !summary.manualSteps.isEmpty {
            section("직접 할 일 \(summary.manualSteps.count)개") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(GUIText.rows(summary.manualSteps, onlyReason: \.onlyReason), id: \.first?.id) { row in
                        let step = row[0]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GUIText.projectItems(row.map(\.id)) + (step.target.map { " → \(GUIText.projectText($0))" } ?? ""))
                            if let text = step.summary.map(GUIText.projectText) { Text(text).foregroundStyle(RunstirPalette.textSecondary.color) }
                            if step.required != nil || step.command != nil {
                                FactRows([step.required.map { .init(name: "요구", value: GUIText.projectText($0)) }, step.command.map { .init(name: "명령", value: $0, mono: true) }])
                            }
                        }.help(row.map(\.id).joined(separator: ", ")).accessibilityElement(children: .combine)
                    }
                }
            }
        }
        ForEach(GUIText.waitingLines(summary.waitingSteps.map { ($0.id, $0.waitsFor) }), id: \.self) {
            Text($0).foregroundStyle(RunstirPalette.textSecondary.color)
        }
    }

    @ViewBuilder private var findings: some View {
        if !summary.findings.isEmpty { section("확인 결과") { findingRows } }
    }

    private var findingRows: some View {
        ForEach(Array(summary.findings.enumerated()), id: \.offset) { _, finding in
            VStack(alignment: .leading, spacing: 2) {
                let status = statusMark(finding.status)
                Label("\(status.word): \(GUIText.projectItem(finding.id))", systemImage: status.symbol).foregroundStyle(status.color.color)
                if let detail = finding.detail.map(GUIText.projectText) { Text(detail) }
                if let text = finding.remediation.map(GUIText.projectText) { Text(text).foregroundStyle(RunstirPalette.textSecondary.color) }
                if let command = finding.command { commandText(command) }
            }.help(finding.id).accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var nextStep: some View {
        if summary.nextAction != nil || summary.nextCommand != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.right").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let next = summary.nextAction.map(GUIText.projectText) { Text(next).accessibilityLabel("다음 단계, \(next)") }
                    if let command = summary.nextCommand { commandText(command) }
                }
            }
        }
    }

    private func commandText(_ command: String) -> Text {
        GUIText.projectButton(command).map { Text($0) } ?? Text(command).font(RunstirFont.mono)
    }

    @ViewBuilder private var progress: some View {
        if !summary.completed.isEmpty || !summary.remaining.isEmpty || !summary.changedFiles.isEmpty {
            FactRows([summary.completed.isEmpty ? nil : .init(name: "완료", value: GUIText.projectItems(summary.completed), help: summary.completed.joined(separator: ", ")),
                      summary.remaining.isEmpty ? nil : .init(name: "남음", value: GUIText.projectItems(summary.remaining), help: summary.remaining.joined(separator: ", "))]
                + summary.changedFiles.map { .init(name: "변경 파일", value: $0) })
        }
    }

    /// A tool that wrote no log file is said so; the tool's own message above is then all there is.
    @ViewBuilder private var logSection: some View {
        if summary.logs.isEmpty {
            if summary.kind == .failed { Text("로그 파일 없음").foregroundStyle(RunstirPalette.textSecondary.color) }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(summary.logs, id: \.path) { log in
                    HStack(alignment: .firstTextBaseline) {
                        FactRows([.init(name: log.label, value: log.path, mono: true, oneLine: true)])
                        Spacer(minLength: 8)
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: log.path)]) }
                            .accessibilityLabel("\(log.label) 파일을 Finder에서 보기")
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
