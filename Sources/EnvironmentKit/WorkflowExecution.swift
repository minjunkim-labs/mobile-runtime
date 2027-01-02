import AndroidKit
import Core
import Foundation
import SimulatorKit

public struct WorkflowInput: Sendable {
    public let project: ProjectInspectionInput
    public let device: String?
    public var scheme: String?
    public let configuration: String?
    public let module: String?
    public let variant: String?
    public var port: Int?
    /// The window chose the port, or kept the default, because the person typed none (ADR-0050 decision 8). Then an earlier port
    /// of this project that is free, or that another project's Metro serves now, does not hold the run back.
    public var choosesPort = false
    public let preparedDependencies: Bool

    public init(project: ProjectInspectionInput, device: String? = nil, scheme: String? = nil,
                configuration: String? = nil, module: String? = nil, variant: String? = nil, port: Int? = nil,
                preparedDependencies: Bool = false) {
        self.project = project
        self.device = device
        self.scheme = scheme
        self.configuration = configuration
        self.module = module
        self.variant = variant
        self.port = port
        self.preparedDependencies = preparedDependencies
    }
}

public struct WorkflowResult: Sendable {
    public let operation: WorkflowOperation
    public let up: UpReport?
    public let down: TeardownReport?
    /// Whether this run read the device candidates, so an empty list means none rather than not read.
    /// Only the GUI uses it; the public document leaves it out.
    public let devicesLoaded: Bool

    /// The app that the run left on its device, also when a later stage failed. nil when it ended before it had one.
    public var deviceApp: String? { up.flatMap { WorkflowExecution.deviceApp($0.context) } }

    public var exitCode: Int32 { operation.state == "cancelled" ? 130 : up?.exitCode ?? down?.exitCode ?? 1 }

    public func encoded(toolVersion: String) throws -> String {
        let platform = operation.selection?.platform == .android ? "android" : nil
        if let down {
            return try DownJSONDocument(report: down, toolVersion: toolVersion, platform: platform,
                                        operation: operation).encoded()
        }
        return try UpJSONDocument(report: up ?? UpReport(stages: []), toolVersion: toolVersion,
                                  command: operation.kind.rawValue, platform: platform,
                                  operation: operation).encoded()
    }
}

/// The CLI and GUI use the same selection, factories, cancellation and final document.
public enum WorkflowExecution {
    public static func run(_ kind: WorkflowKind, input: WorkflowInput,
                           runner suppliedRunner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user,
                           onEvent: @escaping @Sendable (WorkflowEvent) -> Void = { _ in }) async -> WorkflowResult {
        await run(kind, input: input, runner: suppliedRunner, leases: leases,
            flutterFactory: FlutterAndroidWorkflow.defaultFactory, onEvent: onEvent)
    }

