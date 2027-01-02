#if os(macOS)
import AppKit
#endif
import Testing
import RunstirDesign

@Suite("Design tokens")
struct DesignTokensTests {
    @Test("every text color reads at WCAG AA (4.5:1) on the surface it is drawn on")
    func textContrast() {
        for pair in RunstirPalette.textPairs {
            let ratio = pair.foreground.contrast(with: pair.background)
            #expect(ratio >= 4.5, "\(pair.name) is \(ratio):1")
        }
    }

    @Test("selection fills and focus outlines stand out from every surface (WCAG non-text, 3:1)")
    func accentStandsOut() {
        for mark in [RunstirPalette.accent, RunstirPalette.accentSoft] {
            for surface in [RunstirPalette.background, RunstirPalette.panel, RunstirPalette.panelRaised] {
                #expect(mark.light.contrast(with: surface.light) >= 3)
                #expect(mark.dark.contrast(with: surface.dark) >= 3)
            }
        }
    }

    #if os(macOS)
    @Test("a token is drawn with the value of the appearance around it")
    func followsAppearance() throws {
        let token = AdaptiveRGB(light: 0x102030, dark: 0xA0B0C0)
        for (name, expected) in [(NSAppearance.Name.aqua, token.light), (.darkAqua, token.dark)] {
            var drawn: NSColor?
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { drawn = token.nsColor.usingColorSpace(.sRGB) }
            let color = try #require(drawn)
            #expect([color.redComponent, color.greenComponent, color.blueComponent].map { UInt8(($0 * 255).rounded()) }
                == [expected.red, expected.green, expected.blue])
        }
    }
    #endif

    @Test("contrast follows the WCAG definition")
    func contrastDefinition() {
        #expect(abs(RGB(hex: 0x000000).contrast(with: RGB(hex: 0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(hex: 0x777777).contrast(with: RGB(hex: 0x777777)) == 1)
    }
}

@Suite("The one window's sidebar")
struct ShellModelTests {
    @Test("projects come first, and what is opened from them keeps them selected")
    func sidebar() {
        #expect(SidebarItem.allCases == [.projects, .devices, .tools])
        #expect(SidebarItem.allCases.map(\.key) == ["1", "2", "3"])
        #expect(ShellPage.home(.devices).sidebar == .devices)
        #expect([ShellPage.home(.projects), .project("a"), .appFile("/b.apk")].allSatisfy { $0.sidebar == .projects })
        #expect(ShellPage.project("a") != .project("b") && ShellPage.project("a") != .appFile("a"))
    }
}

@Suite("Step track")
struct StepTrackTests {
    @Test("a new track starts at its first step, and both flows end with running the app", arguments: StepTrack.Flow.allCases)
    func startsAtFirstStep(flow: StepTrack.Flow) {
        let items = StepTrack(flow).items
        #expect(items.map(\.state) == [.current] + flow.steps.dropFirst().map { _ in .upcoming })
        #expect(items.map(\.mark) == (1..<flow.steps.count).map { .number($0) } + [.play])
        #expect(items.last?.step == .run)
    }

    @Test("success moves the track on, and running last leaves every step done")
    func successMovesOn() {
        let ready = StepTrack(.project, results: [.checkEnvironment: .succeeded, .installTools: .succeeded, .manualWork: .succeeded, .chooseDevice: .succeeded])
        #expect(ready.items.map(\.state) == [.done, .done, .done, .done, .current])
        #expect(ready.items.map(\.mark) == [.check, .check, .check, .check, .play])
        let running = StepTrack(.appFile, results: [.checkFile: .succeeded, .chooseDevice: .succeeded, .install: .succeeded, .run: .succeeded])
        #expect(running.items.allSatisfy { $0.state == .done && $0.mark == .check })
    }

