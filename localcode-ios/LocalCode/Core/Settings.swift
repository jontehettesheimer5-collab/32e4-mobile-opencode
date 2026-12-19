import Foundation

/// How answers should sound. The website's Worker turns these into instructions for the model.
struct AnswerSettings {
    var language = "auto"
    var length = "balanced"
    var custom = ""

    static func load() -> AnswerSettings {
        let d = UserDefaults.standard
        return AnswerSettings(
            language: d.string(forKey: Prefs.language) ?? "auto",
            length: d.string(forKey: Prefs.length) ?? "balanced",
            custom: d.string(forKey: Prefs.custom) ?? ""
        )
    }
}

/// UserDefaults keys for the settings screen, shared with @AppStorage.
enum Prefs {
    static let appearance = "lc.appearance"
    static let textSize = "lc.textSize"
    static let language = "lc.lang"
    static let length = "lc.style"
    static let custom = "lc.custom"
    static let showReasoning = "lc.showReasoning"
    static let showTools = "lc.showTools"
    static let haptics = "lc.haptics"
    static let hidePaths = "lc.hidePaths"
}
