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
    /// The window is busy with another task.
    let recheckDisabled: Bool
    /// nil when the plan on screen already has the button for its manual steps.
    let recheck: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            switch summary.kind {
            case .failed: failedBody
            case .manual: manualBody
            case .cancelled, .caution: neutralBody
            }
            logSection
            if summary.kind == .manual, let recheck { recheckButton(recheck) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(RunstirMetrics.padding)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius).stroke(RunstirPalette.border.color))
            .textSelection(.enabled)
    }

    // MARK: Kinds

    @ViewBuilder private var failedBody: some View {
        FactRows([.init(name: "멈춘 단계", value: summary.stageText)])
        if let reason = summary.reason { Text(reason).font(RunstirFont.emphasis).accessibilityLabel("원인, \(reason)") }
        findings
        nextStep
        progress
    }

    @ViewBuilder private var manualBody: some View {
        if !summary.manualSteps.isEmpty {
            section("직접 할 일 \(summary.manualSteps.count)개") {
                ForEach(summary.manualSteps, id: \.id) { step in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(step.id) → \(step.target)")
                        if let text = step.summary { Text(text).foregroundStyle(RunstirPalette.textSecondary.color) }
                        if let command = step.command { FactRows([.init(name: "명령", value: command, mono: true)]) }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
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
            Text("완료한 변경은 그대로 있습니다.")
            findings
        }
        nextStep
        progress
    }

    // MARK: Parts

    @ViewBuilder private var findings: some View {
        if !summary.findings.isEmpty { section("확인 결과") { findingRows } }
    }

    private var findingRows: some View {
        ForEach(Array(summary.findings.enumerated()), id: \.offset) { _, finding in
            VStack(alignment: .leading, spacing: 2) {
                let status = statusMark(finding.status)
                Label("\(status.word): \(finding.id)", systemImage: status.symbol).foregroundStyle(status.color.color)
                if let detail = finding.detail { Text(detail) }
                if let text = finding.remediation { Text(text).foregroundStyle(RunstirPalette.textSecondary.color) }
                if let command = finding.command { Text(command).font(RunstirFont.mono) }
            }.accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var nextStep: some View {
        if summary.nextAction != nil || summary.nextCommand != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.right").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let next = summary.nextAction { Text(next).accessibilityLabel("다음 단계, \(next)") }
                    if let command = summary.nextCommand { Text(command).font(RunstirFont.mono) }
                }
            }
        }
    }

    @ViewBuilder private var progress: some View {
        if !summary.completed.isEmpty || !summary.remaining.isEmpty || !summary.changedFiles.isEmpty {
            FactRows([summary.completed.isEmpty ? nil : .init(name: "완료", value: summary.completed.joined(separator: ", ")),
                      summary.remaining.isEmpty ? nil : .init(name: "남음", value: summary.remaining.joined(separator: ", "))]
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
                        Spacer(minLength: 0)
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: log.path)]) }
                            .accessibilityLabel("\(log.label) 파일을 Finder에서 보기")
                    }
                }
            }
        }
    }

    private func recheckButton(_ recheck: @escaping () -> Void) -> some View {
        Button("마친 뒤 다시 확인", action: recheck)
            .disabled(recheckDisabled).accessibilityIdentifier("failure.recheck")
            .accessibilityHint("직접 할 일을 마친 뒤 누릅니다. 환경과 변경 계획을 다시 확인하고, 변경하지 않습니다.")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
