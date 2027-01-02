import Core

extension GUIText {
    /// A running step that says by itself what goes on (#560): the event's own kind and the ids in its detail are no words.
    /// nil for any other event.
    static func activity(_ event: WorkflowEvent) -> String? {
        guard event.state == "running", let detail = event.detail else { return nil }
        if event.kind == "detail", event.stageId == nil {
            let gradle = "android.build running… — "
            return detail.hasPrefix(gradle) ? "빌드 중 · \(detail.dropFirst(gradle.count))" : projectText(detail)
        }
        // `PreparationExecution` names what it installs: the package and its revision.
        let parts = detail.components(separatedBy: " revision ")
        guard event.kind == "stage", parts.count == 2, !parts[0].contains(" "), !parts[1].contains(" ") else { return nil }
        let name = plannedPackage(parts[0]).name
        // An SDK package has its version in its own name, so a bare revision beside it would read as another one.
        let version = name == parts[0] && name.contains(";") ? "리비전 \(parts[1])" : plannedVersion(package: parts[0], revision: parts[1])
        return "\(name) \(version) 설치 중"
    }
}
