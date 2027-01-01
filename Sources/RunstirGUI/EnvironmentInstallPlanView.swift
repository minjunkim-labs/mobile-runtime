#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The body of the change plan: what one approval changes and, separately, what the person does by hand.
/// Approval stays in `ProjectView`, which owns the session and the focus regions.
struct EnvironmentInstallPlanView: View {
    let source: PreparationPlan
    /// What a later plan of the same approval is expected to install.
    let forecast: ApprovalForecast?
    /// Checks that stand under the window's headline.
    let shown: [CheckResult]
    /// Prebuild makes the native folders, so they are not listed as steps for the person.
    let prebuildOffered: Bool
    /// Steps whose license stands in full above, with its own button, so they are not listed again.
    var consents: Set<String> = []
    /// The window is busy with another task.
    let busy: Bool
    let headingFocus: AccessibilityFocusState<ProjectView.Region?>.Binding

    var body: some View {
        let plan = EnvironmentInstallPlan(source, forecast: forecast, shown: shown, prebuildOffered: prebuildOffered)
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if !plan.installs.isEmpty {
                group("이 Mac에 설치 \(plan.installs.count)개", symbol: "arrow.down.circle", focus: headingFocus) { InstallRows(installs: plan.installs) }
            }
            if !plan.alignments.isEmpty {
                group("이 폴더에서 의존성 정렬 \(plan.alignments.count)단계", symbol: "arrow.triangle.2.circlepath", focus: plan.installs.isEmpty ? headingFocus : nil) {
                    ForEach(plan.alignments, id: \.id) { alignment in
                        if alignment.id != plan.alignments.first?.id { Divider() }
                        FactRows([alignment.command.map { .init(name: "명령", value: $0, mono: true) },
                                  .init(name: "폴더", value: alignment.target, mono: true)])
                    }
                }
            }
            if !plan.expected.isEmpty {
                group("이어서 이 Mac에 설치 \(plan.expected.count)개 · 다시 묻지 않음", symbol: "arrow.down.circle") { InstallRows(installs: plan.expected) }
            }
            if !plan.followUps.isEmpty {
                group("이어서 할 일 \(plan.followUps.count)개 · 다시 묻지 않음", symbol: "arrow.turn.down.right") { FollowUpRows(followUps: plan.followUps) }
            }
            if plan.humanSteps.contains(where: { !consents.contains($0.id) }) { humanGroup(plan) }
            technicalDetails(plan)
        }
    }

    private var secondary: Color { RunstirPalette.textSecondary.color }

    /// One heading and one guidance per kind, so a license and a permission never read as one task.
    private func humanGroup(_ plan: EnvironmentInstallPlan) -> some View {
        let steps = plan.humanSteps.filter { $0.waitsFor == nil && !consents.contains($0.id) }
        let kinds = EnvironmentInstallPlan.HumanKind.allCases.filter { kind in steps.contains { $0.kind == kind } }
        let waiting = GUIText.waitingLines(plan.humanSteps.map { ($0.id, $0.waitsFor) })
        let count = steps.count
        return group("직접 할 일\(count > 0 ? " \(count)개" : "") · 승인과 별개", symbol: "person.fill.checkmark", focus: plan.isApprovable ? nil : headingFocus) {
            ForEach(kinds, id: \.self) { kind in
                let text = GUIText.humanStep(kind)
                if kind != kinds.first { Divider() }
                Text(text.title).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                Text(text.guidance).foregroundStyle(secondary)
                ForEach(GUIText.rows(steps.filter { $0.kind == kind }, onlyReason: \.onlyReason), id: \.first?.id) { humanRow($0[0], names: $0.map(\.id)) }
            }
            if !kinds.isEmpty, !waiting.isEmpty { Divider() }
            ForEach(waiting, id: \.self) { Text($0).foregroundStyle(secondary) }
        }
    }

    private func humanRow(_ step: EnvironmentInstallPlan.HumanStep, names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(GUIText.projectItems(names))
            if let summary = step.summary.map(GUIText.projectText) { Text(summary).foregroundStyle(secondary) }
            // An empty grid still takes the stack's spacing, so the gap to the next step would differ.
            if step.required != nil || step.target != nil || step.command != nil {
                FactRows([step.required.map { .init(name: "요구", value: GUIText.projectText($0)) },
                          step.target.map { .init(name: "대상", value: GUIText.projectText($0), mono: true) },
                          step.command.map { .init(name: "명령", value: $0, mono: true) }])
            }
        }.help(names.joined(separator: ", ")).accessibilityElement(children: .combine)
    }

    private func technicalDetails(_ plan: EnvironmentInstallPlan) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                Text("plan-id: \(source.id)").font(RunstirFont.mono)
                if plan.isApprovable { Text(GUIText.approvalLimits) }
                if !plan.alignments.isEmpty { Text(GUIText.alignmentWithoutApproval) }
                Text("\(source.projectKind) 준비 대상: \(source.platforms.map { "\($0.platform.rawValue) \(GUIText.state($0.state))" }.joined(separator: ", "))")
                Text("검사 근거").font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                ForEach(source.inspectionLines, id: \.self) { Text($0).font(RunstirFont.mono) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: { Text("기술 정보").accessibilityIdentifier("project.plan.details") }
    }
}
#endif