    static func run(_ kind: WorkflowKind, input: WorkflowInput,
                    runner suppliedRunner: (any ProcessRunner)? = nil, leases: ResourceLeases = .user,
                    flutterFactory: FlutterAndroidWorkflow.Factory,
                    onEvent: @escaping @Sendable (WorkflowEvent) -> Void = { _ in }) async -> WorkflowResult {
        var operation = WorkflowOperation(id: UUID().uuidString, kind: kind, state: "running")
        operation.preparedDependencies = input.preparedDependencies ? true : nil
        let events = WorkflowEvents(id: operation.id, callback: onEvent)
        events.send("started", state: "running")
        var up: UpReport?
        var down: TeardownReport?
        var devicesLoaded = false
        // What a cancelled command's tools left running past the cleanup limit; reported as remaining.
        let outlived = OutlivedProcesses()

        do {
            try Task.checkCancellation()
            let selection = try input.project.selection()
            operation.selection = selection
            operation.requiredInput = selection.requiredInput
            if let error = selection.error { throw selectionFailure(error) }
            if !selection.requiredInput.isEmpty {
                operation.state = "needs-selection"
                throw selectionFailure("Select \(selection.requiredInput.joined(separator: ", ")).")
            }
            guard let candidate = selection.selected, let platform = selection.platform,
                let anchor = ProjectAnchor.detect(candidate: candidate) else {
                throw selectionFailure("No app selected. Choose a reported project candidate.")
            }
            guard anchor.framework == .reactNative || (anchor.framework == .nativeIOS && platform == .ios)
                || (anchor.framework == .nativeAndroid && platform == .android)
                || anchor.framework == .flutter else {
                throw selectionFailure("\(anchor.framework.displayName) execution is not implemented yet.")
            }
            if input.project.entrypoint != nil && anchor.framework != .flutter {
                throw selectionFailure("An explicit entrypoint requires a Flutter app.")
            }
            if input.preparedDependencies && (![ProjectFramework.reactNative, .flutter].contains(anchor.framework) || kind == .down) {
                throw selectionFailure("--prepared-dependencies는 React Native·Flutter build/up에서만 사용할 수 있습니다.")
            }
            if let port = input.port {
                let supported = (anchor.framework == .reactNative && kind != .down)
                    || (anchor.framework == .flutter && kind == .up)
                guard supported, (1...65535).contains(port) else {
                    throw selectionFailure("--port requires React Native build/up or Flutter up and a port from 1 through 65535. This workflow cannot forward it; no project file was changed.")
                }
                if anchor.framework == .reactNative { try validatePortForwarding(anchor: anchor, platform: platform) }
            }
            if anchor.framework == .flutter && kind != .down {
                guard let project = try? FlutterProject(directory: anchor.directory, entrypoint: input.project.entrypoint), project.entrypoint != nil else {
                    throw selectionFailure("Choose an existing Dart entrypoint inside a valid Flutter app. No tool was run and no source was changed.")
                }
            }
            operation.entrypoint = input.project.entrypoint
            if kind == .down && [input.device, input.scheme, input.configuration, input.module, input.variant].contains(where: { $0 != nil }) {
                throw selectionFailure("down uses the selected project's recorded resources. Omit build and device selectors.")
            }
            if platform == .ios && (input.module != nil || input.variant != nil) {
                throw selectionFailure("--module and --variant apply only to Android.")
            }
            if platform == .android && (input.scheme != nil || input.configuration != nil) {
                throw selectionFailure("--scheme and --configuration apply only to iOS.")
            }
            let runner = suppliedRunner ?? SystemProcessRunner(environment: input.project.environment,
                                                               workingDirectory: anchor.directory, outlived: outlived)
            let androidFlutter: FlutterAndroidWorkflow?
            if anchor.framework == .flutter && platform == .android && kind != .down {
                // Copying and checking the SDK view can take minutes before validate reports.
                events.send("detail", state: "running", detail: FlutterAndroidWorkflow.preparingViewDetail)
                androidFlutter = try await FlutterAndroidWorkflow.make(input: input.project, anchor: anchor,
                    runner: runner, preparedDependencies: input.preparedDependencies, factory: flutterFactory)
            } else {
                androidFlutter = nil
            }
            if let androidFlutter { operation.entrypoint = androidFlutter.entrypoint.path }
            var config = ConfigContext.detect(anchor: anchor, workingDirectory: input.project.directory)
                .selecting(scheme: input.scheme, module: input.module, variant: input.variant,
                           clearDevice: platform == .ios && (input.device != nil || (kind == .build && anchor.framework != .flutter)))
            var wiring = await WorkflowContext.make(input: input.project, platform: platform, anchor: anchor,
                runner: runner, includeProjectEnvironment: kind != .down,
                includeRuntimeSDKTools: kind != .build || platform == .ios,
                preparedDependencies: input.preparedDependencies,
                projectEnvironmentOverride: androidFlutter?.projectEnvironment,
                projectRunnerOverride: androidFlutter?.projectRunner, selectedConfig: config,
                selectedConfiguration: input.configuration)
            operation.selection = try FlutterIOSWorkflow.selection(selection, workspace: androidFlutter?.workspace ?? wiring.flutter?.workspace)
            try Task.checkCancellation()

            if kind != .down {
                let report = await wiring.engine.run()
                try Task.checkCancellation()
                let ids = (platform == .ios ? IOSWorkflowValidation.checkIDs : AndroidWorkflowValidation.checkIDs)
                    .union(report.checks.filter { $0.id.hasPrefix("tools.") || $0.id.hasPrefix("flutter.") || $0.id == "dependencies.flutter" || $0.id.hasPrefix("ios.flutter.") }.map(\.id))
                // A managed Expo app has nothing for the target selection below to find, so its
                // prebuild warning stops here, with its own instructions.
                let blocking = report.checks.filter {
                    ids.contains($0.id) && ($0.status == .error || ($0.status == .warning && ProjectDetectedCheck.isPrebuildNeeded($0)))
                }
                if report.hasToolFailure {
                    var context = UpContext()
                    context.validation = report
                    up = UpReport(stages: [], context: context, failure: .tool(report.toolFailures.joined(separator: "; ")))
                    throw WorkflowStopped()
                }
                if !blocking.isEmpty {
                    var context = UpContext()
                    context.validation = report
                    up = UpReport(stages: [], context: context, failure: .domain(DomainError(
                        summary: "Environment is not ready: \(blocking.map(\.id).joined(separator: ", "))",
                        remediation: blocking.first { $0.outcome.required == ProjectDetectedCheck.prebuildRequirement }?.outcome.remediation
                            ?? Remediation(summary: "Run mobile doctor for this project and follow its setup instructions. See docs/environment-setup.md."))))
                    throw WorkflowStopped()
                }

                config = try await selectTargets(input: input, kind: kind, anchor: anchor, platform: platform,
                    config: config, wiring: wiring, runner: runner, operation: &operation,
                    devicesLoaded: &devicesLoaded)
                if !operation.requiredInput.isEmpty {
                    operation.state = "needs-selection"
                    throw selectionFailure("Select \(operation.requiredInput.joined(separator: ", ")) before starting changes.")
                }
                wiring = await WorkflowContext.make(input: input.project, platform: platform, anchor: anchor,
                    runner: runner, includeRuntimeSDKTools: kind != .build || platform == .ios,
                    preparedDependencies: input.preparedDependencies,
                    projectEnvironmentOverride: androidFlutter?.projectEnvironment,
                    projectRunnerOverride: androidFlutter?.projectRunner, selectedConfig: config,
                    selectedConfiguration: operation.configuration)
                try Task.checkCancellation()
            }

            // Stabilize this project's recorded targets before acquiring the resources down changes.
            var flutterDownRoot: URL?
            if kind == .down && anchor.framework == .flutter {
                guard let project = try? FlutterProject(directory: anchor.directory, entrypoint: input.project.entrypoint),
                      let root = try? project.workspaceDirectoryForTeardown() else {
                    throw selectionFailure("Confirm the current Flutter workspace declarations before down. Existing resources were preserved; no SDK was run.")
                }
                flutterDownRoot = root
            }
            let folder = try FolderIdentity(directory: flutterDownRoot ?? androidFlutter?.workspace.directory ?? wiring.flutter?.workspace?.directory
                ?? anchor.workspaceRoot?.directory ?? anchor.directory)
            // Flutter shares a workspace lease, but the selected app owns its installed runtime.
            let ownerProject = anchor.framework == .flutter ? candidate.app.path : folder.path
            let owner = LeaseOwner(operationId: operation.id, command: kind.rawValue, project: ownerProject)
            let folderLease = try leases.acquire([.folder(folder)], owner: owner)
            defer { folderLease.release() }
            let logs = RunLogs(project: anchor.directory)
            var recordedPort = try anchor.framework == .reactNative ? logs.metroPort(platform: platform) : nil
            let metroPort = anchor.framework == .reactNative
                ? (kind == .down ? recordedPort ?? MetroVerdict.port : input.port ?? MetroVerdict.port) : nil
            // Nothing of this project is left on its earlier port, so the new one takes its place in the record. An Android run
            // that is still recorded keeps its own port and must be stopped first.
            var replacedPort: Int?
            if kind == .up, input.choosesPort, let earlier = recordedPort, let metroPort, earlier != metroPort,
               try platform == .ios || !androidRunIsRecorded(anchor: anchor) {
                switch try await MetroVerdict.ask(anchor: anchor.directory, runner: wiring.projectRunner, port: earlier) {
                case .empty, .another: replacedPort = metroPort; recordedPort = nil
                case .unidentifiable, .notMetro, .silent:
                    guard try await MetroLaunch.isOutside(URL(fileURLWithPath: folder.path), port: earlier, runner: wiring.projectRunner) else { break }
                    replacedPort = metroPort; recordedPort = nil
                case .mine: break
                }
            }
            let device: ResourceKey?
            switch kind {
            case .up: device = operation.device.map { .device(platform, $0) }
            case .down:
                switch platform {
                case .ios:
                    device = try InstallRecord.read(from: RunLogs(project: anchor.directory), leases: leases, ownerProject: owner.project).map { .device(.ios, $0.udid) }
                case .android:
                    device = try androidTeardownDeviceKey(anchor: anchor)
                }
            case .build: device = nil
            }
            let flutterReentry = platform == .android && anchor.framework == .flutter && kind == .up
                ? try androidFlutterReentry(anchor: anchor) : nil
            let flutterPort: Int?
            if anchor.framework == .flutter && kind == .up {
                if input.port == nil, let flutterReentry { flutterPort = flutterReentry.hostPort }
                else { flutterPort = try FlutterIOSWorkflow.availablePort(input.port) }
            } else { flutterPort = nil }
            operation.port = flutterPort ?? metroPort
            let recordedAndroid = kind == .down && platform == .android
                ? try androidTeardownResourceKeys(anchor: anchor) : []
            // Without an active run, this project's app claims still name their devices (#361).
            let leftoverClaims = kind == .down && platform == .android && device == nil
                ? try leases.claims(project: owner.project, platform: .android) : []
            // A run that ended without recording its app left a reservation that names no app. Its Simulator need not be the recorded one.
            var unfinished: [String] = []
            var unlisted: (any Error)?
            if kind == .down, platform == .ios {
                do { unfinished = try await simulatorReservations(project: owner.project, leases: leases, runner: runner, locator: wiring.locator) }
                catch let error where !(error is CancellationError) { unlisted = error }
            }
            let unfinishedDevices: [ResourceKey] = unfinished.map { .device(.ios, $0) }
            let resources: [ResourceKey] = (device.map { [$0] } ?? []) + unfinishedDevices + leftoverClaims.map(\.device) + recordedAndroid + (flutterReentry?.resourceKeys ?? [])
                + (kind == .build ? [] : [metroPort, recordedPort].compactMap { $0 }.map(ResourceKey.port))
            let resourceLease = try leases.acquire(resources + (flutterPort.map { [.port($0)] } ?? []), owner: owner)
            defer { resourceLease.release() }
            if let replacedPort { try logs.recordMetroPort(replacedPort, platform: platform) }
            if kind == .up, let recordedPort, let metroPort, recordedPort != metroPort {
                guard try await MetroVerdict.ask(anchor: anchor.directory, runner: wiring.projectRunner, port: recordedPort) == .empty else {
                    throw selectionFailure("The previously selected Metro port \(recordedPort) remains occupied or unconfirmed. Run mobile down for this project before selecting a different port.")
                }
            }
            if let flutterReentry {
                guard flutterPort == flutterReentry.hostPort,
                      try androidFlutterReentry(anchor: anchor) == flutterReentry else {
                    throw selectionFailure("The recorded Flutter run changed while acquiring its resources. Preserve it and run mobile down --platform android.")
                }
            }
            if let device {
                let environment = AndroidEnvironment(values: input.project.environment)
                try await leases.check(device: device, project: owner.project) { [wiring] claim in
                    switch claim.platform {
                    case .ios:
                        try await simulatorAppObservation(udid: claim.handle, bundleID: claim.appID, runner: runner, locator: wiring.locator)
                    case .android:
                        try await androidAppObservation(serial: claim.handle, applicationId: claim.appID, expectedDevice: claim.device, anchor: anchor,
                            config: config, runner: runner, environment: environment)
                    }
                }
            }
            var reservation: InstallationReservation?
            if kind == .up, let device { reservation = try leases.reserveForInstallation(device: device, owner: owner) }

            let started: @Sendable (String) -> Void = { events.send("stage", stage: $0, state: "running") }
            let finished: @Sendable (StageResult) -> Void = { events.send("stage", stage: $0.id, state: $0.status.rawValue, detail: $0.detail) }
            let note: @Sendable (String) -> Void = { events.send("detail", state: "running", detail: $0) }
            switch (kind, platform) {
            case (.down, .ios):
                started("down")
                down = await iOSTeardown(anchor: anchor, runner: runner, locator: wiring.locator,
                    leases: leases, ownerProject: owner.project).run()
                if let report = down, !unfinished.isEmpty || unlisted != nil {
                    var items = report.items
                    var toolFailures = report.toolFailures
                    var cancelled = report.cancelled
                    if let unlisted {
                        items.append(.unknown(simulatorReservationID, "the Simulators that an unfinished run reserved could not be listed"))
                        toolFailures.append("\(simulatorReservationID): \(unlisted)")
                    }
                    for udid in unfinished {
                        do {
                            try Task.checkCancellation()
                            items.append(try await simulatorReservationCleanup(udid: udid, leases: leases, project: owner.project,
                                runner: runner, locator: wiring.locator))
                        } catch is CancellationError {
                            cancelled = true
                            items.append(.unknown(simulatorReservationID, "the unfinished reservation on Simulator \(udid) was preserved: cancelled before cleanup"))
                        } catch {
                            items.append(.unknown(simulatorReservationID, "the unfinished reservation on Simulator \(udid) was preserved"))
                            toolFailures.append("\(simulatorReservationID): \(error)")
                        }
                    }
                    down = TeardownReport(items: items, toolFailures: toolFailures, failure: report.failure,
                        blockedIsFailure: report.blockedIsFailure, cancelled: cancelled)
                }
            case (.down, .android):
                started("down")
                down = await androidTeardown(anchor: anchor, config: config, runner: runner, projectRunner: runner,
                                             environment: AndroidEnvironment(values: input.project.environment))
                if let report = down {
                    var items = report.items
                    var toolFailures = report.toolFailures
                    let unconfirmed: (Error) -> Void = { error in
                        let detail = "The device claim cleanup could not be confirmed: \(error)"
                        operation.remaining.append(detail)
                        toolFailures.append(detail)
                    }
                    if let device {
                        let runtimeStopped = report.items.contains { $0.id == "android.emulator"
                            && ($0.status == .stopped || $0.ownedRuntimeStopped == true) }
                        do {
                            let claim = try leases.claim(device: device, project: owner.project)
                            let claimed = claim != nil
                            // An observed force-stop ends the run's claim even on a preserved Emulator,
                            // but only when the stopped app is the one the claim names.
                            let stoppedApp = report.items.first { $0.id == "android.app" && $0.status == .stopped }?.detail
                            let appStopped = stoppedApp != nil && stoppedApp == claim?.appID
                            if report.status == .pass && runtimeStopped || claimed && appStopped {
                                try leases.releaseAfterTeardown(device: device, project: owner.project)
                                if claimed { items.append(.stopped("android.claim", "released the app claim on \(device)")) }
                            } else if let claim {
                                // Only a down without a recorded device settles this claim as a leftover one (#361).
                                let settle = try androidTeardownDeviceKey(anchor: anchor) == nil
                                    ? "This down left no recorded device, so running mobile down --platform android again observes \(claim.appID) and settles the claim; start the AVD first if it is off."
                                    : "This down kept this run's recorded Emulator, so settle the android.emulator item and run mobile down --platform android again."
                                let why = stoppedApp.map { "it names \(claim.appID), not \($0) that this down stopped" }
                                    ?? "this down did not force-stop the owned app and observe it stopped"
                                items.append(.unknown("android.claim", "the app claim on \(device) was preserved because \(why). \(settle)"))
                            }
                        } catch {
                            items.append(.unknown("android.claim", "the app claim on \(device) was preserved"))
                            unconfirmed(error)
                        }
                    }
                    var cancelled = report.cancelled
                    for claim in leftoverClaims {
                        let subject = "the \(claim.appID) claim on \(claim.device)"
                        guard !cancelled else {
                            items.append(.unknown("android.claim", "\(subject) was preserved: cancelled before cleanup"))
                            continue
                        }
                        do {
                            items.append(try await androidLeftoverClaimCleanup(claim, leases: leases, project: owner.project,
                                anchor: anchor, config: config, runner: runner, environment: AndroidEnvironment(values: input.project.environment)))
                        } catch is CancellationError {
                            // Keep what this down already settled in its report.
                            cancelled = true
                            items.append(.unknown("android.claim", "\(subject) was preserved: cancelled before cleanup completed"))
                        } catch {
                            items.append(.unknown("android.claim", "\(subject) was preserved"))
                            unconfirmed(error)
                        }
                    }
                    down = TeardownReport(items: items, toolFailures: toolFailures, failure: report.failure,
                        blockedIsFailure: report.blockedIsFailure, cancelled: cancelled)
                }
            case (.up, .android):
                up = await runAndroidUp(anchor: anchor, doctor: wiring.engine, config: config,
                    hostRunner: runner, projectRunner: wiring.projectRunner,
                    environment: AndroidEnvironment(values: input.project.environment),
                    preparedDependencies: input.preparedDependencies,
                    metroPort: anchor.framework == .reactNative ? input.port : nil,
                    port: flutterPort, flutterEntrypoint: androidFlutter?.entrypoint,
                    reentry: flutterReentry, note: note,
                    onStageFinished: finished, onStageStarted: started)
            case (.build, .android):
                up = await UpPipeline(stages: androidBuildStages(anchor: anchor, doctor: wiring.engine, config: config,
                    hostRunner: runner, projectRunner: wiring.projectRunner,
                    environment: AndroidEnvironment(values: input.project.environment),
                    preparedDependencies: input.preparedDependencies, metroPort: input.port, note: note))
                    .run(onStageFinished: finished, onStageStarted: started)
            case (.build, .ios), (.up, .ios):
                let flutter: FlutterIOSWorkflow?
                if anchor.framework == .flutter {
                    do {
                        flutter = try await FlutterIOSWorkflow(anchor: anchor, input: input.project, preparation: wiring.flutter,
                            runner: wiring.projectRunner, trackingRunner: runner)
                    } catch {
                        // No stage ran, so the device is as this up found it.
                        if let reservation {
                            do { try leases.restoreAfterRejectedInstallation(reservation) }
                            catch { operation.remaining.append("The device reservation was preserved: \(error)") }
                        }
                        throw error
                    }
                } else { flutter = nil }
                let stages = iOSStages(workflow: kind == .build ? .build : .up,
                    anchor: anchor, doctor: wiring.engine, config: config, lookup: wiring.lookup,
                    hostRunner: runner, projectRunner: flutter?.buildRunner ?? wiring.projectRunner, locator: wiring.locator,
                    deviceID: operation.device, configuration: operation.configuration ?? "Debug",
                    buildWithoutDevice: kind == .build && operation.device == nil,
                    preparedDependencies: input.preparedDependencies,
                    metroPort: input.port, flutterPort: flutterPort, note: note)
                up = await UpPipeline(stages: flutter?.guarding(stages) ?? stages)
                    .run(onStageFinished: finished, onStageStarted: started)
                if let flutter, !flutter.changedFiles.isEmpty {
                    operation.remaining += flutter.changedFiles.map { "Unexpected changed source: \($0). No file was restored." }
                }
            }
            if let report = up, anchor.framework == .flutter, platform == .android {
                operation.developmentServiceURI = report.context.developmentServiceURI
            }
            if let report = up, anchor.framework == .flutter, platform == .ios {
                operation.entrypoint = wiring.flutter?.entrypoint?.path
                operation.developmentServiceURI = report.context.developmentServiceURI
                if report.failure != nil && report.context.product != nil && kind == .up {
                    operation.remaining.append("The recorded Flutter app may remain installed or running. Run mobile down --platform ios for this project.")
                }
            }
            if let reservation, let report = up {
                let restore = reservationRestore(report.context, platform: platform)
                if restore != .keep {
                    do {
                        try leases.restoreAfterRejectedInstallation(reservation,
                            settlingEarlierUnconfirmed: restore == .settleEarlierUnconfirmed)
                    } catch {
                        operation.remaining.append("The device reservation was preserved: \(error)")
                    }
                }
            }
            // The app outlives this lease, even after a later stage failed. The next run observes it again.
            if let device, let report = up, let claim = claim(report.context, device: device, platform: platform, owner: owner) {
                do {
                    try leases.record(claim)
                } catch {
                    let detail = "Could not record the app claim: \(error). The device reservation remains unconfirmed."
                    operation.remaining.append(detail)
                    operation.nextAction = "Inspect the recorded device and retry this project. Other projects remain blocked until its ownership is confirmed."
                    let failure: UpFailure
                    if case .cancelled? = report.failure { failure = .cancelled }
                    else { failure = .tool([report.failure?.message, detail].compactMap { $0 }.joined(separator: "\n")) }
                    up = UpReport(stages: report.stages, context: report.context, failure: failure)
                }
            }
        } catch is WorkflowStopped {
            // The existing report carries the validation and its public failure classification.
        } catch is CancellationError {
            if kind == .down { down = TeardownReport(items: [], cancelled: true) }
            else { up = UpReport(stages: [], failure: .cancelled) }
        } catch let conflict as ResourceConflict {
            operation.conflict = conflict
            operation.nextAction = conflict.domainError.remediation.summary
            if kind == .down { down = TeardownReport(items: [], failure: conflict.domainError) }
            else { up = UpReport(stages: [], failure: .domain(conflict.domainError)) }
        } catch let error as DomainError {
            operation.nextAction = error.remediation.summary
            if kind == .down { down = TeardownReport(items: [], failure: error) }
            else { up = UpReport(stages: [], failure: .domain(error)) }
        } catch {
            if kind == .down { down = TeardownReport(items: [], toolFailures: [String(describing: error)]) }
            else { up = UpReport(stages: [], failure: .tool(String(describing: error))) }
        }

        let code = Task.isCancelled ? 130 : up?.exitCode ?? down?.exitCode ?? 1
        if operation.state != "needs-selection" { operation.state = code == 130 ? "cancelled" : code == 0 ? "succeeded" : "failed" }
        operation.completed = up?.stages.filter { $0.status != .failed }.map(\.id)
            ?? down?.items.filter { $0.status == .stopped }.map(\.id) ?? []
        operation.nextAction = operation.nextAction ?? up?.failure?.remediation?.summary ?? down?.failure?.remediation.summary
        if code == 130 && operation.nextAction == nil {
            operation.nextAction = "Inspect the remaining resources and retry down for this project and platform."
        }
        if code == 2 && operation.nextAction == nil {
            operation.nextAction = "Check the failed tool and its logs. Run mobile doctor for the selected project and platform."
        }
        if let hint = up?.teardownHint { operation.remaining.append(hint) }
        if code == 130 && operation.remaining.isEmpty && !operation.completed.isEmpty {
            operation.remaining = ["Completed changes remain. Inspect this project's resources before retrying or running down."]
        }
        // After the completed-changes note, whose condition is an otherwise empty `remaining`.
        operation.remaining += outlived.entries.map(\.summary)
        if let down {
            operation.remaining += down.items.filter { $0.status == .failed || $0.status == .blocked || $0.status == .unknown }
                .map { "\($0.id): \($0.detail ?? $0.status.rawValue)" }
        }
        events.send(code == 130 ? "cancelled" : "finished", state: operation.state, detail: operation.nextAction)
        return WorkflowResult(operation: operation, up: up, down: down, devicesLoaded: devicesLoaded)
    }

