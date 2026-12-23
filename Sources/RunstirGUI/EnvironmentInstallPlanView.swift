#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The body of the change plan: what one approval changes and, separately, what the person does by hand.
/// Approval stays in `ProjectView`, which owns the session and the focus regions.
struct EnvironmentInstallPlanView: View {
    let source: PreparationPlan
    /// The window is busy with another task.
    let busy: Bool
    /// Consent to run the repository's scripts. The approval never turns it on.
    @Binding var trusted: Bool
    let trustFocus: FocusState<ProjectView.Field?>.Binding
    let headingFocus: AccessibilityFocusState<ProjectView.Region?>.Binding
    let recheck: () -> Void

    var body: some View {
        let plan = EnvironmentInstallPlan(source)
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if !plan.installs.isEmpty { installGroup(plan.installs) }
            if !plan.alignments.isEmpty {
                group("맞출 의존성 \(plan.alignments.count)단계", symbol: "arrow.triangle.2.circlepath", focus: plan.installs.isEmpty ? headingFocus : nil) {
                    ForEach(plan.alignments, id: \.id) { alignment in
                        if alignment.id != plan.alignments.first?.id { Divider() }
                        FactRows([alignment.command.map { .init(name: "명령", value: $0, mono: true) },
                                  .init(name: "폴더", value: alignment.target, mono: true)])
                    }
                }
            }
            if !plan.humanSteps.isEmpty { humanGroup(plan) }
            technicalDetails(plan)
        }
    }

    private var secondary: Color { RunstirPalette.textSecondary.color }

    /// A note that several installs share stands once under them, with their names unless it holds for all.
    private func installGroup(_ installs: [EnvironmentInstallPlan.Install]) -> some View {
        let notes = Dictionary(grouping: installs.filter { $0.note != nil }) { $0.note! }.filter { $0.value.count > 1 }
        return group("설치할 도구 \(installs.count)개", symbol: "arrow.down.circle", focus: headingFocus) {
            ForEach(installs, id: \.id) { install in
                if install.id != installs.first?.id { Divider() }
                installRow(install, note: install.note.flatMap { notes[$0] == nil ? $0 : nil })
            }
            if !notes.isEmpty { Divider() }
            ForEach(notes.keys.sorted(), id: \.self) { note in
                let names = notes[note]!.count == installs.count ? "" : notes[note]!.map { GUIText.plannedPackage($0.package).name }.joined(separator: ", ") + ": "
                Text(names + GUIText.installNote(note))
            }
        }
    }

    private func installRow(_ install: EnvironmentInstallPlan.Install, note: String?) -> some View {
        let package = GUIText.plannedPackage(install.package)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(package.name).font(RunstirFont.emphasis)
                Text(install.version).font(RunstirFont.mono)
                if let purpose = package.purpose { Text(purpose).foregroundStyle(secondary) }
            }
            // The approval rests on these too, so they wrap instead of being cut.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "folder").foregroundStyle(secondary).accessibilityHidden(true)
                Text(install.destinations.joined(separator: ", ")).font(RunstirFont.mono).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("설치 위치, \(install.destinations.joined(separator: ", "))")
            }
            if let note { Text(GUIText.installNote(note)).fixedSize(horizontal: false, vertical: true) }
        }.accessibilityElement(children: .combine)
    }

    /// One heading and one guidance per kind, so a license, a permission and trust never read as one task. Trust is a consent
    /// given here, not a step, so the count leaves it out like the window's headline does.
    private func humanGroup(_ plan: EnvironmentInstallPlan) -> some View {
        let kinds = EnvironmentInstallPlan.HumanKind.allCases.filter { kind in plan.humanSteps.contains { $0.kind == kind } }
        let count = plan.humanSteps.filter { $0.kind != .repositoryTrust }.count
        return group("직접 할 일\(count > 0 ? " \(count)개" : "") · 승인과 별개", symbol: "person.fill.checkmark", focus: plan.isApprovable ? nil : headingFocus) {
            ForEach(kinds, id: \.self) { kind in
                let text = GUIText.humanStep(kind)
                if kind != kinds.first { Divider() }
                if kind == .repositoryTrust {
                    Toggle(text.title, isOn: $trusted).disabled(busy).focused(trustFocus, equals: .trust)
                        .accessibilityIdentifier("project.plan.trust").accessibilityHint("\(text.guidance) 계획 승인과 별개입니다.")
                    Text(text.guidance)
                } else {
                    Text(text.title).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                    Text(text.guidance).foregroundStyle(secondary)
                    ForEach(plan.humanSteps.filter { $0.kind == kind }, id: \.id) { humanRow($0) }
                }
            }
            if count > 0 {
                Button("마친 뒤 다시 확인", action: recheck).disabled(busy)
                    .accessibilityIdentifier("project.plan.recheck")
                    .accessibilityHint("직접 할 일을 마친 뒤 누르세요. 현재 상태와 필요한 변경 계획을 다시 확인합니다. 변경하지 않습니다.")
            }
        }
    }

    private func humanRow(_ step: EnvironmentInstallPlan.HumanStep) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(step.id)
            if let summary = step.summary { Text(summary).foregroundStyle(secondary) }
            FactRows([step.required.map { .init(name: "요구", value: $0) }, step.target.map { .init(name: "대상", value: $0, mono: true) },
                      step.command.map { .init(name: "명령", value: $0, mono: true) }])
        }.accessibilityElement(children: .combine)
    }

    private func technicalDetails(_ plan: EnvironmentInstallPlan) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                Text("plan-id: \(source.id)").font(RunstirFont.mono)
                if plan.isApprovable { Text(GUIText.approvalLimits) }
                if !plan.alignments.isEmpty { Text(GUIText.alignmentWithoutApproval) }
                Text("\(source.projectKind) 준비 대상: \(source.platforms.map { "\($0.platform.rawValue) \(GUIText.state($0.state))" }.joined(separator: ", "))")
                ForEach(plan.installs, id: \.id) { install in
                    Text("\(install.package) \(install.version)").font(RunstirFont.mono)
                }
                Text("검사 근거").font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                ForEach(source.inspectionLines, id: \.self) { Text($0).font(RunstirFont.mono) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: { Text("기술 정보").accessibilityIdentifier("project.plan.details") }
    }
}
#endif
