import Core
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct AndroidRuntimeStage: Stage {
    let id: String
    let operation: @Sendable (inout UpContext) async throws -> StageOutcome

    func run(_ context: inout UpContext) async throws -> StageOutcome {
        try await operation(&context)
    }
}

/// Routing evidence only. The runtime revalidates the complete record and live
/// identity after its caller acquires these existing shared resource keys.
public struct AndroidFlutterReentry: Sendable, Equatable {
    let active: AndroidActiveRun
    public let hostPort: Int
    public let resourceKeys: [ResourceKey]
}

public func androidFlutterReentry(anchor: ProjectAnchor, logs: RunLogs? = nil) throws -> AndroidFlutterReentry? {
    guard anchor.framework == .flutter,
          let active = try AndroidActiveRunStore(project: anchor.directory, logs: logs).read(),
          let forward = active.forward else { return nil }
    guard active.schemaVersion == 2, forward.state == .created else {
        throw DomainError(summary: "the previous Flutter forward ownership is incomplete",
            remediation: Remediation(summary: "Preserve the active run and run mobile down --platform android."))
    }
    return AndroidFlutterReentry(active: active, hostPort: forward.hostPort,
        resourceKeys: [.device(.android, "avd:\(forward.avd)"), .port(forward.hostPort)])
}

