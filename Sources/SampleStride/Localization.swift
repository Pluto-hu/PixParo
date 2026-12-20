import Foundation
import SwiftUI

enum L10n {
    private static let languageKey = "app.language"

    static func string(_ key: String) -> String {
        string(key, language: selectedLanguage)
    }

    static func string(_ key: String, language: AppLanguage) -> String {
        let localized = resourceBundle(for: language)
        // Resource tables are not restricted to a key prefix: workspace presets also live in Dataset.strings.
        let tables = key.hasPrefix("dataset.") ? ["Dataset", "Localizable"] : ["Localizable", "Dataset"]
        for candidate in [localized, resourceBundle(for: .english)] {
            for table in tables {
                let value = candidate.localizedString(forKey: key, value: nil, table: table)
                if value != key { return value }
            }
        }
        return key
    }

    static func string(_ key: String, _ arguments: CVarArg...) -> String {
        let format = string(key)
        return String(format: format, locale: locale, arguments: arguments)
    }

    static func text(_ key: String) -> Text {
        Text(LocalizedStringKey(key), tableName: "Localizable", bundle: bundle)
    }

    static func key(_ key: String) -> LocalizedStringKey {
        LocalizedStringKey(key)
    }

    private static var bundle: Bundle { resourceBundle(for: selectedLanguage) }

    static func packagedResources(in mainBundle: Bundle, fallback: () -> Bundle) -> Bundle {
        if let resources = mainBundle.resourceURL?.appendingPathComponent("SampleStride_SampleStride.bundle"),
           let bundle = Bundle(url: resources) {
            return bundle
        }
        return fallback()
    }

    private static let resources = packagedResources(in: .main) { .module }

    private static func resourceBundle(for language: AppLanguage) -> Bundle {
        let identifier: String?
        if language == .system {
            // Read the system preference, independent of this app's AppleLanguages override.
            let preferences = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
            identifier = Bundle.preferredLocalizations(from: resources.localizations, forPreferences: preferences).first
        } else { identifier = language.resourceLocalizationIdentifier }
        // SwiftPM normalizes zh-Hans.lproj to zh-hans.lproj in the built bundle.
        guard let identifier,
              let path = resources.path(forResource: identifier, ofType: "lproj")
                ?? resources.path(forResource: identifier.lowercased(), ofType: "lproj"),
              let bundle = Bundle(path: path) else { return resources }
        return bundle
    }

    private static var locale: Locale { selectedLanguage.locale }

    private static var selectedLanguage: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: languageKey) ?? "") ?? .system
    }
}
