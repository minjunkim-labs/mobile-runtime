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
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: RunstirMetrics.spacing, verticalSpacing: 8) {
            ForEach(installs, id: \.id) { install in
                // As wide as the table, so the columns stay together.
                if install.id != installs.first?.id { Divider().gridCellUnsizedAxes(.horizontal) }
                row(install)
                if let note = install.note, notes[note] == nil {
                    Text(GUIText.projectText(note)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // One install has its size in its own row.
        if installs.count > 1, let total = GUIText.plannedTotal(installs) { Divider(); Text(total).font(RunstirFont.emphasis) }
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

    /// VoiceOver reads the row as one: the first cell says all of it.
    private func row(_ install: EnvironmentInstallPlan.Install) -> some View {
        let package = GUIText.plannedPackage(install.package), version = GUIText.plannedVersion(install), size = GUIText.plannedSize(install)
        return GridRow {
            Text(package.name).font(RunstirFont.emphasis)
                .accessibilityLabel([package.name, install.device ?? package.purpose, version, size].compactMap { $0 }.joined(separator: ", "))
            Text(version).font(RunstirFont.mono).accessibilityHidden(true)
            Text(size ?? "").accessibilityHidden(true)
            Text(install.device ?? package.purpose ?? "").foregroundStyle(RunstirPalette.textSecondary.color).accessibilityHidden(true)
        }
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
