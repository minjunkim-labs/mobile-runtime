#if os(macOS)
import AppKit
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// One screen for a run that stopped: where, why, what to do next and where the log is. A step only the user can
/// do is shown apart from a failure, and neither is a success. The judgement is `FailureSummary`; this view only
/// draws it with the shell tokens and gives every state an icon and a word, never a color alone.
struct FailureView: View {
    let summary: FailureSummary
    /// The window is busy with another task.
    let recheckDisabled: Bool
    let recheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            Label(tone.label, systemImage: tone.symbol).font(RunstirFont.heading).foregroundStyle(tone.color.color)
                .accessibilityIdentifier("failure.kind")
            Text(tone.lead).foregroundStyle(RunstirPalette.textSecondary.color)
            switch summary.kind {
            case .failed: failedBody
            case .manual: manualBody
            case .cancelled, .caution: neutralBody
            }
            logSection
            if summary.kind != .caution { recheckButton }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(RunstirMetrics.padding)
            .background(RunstirPalette.panel.color, in: RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius).stroke(RunstirPalette.border.color))
            .textSelection(.enabled)
    }

    // MARK: Kinds

    @ViewBuilder private var failedBody: some View {
        section("실패한 단계") { Text(summary.stageText) }
        if let reason = summary.reason { section("원인") { Text(reason) } }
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
                        if let command = step.command { Text("명령: \(command)").font(RunstirFont.mono) }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
        if !summary.requiredInput.isEmpty {
            section("직접 켜야 할 선택") {
                Text(summary.requiredInput.map(GUIText.field).joined(separator: ", ") + "은 세부 선택에서 직접 켜세요. 계획 승인과는 별개입니다.")
            }
        }
        nextStep
        progress
    }

    @ViewBuilder private var neutralBody: some View {
        if summary.kind == .caution {
            section("확인할 항목") { findingRows }
        } else {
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
                let status = Self.status(finding.status)
                Label("\(status.word): \(finding.id)", systemImage: status.symbol).foregroundStyle(status.color.color)
                if let detail = finding.detail { Text(detail) }
                if let text = finding.remediation { Text(text).foregroundStyle(RunstirPalette.textSecondary.color) }
                if let command = finding.command { Text(command).font(RunstirFont.mono) }
            }.accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var nextStep: some View {
        if summary.nextAction != nil || summary.nextCommand != nil {
            section("다음 단계") {
                if let next = summary.nextAction { Text(next) }
                if let command = summary.nextCommand { Text(command).font(RunstirFont.mono) }
            }
        }
    }

    @ViewBuilder private var progress: some View {
        if !summary.completed.isEmpty || !summary.remaining.isEmpty || !summary.changedFiles.isEmpty {
            section("진행 상황") {
                if !summary.completed.isEmpty { Text("완료한 단계: \(summary.completed.joined(separator: ", "))") }
                if !summary.remaining.isEmpty { Text("남은 작업: \(summary.remaining.joined(separator: ", "))") }
                ForEach(summary.changedFiles, id: \.self) { Text("변경 파일: \($0)") }
            }
        }
    }

    /// A tool that wrote no log file is said so; the tool's own message above is then all there is.
    @ViewBuilder private var logSection: some View {
        if summary.kind == .failed || !summary.logs.isEmpty {
            section("로그 위치") {
                if summary.logs.isEmpty {
                    Text("이 단계에서 기록된 로그 파일이 없습니다. 도구가 남긴 메시지는 위 원인에 있습니다.")
                        .foregroundStyle(RunstirPalette.textSecondary.color)
                }
                ForEach(summary.logs, id: \.path) { log in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(log.label): \(log.path)").font(RunstirFont.mono)
                        Spacer(minLength: 0)
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: log.path)]) }
                            .accessibilityLabel("\(log.label) 파일을 Finder에서 보기")
                    }
                }
            }
        }
    }

    private var recheckButton: some View {
        Button(summary.kind == .manual ? "직접 마친 뒤 다시 확인" : "상태 다시 확인", action: recheck)
            .buttonStyle(RunstirPrimaryButtonStyle()).disabled(recheckDisabled).opacity(recheckDisabled ? 0.5 : 1)
            .accessibilityIdentifier("failure.recheck")
            .accessibilityHint(summary.kind == .manual
                ? "직접 할 일을 마친 뒤 누릅니다. 환경과 변경 계획을 다시 확인하고, 변경하지 않습니다."
                : "환경과 변경 계획을 다시 확인합니다. 변경하지 않습니다.")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(RunstirFont.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Tones

    private var tone: (label: String, lead: String, symbol: String, color: AdaptiveRGB) {
        switch summary.kind {
        case .failed:
            ("실패", "\(summary.operation) 작업이 끝나지 않았습니다. 아래에서 어디서 왜 멈췄는지 확인하세요.", "xmark.octagon.fill", RunstirPalette.danger)
        case .manual:
            ("직접 준비 필요", "Runstir가 대신 할 수 없는 단계입니다. 실패가 아닙니다. 직접 마친 뒤 다시 확인하세요.", "hand.raised.fill", RunstirPalette.warning)
        case .cancelled:
            ("취소됨", "취소했습니다. 실패가 아닙니다. 완료한 변경은 그대로 있습니다.", "minus.circle.fill", RunstirPalette.textSecondary)
        case .caution:
            ("주의", "\(summary.operation) 작업은 끝났지만 아래 항목은 성공으로 확인되지 않았습니다.", "exclamationmark.triangle.fill", RunstirPalette.warning)
        }
    }

    /// Warning and unknown are never drawn like a pass: each has its own icon and word.
    private static func status(_ value: String) -> (word: String, symbol: String, color: AdaptiveRGB) {
        switch value {
        case "warning": (GUIText.state(value), "exclamationmark.triangle.fill", RunstirPalette.warning)
        case "unknown": (GUIText.state(value), "questionmark.circle.fill", RunstirPalette.textSecondary)
        default: (GUIText.state(value), "xmark.octagon.fill", RunstirPalette.danger)
        }
    }
}
#endif