actor AndroidRuntime {
    private struct RunningEmulator: Sendable, Equatable {
        let serial: String
        /// nil when the console does not answer, e.g. an Emulator launched with another HOME's auth token.
        let avd: String?
        let adbState: String
    }

    private let anchor: ProjectAnchor
    private let config: ConfigContext
    private let hostRunner: any ProcessRunner
    private let projectRunner: any ProcessRunner
    private let logs: RunLogs
    private let store: AndroidActiveRunStore
    private let timeouts: AndroidRuntimeTimeouts
    private let metroPort: Int?
    private let doctorContext: AndroidDoctorContext
    private let environment: AndroidEnvironment
    private let port: Int?
    private let flutterEntrypoint: URL?
    private let reentry: AndroidFlutterReentry?
    private var retiredForward = false
    private var launchedThisAttempt = false
    private var flutterLaunchMarker: String?
    private var activeRun: AndroidActiveRun?

    init(
        anchor: ProjectAnchor,
        config: ConfigContext,
        hostRunner: any ProcessRunner,
        projectRunner: any ProcessRunner,
        environment: AndroidEnvironment,
        logs: RunLogs,
        timeouts: AndroidRuntimeTimeouts,
        metroPort: Int? = nil,
        port: Int? = nil,
        flutterEntrypoint: URL? = nil,
        reentry: AndroidFlutterReentry? = nil
    ) {
        self.anchor = anchor
        self.config = config
        self.hostRunner = hostRunner
        self.projectRunner = projectRunner
        self.logs = logs
        self.store = AndroidActiveRunStore(project: anchor.directory, logs: logs)
        self.timeouts = timeouts
        self.metroPort = metroPort
        self.environment = environment
        self.port = port
        self.flutterEntrypoint = flutterEntrypoint
        self.reentry = reentry
        self.doctorContext = AndroidDoctorContext(
            anchor: anchor,
            config: config,
            hostRunner: hostRunner,
            projectRunner: projectRunner,
            environment: environment
        )
    }

    func device(for product: AndroidBuiltProduct) async throws -> AndroidDevice {
        try prepare(product)
        if let existing = try run().device {
            if let requested = config.configuration?.androidAVD, requested != existing.avd {
                throw DomainError(summary: "selected AVD differs from the Android active run",
                                  remediation: retryDown)
            }
            guard let serial = existing.serial, let api = existing.api, let abi = existing.abi else {
                throw DomainError(
                    summary: "the Android active run has an incomplete Emulator identity",
                    remediation: retryDown
                )
            }
            let ready = try await awaitReady(
                avd: existing.avd,
                expectedSerial: serial,
                product: product,
                deadline: ContinuousClock.now + timeouts.boot
            )
            guard ready.api == api, ready.abi == abi else {
                throw DomainError(
                    summary: "the active-run Emulator identity changed",
                    observed: "recorded API \(api) ABI \(abi), now API \(ready.api) ABI \(ready.abi)",
                    remediation: retryDown
                )
            }
            return AndroidDevice(
                avd: existing.avd,
                serial: serial,
                api: api,
                abi: abi,
                state: existing.state
            )
        }

        let sdk = try doctorContext.requiredSDKRoot()
        let installed = try await installedAVDs(sdk: sdk, product: product)
        let running = try await runningEmulators(sdk: sdk)
        let selected = try selectAVD(installed: installed, running: running)

        if let emulator = selected.running {
            var value = try run()
            value.device = AndroidActiveRun.Device(
                avd: selected.avd.name,
                launcherPID: nil,
                serial: emulator.serial,
                api: nil,
                abi: nil,
                state: .reused
            )
            try save(value)
        } else {
            let command = doctorContext.toolCommand(
                "emulator", ["-avd", selected.avd.name], sdk: sdk
            )
            let log = try logs.url("android-emulator.log")
            let pid = try await hostRunner.spawnDetached(command, logFile: log)
            var value = try run()
            value.device = AndroidActiveRun.Device(
                avd: selected.avd.name,
                launcherPID: pid,
                serial: nil,
                api: nil,
                abi: nil,
                state: .started
            )
            do {
                try save(value)
            } catch {
                _ = try? await hostRunner.run(
                    ProcessCommand("kill", ["-TERM", "\(pid)"], timeout: .seconds(10))
                )
                throw error
            }
        }

        let current = try requireDevice(run().device)
        let ready = try await awaitReady(
            avd: current.avd,
            expectedSerial: current.serial,
            launcherPID: current.launcherPID,
            preexisting: current.launcherPID == nil ? [] : Set(running.map(\.serial)),
            product: product,
            deadline: ContinuousClock.now + timeouts.boot
        )
        var value = try run()
        value.device?.serial = ready.serial
        value.device?.api = ready.api
        value.device?.abi = ready.abi
        try save(value)
        let state = try requireDevice(value.device).state
        return AndroidDevice(
            avd: current.avd,
            serial: ready.serial,
            api: ready.api,
            abi: ready.abi,
            state: state
        )
    }

    func install(_ product: AndroidBuiltProduct, on device: AndroidDevice) async throws {
        var value = try run()
        if let existing = value.app,
            existing.serial != device.serial || existing.applicationId != product.applicationId
        {
            throw DomainError(
                summary: "the Android active run belongs to another installed app target",
                remediation: retryDown
            )
        }

        if value.forward != nil {
            try await retireForward(product, on: device)
            value = try run()
        }
        try Task.checkCancellation()
        let sdk = try doctorContext.requiredSDKRoot()
        let command = try adb(
            ["-s", device.serial, "install", "-r", product.apkPath],
            sdk: sdk,
            timeout: timeouts.install
        )
        let result = try await hostRunner.run(command)
        guard result.terminationStatus.isSuccess else {
            throw DomainError(
                summary: "installing the Android APK failed",
                observed: result.combinedOutput.lastLines(10),
                remediation: Remediation(
                    summary: "Fix the reported adb install error and retry; mobile does not uninstall or clear app data.",
                    command: command.description
                )
            )
        }

        value = try run()
        value.app = AndroidActiveRun.App(
            serial: device.serial,
            applicationId: product.applicationId,
            launched: value.app?.launched ?? false,
            pid: value.app?.pid
        )
        try save(value)

        let path = try await hostRunner.run(adb(
            ["-s", device.serial, "shell", "pm", "path", product.applicationId], sdk: sdk
        ))
        guard path.terminationStatus.isSuccess,
            path.standardOutput.split(separator: "\n").contains(where: { $0.hasPrefix("package:") })
        else {
            throw DomainError(
                summary: "adb could not verify the installed Android package",
                observed: path.combinedOutput.lastLines(8),
                remediation: retryDown
            )
        }
        try await requireResolvedLauncher(product, serial: device.serial, sdk: sdk)
    }

    private func retireForward(_ product: AndroidBuiltProduct, on device: AndroidDevice) async throws {
        let value = try run()
        guard let reentry, value == reentry.active, try store.read() == value,
              let forward = value.forward, forward.state == .created,
              port == forward.hostPort, forward.serial == device.serial,
              forward.avd == device.avd,
              try AndroidADBEndpoint(environment: environment).socket == forward.serverSocket else {
            throw AndroidStateError("the recorded Flutter forward changed before re-entry")
        }
        let service = try flutterService()
        let deadline = ContinuousClock.now + timeouts.launch
        let expected = AndroidFlutterService.Mapping(serial: forward.serial, remote: "tcp:\(forward.devicePort)")
        try await service.verify(value, pid: forward.appPID, deadline: deadline)
        try await requireResolvedLauncher(product, serial: device.serial, sdk: doctorContext.requiredSDKRoot())
        guard try await service.mappings(deadline: deadline)["tcp:\(forward.hostPort)"] == expected,
              try store.read() == value else {
            throw AndroidStateError("the recorded Flutter forward identity cannot be confirmed")
        }
        try Task.checkCancellation()
        let removed = try await service.remove(value, deadline: deadline, expectedStore: store)
        guard removed.status == .stopped else {
            throw AndroidStateError("the recorded Flutter forward was not confirmed retired")
        }
        guard try store.read() == value else {
            throw AndroidStateError("the Android active run changed after forward retirement")
        }
        var retired = value
        retired.forward = nil
        // Commit confirmed removal before cancellation or any install/launch.
        try save(retired)
        retiredForward = true
    }

    func rollbackResources() -> Set<String>? {
        guard reentry != nil else { return nil }
        guard retiredForward, launchedThisAttempt else { return [] }
        return [AndroidFlutterService.cleanupID, "android.app"]
    }

    func metro(afterReinstall: Bool = false) async throws -> MetroProcess {
        let port = metroPort ?? MetroVerdict.port
        if let previous = try logs.metroPort(platform: .android), previous != port {
            let old = try run()
            guard old.metro == nil, old.reverse == nil,
                try await MetroVerdict.ask(anchor: anchor.directory, runner: projectRunner, port: previous) == .empty else {
                throw DomainError(summary: "The previous Android development connection remains recorded or occupied.",
                    remediation: retryDown)
            }
        }
        try logs.recordMetroPort(port, platform: .android)
        var value = try run()
        if let existing = value.metro {
            switch existing.state {
            case .reused:
                let verdict = try await MetroVerdict.ask(anchor: anchor.directory, runner: projectRunner, port: port)
                if case .mine = verdict {
                    return MetroProcess(state: .reused, port: port)
                }
                if case .empty = verdict {
                    value.metro = nil
                    try save(value)
                } else if let blocker = verdict.blocker(port: port) {
                    throw blocker
                }
            case .spawned:
                let verdict = try await MetroVerdict.ask(anchor: anchor.directory, runner: projectRunner, port: port)
                // It ended, or `dependencies` stopped it before it replaced `node_modules`.
                if verdict == .empty {
                    value.metro = nil
                    try save(value)
                    break
                }
                guard verdict == .mine, let listener = existing.listenerPID,
                    try await MetroLaunch.listeners(runner: projectRunner, port: port).first == listener
                else {
                    throw DomainError(
                        summary: "the active-run Metro identity can no longer be confirmed",
                        remediation: retryDown
                    )
                }
                return MetroProcess(
                    state: .spawned,
                    pid: existing.startPID,
                    listenerPid: listener,
                    logPath: existing.logPath,
                    port: port
                )
            }
        }

        let verdict = try await MetroVerdict.ask(anchor: anchor.directory, runner: projectRunner, port: port)
        if let blocker = verdict.blocker(port: port) { throw blocker }
        if case .mine = verdict {
            value = try run()
            value.metro = AndroidActiveRun.Metro(
                state: .reused, startPID: nil, listenerPID: nil, logPath: nil
            )
            try save(value)
            return MetroProcess(state: .reused, port: port)
        }

        let log = try logs.url("metro.log")
        let (command, startPID) = try await MetroLaunch.start(
            anchor: anchor, runner: projectRunner, logFile: log, afterReinstall: afterReinstall, port: self.metroPort
        )
        value = try run()
        value.metro = AndroidActiveRun.Metro(
            state: .spawned,
            startPID: startPID,
            listenerPID: nil,
            logPath: log.path
        )
        do {
            try save(value)
        } catch {
            _ = try? await projectRunner.run(
                ProcessCommand("kill", ["-TERM", "\(startPID)"], timeout: .seconds(10))
            )
            throw error
        }

        let anchorDirectory = anchor.directory
        let projectRunner = projectRunner
        let readiness = try await MetroLaunch.readiness(
            startPID: startPID, anchor: anchorDirectory, runner: projectRunner,
            bindWait: timeouts.metroBind, poll: timeouts.poll, port: port
        ) { _ in
            try await MetroVerdict.startupReady(anchor: anchorDirectory, runner: projectRunner, port: port)
        }
        switch readiness {
        case .listening(let listener):
            value = try run()
            value.metro?.listenerPID = listener
            try save(value)
            return MetroProcess(
                state: .spawned,
                pid: startPID,
                listenerPid: listener,
                logPath: log.path,
                port: port
            )
        case .exited:
            throw DomainError(
                summary: "Metro exited before listening on \(port)",
                remediation: Remediation(
                    summary: "Inspect the Metro log at \(log.path).",
                    command: command.description
                )
            )
        case .timedOut:
            throw DomainError(
                summary: "Metro did not listen on \(port) within \(timeouts.metroBind)",
                remediation: Remediation(
                    summary: "Inspect the Metro log at \(log.path).",
                    command: command.description
                )
            )
        }
    }

    func reverse(on device: AndroidDevice) async throws -> AndroidReverse {
        let port = metroPort ?? MetroVerdict.port
        let sdk = try doctorContext.requiredSDKRoot()
        var value = try run()
        if let existing = value.reverse, existing.serial != device.serial {
            throw DomainError(
                summary: "the Android active run has an adb reverse for another Emulator",
                remediation: retryDown
            )
        }

        let mappings = try await doctorContext.reverseMappings(serial: device.serial, sdk: sdk, runner: hostRunner)
        let source = "tcp:\(port)"
        if let target = mappings[source], target != source {
            throw DomainError(
                summary: "adb reverse \(source) already points to \(target)",
                remediation: Remediation(
                    summary: "Preserve the existing mapping and choose how it should be reconciled."
                )
            )
        }
        if mappings[source] == source {
            let state = value.reverse?.state ?? .reused
            value.reverse = AndroidActiveRun.Reverse(serial: device.serial, state: state)
            try save(value)
            return AndroidReverse(state: state)
        }

        let create = try adb(
            ["-s", device.serial, "reverse", source, source], sdk: sdk
        )
        let created = try await hostRunner.run(create)
        guard created.terminationStatus.isSuccess else {
            throw DomainError(
                summary: "creating adb reverse for Metro failed",
                observed: created.combinedOutput.lastLines(8),
                remediation: Remediation(
                    summary: "Fix the reported adb reverse error; mobile will not overwrite another mapping.",
                    command: create.description
                )
            )
        }
        value = try run()
        value.reverse = AndroidActiveRun.Reverse(serial: device.serial, state: .created)
        do {
            try save(value)
        } catch {
            if let mappings = try? await doctorContext.reverseMappings(serial: device.serial, sdk: sdk, runner: hostRunner),
                mappings[source] == source
            {
                _ = try? await hostRunner.run(adb(
                    ["-s", device.serial, "reverse", "--remove", source], sdk: sdk
                ))
            }
            throw error
        }
        guard try await doctorContext.reverseMappings(serial: device.serial, sdk: sdk, runner: hostRunner)[source] == source else {
            throw DomainError(
                summary: "adb reverse did not retain the Metro mapping",
                remediation: retryDown
            )
        }
        return AndroidReverse(state: .created)
    }

    func launch(_ product: AndroidBuiltProduct, on device: AndroidDevice) async throws -> Int32 {
        let sdk = try doctorContext.requiredSDKRoot()
        guard let app = try run().app,
            app.serial == device.serial,
            app.applicationId == product.applicationId
        else {
            throw AndroidStateError("the installed Android app record is missing")
        }
        if anchor.framework == .flutter {
            guard try run().forward == nil else {
                throw DomainError(summary: "the previous Flutter forward requires normal down before relaunch", remediation: retryDown)
            }
            flutterLaunchMarker = try await flutterService().marker(serial: device.serial)
        }
        let forceStop = try adb(
            ["-s", device.serial, "shell", "am", "force-stop", product.applicationId],
            sdk: sdk
        )
        let stopped = try await hostRunner.run(forceStop)
        guard stopped.terminationStatus.isSuccess else {
            throw DomainError(
                summary: "the existing Android app process could not be stopped before launch",
                observed: stopped.combinedOutput.lastLines(8),
                remediation: retryDown
            )
        }

        let component = "\(product.applicationId)/\(product.launcherActivity)"
        let deadline = ContinuousClock.now + timeouts.launch
        let start = try adb(
            ["-s", device.serial, "shell", "am", "start", "-W", "-n", component],
            sdk: sdk,
            timeout: timeouts.launch
        )
        let started = try await hostRunner.run(start)
        guard started.terminationStatus.isSuccess else {
            throw DomainError(
                summary: "launching the Android app failed",
                observed: started.combinedOutput.lastLines(10),
                remediation: Remediation(
                    summary: "Fix the reported Activity Manager error and retry.",
                    command: start.description
                )
            )
        }
        var value = try run()
        value.app?.launched = true
        value.app?.pid = nil
        do {
            try save(value)
        } catch {
            _ = try? await hostRunner.run(forceStop)
            throw error
        }
        try await requireResolvedLauncher(product, serial: device.serial, sdk: sdk)

        while true {
            if let pid = try await launchedPID(
                product: product, serial: device.serial, sdk: sdk
            ) {
                value = try run()
                value.app?.pid = pid
                try save(value)
                launchedThisAttempt = true
                return pid
            }
            guard ContinuousClock.now < deadline else {
                throw DomainError(
                    summary: "the Android app did not become launch-ready within \(timeouts.launch)",
                    remediation: retryDown
                )
            }
            try await pause()
        }
    }

    /// A started pid is not a loaded app (#473): the app can sit behind a system dialog
    /// or a red "Unable to load script" screen without ever asking Metro for its bundle.
    /// Returns the detail suffix; throws when no request reached Metro or the app exited.
    func bundleRequest(
        metro: MetroProcess, logStart: UInt64?, product: AndroidBuiltProduct, device: AndroidDevice, pid: Int32
    ) async throws -> String {
        // A reused Metro's output is not ours to read; say so instead of claiming a load.
        guard let path = metro.logPath, let logStart else {
            return " — bundle request not observed: no readable Metro log for port \(metro.port)"
        }
        let sdk = try doctorContext.requiredSDKRoot()
        let deadline = ContinuousClock.now + timeouts.bundle
        var requested = false
        var app = "App process pid \(pid): could not be observed."
        while true {
            guard let log = Self.metroLog(path, from: logStart) else {
                return " — bundle request not observed: the Metro log at \(path) could not be read"
            }
            switch Self.bundle(in: log) {
            case .finished: return ""
            case .failed:
                throw DomainError(
                    summary: "Metro failed to bundle \(product.applicationId) (pid \(pid)) on \(metro.port)",
                    observed: "The Metro log at \(path) shows a failed bundle after launch.",
                    remediation: Remediation(summary: "Fix the bundling error in the Metro log at \(path) and run mobile up again.")
                )
            case .requested: requested = true
            case .none: break
            }
            let answer = try await hostRunner.run(adb(["-s", device.serial, "shell", "pidof", product.applicationId], sdk: sdk))
            let pids = answer.standardOutput.split(whereSeparator: \.isWhitespace)
            let silentExit = answer.terminationStatus == .exited(1) && answer.combinedOutput.allSatisfy(\.isWhitespace)
            if pids.contains(Substring("\(pid)")) {
                app = "App process pid \(pid): still running."
            } else if silentExit || answer.terminationStatus.isSuccess && !pids.isEmpty {
                // Only pidof's silent exit 1, or another pid, shows the launched process is gone.
                throw DomainError(
                    summary: "\(product.applicationId) (pid \(pid)) exited before it loaded its bundle from Metro (port \(metro.port))",
                    observed: "pidof \(product.applicationId) on \(device.serial) no longer lists pid \(pid). "
                        + (requested ? "Metro had started a bundle for it; its log is at \(path)." : "No bundle request appeared in the Metro log at \(path)."),
                    remediation: bundleRemediation
                )
            } else {
                app = "App process pid \(pid): could not be observed (\(answer.combinedOutput.lastLines(2)))."
            }
            if requested && ContinuousClock.now >= deadline { return " — Metro still bundling; log at \(path)" }
            guard ContinuousClock.now < deadline else { break }
            try await pause()
        }
        let observed = "No bundle request appeared in the Metro log at \(path) after launch. "
            + "adb reverse tcp:\(metro.port) and the Metro identity were confirmed at launch. " + app
        let waited = timeouts.bundle.components.seconds
        if try await showsPermissionDialog(serial: device.serial, sdk: sdk) {
            throw DomainError(
                summary: "A permission dialog was open on \(device.serial), and \(product.applicationId) (pid \(pid)) sent no bundle request to Metro "
                    + "on \(metro.port) within \(waited) seconds of its launch.",
                observed: observed,
                remediation: Remediation(summary: "Run mobile up again and answer the permission dialog as soon as the device shows it.")
            )
        }
        throw DomainError(
            summary: "\(product.applicationId) (pid \(pid)) started, but no bundle request reached Metro on \(metro.port) within \(waited) seconds of its launch.",
            observed: observed,
            remediation: bundleRemediation
        )
    }

    /// The run stops the app when it fails, so what the device showed is gone by the time this is read.
    private var bundleRemediation: Remediation {
        Remediation(summary: "Run mobile up again and watch the device screen: a system dialog over the app or a red \"Unable to load script\" screen "
            + "means the app could not load its bundle. adb logcat and the Metro log have the cause.")
    }

    /// Android asks for a runtime permission in an activity of its own, which then is the resumed one (#554). What cannot be
    /// read is no dialog: the failure that asked stands either way.
    private func showsPermissionDialog(serial: String, sdk: URL) async throws -> Bool {
        do {
            let activities = try await hostRunner.run(adb(["-s", serial, "shell", "dumpsys", "activity", "activities"], sdk: sdk))
            return activities.terminationStatus.isSuccess && activities.standardOutput.split(whereSeparator: \.isNewline).contains {
                $0.contains("esumedActivity") && $0.contains("GrantPermissionsActivity")
            }
        } catch is CancellationError { throw CancellationError() } catch { return false }
    }

    enum BundleProgress { case none, requested, failed, finished }

    /// Metro's own reporter labels `BUNDLE` frames green when done and red when failed
    /// (FORCE_COLOR keeps them, as iOS reads them); `expo start` prints
    /// `Android <entry> ▓░ 36.6% (4790/7922)` while bundling, then `Android Bundled …`
    /// or `Android Bundling failed …`. A later finished bundle outranks a failed one.
    /// shortcut: a plain `BUNDLE` frame names no platform, so another platform's request
    /// in the same window counts; scope it if a shared Metro shows that in practice.
    static func bundle(in log: String) -> BundleProgress {
        var found = BundleProgress.none
        for rawLine in log.split(whereSeparator: \.isNewline) {
            let line = rawLine.replacingOccurrences(of: #"\x1B\[[0-9;]*m"#, with: "", options: .regularExpression)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let metroFrame = line.uppercased().hasPrefix("BUNDLE ")
            func label(_ color: String) -> Bool {
                rawLine.range(of: #"^\s*(?:\x1B\[(?:1|7)m)*\x1B\["# + color + #"m(?:\x1B\[(?:1|7)m)*\s*BUNDLE\b"#,
                              options: .regularExpression) != nil
            }
            let connectedApp = line.contains("Running \"") && line.contains(" with {")
            if connectedApp || line.hasPrefix("Android Bundled ")
                || metroFrame && (label("32") || line.contains("100.0%") || line.contains("100%")) { return .finished }
            if line.hasPrefix("Android Bundling failed") || metroFrame && label("31") {
                found = .failed
            } else if found == .none, metroFrame
                || line.range(of: #"^Android \S+ .*\d% \(\s*\d+/\d+\)$"#, options: .regularExpression) != nil {
                found = .requested
            }
        }
        return found
    }

    static func metroLogSize(_ path: String) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value
    }

    private static func metroLog(_ path: String, from offset: UInt64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            return String(decoding: try handle.readToEnd() ?? Data(), as: UTF8.self)
        } catch { return nil }
    }

    func flutterConnection() async throws -> AndroidFlutterConnection {
        guard let port, let flutterLaunchMarker else {
            throw AndroidStateError("Flutter service setup requires a selected host port and pre-launch marker")
        }
        let (value, connection) = try await flutterService().connect(
            run(), marker: flutterLaunchMarker, hostPort: port, store: store)
        activeRun = value
        return connection
    }

    private func flutterService() throws -> AndroidFlutterService {
        AndroidFlutterService(context: doctorContext, runner: hostRunner,
            sdk: try doctorContext.requiredSDKRoot(), endpoint: try AndroidADBEndpoint(environment: environment),
            timeouts: timeouts)
    }

    private func launchedPID(
        product: AndroidBuiltProduct, serial: String, sdk: URL
    ) async throws -> Int32? {
        let pidResult = try await hostRunner.run(adb(
            ["-s", serial, "shell", "pidof", product.applicationId], sdk: sdk
        ))
        let pidFields = pidResult.standardOutput.split(whereSeparator: \.isWhitespace)
        guard pidResult.terminationStatus.isSuccess,
            anchor.framework != .flutter || (pidFields.count == 1 && pidResult.standardError.isEmpty),
            let pid = pidFields
                .compactMap({ Int32($0) }).first
        else { return nil }
        let activities = try await hostRunner.run(adb(
            ["-s", serial, "shell", "dumpsys", "activity", "activities"], sdk: sdk
        ))
        guard activities.terminationStatus.isSuccess,
            activities.standardOutput.contains(product.applicationId),
            activities.standardOutput.contains(product.launcherActivity)
        else { return nil }
        if anchor.framework == .reactNative {
            let port = metroPort ?? MetroVerdict.port
            let source = "tcp:\(port)"
            guard try await doctorContext.reverseMappings(serial: serial, sdk: sdk, runner: hostRunner)[source] == source,
                try await MetroVerdict.ask(anchor: anchor.directory, runner: projectRunner, port: port) == .mine
            else { return nil }
        }
        return pid
    }

    private func prepare(_ product: AndroidBuiltProduct) throws {
        if activeRun != nil { return }
        guard anchor.framework == .flutter || flutterEntrypoint == nil else {
            throw AndroidStateError("a Flutter entrypoint cannot be attached to another Android framework")
        }
        let socket: String?
        if anchor.framework == .flutter {
            let invalid = AndroidStateError("Flutter Android requires a prepared entrypoint and a leased host TCP port")
            guard let port, (1...65535).contains(port), let flutterEntrypoint,
                  flutterEntrypoint.isFileURL, flutterEntrypoint.query == nil, flutterEntrypoint.fragment == nil,
                  flutterEntrypoint.pathExtension == "dart",
                  (try? flutterEntrypoint.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let file = realpath(flutterEntrypoint.path, nil) else { throw invalid }
            defer { free(file) }
            guard let app = realpath(anchor.directory.path, nil) else { throw invalid }
            defer { free(app) }
            var expected = flutterEntrypoint.path
            #if canImport(Darwin)
            for alias in ["/tmp", "/var", "/etc"] where expected.hasPrefix(alias + "/") {
                expected = "/private" + expected
                break
            }
            #endif
            guard String(cString: file) == expected,
                  expected.hasPrefix(String(cString: app) + "/") else { throw invalid }
            socket = try AndroidADBEndpoint(environment: environment).socket
        } else { socket = nil }
        let existing = try store.read()
        if let reentry, existing != reentry.active {
            throw AndroidStateError("the Android active run changed after resource selection")
        }
        if let existing {
            guard existing.matches(
                project: anchor.directory,
                product: product,
                avdSelector: config.configuration?.androidAVD,
                flutterEntrypoint: flutterEntrypoint, flutterServerSocket: socket
            ) else {
                throw DomainError(
                    summary: "another Android target already has an active run for this project",
                    remediation: retryDown
                )
            }
            activeRun = existing
        } else {
            activeRun = AndroidActiveRun(
                project: anchor.directory,
                product: product,
                avdSelector: config.configuration?.androidAVD,
                flutterEntrypoint: flutterEntrypoint, flutterServerSocket: socket
            )
        }
    }

    private func run() throws -> AndroidActiveRun {
        guard let activeRun else {
            throw AndroidStateError("the Android active run has not been prepared")
        }
        return activeRun
    }

    private func save(_ run: AndroidActiveRun) throws {
        try store.write(run)
        activeRun = run
    }

    private func installedAVDs(
        sdk: URL, product: AndroidBuiltProduct
    ) async throws -> [AndroidAVD] {
        guard let minSDK = Int(product.minSdk) else {
            throw DomainError(
                summary: "the built APK has an unreadable minSdk",
                remediation: Remediation(
                    summary: "Fix the evaluated variant minSdk and rebuild the APK."
                )
            )
        }
        let listed = try await hostRunner.run(
            doctorContext.toolCommand("emulator", ["-list-avds"], sdk: sdk)
        )
        guard listed.terminationStatus.isSuccess else {
            throw AndroidStateError("emulator -list-avds could not be observed")
        }
        let names = listed.standardOutput.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        let avds = doctorContext.avds(names: names, sdk: sdk)
        let compatible = avds.filter { avd in
            guard let api = avd.apiLevel, api >= minSDK,
                let abi = avd.abi,
                avd.config != nil,
                avd.systemImagePresent
            else { return false }
            return (anchor.framework == .nativeAndroid && product.abis.isEmpty) || product.abis.contains(abi)
        }
        guard !compatible.isEmpty else {
            let observed = avds.isEmpty
                ? "no existing AVDs"
                : avds.map {
                    "\($0.name) API \($0.apiLevel.map(String.init) ?? "unknown") "
                        + "ABI \($0.abi ?? "unknown")"
                }.sorted().joined(separator: ", ")
            throw DomainError(
                summary: "no existing AVD is compatible with the built APK",
                observed: observed,
                remediation: Remediation(
                    summary: "Select an existing AVD with API >= \(minSDK)"
                        + (product.abis.isEmpty ? "" : " and ABI \(product.abis.joined(separator: ", "))")
                        + "; mobile will not provision it."
                )
            )
        }
        return compatible
    }

    private func selectAVD(
        installed: [AndroidAVD], running: [RunningEmulator]
    ) throws -> (avd: AndroidAVD, running: RunningEmulator?) {
        let declared = config.configuration?.androidAVD
        let candidates = declared.map { name in installed.filter { $0.name == name } } ?? installed
        guard !candidates.isEmpty else {
            throw DomainError(
                summary: declared.map { "android.avd names \($0), but it is not compatible" }
                    ?? "no existing AVD is compatible with the built APK",
                remediation: Remediation(
                    summary: "Select or create a compatible AVD explicitly; mobile will not provision one."
                )
            )
        }
        let runningCandidates = running.filter { emulator in
            candidates.contains { $0.name == emulator.avd }
        }
        if runningCandidates.count == 1, let emulator = runningCandidates.first,
            let avd = candidates.first(where: { $0.name == emulator.avd })
        {
            return (avd, emulator)
        }
        if runningCandidates.count > 1 {
            throw selectorError("running", runningCandidates.compactMap(\.avd))
        }
        guard candidates.count == 1, let avd = candidates.first else {
            throw selectorError("installed", candidates.map(\.name))
        }
        return (avd, nil)
    }

    private func selectorError(_ kind: String, _ names: [String]) -> DomainError {
        DomainError(
            summary: "multiple compatible \(kind) AVDs: \(names.sorted().joined(separator: ", "))",
            remediation: Remediation(summary: "Set android.avd to one compatible AVD in mobile.yml.")
        )
    }

    private func runningEmulators(sdk: URL) async throws -> [RunningEmulator] {
        let devices = try await hostRunner.run(adb(["devices"], sdk: sdk))
        guard devices.terminationStatus.isSuccess else {
            throw AndroidStateError("adb devices could not be observed")
        }
        var result: [RunningEmulator] = []
        for line in devices.standardOutput.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[0].hasPrefix("emulator-") else { continue }
            let serial = String(fields[0])
            let avd: String?
            do {
                let identity = try await hostRunner.run(adb(
                    ["-s", serial, "emu", "avd", "name"], sdk: sdk
                ))
                avd = identity.terminationStatus.isSuccess
                    ? androidAVDName(from: identity.standardOutput) : nil
            } catch ProcessError.timedOut {
                avd = nil  // a console that never answers is as unreadable as one that refuses
            }
            result.append(RunningEmulator(serial: serial, avd: avd, adbState: String(fields[1])))
        }
        return result
    }

    private func awaitReady(
        avd: String,
        expectedSerial: String?,
        launcherPID: Int32? = nil,
        preexisting: Set<String> = [],
        product: AndroidBuiltProduct,
        deadline: ContinuousClock.Instant
    ) async throws -> (serial: String, api: Int, abi: String) {
        let sdk = try doctorContext.requiredSDKRoot()
        while true {
            let all = try await runningEmulators(sdk: sdk)
            // A serial that ran before our launcher is never the Emulator it starts.
            let running = all.filter { $0.avd == avd && !preexisting.contains($0.serial) }
            var ready: (serial: String, api: Int, abi: String)?
            if running.count == 1, let emulator = running.first,
                expectedSerial == nil || expectedSerial == emulator.serial,
                emulator.adbState == "device",
                let identity = try await readyIdentity(serial: emulator.serial, sdk: sdk, product: product)
            {
                ready = (emulator.serial, identity.api, identity.abi)
            }
            // An unreadable Emulator may already hold this AVD; then our launcher exits and the
            // AVD that later appears is not ours (ADR-0043). Checked after readiness, before accepting.
            // An unconfirmed launcher is not accepted either, as in the app-file boot (ADR-0043).
            if let launcherPID, case let alive = try await androidLauncherPresence(launcherPID, runner: hostRunner),
                alive != true
            {
                let unreadable = all.filter { $0.avd == nil }.map(\.serial)
                throw DomainError(
                    summary: alive == false
                        ? "the Emulator launcher for \(avd) exited before the AVD became ready"
                        : "whether the Emulator launcher for \(avd) (pid \(launcherPID)) is alive could not be confirmed",
                    observed: unreadable.isEmpty ? nil
                        : "Emulators with an unreadable AVD name: \(unreadable.joined(separator: ", "))",
                    remediation: Remediation(
                        summary: "If another HOME, user or tool runs \(avd), stop it there or select another AVD; "
                            + "inspect the Emulator log otherwise."
                    )
                )
            }
            if let ready { return ready }
            guard ContinuousClock.now < deadline else {
                throw DomainError(
                    summary: "Android Emulator \(avd) did not become ready within \(timeouts.boot)",
                    remediation: Remediation(
                        summary: "Inspect the selected existing AVD; mobile will not replace or recreate it."
                    )
                )
            }
            try await pause()
        }
    }

    private func readyIdentity(
        serial: String, sdk: URL, product: AndroidBuiltProduct
    ) async throws -> (api: Int, abi: String)? {
        guard let ready = try await androidEmulatorReadiness(serial: serial, adb: { [hostRunner] in
                try await hostRunner.run(await self.adb($0, sdk: sdk))
            }),
            let minSDK = Int(product.minSdk), ready.api >= minSDK
        else { return nil }
        guard let abi = ready.abis.first(where: {
            (anchor.framework == .nativeAndroid && product.abis.isEmpty) || product.abis.contains($0)
        }) else { return nil }
        return (ready.api, abi)
    }

    private func requireResolvedLauncher(
        _ product: AndroidBuiltProduct, serial: String, sdk: URL
    ) async throws {
        let resolved = try await hostRunner.run(adb(
            [
                "-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief",
                "-a", "android.intent.action.MAIN",
                "-c", "android.intent.category.LAUNCHER",
                product.applicationId,
            ],
            sdk: sdk
        ))
        guard resolved.terminationStatus.isSuccess,
            normalizedActivity(resolved.standardOutput, applicationId: product.applicationId)
                == product.launcherActivity
        else {
            throw DomainError(
                summary: "the installed package launcher does not match the built APK",
                observed: resolved.combinedOutput.lastLines(8),
                remediation: retryDown
            )
        }
    }

    private func normalizedActivity(_ output: String, applicationId: String) -> String? {
        guard let component = output.split(separator: "\n").last.map(String.init),
            let slash = component.firstIndex(of: "/")
        else { return nil }
        let activity = String(component[component.index(after: slash)...])
        if activity.hasPrefix(".") { return applicationId + activity }
        return activity.contains(".") ? activity : applicationId + "." + activity
    }

    private func adb(
        _ arguments: [String], sdk: URL, timeout: Duration = .seconds(15)
    ) throws -> ProcessCommand {
        let selected = anchor.framework == .flutter
            ? try AndroidADBEndpoint(environment: environment).arguments(arguments) : arguments
        return doctorContext.toolCommand("adb", selected, sdk: sdk, timeout: timeout)
    }

    private func pause() async throws {
        if timeouts.poll > .zero { try await Task.sleep(for: timeouts.poll) }
    }

    private func requireDevice(_ value: AndroidActiveRun.Device?) throws -> AndroidActiveRun.Device {
        guard let value else { throw AndroidStateError("the Android Emulator record disappeared") }
        return value
    }

    private var retryDown: Remediation {
        Remediation(
            summary: "Preserve the recorded resources and retry ownership cleanup.",
            command: "mobile down --platform android"
        )
    }
}

