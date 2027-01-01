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

    /// What was read for one plan. Another plan may wait for other texts, so it gets none of these.
    public struct Reading: Sendable {
        let planID: String
        let documents: [Document]
        let failures: [Failure]

        public func documents(for plan: PreparationPlan?) -> [Document] { plan?.id == planID ? documents : [] }
        /// Why a text that the plan waits for is not shown. Its step stays in the list of what the person does by hand.
        public func failures(for plan: PreparationPlan?) -> [Failure] { plan?.id == planID ? failures : [] }
    }

    /// One reason and every package whose text is missing for it.
    public struct Failure: Sendable {
        public internal(set) var packages: [String]
        public let error: DomainError
    }

    /// For a reading that the person cancelled: the plan still says which texts are missing.
    public static func unread(for plan: PreparationPlan) -> Reading {
        Reading(planID: plan.id, documents: [], failures: [Failure(packages: plan.steps.filter(isWaiting).map { String($0.id.dropFirst(prefix.count)) }, error: unread)])
    }

    private static let prefix = "android.sdk.package."

    public static func isWaiting(_ step: PreparationStep) -> Bool { step.kind == "license" && step.id.hasPrefix(prefix) }

    /// Reads the texts again from where the plan found them: the official repository for a package to install, the package
    /// itself for one that is installed. A repository text that is not the one the plan names is not shown for it. Only a
    /// cancellation throws.
    public static func read(for plan: PreparationPlan, runner: any ProcessRunner) async throws -> Reading {
        var repositories: [URL: Result<AndroidSDKRepository, DomainError>] = [:]
        var documents: [Document] = [], failures: [Failure] = []
        for step in plan.steps where isWaiting(step) {
            let package = String(step.id.dropFirst(prefix.count))
            do {
                let sdk: URL, licenses: [AndroidSDKLicense]
                if let metadata = step.installation {
                    guard let source = [AndroidSDKRepositorySource.sdk, .googleAPIs].first(where: { $0.url == metadata.repositoryURL }) else { throw changed }
                    if repositories[source.url] == nil { repositories[source.url] = await repository(source, runner: runner) }
                    try Task.checkCancellation()
                    guard let repository = try repositories[source.url]?.get(), repository.sha256 == metadata.repositorySHA256,
                          let found = try? repository.package(package), let license = AndroidSDKLicense(id: found.licenseID, text: found.licenseText),
                          license.id == metadata.licenseID, license.sha1 == metadata.licenseSHA1 else { throw changed }
                    sdk = metadata.resourceRoot
                    licenses = [license]
                } else {
                    let path = "/" + package.replacingOccurrences(of: ";", with: "/")
                    guard step.target.hasSuffix(path), let installed = AndroidSDKLicense.installed(in: URL(fileURLWithPath: step.target)) else { throw unread }
                    let root = URL(fileURLWithPath: String(step.target.dropLast(path.count)))
                    sdk = root
                    licenses = installed.filter { !$0.isAccepted(in: root) }
                }
                // An installed package may be broken too. That reason stays listed beside its license.
                let settles = step.installation != nil || step.remediation?.summary.contains("license acceptance missing") == true
                for license in licenses {
                    let document = Document(license: license, sdk: sdk, packages: [package], steps: settles ? [step.id] : [])
                    if let index = documents.firstIndex(where: { $0.id == document.id }) {
                        documents[index].packages.append(package)
                        documents[index].steps.formUnion(document.steps)
                    } else {
                        documents.append(document)
                    }
                }
            } catch let error as DomainError {
                if let index = failures.firstIndex(where: { $0.error.message == error.message }) { failures[index].packages.append(package) } else {
                    failures.append(Failure(packages: [package], error: error))
                }
            }
        }
        return Reading(planID: plan.id, documents: documents, failures: failures)
    }

    private static func repository(_ source: AndroidSDKRepositorySource, runner: any ProcessRunner) async -> Result<AndroidSDKRepository, DomainError> {
        guard let result = try? await runner.run(source.command), result.terminationStatus.isSuccess,
              let repository = try? AndroidSDKRepository(data: Data(result.standardOutput.utf8), source: source) else { return .failure(unread) }
        return .success(repository)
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
        } catch { throw unwritten }
        // The consent counts once it can be read back, so a record that nobody can read is left as it is.
        if kind(of: record) != nil, (try? String(contentsOf: record, encoding: .utf8)) == nil { throw unreadableRecord }
        // Only added to: the SDK's own tools may write a line at the same moment.
        let descriptor = open(record.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw unwritten }
        let line = Array("\n\(license.sha1)".utf8), written = write(descriptor, line, line.count)
        close(descriptor)
        guard written == line.count else { throw unwritten }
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
    private static var unreadableRecord: DomainError { failure("The license record in the Android SDK could not be read, so the consent was not added.", "Inspect the file with the license's name in the SDK's licenses folder manually. Runstir did not change it.") }
    private static var unwritten: DomainError { failure("The license consent could not be recorded in the Android SDK.", "Check write access to the SDK's licenses folder.") }
}

public extension GUIText {
    /// What the consent is for and what it does, right above its button.
    static func licensePackages(_ document: AndroidLicenseConsent.Document) -> String {
        "이 라이선스가 필요한 패키지: " + document.packages.joined(separator: ", ")
    }
    static let licenseEffect = "문서마다 따로 동의합니다. 동의하면 그 기록을 Android SDK에 남기고, 설치는 그 뒤에 따로 승인받습니다. 동의하지 않은 패키지는 설치하지 않습니다."
}