    /// Read-only candidates are shared by inspection and execution; execution validates them again.
    static func selectTargets(input: WorkflowInput, kind: WorkflowKind, anchor: ProjectAnchor,
                              platform: ProjectPlatform, config original: ConfigContext, wiring: WorkflowContext,
                              runner: any ProcessRunner, operation: inout WorkflowOperation,
                              devicesLoaded: inout Bool) async throws -> ConfigContext {
        var config = original
        if platform == .ios {
            let needsDevice = kind == .up || anchor.framework == .flutter || input.device != nil
            let choices = try await IOSWorkflowCandidates.load(anchor: anchor, config: config, lookup: wiring.lookup,
                runner: wiring.projectRunner, locator: wiring.locator, includeDevices: needsDevice,
                configuration: input.configuration, entrypoint: input.project.entrypoint,
                flutterSDKRoot: wiring.flutter?.sdk?.root)
            operation.schemes = choices.schemes
            operation.configurations = choices.configurations
            operation.devices = choices.devices
            devicesLoaded = needsDevice
            operation.scheme = config.configuration?.scheme ?? (choices.schemes.count == 1 ? choices.schemes.first : nil)
            if let scheme = operation.scheme, !choices.schemes.contains(scheme) {
                throw selectionFailure("Unknown scheme: \(scheme). Select a listed scheme.")
            }
            if operation.scheme == nil { operation.requiredInput.append("--scheme") }
            operation.configuration = input.configuration ?? (choices.configurations.contains("Debug") ? "Debug" : nil)
            if let configuration = input.configuration, !choices.configurations.contains(configuration) {
                throw selectionFailure("Unknown configuration: \(configuration). Select a listed configuration.")
            }
            if let selected = operation.configuration, let effective = choices.effectiveConfiguration, selected != effective {
                if input.configuration != nil {
                    throw selectionFailure("Xcode resolved configuration \(effective) instead of \(selected). Select a confirmed configuration.")
                }
                operation.configuration = nil
            }
            if operation.configuration == nil { operation.requiredInput.append("--configuration") }
            operation.device = input.device ?? choices.declaredDeviceID
            if needsDevice && operation.device == nil && config.configuration?.device == nil && choices.devices.count == 1 {
                operation.device = choices.devices.first?.id
            }
            if needsDevice {
                if config.configuration?.device != nil && operation.device == nil && input.device == nil {
                    throw selectionFailure("ios.device does not resolve to a compatible Simulator. Refresh and select a device identity.")
                }
                try selectDevice(&operation)
            }
            config = config.selecting(scheme: operation.scheme)
        } else {
            let target = try await AndroidWorkflowTarget.candidates(anchor: anchor, config: config, hostRunner: runner,
                projectRunner: wiring.projectRunner, environment: AndroidEnvironment(values: input.project.environment))
            operation.modules = target.modules
            operation.variants = target.variants
            operation.module = target.module
            operation.variant = target.variant
            operation.requiredInput += target.requiredInput
            if let error = target.selectionError { throw error }
            config = config.selecting(module: target.module, variant: target.variant, explicit: false)
            if kind == .up {
                operation.devices = try await androidWorkflowDevices(anchor: anchor, config: config, runner: runner,
                    environment: AndroidEnvironment(values: input.project.environment))
                devicesLoaded = true
                operation.device = input.device ?? config.configuration?.androidAVD.map { "avd:\($0)" }
                if operation.device == nil && operation.devices.count == 1 { operation.device = operation.devices.first?.id }
                try selectDevice(&operation)
                let avd = operation.devices.first { $0.id == operation.device }?.name
                config = config.selecting(avd: avd)
            } else if input.device != nil {
                throw selectionFailure("Android build does not use an execution device. Omit --device.")
            }
        }
        operation.module = config.configuration?.androidModule
        operation.variant = config.configuration?.androidVariant
        return config
    }

