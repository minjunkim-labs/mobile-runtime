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
