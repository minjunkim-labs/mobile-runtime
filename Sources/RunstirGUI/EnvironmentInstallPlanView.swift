#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// The body of the change plan: what one approval installs, and, separately, what the person does by hand.
/// Approval and 다시 확인 stay in `ProjectView`, which owns the session and the focus regions.
struct EnvironmentInstallPlanView: View {
    let plan: EnvironmentInstallPlan

    var body: some View {
        VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
            if !plan.installs.isEmpty {
                group("승인하면 설치할 도구 \(plan.installs.count)개", symbol: "arrow.down.circle") {
                    ForEach(plan.installs, id: \.id) { install in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(install.package) \(install.version)").font(RunstirFont.heading)
                            Text("설치 위치: \(install.destinations.joined(separator: ", "))").font(RunstirFont.mono)
                            if let note = install.note { Text(note).foregroundStyle(RunstirPalette.textSecondary.color) }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            if !plan.alignments.isEmpty {
                group("승인하면 맞출 의존성 \(plan.alignments.count)단계", symbol: "arrow.triangle.2.circlepath") {
                    ForEach(plan.alignments, id: \.id) { alignment in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("바뀌는 폴더: \(alignment.target)").font(RunstirFont.mono)
                            if let command = alignment.command { Text("명령: \(command)").font(RunstirFont.mono) }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            if !plan.humanSteps.isEmpty {
                group("직접 할 단계 \(plan.humanSteps.count)개 · 승인에 포함되지 않습니다", symbol: "person.fill.checkmark") {
                    Text(GUIText.manualPreparationGuidance)
                    ForEach(plan.humanSteps, id: \.id) { step in
                        let text = GUIText.humanStep(step.kind)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(text.title) · \(step.id)").font(RunstirFont.heading)
                            Text(text.guidance)
                            if let target = step.target { Text("대상: \(target)").font(RunstirFont.mono) }
                            if let required = step.required { Text("요구: \(required)") }
                            if let summary = step.summary { Text(summary).foregroundStyle(RunstirPalette.textSecondary.color) }
                            if let command = step.command { Text("명령: \(command)").font(RunstirFont.mono) }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// A header with an icon and words, so the group is never told apart by color alone.
    private func group(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(RunstirFont.heading).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
#endif