    /// What a failed up does with the reservation it replaced.
    private enum ReservationRestore {
        /// The device may have changed, so the reservation stays unconfirmed.
        case keep
        /// The device is as this up found it: put the earlier reservation back.
        case restore
        /// As `restore`, but an earlier reservation without a claim is dropped (#421).
        case settleEarlierUnconfirmed
    }

    private static func reservationRestore(_ context: UpContext, platform: ProjectPlatform) -> ReservationRestore {
        // On iOS only install and launch, which follow the build, change what runs on the device. After a build the app claim
        // is recorded instead.
        if platform == .ios { return context.product == nil ? .restore : .keep }
        // Without a built product no runtime stage ran, so the device is as this up found it (#373).
        guard let product = context.androidProduct else { return .restore }
        // A device stage that never handed over a device, whose owned Emulator the rollback confirmed
        // absent (e.g. a launcher that ended before any serial was recorded), changed nothing (#417).
        let rollback = product.rollback ?? []
        guard product.device == nil,
              rollback.contains(where: { $0.id == "android.emulator" && $0.ownedRuntimeStopped == true })
        else { return .keep }
        // If the rollback also settled the whole record, a later down has no recorded device to find an
        // earlier unconfirmed reservation of this project by, so it is settled here too. That takes every
        // rollback item stopped or skipped, as a passing down does (#421).
        let settled = !context.androidRequiresTeardown
            && rollback.allSatisfy { $0.status == .stopped || $0.status == .skipped }
        return settled ? .settleEarlierUnconfirmed : .restore
    }

