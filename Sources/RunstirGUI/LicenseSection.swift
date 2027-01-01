#if os(macOS)
import EnvironmentKit
import RunstirDesign
import SwiftUI

/// Each Android SDK license in full, with its own button (ADR-0050 decision 3). None is filled and none can be agreed to
/// together, and the approval of the plan stands apart from them.
struct LicenseSection: View {
    let documents: [AndroidLicenseConsent.Document]
    let busy: Bool
    let accept: @MainActor (AndroidLicenseConsent.Document) -> Void

    var body: some View {
        group("Android SDK 라이선스 \(documents.count)개 · 승인과 별개", symbol: "doc.text") {
            Text(GUIText.licenseEffect)
            ForEach(documents) { document in
                if document.id != documents.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    Text(document.license.id).font(RunstirFont.emphasis).accessibilityAddTraits(.isHeader)
                    Text(GUIText.licensePackages(document)).fixedSize(horizontal: false, vertical: true)
                    FactRows([.init(name: "SDK 위치", value: document.sdk.path, mono: true)])
                    ScrollView {
                        Text(document.license.text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(8)
                    }.frame(height: 260).background(RunstirPalette.panel.color)
                        .overlay(RoundedRectangle(cornerRadius: RunstirMetrics.cornerRadius).strokeBorder(RunstirPalette.border.color))
                        .accessibilityLabel("\(document.license.id) 전문")
                    Button("\(document.license.id)에 동의") { accept(document) }.disabled(busy)
                        .accessibilityIdentifier("project.license.accept")
                        .accessibilityHint("이 문서에 동의한 기록을 Android SDK에 남기고 계획을 다시 확인합니다. 설치하지 않습니다.")
                }
            }
        }
    }
}
#endif
