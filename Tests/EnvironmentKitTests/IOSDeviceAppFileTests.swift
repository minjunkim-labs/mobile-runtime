import Core
import CryptoKit
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("physical iOS device conditions reuse the exact app-file approval path")
struct IOSDeviceAppFileTests {
    @Test("a satisfied Development build installs only after the exact approval and reports every condition")
    func satisfied() async throws {
        let fixture = try DeviceFixture()
        let inspected = await fixture.run(inspectOnly: true, selected: false)
        #expect(inspected.exitCode == 0)
        #expect(inspected.operation.devices.map(\.id) == [DeviceFixture.udid])
        #expect(inspected.operation.prerequisites == nil)
        // An uncontacted device's idle tunnel is not a missing preparation.
        #expect(inspected.operation.devices.first?.ready == true)
        #expect(!fixture.runner.commands.contains { $0.arguments.contains("details") })

        let proposed = await fixture.run(planOnly: true)
        let plan = try #require(proposed.operation.plan)
        let checks = try #require(proposed.operation.prerequisites)
        #expect(checks.map(\.id) == ["signature", "profile-app-id", "profile-expiration", "profile-device",
                                     "os", "architecture", "trust", "developer-mode", "connection"])
        #expect(checks.allSatisfy { $0.state == "satisfied" && $0.action == nil })
        #expect(plan.artifact.metadata.provisioning?.kind == "development")
        #expect(plan.device.architectures == ["arm64", "arm64e"])
        #expect(!fixture.runner.commands.contains(where: mutation))

        let installed = await fixture.run(approval: plan.approval)
        #expect(installed.exitCode == 0)
        #expect(installed.operation.completed == ["inspect", "install", "launch"])
        #expect(installed.operation.installed?.build == "2")
        #expect(installed.operation.running == "running: pid 4242")
        #expect(installed.operation.firstScreen == "unverified")
        let staged = try #require(fixture.runner.commands.first { $0.arguments.prefix(3) == ["devicectl", "device", "install"] })
        #expect(staged.arguments.contains { $0.contains("dev.runstir-app-file-") })
        #expect(!fixture.runner.commands.contains(where: forbidden))

        let json = try JSONSerialization.jsonObject(with: Data(installed.encoded(toolVersion: "test").utf8)) as? [String: Any]
        let operation = try #require(json?["operation"] as? [String: Any])
        #expect((operation["prerequisites"] as? [[String: Any]])?.count == 9)
        let metadata = try #require(((operation["artifact"] as? [String: Any])?["metadata"] as? [String: Any]))
        let profile = try #require(metadata["provisioning"] as? [String: Any])
        #expect(profile["provisionedDeviceCount"] as? Int == 1)
        #expect(profile["provisionedDevices"] == nil)
        let lines = AppFileHumanOutput.lines(installed).output
        #expect(lines.contains { $0.hasPrefix("condition profile-device: satisfied") })
        #expect(lines.contains { $0.hasPrefix("profile: development") })
    }

    @Test("each unmet condition stops before installation with a manual step and re-check", arguments: [
        "profile-device", "developer-mode", "trust", "connection", "signature", "certificate", "team-lines", "display-fails", "extract-fails",
        "profile-expiration", "os", "profile-app-id", "app-id-prefix", "architecture"
    ])
    func unmet(_ defect: String) async throws {
        let fixture = try DeviceFixture()
        let id: String
        switch defect {
        case "profile-device": fixture.runner.provisioned = ["00008110-000A0C123456001F"]; id = defect
        case "developer-mode": fixture.runner.developerMode = "disabled"; id = defect
        case "trust": fixture.runner.pairing = "unpaired"; id = defect
        case "connection": fixture.runner.unreachable = true; id = defect
        case "signature": fixture.runner.signatureValid = false; id = defect
        case "certificate": fixture.runner.profileCertificate = Data("another certificate".utf8); id = "signature"
        case "team-lines": fixture.runner.injectedTeamLine = true; id = "signature"
        case "display-fails": fixture.runner.displayFails = true; id = "signature"
        case "extract-fails": fixture.runner.extractFails = true; id = "signature"
        case "profile-expiration": fixture.runner.expiration = Date(timeIntervalSinceNow: -60); id = defect
        case "os": fixture.runner.deviceOS = "16.4"; id = defect
        case "profile-app-id": fixture.runner.applicationIdentifier = "TEAM123456.com.fixture.Other"; id = defect
        case "app-id-prefix": fixture.runner.applicationIdentifier = "OTHERPREFX." + DeviceRunner.appID; id = "profile-app-id"
        default: fixture.runner.cpuSubtypes = [5]; id = "architecture"
        }
        let result = await fixture.run(planOnly: true)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "failed")
        #expect(result.operation.plan == nil)
        let check = try #require(result.operation.prerequisites?.first { $0.id == id })
        #expect(check.state != "satisfied")
        #expect(check.action?.isEmpty == false)
        #expect(result.operation.error?.contains(id) == true)
        #expect(result.operation.nextAction?.contains("inspect again") == true)
        #expect(result.operation.nextAction?.contains("did not register a device, re-sign the app or collect an account") == true)
        #expect(result.operation.installation == "not-requested")
        #expect(!fixture.runner.commands.contains(where: mutation))
        #expect(!fixture.runner.commands.contains(where: forbidden))
        // An untrusted device is never contacted, so it cannot be prompted to pair.
        if defect == "trust" { #expect(!fixture.runner.commands.contains { $0.arguments.contains("details") }) }
    }

    @Test("a fixed condition is accepted on the next inspection without changing the file")
    func recheck() async throws {
        let fixture = try DeviceFixture()
        fixture.runner.developerMode = "disabled"
        let blocked = await fixture.run(planOnly: true)
        #expect(blocked.operation.plan == nil)
        fixture.runner.developerMode = "enabled"
        let ready = await fixture.run(planOnly: true)
        #expect(ready.operation.plan != nil)
        #expect(blocked.operation.artifact?.contentIdentity == ready.operation.artifact?.contentIdentity)
    }

    @Test("a legacy App ID prefix listed by the profile is accepted, and CPU order does not change the plan")
    func legacyPrefixAndCPUOrder() async throws {
        let fixture = try DeviceFixture()
        fixture.runner.legacyPrefix = "LEGACY0001"
        fixture.runner.applicationIdentifier = "LEGACY0001." + DeviceRunner.appID
        let first = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.cpuSubtypes.reverse()
        let second = try #require(await fixture.run(planOnly: true).operation.plan)
        #expect(first.id == second.id)
        #expect(second.device.architectures == ["arm64", "arm64e"])
    }

    @Test("excluded signing forms and an unreadable profile stop at inspection",
          arguments: ["enterprise", "app-store", "missing-profile", "unreadable-profile"])
    func excluded(_ form: String) async throws {
        let fixture = try DeviceFixture()
        switch form {
        case "enterprise": fixture.runner.allDevices = true
        case "app-store": fixture.runner.provisioned = []
        case "unreadable-profile": fixture.runner.profileUnreadable = true
        default: try FileManager.default.removeItem(at: fixture.file.appendingPathComponent("embedded.mobileprovision"))
        }
        let result = await fixture.run(inspectOnly: true)
        #expect(result.exitCode == 1)
        #expect(result.operation.artifact == nil)
        #expect(!fixture.runner.commands.contains { $0.arguments.first == "devicectl" })
    }

    @Test("an unreadable or ambiguous device list stops before any device is contacted", arguments: [true, false])
    func unreadableDeviceList(_ refused: Bool) async throws {
        let fixture = try DeviceFixture()
        if refused { fixture.runner.listRefused = true } else { fixture.runner.duplicateDevice = true }
        let result = await fixture.run(planOnly: true)
        #expect(result.exitCode == 1)
        #expect(result.operation.plan == nil)
        #expect(result.operation.devices.isEmpty)
        #expect(!fixture.runner.commands.contains { $0.arguments.contains("details") })
        #expect(!fixture.runner.commands.contains(where: mutation))
    }

    @Test("an unparseable process location is unknown, never a stopped claim owner")
    func unparseableProcess() async throws {
        let fixture = try DeviceFixture()
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.unparseableProcess = true
        let result = await fixture.run(approval: plan.approval)
        #expect(result.operation.installation == "installed")
        #expect(result.operation.running.hasPrefix("unknown:"))
        #expect(result.operation.state == "partially-completed")
    }

    @Test("a disconnect after approval stops before installation without switching targets")
    func disconnectBeforeInstall() async throws {
        let fixture = try DeviceFixture()
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.unreachable = true
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 1)
        #expect(result.operation.installation == "not-requested")
        #expect(result.operation.prerequisites?.first { $0.id == "connection" }?.state == "unsatisfied")
        #expect(!fixture.runner.commands.contains(where: mutation))
    }

    @Test("cancel after the installer request reobserves the device and deletes nothing")
    func cancelled() async throws {
        let fixture = try DeviceFixture()
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.cancelAfterInstall = true
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 130)
        #expect(result.operation.installation == "unconfirmed")
        #expect(result.operation.installed?.state == "installed")
        #expect(result.operation.installed?.build == "2")
        #expect(result.operation.launch == "not-requested")
        #expect(!fixture.runner.commands.contains(where: forbidden))
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await fixture.leases.check(device: .device(.ios, DeviceFixture.udid), project: "/another-path") { _ in
                Issue.record("A cancelled installation must preserve its unconfirmed reservation")
                return .stopped
            }
        }
        #expect(conflict.owner?.operationId == result.operation.id)
    }

    @Test("an older installed build reuses the separate DOWNGRADE acknowledgement")
    func downgrade() async throws {
        let fixture = try DeviceFixture(installedBuild: "3")
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        #expect(plan.replacement)
        #expect(plan.downgrade)
        #expect(plan.approval == "DOWNGRADE:" + plan.id)
        let refused = await fixture.run(approval: plan.id)
        #expect(refused.operation.state == "needs-approval")
        #expect(!fixture.runner.commands.contains(where: mutation))
    }

    @Test("a platform install refusal or unobserved build is unconfirmed, reobserved and never launched", arguments: [true, false])
    func installNotConfirmed(_ refused: Bool) async throws {
        let fixture = try DeviceFixture()
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        if refused { fixture.runner.installRefused = true } else { fixture.runner.installUnobserved = true }
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "failed")
        #expect(result.operation.installation == "unconfirmed")
        #expect(result.operation.installed?.state == "absent")
        #expect(result.operation.launch == "not-requested")
        if refused { #expect(result.operation.error?.contains("valid provisioning profile") == true) }
        #expect(!fixture.runner.commands.contains { $0.arguments.contains("launch") })
        #expect(!fixture.runner.commands.contains(where: forbidden))
    }

    @Test("a verified no-change install rejection permits a newly approved file path")
    func rejectedInstallAllowsNewPath() async throws {
        let fixture = try DeviceFixture(installedBuild: "1")
        fixture.runner.installFailure = DeviceRunner.mismatchedIdentifier
        let first = try #require(await fixture.run(planOnly: true).operation.plan)
        let rejected = await fixture.run(approval: first.approval)
        #expect(rejected.exitCode == 1)
        #expect(rejected.operation.installed?.build == "1")
        #expect(rejected.operation.launch == "not-requested")

        let alias = fixture.repo.url("Another.app")
        try FileManager.default.copyItem(at: fixture.file, to: alias)
        let input = AppFileInput(file: alias, environment: [:], device: DeviceFixture.udid)
        let proposed = await AppFileExecution.run(input: input, planOnly: true, runner: fixture.runner, leases: fixture.leases)
        let next = try #require(proposed.operation.plan)
        let retried = await AppFileExecution.run(input: input, approvedPlanID: next.approval, runner: fixture.runner, leases: fixture.leases)
        #expect(retried.operation.conflict == nil)
        #expect(fixture.runner.commands.filter { $0.arguments.prefix(3) == ["devicectl", "device", "install"] }.count == 2)
        #expect(!fixture.runner.commands.contains(where: forbidden))
    }

    @Test("a rejected replacement restores prior running or unconfirmed ownership", arguments: [false, true])
    func rejectedReplacementPreservesOwner(_ unconfirmed: Bool) async throws {
        let fixture = try DeviceFixture(installedBuild: "1")
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        let device = ResourceKey.device(.ios, DeviceFixture.udid)
        let project = ResourceKey.appFile(plan.artifact.file).rawValue + ":app:" + DeviceRunner.appID
        let owner = LeaseOwner(operationId: "previous", command: "app run", project: project)
        if unconfirmed { try fixture.leases.reserve(device: device, owner: owner) }
        else {
            try fixture.leases.record(ResourceClaim(device: device, platform: .ios, handle: DeviceFixture.udid,
                appID: DeviceRunner.appID, owner: owner))
        }
        fixture.runner.installFailure = DeviceRunner.mismatchedIdentifier
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 1)
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await fixture.leases.check(device: device, project: "/another-path") { _ in
                #expect(!unconfirmed)
                return .running("pid 4242")
            }
        }
        #expect(conflict.owner == owner)
        #expect(conflict.key == (unconfirmed ? device : .app(.ios, device: DeviceFixture.udid, appID: DeviceRunner.appID)))
    }

    @Test("similar errors, unknown observations and interruption do not release a reservation", arguments: [
        "outcome", "root", "presentation", "installer", "legacy", "text-only", "json", "signal", "exit", "zero-exit", "unknown", "changed"
    ])
    func uncertainFailureStaysReserved(_ mode: String) async throws {
        let fixture = try DeviceFixture(installedBuild: "1")
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        var text = DeviceRunner.mismatchedIdentifier.standardOutput
        var status = TerminationStatus.exited(1)
        switch mode {
        case "outcome": text = text.replacingOccurrences(of: "failed", with: "success")
        case "root": text = text.replacingOccurrences(of: "com.apple.dt.CoreDeviceError", with: "other")
        case "presentation": text = text.replacingOccurrences(of: "IXUserPresentableErrorDomain", with: "other")
        case "installer": text = text.replacingOccurrences(of: "\"code\":64", with: "\"code\":65")
        case "legacy": text = text.replacingOccurrences(of: "MismatchedApplicationIdentifierEntitlement", with: "OtherError")
        case "text-only": text = ""
        case "json": text = "not JSON"
        case "signal": status = .signaled(15)
        case "exit": status = .exited(2)
        case "zero-exit": status = .exited(0)
        case "unknown": fixture.runner.unknownAfterFailure = true
        default: fixture.runner.changedAfterFailure = true
        }
        fixture.runner.installFailure = ProcessResult(terminationStatus: status, standardOutput: text,
            standardError: DeviceRunner.mismatchedIdentifier.standardError)
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 1)
        #expect(result.operation.installation == "unconfirmed")
        #expect(result.operation.launch == "not-requested")
        let conflict = try await #require(throws: ResourceConflict.self) {
            try await fixture.leases.check(device: .device(.ios, DeviceFixture.udid), project: "/another-path") { _ in
                Issue.record("An unconfirmed installation must not be treated as a stopped app")
                return .stopped
            }
        }
        #expect(conflict.owner?.operationId == result.operation.id)
    }

    @Test("reobservation holds the device lease and a late cancellation preserves its reservation", arguments: [false, true])
    func rejectionReobservationLease(_ cancel: Bool) async throws {
        let fixture = try DeviceFixture(installedBuild: "1")
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.installFailure = DeviceRunner.mismatchedIdentifier
        let device = ResourceKey.device(.ios, DeviceFixture.udid)
        let other = LeaseOwner(operationId: "other", command: "up", project: "/another-path")
        let result = await AppFileExecution.run(input: AppFileInput(file: fixture.file, environment: [:], device: DeviceFixture.udid),
            approvedPlanID: plan.approval, runner: fixture.runner, leases: fixture.leases) { event in
                if event.stageId == "reobserve" {
                    #expect(throws: ResourceConflict.self) { try fixture.leases.acquire([device], owner: other) }
                    if cancel { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
        #expect(result.exitCode == (cancel ? 130 : 1))
        let released = try fixture.leases.acquire([device], owner: other)
        released.release()
        if cancel {
            #expect(result.operation.installed?.build == "1")
            #expect(result.operation.state == "cancelled")
            #expect(try await #require(throws: ResourceConflict.self) {
                try await fixture.leases.check(device: device, project: other.project) { _ in .stopped }
            }.owner?.operationId == result.operation.id)
        }
    }

    @Test("a failed reservation restoration is reported without replacing the original rejection")
    func failedRestorationIsReported() async throws {
        let fixture = try DeviceFixture(installedBuild: "1")
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.installFailure = DeviceRunner.mismatchedIdentifier
        let result = await AppFileExecution.run(input: AppFileInput(file: fixture.file, environment: [:], device: DeviceFixture.udid),
            approvedPlanID: plan.approval, runner: fixture.runner, leases: fixture.leases) { event in
                if event.stageId == "reobserve" {
                    do {
                        let claims = try FileManager.default.contentsOfDirectory(at: fixture.leases.directory, includingPropertiesForKeys: nil)
                            .filter { $0.pathExtension == "claim" }
                        #expect(claims.count == 1)
                        if let claim = claims.first { try Data("unreadable reservation".utf8).write(to: claim) }
                    } catch { Issue.record("Could not arrange the restoration failure: \(error)") }
                }
            }
        #expect(result.exitCode == 1)
        #expect(result.operation.error?.contains("rejecting upgrade") == true)
        #expect(result.operation.nextAction?.contains("could not be restored") == true)
        #expect(result.operation.nextAction.map(GUIText.appFileSentences)?.contains("이전 기기 예약을 되돌리지 못했습니다") == true)
        #expect(throws: ResourceConflict.self) {
            try fixture.leases.ownsClaim(device: .device(.ios, DeviceFixture.udid), project: "/another-path", appID: DeviceRunner.appID)
        }
    }

    @Test("a launch refusal keeps the observed installation and says what to do next")
    func launchRefused() async throws {
        let fixture = try DeviceFixture()
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        fixture.runner.launchRefused = true
        let result = await fixture.run(approval: plan.approval)
        #expect(result.exitCode == 1)
        #expect(result.operation.state == "failed")
        #expect(result.operation.installation == "installed")
        #expect(result.operation.installed?.build == "2")
        #expect(result.operation.launch == "requested")
        #expect(result.operation.error?.contains("device is locked") == true)
        #expect(result.operation.nextAction?.contains("Unlock the device") == true)
        #expect(result.operation.nextAction?.contains("VPN & Device Management") == true)
        #expect(!fixture.runner.commands.contains(where: forbidden))
        let artifact = try #require(result.operation.artifact)
        #expect(try fixture.leases.ownsClaim(device: .device(.ios, DeviceFixture.udid),
            project: ResourceKey.appFile(artifact.file).rawValue + ":app:" + DeviceRunner.appID, appID: DeviceRunner.appID))
    }

    @Test("an IPA is checked from a removed private extraction and installs only the app re-extracted from its verified copy")
    func ipa() async throws {
        let fixture = try DeviceFixture(ipa: true)
        let original = try Data(contentsOf: fixture.file)
        let proposed = await fixture.run(planOnly: true)
        let plan = try #require(proposed.operation.plan)
        #expect(plan.artifact.contentIdentityAlgorithm == "sha256")
        #expect(plan.artifact.contentIdentity == SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined())
        #expect(proposed.operation.prerequisites?.count == 9)
        #expect(proposed.operation.prerequisites?.allSatisfy { $0.state == "satisfied" } == true)

        let installed = await fixture.run(approval: plan.approval)
        #expect(installed.exitCode == 0)
        #expect(installed.operation.installed?.build == "2")
        let install = try #require(fixture.runner.commands.first { $0.arguments.prefix(3) == ["devicectl", "device", "install"] })
        let app = install.arguments[6]
        #expect(app.contains("dev.runstir-app-file-") && app.hasSuffix("/extracted/Payload/Device.app"))
        // Every extraction, inspected or installed, belongs to its operation and is gone afterwards.
        let checked = fixture.runner.commands.filter { $0.arguments.first == "--verify" }.compactMap(\.arguments.last)
        #expect(checked.contains(app))
        #expect(checked.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
        #expect(try Data(contentsOf: fixture.file) == original)
        #expect(!fixture.runner.commands.contains(where: forbidden))
    }

    @Test("a profile whose get-task-allow is false or absent is an Ad Hoc build and follows the same conditions and installation path",
          arguments: [false, true], [false, true])
    func adHoc(_ ipa: Bool, absent: Bool) async throws {
        // Parser and plan fixture only: it is no evidence that a real Ad Hoc build installs on a device.
        let fixture = try DeviceFixture(ipa: ipa)
        fixture.runner.getTaskAllow = absent ? nil : false
        let proposed = await fixture.run(planOnly: true)
        let plan = try #require(proposed.operation.plan)
        #expect(plan.artifact.metadata.provisioning?.kind == "ad-hoc")
        #expect(proposed.operation.prerequisites?.count == 9)
        #expect(proposed.operation.prerequisites?.allSatisfy { $0.state == "satisfied" } == true)
        #expect(AppFileHumanOutput.lines(proposed).output.contains { $0.hasPrefix("profile: ad-hoc") })
        #expect(!fixture.runner.commands.contains(where: mutation))

        let installed = await fixture.run(approval: plan.approval)
        #expect(installed.exitCode == 0)
        #expect(installed.operation.installed?.build == "2")
        #expect(installed.operation.running == "running: pid 4242")
        #expect(!fixture.runner.commands.contains(where: forbidden))
    }

    @Test("an IPA replaced after approval needs a new approval and installs nothing")
    func ipaChanged() async throws {
        let fixture = try DeviceFixture(ipa: true)
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        try fixture.writeIPA(build: "3")
        let result = await fixture.run(approval: plan.approval)
        #expect(result.operation.state == "needs-approval")
        #expect(result.operation.installation == "not-requested")
        #expect(!fixture.runner.commands.contains(where: mutation))
    }

    @Test("an IPA replaced while it is copied is never extracted or installed, and the stage is removed")
    func ipaSwappedDuringCopy() async throws {
        let fixture = try DeviceFixture(ipa: true)
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        let original = try Data(contentsOf: fixture.file)
        try fixture.writeIPA(build: "3")
        let swapped = try Data(contentsOf: fixture.file)
        try original.write(to: fixture.file)
        let file = fixture.file
        let result = await AppFileExecution.run(input: AppFileInput(file: file, environment: [:], device: DeviceFixture.udid),
            approvedPlanID: plan.approval, runner: fixture.runner, leases: fixture.leases) { event in
                if event.stageId == "snapshot", event.state == "running" { try? swapped.write(to: file) }
            }
        #expect(result.exitCode == 1)
        #expect(result.operation.error == "The copied app bytes or metadata differ from the approved file.")
        #expect(result.operation.installation == "not-requested")
        #expect(!fixture.runner.commands.contains(where: mutation))
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent("dev.runstir-app-file-" + result.operation.id)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
    }

    @Test("cancelling right after the approved IPA is copied to its stage installs nothing and removes the stage")
    func ipaCancelledWhileStaged() async throws {
        let fixture = try DeviceFixture(ipa: true)
        let plan = try #require(await fixture.run(planOnly: true).operation.plan)
        let original = try Data(contentsOf: fixture.file)
        let result = await AppFileExecution.run(input: AppFileInput(file: fixture.file, environment: [:], device: DeviceFixture.udid),
            approvedPlanID: plan.approval, runner: fixture.runner, leases: fixture.leases) { event in
                if event.stageId == "snapshot", event.state == "running" { withUnsafeCurrentTask { $0?.cancel() } }
            }
        #expect(result.exitCode == 130)
        #expect(result.operation.state == "cancelled")
        #expect(result.operation.installation == "not-requested")
        #expect(!fixture.runner.commands.contains(where: mutation))
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent("dev.runstir-app-file-" + result.operation.id)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(try Data(contentsOf: fixture.file) == original)
    }

    @Test("an unsafe IPA stops before any device tool or installation")
    func unsafeIPA() async throws {
        let fixture = try DeviceFixture(ipa: true)
        _ = try fixture.repo.ipa([.file("Payload/Device.app/Info.plist", "plist"), .file("Payload/Device.app/../../escaped", "x")], name: "Device.ipa")
        let result = await fixture.run(planOnly: true)
        #expect(result.exitCode == 1)
        #expect(result.operation.error?.contains("absolute, escaping or malformed") == true)
        #expect(result.operation.nextAction.map(GUIText.appFileSentences)?.hasPrefix("Payload에 앱이 하나") == true)
        #expect(result.operation.plan == nil)
        #expect(fixture.runner.commands.isEmpty)
    }

    private func mutation(_ command: ProcessCommand) -> Bool {
        command.arguments.contains("install") || command.arguments.contains("launch")
    }

    private func forbidden(_ command: ProcessCommand) -> Bool {
        ["uninstall", "terminate", "--terminate-existing", "unpair", "pair", "manage", "--sign", "-s", "--force", "--remove-signature"]
            .contains(where: command.arguments.contains)
            || command.executable == "xcodebuild" && command.arguments != ["-version"]
    }
}

