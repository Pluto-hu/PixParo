import Foundation
import Testing
@testable import SampleStride

@Test func englishAndChineseResolveBothLocalizationTables() {
    #expect(L10n.string("inspector.title", language: .english) == "Inspector")
    #expect(L10n.string("inspector.title", language: .chinese) == "检查器")
    for key in ["settings.title", "toolbar.open_images", "adjustments.title", "status.open_images", "dataset.open", "dataset.empty_description", "dataset.still_displaying"] {
        let english = L10n.string(key, language: .english)
        let chinese = L10n.string(key, language: .chinese)
        #expect(english != key)
        #expect(chinese != key)
        #expect(english != chinese)
    }
    #expect(L10n.string("dataset.still_displaying", language: .chinese).contains("%@"))
    #expect(L10n.string("dataset.unknown_test_key", language: .english) == "dataset.unknown_test_key")
}

@Test @MainActor func languagePreferencePersistsAndSystemChoiceClearsOverride() throws {
    let name = "SampleStride.LanguageTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let controller = AppSettingsController(updater: nil, defaults: defaults)
    #expect(controller.language == .system)
    controller.language = .chinese
    #expect(defaults.string(forKey: "app.language") == "chinese")
    #expect(defaults.stringArray(forKey: "AppleLanguages")?.first == "zh-Hans")
    #expect(AppSettingsController(updater: nil, defaults: defaults).language == .chinese)
    controller.language = .english
    #expect(defaults.stringArray(forKey: "AppleLanguages") == ["en"])
    #expect(AppSettingsController(updater: nil, defaults: defaults).language == .english)
    controller.language = .system
    #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] == nil)
    #expect(AppSettingsController(updater: nil, defaults: defaults).language == .system)
}