    @Test("a warning, unknown or failed step is never done, and before the run ends nothing after it is either",
          arguments: StepTrack.Flow.allCases, StepResult.allCases.filter { $0 != .succeeded })
    func onlySuccessIsDone(flow: StepTrack.Flow, result: StepResult) {
        for (stopped, step) in flow.steps.enumerated() {
            var results = Dictionary(uniqueKeysWithValues: flow.steps.map { ($0, StepResult.succeeded) })
            results[step] = result
            // A run cannot follow a failure, so only its result is ignored there.
            if step != .run, result != .failed { results[.run] = nil }
            for (index, item) in StepTrack(flow, results: results).items.enumerated() {
                #expect(item.state == (index < stopped ? .done : index == stopped ? .current : .upcoming))
                #expect((item.mark == .check) == (index < stopped))
                #expect(item.result == (index == stopped ? result : nil))
            }
        }
    }

    @Test("a run that ended after a warning or an unknown shows its own result, and the warned step keeps its mark",
          arguments: [(StepResult.warning, StepTrack.Mark.warning, "주의"), (.unknown, .unknown, "확인 불가")])
    func runAfterWarning(result: StepResult, mark: StepTrack.Mark, word: String) {
        let ran = StepTrack(.project, results: [.checkEnvironment: result, .chooseDevice: .succeeded, .run: .succeeded]).items
        #expect(ran.map(\.state) == [.behind, .upcoming, .upcoming, .done, .done])
        #expect(ran.map(\.mark) == [mark, .number(2), .number(3), .check, .check])
        #expect(ran[0].spoken == "1단계, 환경 확인, 지나온 단계, \(word)")
        // Steps a plan proved are done; a run that itself left something is where the track stands.
        let warned = StepTrack(.project, results: [.checkEnvironment: result, .installTools: .succeeded, .manualWork: .succeeded, .chooseDevice: .succeeded, .run: .warning]).items
        #expect(warned.map(\.state) == [.behind, .done, .done, .done, .current])
        #expect(warned.map(\.mark) == [mark, .check, .check, .check, .warning])
        #expect(StepTrack(.project, results: [.checkEnvironment: result, .run: .failed]).items[4].mark == .failed)
        // An open or failed step still holds the track, unless the run did not succeed either.
        for held in [[TrackStep.checkEnvironment: StepResult.failed, .run: .succeeded], [.checkEnvironment: .succeeded, .run: .succeeded]] {
            #expect(StepTrack(.project, results: held).items.last?.state == .upcoming)
        }
    }

    @Test("a run that did not succeed is marked on its step, whatever step was open",
          arguments: [StepResult.failed, .warning, .unknown])
    func runThatStopped(result: StepResult) {
        let opened = StepTrack(.project, results: [.run: result]).items
        #expect(opened.map(\.state) == [.behind, .upcoming, .upcoming, .upcoming, .current])
        #expect(opened[0].mark == .number(1))
        #expect(opened[4].result == result)
        let manual = StepTrack(.project, results: [.checkEnvironment: .succeeded, .installTools: .succeeded, .chooseDevice: .succeeded, .run: result]).items
        #expect(manual.map(\.state) == [.done, .done, .behind, .done, .current])
        #expect(manual[4].result == result)
        let failed = StepTrack(.project, results: [.checkEnvironment: .failed, .run: result]).items
        #expect(failed.map(\.result) == [.failed, nil, nil, nil, result])
    }

    @Test("a cancelled run is the current step without a mark, and no step before it is shown as done without proof")
    func cancelledRun() {
        let checked = StepTrack(.project, results: [.checkEnvironment: .succeeded, .chooseDevice: .succeeded], stand: .run).items
        #expect(checked.map(\.state) == [.done, .upcoming, .upcoming, .done, .current])
        #expect(checked.map(\.mark) == [.check, .number(2), .number(3), .check, .play])
        #expect(checked[4].spoken == "5단계, 실행, 지금 단계")
        #expect(StepTrack(.project, stand: .run).items.map(\.mark) == [.number(1), .number(2), .number(3), .number(4), .play])
        let ready = StepTrack(.project, results: [.checkEnvironment: .succeeded, .installTools: .succeeded, .manualWork: .succeeded, .chooseDevice: .succeeded], stand: .run).items
        #expect(ready.map(\.state) == [.done, .done, .done, .done, .current])
    }

