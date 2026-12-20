import Foundation

struct WorkspaceUIState: Codable, Sendable {
    var showSidebar = true
    var showInspector = true
    var showsFolderTree = false
    var search = ""
    var layoutPage = 0
    var sidebarSizing = DatasetSidebarSizing()
}

struct SavedWorkspacePreset: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var document: ComparisonSessionDocument
}

enum WorkspacePresetStore {
    static let key = "workspace.namedPresets"
    static func load(from defaults: UserDefaults? = .standard) -> [SavedWorkspacePreset] {
        guard let data = defaults?.data(forKey: key),
              let presets = try? JSONDecoder().decode([SavedWorkspacePreset].self, from: data) else { return [] }
        return presets
    }
    static func save(_ presets: [SavedWorkspacePreset], to defaults: UserDefaults? = .standard) throws {
        let data = try JSONEncoder().encode(presets)
        defaults?.set(data, forKey: key)
    }
}
