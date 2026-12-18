import Foundation
import Testing
@testable import OpenCode_Mobile

@MainActor
struct HomeDisplayPreferencesSessionRowsTests {
    private func freshDefaults() -> UserDefaults {
        let name = "HomeDisplayPreferencesSessionRowsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func minimalIsTheDefault() {
        #expect(HomeDisplayPreferences(defaults: freshDefaults()).sessionRowStyle == .minimal)
    }

    @Test func classicPersistsUnderItsKeyAndSurvivesRelaunch() {
        let defaults = freshDefaults()
        let preferences = HomeDisplayPreferences(defaults: defaults)
        preferences.setSessionRowStyle(.classic)
        #expect(preferences.sessionRowStyle == .classic)
        #expect(defaults.string(forKey: "sessionRowStyle") == "classic")
        #expect(HomeDisplayPreferences(defaults: defaults).sessionRowStyle == .classic)

        preferences.setSessionRowStyle(.compact)
        #expect(HomeDisplayPreferences(defaults: defaults).sessionRowStyle == .compact)
    }

    @Test func clearRestoresMinimal() {
        let defaults = freshDefaults()
        let preferences = HomeDisplayPreferences(defaults: defaults)
        preferences.setSessionRowStyle(.classic)
        preferences.clear()
        #expect(preferences.sessionRowStyle == .minimal)
        #expect(defaults.object(forKey: "sessionRowStyle") == nil)
        #expect(HomeDisplayPreferences(defaults: defaults).sessionRowStyle == .minimal)
    }

    @Test func unknownStoredValueFallsBackToMinimal() {
        let defaults = freshDefaults()
        defaults.set("dense", forKey: "sessionRowStyle")
        #expect(HomeDisplayPreferences(defaults: defaults).sessionRowStyle == .minimal)
    }

    @Test func labelsMatchSettings() {
        #expect(HomeSessionRowStyle.allCases.map(\.title) == ["Clean", "Compact", "Classic"])
        #expect(HomeSessionRowStyle.allCases.map(\.wireValue) == ["minimal", "compact", "classic"])
    }
}
