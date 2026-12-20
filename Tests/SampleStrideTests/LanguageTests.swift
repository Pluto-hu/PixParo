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

@Test func workspacePresetMenusResolveToChineseAndEnglishInsteadOfRawKeys() {
    #expect(L10n.string("workspace.presets", language: .chinese) == "工作区预设")
    #expect(L10n.string("workspace.presets", language: .english) == "Workspace presets")
    #expect(String(format: L10n.string("workspace.preset.manage", language: .chinese), "DICM") == "管理预设：DICM")
    #expect(String(format: L10n.string("workspace.preset.manage", language: .english), "DICM") == "Manage preset: DICM")
    #expect(L10n.string("workspace.preset.update", language: .chinese) == "用当前配置更新")
    #expect(L10n.string("workspace.preset.update", language: .english) == "Update from current workspace")
    #expect(L10n.string("workspace.preset.delete", language: .chinese) == "删除预设")
    #expect(L10n.string("workspace.preset.delete", language: .english) == "Delete preset")
}

@Test func allPackagedDatasetAndWorkspaceStringsResolveThroughTheRuntimeLookup() throws {
    for (language, localization) in [(AppLanguage.english, "en"), (.chinese, "zh-hans")] {
        let path = try #require(Bundle.module.path(forResource: localization, ofType: "lproj"))
        let data = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Dataset.strings"))
        let entries = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        for (key, expected) in entries {
            #expect(L10n.string(key, language: language) == expected, "Runtime localization lookup failed for \(key)")
        }
    }
}

@Test @MainActor func presetRenamePersistsItsIdentityAndDatasetConfigurationWithoutOverwritingThem() throws {
    let domain = "SampleStride.PresetRename.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = WorkspaceStore(defaults: defaults)
    store.dataset.configuration.sources = [DatasetSource(name: "Method", path: "/tmp/SampleStride-rename-fixture", alias: "Result")]
    store.dataset.configuration.ignoreExtension = true
    store.saveWorkspacePreset(name: "DICM")
    let original = try #require(store.workspacePresets.first)
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    let before = try encoder.encode(original.document)
    store.renameWorkspacePreset(original, name: "  DICM comparison  ")
    let renamed = try #require(WorkspacePresetStore.load(from: defaults).first)
    #expect(renamed.id == original.id && renamed.name == "DICM comparison")
    #expect(try encoder.encode(try #require(store.workspacePresets.first).document) == before)
    #expect(renamed.document.dataset == original.document.dataset)
    #expect(renamed.document.presentation == original.document.presentation)
    #expect(renamed.document.adjustments == original.document.adjustments)
    #expect(renamed.document.magnifier == original.document.magnifier)
    #expect(renamed.document.dataset?.sources.first?.path == "/tmp/SampleStride-rename-fixture")
    store.renameWorkspacePreset(renamed, name: " \n ")
    #expect(store.workspacePresets.first?.name == "DICM comparison")
    #expect(WorkspaceStore(defaults: defaults).workspacePresets.first?.name == "DICM comparison")
    #expect(L10n.string("workspace.preset.rename", language: .chinese) == "重命名")
    #expect(L10n.string("workspace.preset.rename", language: .english) == "Rename")
}

@Test func packagedLocalizationLoadsFromAppResourcesWithoutBuildDirectoryFallback() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SampleStride-L10n-\(UUID().uuidString).app")
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appendingPathComponent("Contents")
    let resources = contents.appendingPathComponent("Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let info: [String: Any] = ["CFBundleIdentifier": "com.samplestride.localization-test", "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
    try FileManager.default.copyItem(at: Bundle.module.bundleURL, to: resources.appendingPathComponent("SampleStride_SampleStride.bundle"))
    let app = try #require(Bundle(url: root))
    var usedFallback = false
    let found = L10n.packagedResources(in: app) { usedFallback = true; return .main }
    #expect(!usedFallback)
    #expect(found.bundleURL.lastPathComponent == "SampleStride_SampleStride.bundle")
    let chinesePath = try #require(found.path(forResource: "zh-hans", ofType: "lproj"))
    let chinese = try #require(Bundle(path: chinesePath))
    #expect(chinese.localizedString(forKey: "inspector.title", value: nil, table: "Localizable") == "检查器")
}
