import Core
@testable import EnvironmentKit
import Foundation
import TestSupport
import Testing

@Suite("one approval goes on to the run, and the Simulator comes to the front after it")
struct RunContinuationTests {
    @Test("the device that was on screen stays the one to run on, and a missing one is asked for")
    func device() {
        let devices = ["A", "B"].map { RuntimeDeviceCandidate(id: $0, name: "iPhone \($0)", detail: "iOS 27.0") }
        #expect(RunContinuation(device: "A").device(in: devices, chosen: "B") == "A")
        #expect(RunContinuation(device: "gone").device(in: devices, chosen: "B") == "")
        // Nothing was chosen before the tools were there, so the one that the approval made is used.
        #expect(RunContinuation(device: "").device(in: devices, chosen: "B") == "B")
    }

    @Test("it runs only where 실행 would be the filled button")
    func runs() {
        let continuation = RunContinuation(device: "A")
        #expect(continuation.runs(.run))
        for action: ProjectMainAction in [.approve, .recheck, .allow, .choose, .device(.open), .device(.absent), .prebuild, .fixPort(next: .run), .recheckAfterStop(next: .run)] {
            #expect(!continuation.runs(action))
        }
    }

    @Test("a started run waits only for a choice of the person")
    func choice() {
        let continuation = RunContinuation(device: "")
        // A plan without the scheme names a manual step too, and the scheme settles it.
        #expect(continuation.waitsForChoice(.recheck, requiredInput: ["--scheme"]))
        #expect(continuation.waitsForChoice(.choose, requiredInput: []))
        #expect(continuation.waitsForChoice(.device(.open), requiredInput: []))
        #expect(!continuation.waitsForChoice(.allow, requiredInput: ["--platform"]))
        for action: ProjectMainAction in [.approve, .recheck, .allow, .consent, .device(.absent), .prebuild, .fixPort(next: .run)] {
            #expect(!continuation.waitsForChoice(action, requiredInput: []))
        }
    }

    @Test("a check with errors leads to a plan without being asked")
    func plan() {
        #expect(ProjectReadiness.needsAttention(errors: 1, unknown: 0).needsPlan)
        for state: ProjectReadiness in [.needsAttention(errors: 0, unknown: 2), .unchecked, .ready(warnings: 1), .needsPermission, .needsSelection(["--scheme"])] {
            #expect(!state.needsPlan)
        }
    }

    @Test("the device that ran comes to the front in the selected Xcode: Device Hub from 27, the Simulator app before", arguments: ["27.0", "26.6"])
    func simulator(_ version: String) async {
        func commands(_ contents: String) -> [String] {
            version == "26.6" ? ["/usr/bin/open -a \(contents)/Developer/Applications/Simulator.app --args -CurrentDeviceUDID UDID"]
                : ["/usr/bin/open -a \(contents)/Applications/DeviceHub.app devices://device/open?id=UDID", "/usr/bin/open -a \(contents)/Applications/DeviceHub.app"]
        }
        func runner(_ open: [String], _ response: FakeProcessRunner.Response) -> FakeProcessRunner {
            var responses = ["xcodebuild -version": FakeProcessRunner.Response.ok("Xcode \(version)\nBuild version 27A1\n")]
            for command in open { responses[command] = response }
            return FakeProcessRunner(responses: responses)
        }
        let environment = ["DEVELOPER_DIR": "/X/Contents/Developer"], open = commands("/X/Contents")
        let working = runner(open, .ok(""))
        let shown = await SimulatorWindow.show(device: "UDID", environment: environment, runner: working)
        #expect(shown && working.log.all.map(\.description) == ["xcodebuild -version", open[0]])
        // A link that is refused still leaves the app itself.
        let plain = await SimulatorWindow.show(device: "UDID", environment: environment, runner: runner([open[open.count - 1]], .ok("")))
        #expect(plain)
        let refused = await SimulatorWindow.show(device: "UDID", environment: environment, runner: runner(open, .failed(1, "no app")))
        let missing = await SimulatorWindow.show(device: "UDID", environment: environment, runner: FakeProcessRunner())
        #expect(!refused && !missing)
        let named = runner(commands("/X.app/Contents"), .ok(""))
        let app = await SimulatorWindow.show(device: "UDID", environment: ["DEVELOPER_DIR": "/X.app"], runner: named)
        let slashed = await SimulatorWindow.show(device: "UDID", environment: ["DEVELOPER_DIR": "/X.app/"], runner: named)
        #expect(app && slashed)
    }
}
