import AndroidKit
import Core
import Foundation

/// The Android SDK licenses that a plan waits for, in full, and the record of the person's own consent (ADR-0050 decision 3).
/// Only the window uses it, on a press of that one document's `동의`. Approving a plan accepts nothing, and the CLI never does.
public enum AndroidLicenseConsent {
    /// One text. Every package that names it waits for the same consent.
    public struct Document: Equatable, Sendable, Identifiable {
        public let license: AndroidSDKLicense
        public let sdk: URL
        /// Package paths such as `platforms;android-36`.
        public fileprivate(set) var packages: [String]
        /// The plan steps that this consent settles.
        public fileprivate(set) var steps: Set<String>
        public var id: String { "\(sdk.path)/\(license.id)/\(license.sha1)" }
    }

    private static let prefix = "android.sdk.package."

    public static func steps(in plan: PreparationPlan) -> [PreparationStep] {
        plan.steps.filter { $0.kind == "license" && $0.id.hasPrefix(prefix) }
    }

    /// Reads the texts again from where the plan found them: the official repository for a package to install, the package
    /// itself for one that is installed. A text that is not the one the plan names is not shown for it.
    public static func documents(for plan: PreparationPlan, runner: any ProcessRunner) async throws -> [Document] {
        var repositories: [URL: AndroidSDKRepository] = [:]
        var documents: [Document] = []
        for step in steps(in: plan) {
            let package = String(step.id.dropFirst(prefix.count)), sdk: URL, licenses: [AndroidSDKLicense]
            if let metadata = step.installation {
                guard let source = [AndroidSDKRepositorySource.sdk, .googleAPIs].first(where: { $0.url == metadata.repositoryURL }) else { throw changed }
                if repositories[source.url] == nil {
                    let result = try await runner.run(source.command)
                    try Task.checkCancellation()
                    guard result.terminationStatus.isSuccess else { throw unread }
                    repositories[source.url] = try AndroidSDKRepository(data: Data(result.standardOutput.utf8), source: source)
                }
                guard let repository = repositories[source.url], repository.sha256 == metadata.repositorySHA256 else { throw changed }
                let found = try repository.package(package)
                guard let license = AndroidSDKLicense(id: found.licenseID, text: found.licenseText),
                      license.id == metadata.licenseID, license.sha1 == metadata.licenseSHA1 else { throw changed }
                sdk = metadata.resourceRoot
                licenses = [license]
            } else {
                let path = "/" + package.replacingOccurrences(of: ";", with: "/")
                guard step.target.hasSuffix(path), let installed = AndroidSDKLicense.installed(in: URL(fileURLWithPath: step.target)) else { throw unread }
                sdk = URL(fileURLWithPath: String(step.target.dropLast(path.count)))
                licenses = installed.filter { !$0.isAccepted(in: sdk) }
            }
            for license in licenses {
                let document = Document(license: license, sdk: sdk, packages: [package], steps: [step.id])
                if let index = documents.firstIndex(where: { $0.id == document.id }) {
                    documents[index].packages.append(package)
                    documents[index].steps.insert(step.id)
                } else {
                    documents.append(document)
                }
            }
        }
        return documents
    }

    /// Records the consent the way the SDK's own tools do: the hash of this text on a line of `licenses/<id>`. Lines that are
    /// there stay. Nothing is installed.
    public static func accept(_ document: Document, leases: ResourceLeases = .user) throws {
        let license = document.license
        guard !license.isAccepted(in: document.sdk) else { return }
        let owner = LeaseOwner(operationId: UUID().uuidString, command: "android-license", project: document.sdk.path)
        let lease = try leases.acquire([.destination(document.sdk)], owner: owner)
        defer { lease.release() }
        let folder = document.sdk.appendingPathComponent("licenses"), record = folder.appendingPathComponent(license.id)
        do {
            // A link could put the record somewhere else.
            guard [nil, .typeDirectory].contains(kind(of: folder)), [nil, .typeRegular].contains(kind(of: record)) else { throw unwritten }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let before = kind(of: record) == nil ? "" : try String(contentsOf: record, encoding: .utf8)
            try (before + "\n" + license.sha1).write(to: record, atomically: true, encoding: .utf8)
        } catch { throw unwritten }
        guard license.isAccepted(in: document.sdk) else { throw unwritten }
    }

    /// Of the item itself, not of what a link points to.
    private static func kind(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func failure(_ summary: String, _ next: String) -> DomainError {
        DomainError(summary: summary, remediation: Remediation(summary: next))
    }
    private static var unread: DomainError { failure("The Android SDK license text could not be read.", "Check again, or accept the license in Android Studio.") }
    private static var changed: DomainError { failure("The Android SDK license or its package list changed since the plan was made.", "Check again to read the current license.") }
    private static var unwritten: DomainError { failure("The license consent could not be recorded in the Android SDK.", "Check write access to the SDK's licenses folder.") }
}

public extension GUIText {
    /// What the consent is for and what it does, right above its button.
    static func licensePackages(_ document: AndroidLicenseConsent.Document) -> String {
        "이 라이선스가 필요한 패키지: " + document.packages.joined(separator: ", ")
    }
    static let licenseEffect = "문서마다 따로 동의합니다. 동의하면 그 기록을 Android SDK에 남기고, 설치는 그 뒤에 따로 승인받습니다. 동의하지 않은 패키지는 설치하지 않습니다."
}
