import AppKit
import Observation

@Observable @MainActor
final class DatasetImportDraft: Identifiable {
    let id = UUID()
    private(set) var rootPath: String
    var organization: DatasetOrganization { didSet { if organization != oldValue { reload() } } }
    private(set) var collection: DatasetCollection?
    private(set) var isScanning = false
    private(set) var error: String?
    @ObservationIgnored private var previous: DatasetCollection?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()

    init(rootPath: String, previous: DatasetCollection? = nil) {
        self.rootPath = rootPath; self.previous = previous
        organization = previous?.organization ?? .methodFirst
        reload()
    }
    var selectedCount: Int { collection?.selectedMethods.count ?? 0 }
    var canApply: Bool {
        guard let collection else { return false }
        return !isScanning && !collection.rootUnavailable && (1...6).contains(selectedCount)
            && collection.datasets.contains { $0.included && collection.coverage(of: $0) > 0 }
    }
    func cancel() { task?.cancel(); revision = UUID() }
    func reload() {
        task?.cancel(); revision = UUID()
        let token = revision, root = rootPath, structure = organization
        let saved = collection ?? previous
        collection = nil; error = nil; isScanning = true
        task = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try DatasetCollectionScanner.discover(rootPath: root, organization: structure, previous: saved)
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard let self, !Task.isCancelled, self.revision == token else { return }
                self.collection = result; self.previous = result; self.isScanning = false
            } catch {
                guard let self, !Task.isCancelled, self.revision == token else { return }
                self.error = error.localizedDescription; self.isScanning = false
            }
        }
    }
    func chooseRoot() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = L10n.string("dataset.collection.choose_root")
        guard panel.runModal() == .OK, let root = panel.url else { return }
        rootPath = root.path; reload()
    }
    func setMethod(_ id: UUID, enabled: Bool) {
        guard let index = collection?.methods.firstIndex(where: { $0.id == id }), !enabled || selectedCount < 6 else { return }
        collection?.methods[index].enabled = enabled
    }
    func moveMethod(_ id: UUID, offset: Int) {
        guard let from = collection?.methods.firstIndex(where: { $0.id == id }), let collection,
              collection.methods.indices.contains(from + offset) else { return }
        self.collection?.methods.swapAt(from, from + offset)
    }
    func includeDataset(_ id: String, included: Bool) {
        guard let index = collection?.datasets.firstIndex(where: { $0.id == id }) else { return }
        collection?.datasets[index].included = included
    }
    func mapFolder(datasetID: String, methodID: UUID) {
        guard let index = collection?.datasets.firstIndex(where: { $0.id == datasetID }) else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = L10n.string("dataset.collection.map_folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        collection?.datasets[index].overrides[methodID] = url.path
    }
    func resetMapping(datasetID: String, methodID: UUID) {
        guard let index = collection?.datasets.firstIndex(where: { $0.id == datasetID }) else { return }
        collection?.datasets[index].overrides.removeValue(forKey: methodID)
    }
}
