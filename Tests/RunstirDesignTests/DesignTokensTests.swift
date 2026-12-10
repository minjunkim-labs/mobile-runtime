import Testing
@testable import RunstirDesign

@Suite("Design tokens")
struct DesignTokensTests {
    @Test("every text color reads at WCAG AA (4.5:1) on the surface it is drawn on")
    func textContrast() {
        for pair in RunstirPalette.textPairs {
            let ratio = pair.foreground.contrast(with: pair.background)
            #expect(ratio >= 4.5, "\(pair.name) is \(ratio):1")
        }
    }

    @Test("contrast follows the WCAG definition")
    func contrastDefinition() {
        #expect(abs(RGB(hex: 0x000000).contrast(with: RGB(hex: 0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(hex: 0x777777).contrast(with: RGB(hex: 0x777777)) == 1)
    }

    @Test("accent as text on the background is below AA, which is why text uses accentSoft")
    func accentIsNotText() {
        #expect(RunstirPalette.accent.contrast(with: RunstirPalette.background) < 4.5)
    }

    @Test("the minimum window size fits inside the default")
    func windowSizes() {
        #expect(RunstirMetrics.windowMinWidth <= RunstirMetrics.windowWidth)
        #expect(RunstirMetrics.windowMinHeight <= RunstirMetrics.windowHeight)
    }
}

@Suite("Shell sidebar")
struct ShellModelTests {
    @Test("the shell opens on devices")
    func startsOnDevices() {
        #expect(ShellState().selection == .devices)
    }

    @Test("available rows can be chosen")
    func choosesAvailable() {
        var state = ShellState()
        let changed = state.select(.appFiles)
        #expect(changed)
        #expect(state.selection == .appFiles)
    }

    @Test("choosing a post-1.0 row changes nothing")
    func laterRowsAreInert() {
        var state = ShellState()
        state.select(.projects)
        let before = state
        for item in SidebarItem.later {
            let changed = state.select(item)
            #expect(!changed)
            #expect(state == before)
        }
    }

    @Test("every row is either available or tagged, never both or neither")
    func tagsMatchAvailability() {
        #expect(Set(SidebarItem.available + SidebarItem.later) == Set(SidebarItem.allCases))
        for item in SidebarItem.allCases { #expect((item.tag != nil) == !item.isAvailable) }
    }
}