    @Test("the step being worked on is current whatever is open before it, and each step before it keeps its mark",
          arguments: [(StepResult.warning, StepTrack.Mark.warning), (.unknown, .unknown), (.failed, .failed)])
    func working(result: StepResult, mark: StepTrack.Mark) {
        // Found by the check although a plan carries it, or held by the check itself.
        let found: [(results: [TrackStep: StepResult], left: [TrackStep: StepResult])] = [
            ([.checkEnvironment: .succeeded], [.checkEnvironment: result]), ([.checkEnvironment: result], [:]),
        ]
        for (results, left) in found {
            let installing = StepTrack(.project, results: results, left: left, stand: .installTools).items
            #expect(installing.map(\.state) == [.behind, .current, .upcoming, .upcoming, .upcoming])
            #expect(installing.map(\.mark) == [mark, .number(2), .number(3), .number(4), .play])
            // Manual work is left while the app is being run.
            var chosen = results
            chosen[.installTools] = .succeeded
            chosen[.chooseDevice] = .succeeded
            let running = StepTrack(.project, results: chosen, left: left, stand: .run).items
            #expect(running.map(\.state) == [.behind, .done, .upcoming, .done, .current])
            #expect(running[0].mark == mark && running[4].mark == .play)
        }
    }

    @Test("the device to choose is the current step after a warning, and an app that ran before does not hide it",
          arguments: [nil, StepResult.warning, .unknown])
    func deviceIsNext(device: StepResult?) {
        var results: [TrackStep: StepResult] = [.checkEnvironment: .warning, .installTools: .succeeded, .manualWork: .succeeded]
        results[.chooseDevice] = device
        let items = StepTrack(.project, results: results, stand: .chooseDevice).items
        #expect(items.map(\.state) == [.behind, .done, .done, .current, .upcoming])
        #expect(items[0].mark == .warning)
        #expect(items[3].result == device)
        #expect(items[3].step.title == "기기 선택")
        // The app started before the latest check.
        for check in [StepResult.warning, .succeeded] {
            results[.checkEnvironment] = check
            results[.run] = .succeeded
            let ran = StepTrack(.project, results: results, stand: .chooseDevice).items
            #expect(ran.map(\.state) == [check == .warning ? .behind : .done, .done, .done, .current, .upcoming])
            #expect(ran[3].result == device)
        }
    }

    @Test("a step that let the track move on keeps what it found instead of a check mark",
          arguments: [(StepResult.warning, StepTrack.Mark.warning), (.unknown, .unknown), (.failed, .failed)])
    func foundBehind(result: StepResult, mark: StepTrack.Mark) {
        let items = StepTrack(.project, results: [.checkEnvironment: .succeeded], left: [.checkEnvironment: result]).items
        #expect(items.map(\.state) == [.behind, .current, .upcoming, .upcoming, .upcoming])
        #expect(items[0].mark == mark)
        // A step that did not pass shows its own result.
        #expect(StepTrack(.project, left: [.checkEnvironment: result]).items[0].mark == .number(1))
    }

    @Test("a current step that did not succeed has its own mark and words, on the last step too",
          arguments: [(StepResult.warning, StepTrack.Mark.warning, "주의"), (.unknown, .unknown, "확인 불가"), (.failed, .failed, "실패")])
    func problemsAreMarked(result: StepResult, mark: StepTrack.Mark, word: String) {
        let first = StepTrack(.project, results: [.checkEnvironment: result]).items[0]
        #expect(first.mark == mark)
        #expect(first.spoken == "1단계, 환경 확인, 지금 단계, \(word)")
        let last = StepTrack(.appFile, results: [.checkFile: .succeeded, .chooseDevice: .succeeded, .install: .succeeded, .run: result]).items[3]
        #expect(last.mark == mark)
        #expect(last.spoken == "4단계, 실행, 지금 단계, \(word)")
    }

    @Test("VoiceOver hears each step's place, name and state")
    func spoken() {
        let track = StepTrack(.project, results: [.checkEnvironment: .succeeded])
        #expect(track.items.map(\.spoken) == [
            "1단계, 환경 확인, 완료", "2단계, 도구 설치, 지금 단계", "3단계, 직접 할 일, 남은 단계", "4단계, 기기 선택, 남은 단계", "5단계, 실행, 남은 단계",
        ])
    }
}