    static func deviceApp(_ context: UpContext) -> String? {
        if context.device?.udid != nil, let app = context.product?.bundleIdentifier { return app }
        return context.androidProduct.flatMap { $0.device?.serial == nil ? nil : $0.applicationId }
    }

    private static func claim(_ context: UpContext, device: ResourceKey, platform: ProjectPlatform, owner: LeaseOwner) -> ResourceClaim? {
        switch platform {
        case .ios:
            guard let udid = context.device?.udid, let app = context.product?.bundleIdentifier else { return nil }
            return ResourceClaim(device: device, platform: .ios, handle: udid, appID: app, owner: owner)
        case .android:
            guard let product = context.androidProduct, let serial = product.device?.serial else { return nil }
            return ResourceClaim(device: device, platform: .android, handle: serial, appID: product.applicationId, owner: owner)
        }
    }

    private static func selectDevice(_ operation: inout WorkflowOperation) throws {
        guard let id = operation.device else { operation.requiredInput.append("--device"); return }
        guard operation.devices.contains(where: { $0.id == id }) else {
            throw selectionFailure("Unknown or unavailable device identity: \(id). Refresh the candidates.")
        }
    }

    private static func selectionFailure(_ summary: String) -> DomainError {
        DomainError(summary: summary, remediation: Remediation(summary: summary))
    }

