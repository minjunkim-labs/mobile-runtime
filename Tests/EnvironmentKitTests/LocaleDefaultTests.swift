import EnvironmentKit
import Testing

@Suite("an app started without a locale gives its tools UTF-8, and a locale that is set stays")
struct LocaleDefaultTests {
    @Test("no locale, or only empty values, adds a UTF-8 LANG", arguments: [
        [:], ["PATH": "/usr/bin:/bin"], ["LANG": ""], ["LC_ALL": "", "LC_CTYPE": "", "LANG": ""],
    ] as [[String: String]])
    func missing(_ inherited: [String: String]) {
        #expect(LocaleDefault.additions(to: inherited) == ["LANG": "en_US.UTF-8"])
    }

    @Test("a locale that is set is left alone, whichever variable holds it and whatever its encoding", arguments: [
        ["LC_ALL": "ko_KR.UTF-8"], ["LC_CTYPE": "UTF-8"], ["LANG": "C"], ["LANG": "ko_KR.UTF-8"],
        ["LC_ALL": "", "LANG": "C"], ["LC_CTYPE": "C", "LANG": ""],
    ] as [[String: String]])
    func present(_ inherited: [String: String]) {
        #expect(LocaleDefault.additions(to: inherited).isEmpty)
    }
}