private final class DeviceFixture: @unchecked Sendable {
    static let udid = "00008110-000A0C123456001E"
    let repo: FixtureRepo
    let file: URL
    let runner: DeviceRunner
    let leases: ResourceLeases

    init(installedBuild: String? = nil, ipa: Bool = false) throws {
        repo = try FixtureRepo()
        leases = ResourceLeases(directory: repo.url("leases"))
        runner = DeviceRunner(installedBuild: installedBuild)
        if ipa {
            file = repo.url("Device.ipa")
            try writeIPA(build: "2")
            return
        }
        file = try repo.directory("Device.app")
        _ = try repo.write("Device.app/Program", "approved bytes")
        _ = try repo.write("Device.app/embedded.mobileprovision", "CMS envelope; decoded only by the fixture")
        try Self.plist(build: "2").write(to: file.appendingPathComponent("Info.plist"))
    }

    func writeIPA(build: String) throws {
        let app = "Payload/Device.app/"
        _ = try repo.ipa([.directory("Payload/"), .directory(app), .file(app + "Program", "approved bytes", mode: 0o755),
            .file(app + "embedded.mobileprovision", "CMS envelope; decoded only by the fixture", deflate: true),
            TestZip.Entry(name: app + "Info.plist", data: try Self.plist(build: build), mode: 0o100_644, deflate: true)], name: "Device.ipa")
    }