public func androidUpStages(
    anchor: ProjectAnchor,
    doctor: DoctorEngine,
    config: ConfigContext,
    hostRunner: any ProcessRunner,
    projectRunner: any ProcessRunner,
    environment: AndroidEnvironment = AndroidEnvironment(),
    preparedDependencies: Bool = false,
    logs: RunLogs? = nil,
    timeouts: AndroidRuntimeTimeouts = AndroidRuntimeTimeouts(),
    metroPort: Int? = nil,
    port: Int? = nil,
    flutterEntrypoint: URL? = nil,
    note: @escaping @Sendable (String) -> Void
) -> [any Stage] {
    let logs = logs ?? RunLogs(project: anchor.directory)
    let runtime = AndroidRuntime(
        anchor: anchor,
        config: config,
        hostRunner: hostRunner,
        projectRunner: projectRunner,
        environment: environment,
        logs: logs,
        timeouts: timeouts, metroPort: metroPort, port: port, flutterEntrypoint: flutterEntrypoint
    )
    return androidBuildStages(
        anchor: anchor,
        doctor: doctor,
        config: config,
        hostRunner: hostRunner,
        projectRunner: projectRunner,
        environment: environment,
        preparedDependencies: preparedDependencies,
        validationCheckIDs: AndroidUpValidation.checkIDs,
        metroPort: metroPort,
        stopsMetro: true,
        note: note
    ) + androidRuntimeStages(anchor: anchor, runtime: runtime, metroPort: metroPort)
}

