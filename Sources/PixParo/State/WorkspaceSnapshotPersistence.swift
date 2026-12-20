import Foundation

struct WorkspaceSnapshot: Codable, Sendable {
    var layout: ComparisonLayout = .two
    var linkMode: LinkMode = .synced
    var dataset: DatasetConfiguration?
    var presentation: PresentationSettings?
    var panes: [PaneSessionState] = []
    var session: ComparisonSessionDocument?

    var restoredLayout: ComparisonLayout {
        ComparisonLayout.restoredLayout(layout, paneStates: panes)
    }
}

enum WorkspaceSnapshotPersistence {
    private static let storageKey = "workspace.snapshot"

    static func load(from defaults: UserDefaults? = .standard) -> WorkspaceSnapshot? {
        guard
            let data = defaults?.data(forKey: storageKey),
            let snapshot = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data)
        else {
            return nil
        }

        return snapshot.panes.isEmpty && snapshot.dataset == nil && snapshot.session == nil ? nil : snapshot
    }

    static func save(_ snapshot: WorkspaceSnapshot, to defaults: UserDefaults? = .standard) {
        guard !snapshot.panes.isEmpty || snapshot.dataset != nil || snapshot.session != nil else {
            clear(from: defaults)
            return
        }

        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }

        defaults?.set(data, forKey: storageKey)
    }

    static func clear(from defaults: UserDefaults? = .standard) {
        defaults?.removeObject(forKey: storageKey)
    }
}