    private static func plist(build: String) throws -> Data {
        let plist: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": DeviceRunner.appID,
            "CFBundleExecutable": "Program", "CFBundleVersion": build, "CFBundleShortVersionString": "1.2",
            "MinimumOSVersion": "17.0", "CFBundleSupportedPlatforms": ["iPhoneOS"]]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    func run(inspectOnly: Bool = false, planOnly: Bool = false, approval: String? = nil, selected: Bool = true) async -> AppFileResult {
        await AppFileExecution.run(input: AppFileInput(file: file, environment: [:], device: selected ? Self.udid : nil),
            inspectOnly: inspectOnly, planOnly: planOnly, approvedPlanID: approval, runner: runner, leases: leases)
    }
}

/// Models codesign, security and devicectl observations; no device or signing tool runs.
private final class DeviceRunner: ProcessRunner, @unchecked Sendable {
    static let appID = "com.fixture.Device"
    static let certificate = Data("leaf certificate".utf8)
    // Redacted structure observed from the actual devicectl installation rejection.
    static let mismatchedIdentifier = ProcessResult(terminationStatus: .exited(1), standardOutput:
        #"{"info":{"outcome":"failed"},"error":{"domain":"com.apple.dt.CoreDeviceError","code":3002,"userInfo":{"NSUnderlyingError":{"error":{"domain":"IXUserPresentableErrorDomain","code":1,"userInfo":{"NSUnderlyingError":{"error":{"domain":"MIInstallerErrorDomain","code":64,"userInfo":{"LegacyErrorString":{"string":"MismatchedApplicationIdentifierEntitlement"}}}}}}}}}}"#,
        standardError: "The signing application identifier does not match the installed app; rejecting upgrade.")
    private let lock = NSLock()
    private var recorded: [ProcessCommand] = []
    private var installedBuild: String?
    var provisioned = [DeviceFixture.udid.lowercased()]
    var allDevices = false
    var getTaskAllow: Bool? = true
    var applicationIdentifier = "TEAM123456." + DeviceRunner.appID
    var legacyPrefix: String?
    var expiration = Date(timeIntervalSinceNow: 86_400 * 30)
    var profileCertificate = DeviceRunner.certificate
    var signatureValid = true
    var pairing = "paired"
    var developerMode = "enabled"
    var deviceOS = "27.0.1"
    var cpuSubtypes: [UInt64] = [18_446_744_071_562_067_970, 0]
    var unreachable = false
    var cancelAfterInstall = false
    var injectedTeamLine = false
    var unparseableProcess = false
    var displayFails = false
    var extractFails = false
    var profileUnreadable = false
    var listRefused = false
    var duplicateDevice = false
    var installRefused = false
    var installFailure: ProcessResult?
    var unknownAfterFailure = false
    var changedAfterFailure = false
    private var failedInstall = false
    var installUnobserved = false
    var launchRefused = false
    var commands: [ProcessCommand] { lock.withLock { recorded } }

