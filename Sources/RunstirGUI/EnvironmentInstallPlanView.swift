#if os(macOS)
import Core
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The body of the change plan: what one approval changes and, separately, what the person does by hand.
/// Approval stays in `ProjectView`, which owns the session and the focus regions.
struct EnvironmentInstallPlanView: View {
    let source: PreparationPlan
    /// Checks that stand under the window's headline.
    let shown: [CheckResult]
    /// Prebuild makes the native folders, so they are not listed as steps for the person.
    let prebuildOffered: Bool
    /// The window is busy with another task.
    let busy: Bool
    /// Consent to run the repository's scripts. The approval never turns it on.
    @Binding var trusted: Bool
    let trustFocus: FocusState<ProjectView.Field?>.Binding
    let headingFocus: AccessibilityFocusState<ProjectView.Region?>.Binding

    var body: some View {
        let plan = EnvironmentInstallPlan(source, shown: shown, prebuildOffered: prebuildOffered)
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if !plan.installs.isEmpty { installGroup(plan.installs) }
            if !plan.alignments.isEmpty {
                group("의존성 정렬 \(plan.alignments.count)단계", symbol: "arrow.triangle.2.circlepath", focus: plan.installs.isEmpty ? headingFocus : nil) {
                    ForEach(plan.alignments, id: \.id) { alignment in
                        if alignment.id != plan.alignments.first?.id { Divider() }
                        FactRows([alignment.command.map { .init(name: "명령", value: $0, mono: true) },
                                  .init(name: "폴더", value: alignment.target, mono: true)])
                    }
                }
            }
            if !plan.followUps.isEmpty { followUpGroup(plan) }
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
                Text(names + GUIText.projectText(note))
            }
        }
    }

    private func installRow(_ install: EnvironmentInstallPlan.Install, note: String?) -> some View {
        let package = GUIText.plannedPackage(install.package)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(package.name).font(RunstirFont.emphasis)
                Text(GUIText.plannedVersion(install)).font(RunstirFont.mono)
                if let purpose = package.purpose { Text(purpose).foregroundStyle(secondary) }
            }
            // The approval rests on these too, so they wrap instead of being cut.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "folder").foregroundStyle(secondary).accessibilityHidden(true)
                Text(install.destinations.joined(separator: ", ")).font(RunstirFont.mono).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("설치 위치, \(install.destinations.joined(separator: ", "))")
            }
            if let note { Text(GUIText.projectText(note)).fixedSize(horizontal: false, vertical: true) }
        }.accessibilityElement(children: .combine)
    }

    /// What the same approval goes on with once the installs make it exact. It is approved too, so nothing here is folded or cut.
    private func followUpGroup(_ plan: EnvironmentInstallPlan) -> some View {
        group("이어서 할 일 \(plan.followUps.count)개 · 다시 묻지 않음", symbol: "arrow.turn.down.right") {
            ForEach(Array(plan.followUps.map { GUIText.followUp($0) }.enumerated()), id: \.offset) { index, change in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.title).font(RunstirFont.emphasis)
                    if let detail = change.detail { Text(detail).fixedSize(horizontal: false, vertical: true) }
                    if change.command != nil || change.place != nil {
                        FactRows([change.command.map { .init(name: "명령", value: $0, mono: true) },
                                  change.place.map { .init(name: change.command == nil ? "이미지" : "폴더", value: $0, mono: true) }])
                    }
                }.accessibilityElement(children: .combine)
            }
            if !plan.waitingAlignments.isEmpty, !trusted {
                Divider()
                Text(GUIText.waitingAlignmentNote).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// One heading and one guidance per kind, so a license, a permission and trust never read as one task. Trust is a consent
    /// given here, not a step, so the count leaves it out like the window's headline does.
    private func humanGroup(_ plan: EnvironmentInstallPlan) -> some View {
        let steps = plan.humanSteps.filter { $0.waitsFor == nil }
        let kinds = EnvironmentInstallPlan.HumanKind.allCases.filter { kind in steps.contains { $0.kind == kind } }
        let waiting = GUIText.waitingLines(plan.humanSteps.map { ($0.id, $0.waitsFor) })
        let count = plan.manualCount
        return group("직접 할 일\(count > 0 ? " \(count)개" : "") · 승인과 별개", symbol: "person.fill.checkmark", focus: plan.isApprovable ? nil : headingFocus) {
            ForEach(kinds, id: \.self) { kind in
                let text = GUIText.humanStep(kind)
                if kind != kinds.first { Divider() }
                if kind == .repositoryTrust {
                    Toggle(text.title, isOn: $trusted).disabled(busy).focused(trustFocus, equals: .trust).id(ProjectView.Field.trust)
                        .accessibilityIdentifier("project.plan.trust").accessibilityHint("\(text.guidance) 계획 승인과 별개입니다.")
                    Text(text.guidance)
                } else {
                    Text(text.title).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                    Text(text.guidance).foregroundStyle(secondary)
                    ForEach(GUIText.rows(steps.filter { $0.kind == kind }, onlyReason: \.onlyReason), id: \.first?.id) { humanRow($0[0], names: $0.map(\.id)) }
                }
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
