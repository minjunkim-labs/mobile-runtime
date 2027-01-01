import Core
import Foundation

/// The platform the window runs when the person chose none (ADR-0050 decision 6), with the plan that the choice was made
/// from. It only reads: each platform is planned on its own, and nothing is installed, booted or built.
public struct PlatformSelection: Sendable {
    public enum Reason: Equatable, Sendable {
        /// Only this one is prepared.
        case prepared
        /// Neither is prepared, and only this one needs nothing but an approval.
        case approvalOnly
        /// Neither is prepared, and this one downloads less.
        case smaller
        case lastRun
        /// Only this platform has a device that is running.
        case running
    }

    /// nil when the person has to choose.
    public let platform: ProjectPlatform?
    public let reason: Reason?
    /// The plan of `platform` alone.
    public let preparation: PreparationResult?

    /// What one platform still needs. `download`: the bytes one approval installs, nil when the approval is not enough or
    /// a size is unknown. What only shows once the tools are installed is not in it.
    struct Side: Equatable {
        let platform: ProjectPlatform
        let isPrepared: Bool
        let download: Int64?
    }

    /// `lastRun` and `running` are read only when the plans alone do not decide.
    static func choose(_ sides: [Side], lastRun: () -> ProjectPlatform?, running: () async -> Set<ProjectPlatform>) async -> (platform: ProjectPlatform, reason: Reason)? {
        let prepared = sides.filter(\.isPrepared)
        if prepared.count == 1 { return (prepared[0].platform, .prepared) }
        if prepared.isEmpty {
            let sized = sides.compactMap { side in side.download.map { (side.platform, $0) } }.sorted { $0.1 < $1.1 }
            if sized.count == 1, sides.count > 1 { return (sized[0].0, .approvalOnly) }
            if sized.count > 1, sized[0].1 < sized[1].1 { return (sized[0].0, .smaller) }
        }
        let platforms = Set(sides.map(\.platform))
        if let last = lastRun(), platforms.contains(last) { return (last, .lastRun) }
        let up = await running().intersection(platforms)
        guard up.count == 1, let only = up.first else { return nil }
        return (only, .running)
    }

    /// nil when there is nothing to choose: the person or the project already decides, or the app must be chosen first.
    public static func run(input: ProjectInspectionInput, module: String? = nil, variant: String? = nil,
                           lastRuns: LastRunStore = .user, runner: (any ProcessRunner)? = nil) async throws -> Self? {
        let selection = try input.selection()
        guard selection.error == nil, selection.requiredInput == ["--platform"], let app = selection.selected,
              app.platforms.count > 1 else { return nil }
        var plans: [ProjectPlatform: PreparationResult] = [:]
        for platform in app.platforms {
            let only = ProjectInspectionInput(directory: input.directory, environment: input.environment, app: input.app,
                                              platform: platform, entrypoint: input.entrypoint, scheme: input.scheme,
                                              choosesDevice: input.choosesDevice)
            plans[platform] = await PreparationExecution.run(input: only, planOnly: true, module: platform == .android ? module : nil,
                                                             variant: platform == .android ? variant : nil, only: platform, runner: runner)
            try Task.checkCancellation()
        }
        let sides = app.platforms.map { platform in Side(platform, plans[platform], environment: input.environment) }
        let choice = await choose(sides, lastRun: { lastRuns.platform(of: input.directory, app: app.id) }, running: {
            let list = try? await DeviceListing.run(environment: input.environment, runner: runner)
            return Set(list?.devices.filter { $0.state == .running }.map(\.platform) ?? [])
        })
        try Task.checkCancellation()
        return Self(platform: choice?.platform, reason: choice?.reason, preparation: choice.flatMap { plans[$0.platform] })
    }
}