    init(installedBuild: String?) { self.installedBuild = installedBuild }

    func run(_ command: ProcessCommand, onLine: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
        // SystemProcessRunner refuses to start a child in a cancelled task.
        try Task.checkCancellation()
        return try lock.withLock {
            recorded.append(command)
            let args = command.arguments
            func ok(_ output: String = "", _ error: String = "") -> ProcessResult {
                ProcessResult(terminationStatus: .exited(0), standardOutput: output, standardError: error)
            }
            func fail(_ error: String) -> ProcessResult { ProcessResult(terminationStatus: .exited(1), standardOutput: "", standardError: error) }
            // devicectl still writes its JSON envelope on failure, with a failed outcome.
            func refused(_ error: String) -> ProcessResult {
                ProcessResult(terminationStatus: .exited(1),
                    standardOutput: #"{"info":{"outcome":"failed"},"error":{"userInfo":{"NSLocalizedDescription":"\#(error)"}}}"#,
                    standardError: "ERROR: " + error)
            }
            func json(_ result: Any) throws -> ProcessResult {
                ok(String(decoding: try JSONSerialization.data(withJSONObject: ["info": ["outcome": "success"], "result": result]), as: UTF8.self))
            }
            if command.description == "xcode-select -p" { return ok("/Applications/FixtureXcode.app/Contents/Developer\n") }
            if command.description == "xcodebuild -version" { return ok("Xcode 27.0\nBuild version 27A000\n") }
            if command.executable == "/usr/bin/lipo" { return ok("arm64") }
            if command.executable == "/usr/bin/otool" { return ok("cmd LC_BUILD_VERSION\n platform 2\n minos 17.0\n") }
            if command.executable == "/usr/bin/security", args.prefix(3) == ["cms", "-D", "-i"] {
                if profileUnreadable { return fail("security: failed to decode message") }
                // A nil `getTaskAllow` leaves the entitlement out of the profile altogether.
                var entitlements: [String: Any] = ["application-identifier": applicationIdentifier]
                if let getTaskAllow { entitlements["get-task-allow"] = getTaskAllow }
                var profile: [String: Any] = ["UUID": "PROFILE-UUID", "Name": "Fixture Development", "TeamIdentifier": ["TEAM123456"],
                    "ApplicationIdentifierPrefix": [legacyPrefix ?? "TEAM123456"],
                    "Entitlements": entitlements,
                    "ExpirationDate": expiration, "DeveloperCertificates": [profileCertificate], "Platform": ["iOS"],
                    "ProvisionedDevices": provisioned]
                if allDevices { profile["ProvisionsAllDevices"] = true }
                return ok(String(decoding: try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0), as: UTF8.self))
            }
            if command.executable == "/usr/bin/codesign" {
                if args.first == "--verify" { return signatureValid ? ok() : fail("a sealed resource is missing or invalid") }
                if args == ["--display", "--verbose=2", args.last!] {
                    if displayFails { return fail("code object is not signed at all") }
                    // A line break in a bundle path can place a forged team line before the real one.
                    return ok("", (injectedTeamLine ? "Executable=/x\nTeamIdentifier=TEAM123456\n" : "") + "Identifier=\(Self.appID)\nTeamIdentifier=TEAM123456\n")
                }
                if let extract = args.first(where: { $0.hasPrefix("--extract-certificates=") }) {
                    if extractFails { return fail("code object is not signed at all") }
                    try Self.certificate.write(to: URL(fileURLWithPath: String(extract.dropFirst("--extract-certificates=".count)) + "0"))
                    return ok()
                }
            }
            if command.executable == "xcrun", args.first == "devicectl" {
                #expect(args.suffix(2) == ["--json-output", "-"])
                let cpus = cpuSubtypes.map { ["type": 16_777_228, "subtype": $0] as [String: Any] }
                let physical: [String: Any] = ["identifier": "COREDEVICE-ID", "properties": [
                    "hardware": ["reality": "physical", "platform": "iOS", "udid": DeviceFixture.udid,
                                 "marketingName": "iPhone", "supportedCPUTypes": cpus],
                    "connection": ["pairingState": pairing, "state": "disconnected"],
                    "state": ["name": "Fixture iPhone", "developerModeStatus": [developerMode: ["mode": 1]]],
                    "software": ["osVersionNumber": ["stringValue": deviceOS]]]]
                let simulated: [String: Any] = ["properties": ["hardware": ["reality": "simulated", "platform": "iOS", "udid": "SIMULATOR"]]]
                if args.prefix(3) == ["devicectl", "list", "devices"] {
                    if listRefused { return refused("CoreDevice service is unavailable.") }
                    return try json(["devices": [simulated, physical] + (duplicateDevice ? [physical] : [])])
                }
                if args.prefix(5) == ["devicectl", "device", "info", "details", "--device"] {
                    if unreachable { return refused("The device is not connected or could not be reached.") }
                    var connected = physical
                    var properties = try #require(connected["properties"] as? [String: Any])
                    properties["connection"] = ["pairingState": pairing, "state": "connected"]
                    connected["properties"] = properties
                    return try json(connected)
                }
                if args.prefix(6) == ["devicectl", "device", "info", "apps", "--device", DeviceFixture.udid] {
                    if failedInstall, unknownAfterFailure { return refused("The device disconnected during reobservation.") }
                    if failedInstall, changedAfterFailure { installedBuild = "7" }
                    let url = "file:///private/var/containers/Bundle/Application/FIXTURE/Device.app/"
                    return try json(["apps": installedBuild.map { [["bundleIdentifier": Self.appID, "bundleVersion": $0, "version": "1.2", "url": url]] } ?? []])
                }
                if args.prefix(5) == ["devicectl", "device", "install", "app", "--device"] {
                    if let installFailure { failedInstall = true; return installFailure }
                    if installRefused { return refused("Failed to install the app: A valid provisioning profile for this executable was not found.") }
                    if !installUnobserved { installedBuild = "2" }
                    if cancelAfterInstall { withUnsafeCurrentTask { $0?.cancel() }; throw CancellationError() }
                    return try json(["installedApplications": []])
                }
                if args.prefix(6) == ["devicectl", "device", "process", "launch", "--device", DeviceFixture.udid] {
                    if launchRefused { return refused("The request was denied by service delegate (SBMainWorkspace): the device is locked.") }
                    return try json(["process": ["processIdentifier": 4242]])
                }
                if args.prefix(5) == ["devicectl", "device", "info", "processes", "--device"] {
                    // CoreDevice may spell the container without /private.
                    let base = "file:///var/containers/Bundle/Application/FIXTURE/Device.app/"
                    if unparseableProcess { return try json(["runningProcesses": [["executable": "not a url", "processIdentifier": 1]]]) }
                    return try json(["runningProcesses": [["executable": base + "Program", "processIdentifier": 4242],
                        ["executable": base + "PlugIns/Widget.appex/Widget", "processIdentifier": 4343]]])
                }
            }
            throw FixtureMiss(command: command.description)
        }
    }

    func spawnDetached(_ command: ProcessCommand, logFile: URL) async throws -> Int32 {
        throw FixtureMiss(command: "unexpected detached child: " + command.description)
    }
}