    private static func validatePortForwarding(anchor: ProjectAnchor, platform: ProjectPlatform) throws {
        let root = anchor.directory
        let manifest = try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("package.json"))) as? [String: Any]
        // Expo's own CLI takes the same `--port` (#547). An app with Expo modules may still start with React Native's, and either
        // way it builds with the React Native inputs that are checked below.
        let start = (manifest?["scripts"] as? [String: String])?["start"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard start == "react-native start" || (anchor.isExpo && start == "expo start") else {
            throw selectionFailure(anchor.isExpo
                ? "This start script has no confirmed --port forwarding path. Use the standard expo start or react-native start script, or the default port; no project file was changed."
                : "This start script has no confirmed --port forwarding path. Use the standard react-native start script or the default port; no project file was changed.")
        }
        let dependency = (anchor.workspaceRoot?.directory ?? root).appendingPathComponent("node_modules")
        let relative = platform == .ios ? "react-native/React-Core.podspec"
            : "@react-native/gradle-plugin/react-native-gradle-plugin/src/main/kotlin/com/facebook/react/utils/AgpConfiguratorUtils.kt"
        let required = platform == .ios ? "RCT_METRO_PORT=${RCT_METRO_PORT}" : "reactNativeDevServerPort"
        guard let text = try? String(contentsOf: dependency.appendingPathComponent(relative), encoding: .utf8), text.contains(required) else {
            throw selectionFailure("The installed React Native native build has no confirmed selected-port input. Prepare a supported local dependency tree; no tool was installed and no source was changed.")
        }
        if platform == .ios {
            let provider = dependency.appendingPathComponent("react-native/React/Base/RCTBundleURLProvider.mm")
            guard let text = try? String(contentsOf: provider, encoding: .utf8),
                text.contains("RCT_jsLocation"), text.contains("stringForKey:kRCTJsLocationKey") else {
                throw selectionFailure("The installed iOS React Native bundle provider has no confirmed launch port argument. Existing source and app preferences were preserved.")
            }
        }
    }
}

private struct WorkflowStopped: Error {}

final class WorkflowEvents: @unchecked Sendable {
    private let lock = NSLock()
    private let id: String
    private let callback: @Sendable (WorkflowEvent) -> Void
    private var sequence = 0

    init(id: String, callback: @escaping @Sendable (WorkflowEvent) -> Void) {
        self.id = id
        self.callback = callback
    }

    func send(_ kind: String, stage: String? = nil, state: String, detail: String? = nil) {
        lock.withLock {
            sequence += 1
            callback(WorkflowEvent(operationId: id, sequence: sequence, kind: kind, stageId: stage, state: state, detail: detail))
        }
    }
}