private func androidRuntimeStages(anchor: ProjectAnchor, runtime: AndroidRuntime, metroPort: Int?) -> [any Stage] {
    [
        AndroidRuntimeStage(id: "android.device") { context in
            guard var product = context.androidProduct else {
                throw AndroidStateError("android.device requires android.build output")
            }
            let device = try await runtime.device(for: product)
            product.device = device
            context.androidProduct = product
            return device.state == .started
                ? .pass("started \(device.avd) — \(device.serial)")
                : .skipped("reused \(device.avd) — \(device.serial)")
        },
        AndroidRuntimeStage(id: "android.install") { context in
            guard let product = context.androidProduct, let device = product.device else {
                throw AndroidStateError("android.install requires a selected Emulator")
            }
            try await runtime.install(product, on: device)
            return .pass(product.applicationId)
        },
    ] + (anchor.framework == .reactNative ? [
        AndroidRuntimeStage(id: "metro") { context in
            let metro = try await runtime.metro(afterReinstall: context.nodeModulesReinstalled)
            context.metro = metro
            return metro.state == .spawned
                ? .pass("started on \(metro.port) — pid \(metro.listenerPid ?? 0)")
                : .skipped("already running on \(metro.port)")
        },
        AndroidRuntimeStage(id: "android.reverse") { context in
            guard var product = context.androidProduct, let device = product.device else {
                throw AndroidStateError("android.reverse requires a selected Emulator")
            }
            let reverse = try await runtime.reverse(on: device)
            product.reverse = reverse
            context.androidProduct = product
            return reverse.state == .created
                ? .pass("tcp:\(metroPort ?? MetroVerdict.port)")
                : .skipped("tcp:\(metroPort ?? MetroVerdict.port) already mapped")
        },
    ] : []) + [
        AndroidRuntimeStage(id: "android.launch") { context in
            guard var product = context.androidProduct, let device = product.device else {
                throw AndroidStateError("android.launch requires a selected Emulator")
            }
            // Only Metro output written after this launch can be this app's bundle request.
            let logStart = context.metro?.logPath.flatMap(AndroidRuntime.metroLogSize)
            let pid = try await runtime.launch(product, on: device)
            product.appPid = pid
            context.androidProduct = product
            let detail = "\(product.applicationId) — pid \(pid)"
            guard let metro = context.metro else { return .pass(detail) }
            return .pass(detail + (try await runtime.bundleRequest(
                metro: metro, logStart: logStart, product: product, device: device, pid: pid)))
        },
    ] + (anchor.framework == .flutter ? [
        AndroidRuntimeStage(id: "android.flutter.service") { context in
            guard var product = context.androidProduct else {
                throw AndroidStateError("Flutter service setup requires the launched Android product")
            }
            let connection = try await runtime.flutterConnection()
            product.flutterConnection = connection
            context.androidProduct = product
            context.developmentServiceURI = connection.serviceURI?.absoluteString
            return .pass("host tcp:\(connection.hostPort) → device tcp:\(connection.devicePort)")
        },
    ] : [])
}