extension PlatformSelection.Side {
    /// A plan that could not be made says nothing about what is missing.
    init(_ platform: ProjectPlatform, _ result: PreparationResult?, environment: [String: String]) {
        guard let result, let plan = result.plan, result.operation.state == "needs-approval" else {
            self.init(platform: platform, isPrepared: false, download: nil)
            return
        }
        let shown = EnvironmentInstallPlan(plan, environment: environment)
        // A warning does not hold a run back.
        let waitsForPerson = shown.humanSteps.contains { !result.warnings.contains($0.id) }
        let installs = plan.steps.filter { $0.kind == "install" }
        let sizes = installs.map { $0.installation?.downloadSize }
        self.init(platform: platform, isPrepared: installs.isEmpty && !waitsForPerson,
                  download: waitsForPerson || sizes.contains(nil) ? nil : sizes.compactMap { $0 }.reduce(0, +))
    }
}

extension InstallationMetadata {
    /// What the install downloads at most. nil when that is unknown. A new device downloads nothing.
    var downloadSize: Int64? {
        switch managed {
        case .iosRuntime(let pin): pin.downloadSize
        case .iosSimulator, .androidAVD: 0
        case nil: artifact?.size
        }
    }
}

/// The platform each app last ran on from the window, and the device on each platform, for each real folder. A record that cannot be read or written only
/// costs the default, so it never stops a run.
public struct LastRunStore: Sendable {
    /// Not private: the GUI module could not be compiled with a stored value of a private type (a fault of the Swift 6.3 compiler).
    struct Record: Codable, Sendable {
        let folder: RecordedFolder
        let app: String
        let platform: ProjectPlatform
        let device: String?
        /// The app that the run left on the device, to tell its hold from the one of another app in the same workspace.
        let appID: String?
        /// What an iOS run built. nil in a record from before it was kept.
        let scheme: String?
    }
    private let records: FolderRecords<Record>

    public static var user: Self { Self(directory: FolderRecords<RecordedFolder>.directory, leases: .user) }

    public init(directory: URL, leases: ResourceLeases) {
        records = FolderRecords(directory: directory, name: "last-runs.json", command: "last-run", leases: leases,
            unreadable: DomainError(summary: "The last run could not be recorded.",
                remediation: Remediation(summary: "Inspect the last-run record manually. Runstir did not repair or overwrite it.")))
    }

    public func platform(of directory: URL, app: String) -> ProjectPlatform? { runs(of: directory, app: app).last?.platform }

    public func device(of directory: URL, app: String, platform: ProjectPlatform) -> String? {
        runs(of: directory, app: app).last { $0.platform == platform }?.device
    }

    func scheme(of directory: URL, app: String) -> String? {
        runs(of: directory, app: app).last { $0.platform == .ios }?.scheme
    }

    /// Of every app in the folder, on both platforms. It throws when the record cannot be read: then a device may be in use.
    /// `app`: only of the runs of that one.
    func devices(of directory: URL, app: String? = nil) throws -> Set<String> {
        let folder = try RecordedFolder(directory)
        return Set(try records.all().filter { $0.folder == folder && (app == nil || $0.app == app) }.compactMap(\.device))
    }

    /// What a run left on this device is from this app: the newest run that the window made there is its own, and left that ID.
    /// Without a claim the run ended before it had an app, and then a device that no run is recorded for is free too.
    func owns(_ claim: ResourceClaim?, on device: String, of directory: URL, app: String, platform: ProjectPlatform) -> Bool {
        guard let folder = try? RecordedFolder(directory), let all = try? records.all() else { return false }
        guard let last = all.last(where: { $0.platform == platform && $0.device == device }) else { return claim == nil }
        return last.folder == folder && last.app == app && (claim == nil || last.appID == claim?.appID)
    }

    /// The newest run is the last one.
    private func runs(of directory: URL, app: String) -> [Record] {
        guard let folder = try? RecordedFolder(directory) else { return [] }
        return ((try? records.all()) ?? []).filter { $0.folder == folder && $0.app == app }
    }

    /// `appID`: what the run left on the device.
    public func record(_ platform: ProjectPlatform, device: String?, appID: String? = nil, scheme: String? = nil, of directory: URL, app: String) throws {
        let folder = try RecordedFolder(directory)
        try records.change { all in
            all.removeAll { $0.folder == folder && $0.app == app && $0.platform == platform }
            all.append(Record(folder: folder, app: app, platform: platform, device: device, appID: appID, scheme: scheme))
        }
    }
}
