#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The body of the change plan: what one approval changes and, separately, what the person does by hand.
/// Approval stays in `ProjectView`, which owns the session and the focus regions.
struct EnvironmentInstallPlanView: View {
    let source: PreparationPlan
    /// The person approved this plan and it is being applied.
    let approved: Bool
    /// The window is busy with another task.
    let recheckDisabled: Bool
    let recheck: () -> Void

    var body: some View {
        let plan = EnvironmentInstallPlan(source)
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if !plan.installs.isEmpty {
                group("\(approved ? "설치하도록 승인한" : "승인하면 설치할") 도구 \(plan.installs.count)개", symbol: "arrow.down.circle") {
                    ForEach(plan.installs, id: \.id) { install in
                        if install.id != plan.installs.first?.id { Divider() }
                        installRow(install)
                    }
                }
            }
            if !plan.alignments.isEmpty {
                group("\(approved ? "맞추도록 승인한" : "승인하면 맞출") 의존성 \(plan.alignments.count)단계", symbol: "arrow.triangle.2.circlepath") {
                    ForEach(plan.alignments, id: \.id) { alignment in
                        if alignment.id != plan.alignments.first?.id { Divider() }
                        VStack(alignment: .leading, spacing: 2) {
                            if let command = alignment.command { Text("명령: \(command)").font(RunstirFont.mono) }
                            Text("바뀌는 폴더: \(alignment.target)").font(RunstirFont.mono).foregroundStyle(secondary)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            if !plan.humanSteps.isEmpty { humanGroup(plan) }
            technicalDetails(plan)
        }
    }

    private var secondary: Color { RunstirPalette.textSecondary.color }

    private func installRow(_ install: EnvironmentInstallPlan.Install) -> some View {
        let package = GUIText.plannedPackage(install.package)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(package.name)
                if let purpose = package.purpose { Text(purpose).foregroundStyle(secondary) }
                Spacer(minLength: RunstirMetrics.spacing)
                Text(install.version).font(RunstirFont.mono).foregroundStyle(secondary)
            }
            // The approval rests on these too, so they wrap instead of being cut.
            Group {
                Text("설치 위치: \(install.destinations.joined(separator: ", "))").font(RunstirFont.mono)
                if let note = install.note { Text(note) }
            }.foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    /// One heading and one guidance per kind, so a license, a permission and trust never read as one task.
    private func humanGroup(_ plan: EnvironmentInstallPlan) -> some View {
        group("직접 할 일 · 승인에 포함되지 않습니다", symbol: "person.fill.checkmark") {
            Text(GUIText.manualPreparationGuidance)
            ForEach(EnvironmentInstallPlan.HumanKind.allCases, id: \.self) { kind in
                let steps = plan.humanSteps.filter { $0.kind == kind }
                if !steps.isEmpty {
                    let text = GUIText.humanStep(kind)
                    Divider()
                    Text(text.title).font(RunstirFont.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(text.guidance).foregroundStyle(secondary)
                    ForEach(steps, id: \.id) { step in
                        // Trust has nothing more to say than its guidance.
                        if kind != .repositoryTrust { humanRow(step) }
                    }
                }
            }
            Button("직접 할 일을 마친 뒤 다시 확인", action: recheck).disabled(recheckDisabled)
                .accessibilityIdentifier("project.plan.recheck")
                .accessibilityHint("직접 할 일을 마친 뒤 누르세요. 현재 상태와 필요한 변경 계획을 다시 확인합니다. 변경하지 않습니다.")
        }
    }

    private func humanRow(_ step: EnvironmentInstallPlan.HumanStep) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(step.id)
            if let summary = step.summary { Text(summary).foregroundStyle(secondary) }
            if let required = step.required { Text("요구: \(required)").foregroundStyle(secondary) }
            if let target = step.target { Text("대상: \(target)").font(RunstirFont.mono).foregroundStyle(secondary) }
            if let command = step.command { Text("명령: \(command)").font(RunstirFont.mono) }
        }.accessibilityElement(children: .combine)
    }

    private func technicalDetails(_ plan: EnvironmentInstallPlan) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                Text("승인 대상 plan-id: \(source.id)").font(RunstirFont.mono)
                Text("\(source.projectKind) 준비 대상: \(source.platforms.map { "\($0.platform.rawValue) \(GUIText.state($0.state))" }.joined(separator: ", "))")
                ForEach(plan.installs, id: \.id) { install in
                    Text("\(install.package) \(install.version)").font(RunstirFont.mono)
                }
                Text("검사 근거").font(RunstirFont.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(source.inspectionLines, id: \.self) { Text($0).font(RunstirFont.mono) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: { Text("기술 정보: plan-id, 도구 ID, 검사 근거").accessibilityIdentifier("project.plan.details") }
    }

    /// A header with an icon and words, so the group is never told apart by color alone.
    private func group(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        } label: {
            Label(title, systemImage: symbol).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
        }
    }
}
#endif
