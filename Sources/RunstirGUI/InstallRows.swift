#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// What one approval installs on this Mac. Name, version and size always show; where it goes, where it comes from and how it is
/// checked are under `자세히` (ADR-0050 decision 4).
struct InstallRows: View {
    let installs: [EnvironmentInstallPlan.Install]

    var body: some View {
        // A note that several installs share stands once under them, with their names unless it holds for all.
        let notes = Dictionary(grouping: installs.filter { $0.note != nil }) { $0.note! }.filter { $0.value.count > 1 }
        ForEach(installs, id: \.id) { install in
            if install.id != installs.first?.id { Divider() }
            row(install, note: install.note.flatMap { notes[$0] == nil ? $0 : nil })
        }
        if let total = GUIText.plannedTotal(installs) { Divider(); Text(total).font(RunstirFont.emphasis) }
        if !notes.isEmpty { Divider() }
        ForEach(notes.keys.sorted(), id: \.self) { note in
            let names = notes[note]!.count == installs.count ? "" : notes[note]!.map { GUIText.plannedPackage($0.package).name }.joined(separator: ", ") + ": "
            Text(names + GUIText.projectText(note))
        }
        DisclosureGroup("자세히") {
            VStack(alignment: .leading, spacing: RunstirMetrics.spacing) {
                ForEach(installs, id: \.id) { install in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(install.package) \(install.version)").font(RunstirFont.mono)
                        FactRows(install.destinations.map { .init(name: "설치 위치", value: $0, mono: true) }
                            + [install.source.map { .init(name: "주소", value: $0, mono: true) }, install.checksum.map { .init(name: "checksum", value: $0, mono: true) }])
                    }.accessibilityElement(children: .combine)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.top, 6)
        }
    }

    private func row(_ install: EnvironmentInstallPlan.Install, note: String?) -> some View {
        let package = GUIText.plannedPackage(install.package)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(package.name).font(RunstirFont.emphasis)
                if let device = install.device { Text(device) }
                Text(GUIText.plannedVersion(install)).font(RunstirFont.mono)
                if let purpose = package.purpose { Text(purpose).foregroundStyle(RunstirPalette.textSecondary.color) }
                if let size = GUIText.plannedSize(install) { Text(size) }
            }
            if let note { Text(GUIText.projectText(note)).fixedSize(horizontal: false, vertical: true) }
        }.accessibilityElement(children: .combine)
    }
}

/// What the same approval goes on with. It is approved too, so nothing here is folded or cut.
struct FollowUpRows: View {
    let followUps: [ApprovalScope.FollowUp]

    var body: some View {
        ForEach(Array(followUps.map { GUIText.followUp($0) }.enumerated()), id: \.offset) { index, change in
            if index > 0 { Divider() }
            VStack(alignment: .leading, spacing: 4) {
                Text(change.title).font(RunstirFont.emphasis)
                if let detail = change.detail { Text(detail).fixedSize(horizontal: false, vertical: true) }
                if !change.facts.isEmpty { FactRows(change.facts.map { FactRows.Fact(name: $0.name, value: $0.value, mono: true) }) }
            }.accessibilityElement(children: .combine)
        }
    }
}
#endif
