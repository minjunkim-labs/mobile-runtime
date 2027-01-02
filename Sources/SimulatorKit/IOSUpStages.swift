import Core

public enum IOSWorkflow: Sendable {
    case build
    case up
}

/// The Stages an iOS workflow runs, in pipeline order. Assembling both workflows
/// here keeps `build` a strict subset of `up` instead of letting two CLI lists drift.
/// - Parameter note: where a Stage that is still working writes its elapsed line.
///   Only `build` takes long enough to need one.
/// - Parameter readinessWait: the upper bound for observing Metro after launch.
public func iOSStages(
    workflow: IOSWorkflow,
    anchor: ProjectAnchor,
    doctor: DoctorEngine,
    config: ConfigContext,
    lookup: MatrixLookup?,
    hostRunner: any ProcessRunner,
    projectRunner: any ProcessRunner,
    locator: XcodeLocator,
    readinessWait: Duration = LaunchStage.defaultReadinessWait,
    deviceID: String? = nil,
    configuration: String = "Debug",
    buildWithoutDevice: Bool = false,
    preparedDependencies: Bool = false,
    metroPort: Int? = nil,
    flutterPort: Int? = nil,
    note: @escaping @Sendable (String) -> Void
) -> [any Stage] {
    var stages: [any Stage] = [
        ValidateStage(
            engine: doctor,
            checkIDs: IOSWorkflowValidation.checkIDs.union(anchor.framework == .flutter ? ["flutter.declarations", "flutter.sdk", "flutter.workspace", "flutter.entrypoint", "dependencies.flutter", "ios.flutter.generated", "ios.flutter.host", "ios.flutter.project", "flutter.ios-prepared-sdk"] : []),
            promoteToError: IOSWorkflowValidation.promotesToError
        ),
    ]
    if anchor.framework == .reactNative || (anchor.framework == .flutter && preparedDependencies) {
        stages.append(DependenciesStage(anchor: anchor, runner: projectRunner, preparedDependencies: preparedDependencies,
                                        metroPort: workflow == .up ? metroPort ?? MetroVerdict.port : nil))
    }
    if !buildWithoutDevice {
        stages.append(DeviceStage(
            declared: config.configuration?.device,
            lookup: lookup,
            runner: hostRunner,
            locator: locator,
            deviceID: deviceID,
            bootIfNeeded: workflow == .up
        ))
    }
    if case .up = workflow, anchor.framework == .reactNative {
        // Before build on purpose: Metro warms up while xcodebuild spends its minutes.
        stages.append(MetroStage(anchor: anchor, runner: projectRunner, port: metroPort))
    }
    stages.append(BuildStage(config: config, runner: projectRunner, locator: locator,
                             configuration: configuration, genericDestination: buildWithoutDevice, metroPort: metroPort, note: note))
    if case .up = workflow {
        stages.append(InstallStage(
            runner: hostRunner, locator: locator, logs: RunLogs(project: anchor.directory)
        ))
        stages.append(LaunchStage(
            project: anchor.directory,
            runner: hostRunner,
            metroRunner: projectRunner,
            locator: locator,
            readinessWait: readinessWait, metroPort: metroPort, flutterPort: flutterPort
        ))
    }
    return stages
}

/// Which of doctor's Checks gate an iOS build, named one by one.
///
/// "Everything doctor registered" would have been shorter and wrong: the day a
/// host or Android Check joins doctor, it would start gating `mobile up` on a
/// simulator without anyone deciding that. A Check enters this list by being
/// written into it.
public enum IOSWorkflowValidation {
    static func promotesToError(_ result: CheckResult) -> Bool {
        ConfigValuesCheck.isUndecidedScheme(result) || ProjectDetectedCheck.isPrebuildNeeded(result)
    }

    public static let checkIDs: Set<String> = [
        // Host and matrix — can this machine build for iOS at all.
        "xcode.installed",
        "xcode.ready",
        "host.workspace-access",
        "host.storage",
        "xcode.version",
        "simulator.daemon",
        "simulator.runtime",
        // mobile.yml — the declarations device and build stages will read.
        "config.syntax",
        "config.values",
        // The project and the toolchain its own declarations pin.
        "project.detected",
        "project.execution-environment",
        "project.native-ios",
        "node.version",
        "package-manager.version",
        "cocoapods.version",
        "ruby.version",
    ]
}
