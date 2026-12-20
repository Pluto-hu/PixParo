import Foundation
import Observation
import Sparkle
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system:
            "settings.theme.system"
        case .light:
            "settings.theme.light"
        case .dark:
            "settings.theme.dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            nil
        case .light:
            .light
        case .dark:
            .dark
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english
    case chinese
    case french
    case german
    case italian
    case japanese
    case korean
    case portuguese
    case spanish

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system:
            "settings.language.system"
        case .english:
            "settings.language.english"
        case .chinese:
            "settings.language.chinese"
        case .french:
            "settings.language.french"
        case .german:
            "settings.language.german"
        case .italian:
            "settings.language.italian"
        case .japanese:
            "settings.language.japanese"
        case .korean:
            "settings.language.korean"
        case .portuguese:
            "settings.language.portuguese"
        case .spanish:
            "settings.language.spanish"
        }
    }

    static let quickChoices: [AppLanguage] = [.system, .chinese, .english]

    var selectionTitle: String {
        switch self {
        case .english: "English"
        case .chinese: "简体中文"
        default: L10n.string(titleKey)
        }
    }

    var locale: Locale {
        switch self {
        case .system:
            .autoupdatingCurrent
        case .english:
            Locale(identifier: "en")
        case .chinese:
            Locale(identifier: "zh-Hans")
        case .french:
            Locale(identifier: "fr")
        case .german:
            Locale(identifier: "de")
        case .italian:
            Locale(identifier: "it")
        case .japanese:
            Locale(identifier: "ja")
        case .korean:
            Locale(identifier: "ko")
        case .portuguese:
            Locale(identifier: "pt")
        case .spanish:
            Locale(identifier: "es")
        }
    }

    var resourceLocalizationIdentifier: String? {
        switch self {
        case .system:
            nil
        case .english:
            "en"
        case .chinese:
            "zh-Hans"
        case .french:
            "fr"
        case .german:
            "de"
        case .italian:
            "it"
        case .japanese:
            "ja"
        case .korean:
            "ko"
        case .portuguese:
            "pt"
        case .spanish:
            "es"
        }
    }

    var bundleLanguagePreferences: [String]? {
        switch self {
        case .system:
            nil
        case .english:
            ["en"]
        case .chinese:
            ["zh-Hans", "zh_CN", "zh"]
        case .french:
            ["fr"]
        case .german:
            ["de"]
        case .italian:
            ["it"]
        case .japanese:
            ["ja"]
        case .korean:
            ["ko"]
        case .portuguese:
            ["pt-PT", "pt-BR", "pt"]
        case .spanish:
            ["es"]
        }
    }

    static let mainBundleLocalizations = [
        "en",
        "zh-Hans",
        "fr",
        "de",
        "it",
        "ja",
        "ko",
        "pt-PT",
        "pt-BR",
        "es"
    ]
}

@Observable
@MainActor
final class AppSettingsController {
    var theme: AppTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: Self.themeKey)
        }
    }

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Self.languageKey)
            Self.applyBundleLanguagePreference(language, defaults: defaults)
        }
    }

    private(set) var autoUpdateEnabled = false
    private(set) var canManageAutoUpdate = false
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private let defaults: UserDefaults
    private weak var updater: SPUUpdater?
    private var canCheckObservation: NSKeyValueObservation?
    private var automaticChecksObservation: NSKeyValueObservation?

    init(updater: SPUUpdater?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AppTheme(rawValue: defaults.string(forKey: Self.themeKey) ?? "") ?? .system
        language = AppLanguage(rawValue: defaults.string(forKey: Self.languageKey) ?? "") ?? .system
        Self.applyBundleLanguagePreference(language, defaults: defaults)

        connectToUpdater(updater)
    }

    var colorScheme: ColorScheme? {
        theme.colorScheme
    }

    var locale: Locale {
        language.locale
    }

    func setAutoUpdateEnabled(_ enabled: Bool) {
        guard let updater else {
            autoUpdateEnabled = false
            return
        }

        updater.automaticallyChecksForUpdates = enabled
        autoUpdateEnabled = updater.automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        updater?.checkForUpdates()
    }

    func attachUpdater(_ updater: SPUUpdater?) {
        connectToUpdater(updater)
    }

    private func connectToUpdater(_ updater: SPUUpdater?) {
        self.updater = updater
        canCheckObservation = nil
        automaticChecksObservation = nil

        guard let updater else {
            autoUpdateEnabled = false
            canManageAutoUpdate = false
            canCheckForUpdates = false
            return
        }

        autoUpdateEnabled = updater.automaticallyChecksForUpdates
        canManageAutoUpdate = true
        canCheckForUpdates = updater.canCheckForUpdates

        automaticChecksObservation = updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            Task { @MainActor in
                self?.autoUpdateEnabled = updater.automaticallyChecksForUpdates
            }
        }

        canCheckObservation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            Task { @MainActor in
                self?.canCheckForUpdates = updater.canCheckForUpdates
            }
        }
    }

    private static func applyBundleLanguagePreference(_ language: AppLanguage, defaults: UserDefaults) {
        if let languages = language.bundleLanguagePreferences {
            defaults.set(languages, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }

    private static let themeKey = "app.theme"
    private static let languageKey = "app.language"
}
