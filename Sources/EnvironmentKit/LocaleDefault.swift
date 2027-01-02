/// The locale for an app that starts without one. Finder, the Dock and `open` pass none, unlike a terminal, and a tool that
/// then falls back to ASCII can fail: CocoaPods stops on `pod install`.
public enum LocaleDefault {
    /// What to add to the inherited environment. Empty when a locale is already set, also one that is not UTF-8: it is the person's choice.
    public static func additions(to inherited: [String: String]) -> [String: String] {
        // POSIX reads an empty value as not set. Any of the three decides the character encoding.
        let isSet = ["LC_ALL", "LC_CTYPE", "LANG"].contains { inherited[$0]?.isEmpty == false }
        return isSet ? [:] : ["LANG": "en_US.UTF-8"]
    }
}