public func runAndroidUp(
    anchor: ProjectAnchor,
    doctor: DoctorEngine,
    config: ConfigContext,
    hostRunner: any ProcessRunner,
    projectRunner: any ProcessRunner,
    environment: AndroidEnvironment = AndroidEnvironment(),
    preparedDependencies: Bool = false,
    logs: RunLogs? = nil,
    timeouts: AndroidRuntimeTimeouts = AndroidRuntimeTimeouts(),
    metroPort: Int? = nil,
    port: Int? = nil,
    flutterEntrypoint: URL? = nil,
    reentry requestedReentry: AndroidFlutterReentry? = nil,
    note: @escaping @Sendable (String) -> Void,
    onStageFinished: (@Sendable (StageResult) -> Void)? = nil,
    onStageStarted: (@Sendable (String) -> Void)? = nil
) async -> UpReport {
    let logs = logs ?? RunLogs(project: anchor.directory)
    let store = AndroidActiveRunStore(project: anchor.directory, logs: logs)
    do {
        let lease = try store.acquire(operation: "up")
        defer { withExtendedLifetime(lease) {} }
        if anchor.framework == .reactNative, let previous = try logs.metroPort(platform: .android), previous != (metroPort ?? MetroVerdict.port),
            try store.read() != nil {
            throw DomainError(summary: "The selected Metro port differs from the Android active run.",
                remediation: Remediation(summary: "Run mobile down --platform android before selecting another port."))
        }
        let reentry = try requestedReentry ?? androidFlutterReentry(anchor: anchor, logs: logs)
        if let reentry, try store.read() != reentry.active || (port != nil && port != reentry.hostPort) {
            throw DomainError(summary: "the recorded Flutter run or selected port changed before re-entry",
                remediation: Remediation(summary: "Preserve the active run and run mobile down --platform android."))
        }
        if let requested = config.configuration?.androidAVD,
            let active = try store.read(), let device = active.device, device.avd != requested {
            throw DomainError(summary: "selected AVD differs from the Android active run",
                              remediation: Remediation(summary: "Run mobile down --platform android for this project before selecting another AVD."))
        }
        let runtime = AndroidRuntime(anchor: anchor, config: config, hostRunner: hostRunner,
            projectRunner: projectRunner, environment: environment, logs: logs, timeouts: timeouts, metroPort: metroPort,
            port: port ?? reentry?.hostPort, flutterEntrypoint: flutterEntrypoint, reentry: reentry)
        let stages = androidBuildStages(
            anchor: anchor,
            doctor: doctor,
            config: config,
            hostRunner: hostRunner,
            projectRunner: projectRunner,
            environment: environment,
            preparedDependencies: preparedDependencies,
            validationCheckIDs: AndroidUpValidation.checkIDs,
            metroPort: metroPort,
            stopsMetro: true,
            note: note
        ) + androidRuntimeStages(anchor: anchor, runtime: runtime, metroPort: metroPort)
        let report = await UpPipeline(stages: stages).run(
            onStageFinished: onStageFinished, onStageStarted: onStageStarted
        )
        guard report.failure != nil, report.context.androidProduct != nil else { return report }

        let eligibleResources = await runtime.rollbackResources()
        if eligibleResources?.isEmpty == true {
            var context = report.context
            context.androidRequiresTeardown = true
            return UpReport(stages: report.stages, context: context, failure: report.failure)
        }
        let cleanup = await Task.detached { await AndroidCleanup(
            anchor: anchor,
            config: config,
            runner: hostRunner,
            projectRunner: projectRunner,
            environment: environment,
            logs: logs,
            timeouts: timeouts
        ).run(eligibleResources: eligibleResources) }.value
        var context = report.context
        var product = context.androidProduct
        product?.rollback = cleanup.report.items
        context.androidProduct = product
        context.androidRollbackExitCode = cleanup.report.exitCode
        context.androidRequiresTeardown = cleanup.hasRemainingRecord
        return UpReport(stages: report.stages, context: context, failure: report.failure)
    } catch let error as DomainError {
        return UpReport(stages: [], failure: .domain(error))
    } catch {
        return UpReport(stages: [], failure: .tool("android.lifecycle: \(error)"))
    }
}
