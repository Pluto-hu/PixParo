import AppKit
import Observation
import UniformTypeIdentifiers

@Observable @MainActor
final class DatasetBrowser {
    var configuration = DatasetConfiguration() {
        didSet { onConfiguration?() }
    }
    private(set) var samples: [DatasetSample] = []
    private(set) var counts: [UUID: Int] = [:]
    private(set) var issues: [String] = []
    private(set) var isScanning = false
    private(set) var isPlaying = false
    private(set) var position = 0
    private(set) var indexRevision = UUID()
    var search = ""
    var showSidebar = true
    var errorMessage: String?
    var importDraft: DatasetImportDraft?
    var datasetSearch = ""
    var transitionNotice: String?
    private(set) var sourceAvailability: [UUID: DatasetSourceAvailability] = [:]
    @ObservationIgnored private var discoveryTask: Task<Void, Never>?
    @ObservationIgnored private var discoveryRevision = UUID()
    @ObservationIgnored private var indexCache: [Data: (DatasetScanResult, Date)] = [:]
    @ObservationIgnored var canAdvance: (@MainActor () -> Bool)?
    @ObservationIgnored var onConfiguration: (@MainActor () -> Void)?
    @ObservationIgnored private var direction = 1
    @ObservationIgnored var onSelection: (@MainActor () -> Void)?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var playbackTask: Task<Void, Never>?
    @ObservationIgnored private var scanRevision = UUID()

    var isActive: Bool { !configuration.sources.isEmpty }
    var current: DatasetSample? { samples.indices.contains(position) ? samples[position] : nil }
    var filteredSamples: [DatasetSample] {
        search.isEmpty ? samples : samples.filter { $0.name.localizedStandardContains(search) }
    }

    func openSequential() { chooseDirectories(auto: false, sequential: true) }
    func openAutomatic() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.message = L10n.string("dataset.collection.choose_root")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importDraft = DatasetImportDraft(rootPath: url.path)
    }

    func manageCollection() {
        guard let collection = configuration.collection else { return }
        importDraft = DatasetImportDraft(rootPath: collection.rootPath, previous: collection)
    }
    func openManual() { chooseDirectories(auto: false, sequential: false) }

    private func chooseDirectories(auto: Bool, sequential: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = !auto && !sequential
        panel.message = L10n.string(auto ? "dataset.choose_parent" : "dataset.choose_sources")
        guard panel.runModal() == .OK else { return }
        do {
            var urls = panel.urls
            if auto, let parent = urls.first {
                urls = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]).filter {
                    try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                }.sorted { DatasetScanner.naturalOrder($0.lastPathComponent, $1.lastPathComponent) }
            }
            guard !urls.isEmpty else { throw DatasetError.invalidList(L10n.string("dataset.no_sources")) }
            guard urls.count <= 6 else { throw DatasetError.invalidList(L10n.string("dataset.max_sources")) }
            var config = DatasetConfiguration()
            config.sources = urls.map { DatasetSource(name: $0.lastPathComponent, path: $0.path) }
            config.serial = sequential
            restore(config)
        } catch { errorMessage = error.localizedDescription }
    }

    func openFileList() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var config = DatasetConfiguration()
            config.sources = [try DatasetScanner.readFileList(url)]
            restore(config)
        } catch { errorMessage = error.localizedDescription }
    }

    func addSources() {
        if configuration.collection != nil { manageCollection(); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let known = Set(configuration.sources.map(\.path))
        let urls = panel.urls.filter { !known.contains($0.path) }
        guard configuration.sources.count + urls.count <= 6 else { errorMessage = L10n.string("dataset.max_sources"); return }
        configuration.sources += urls.map { DatasetSource(name: $0.lastPathComponent, path: $0.path) }
        rescan()
    }

    func relocate(_ source: DatasetSource) {
        if configuration.collection != nil {
            mapCurrentFolder(source.id); return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url,
              let index = configuration.sources.firstIndex(where: { $0.id == source.id }) else { return }
        configuration.sources[index].path = url.path
        rescan()
    }

    func remove(_ source: DatasetSource) {
        if configuration.collection != nil { setMethodEnabled(source.id, enabled: false); return }
        configuration.sources.removeAll { $0.id == source.id }
        if !isActive { close() } else { rescan() }
    }

    func move(_ source: DatasetSource, offset: Int) {
        if var collection = configuration.collection,
           let from = collection.methods.firstIndex(where: { $0.id == source.id }) {
            let to = from + offset
            guard collection.methods.indices.contains(to) else { return }
            collection.methods.swapAt(from, to)
            applyCollection(collection); return
        }
        guard let from = configuration.sources.firstIndex(where: { $0.id == source.id }) else { return }
        let to = from + offset
        guard configuration.sources.indices.contains(to) else { return }
        configuration.sources.swapAt(from, to)
        rescan()
    }

    func restore(_ config: DatasetConfiguration) {
        guard config.sources.count <= 6, Set(config.sources.map(\.id)).count == config.sources.count else {
            errorMessage = L10n.string("dataset.invalid_workspace"); return
        }
        configuration = config
        configuration.viewports = config.viewports ?? Array(repeating: ViewportState(), count: 6)
        configuration.interval = min(max(config.interval.isFinite ? config.interval : 1, 0.1), 60)
        search = ""; datasetSearch = ""; transitionNotice = nil
        showSidebar = true
        indexCache.removeAll()
        rescan()
    }

    func rescan() {
        discoveryTask?.cancel(); discoveryTask = nil
        discoveryRevision = UUID()
        indexRevision = UUID()
        indexCache.removeAll()
        guard let collection = configuration.collection else { scanCurrent(); return }
        stop(); scanTask?.cancel(); scanRevision = UUID()
        isScanning = true; samples = []; sourceAvailability = [:]
        onSelection?()
        let revision = discoveryRevision
        discoveryTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try DatasetCollectionScanner.discover(rootPath: collection.rootPath, organization: collection.organization, previous: collection)
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard let self, !Task.isCancelled, self.discoveryRevision == revision else { return }
                self.applyCollection(result)
            } catch {
                guard let self, !Task.isCancelled, self.discoveryRevision == revision else { return }
                self.isScanning = false; self.errorMessage = error.localizedDescription; self.onSelection?()
            }
        }
    }

    private struct IndexRequest: Codable {
        let sources: [DatasetSource]
        let matching: DatasetMatchMode
        let recursive: Bool
        let ignoreExtension: Bool
        let reference: UUID?
        let dataset: String?
    }
    private func cacheKey(_ config: DatasetConfiguration) -> Data? {
        guard config.collection != nil else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(IndexRequest(sources: config.sources, matching: config.matching, recursive: config.recursive,
            ignoreExtension: config.ignoreExtension, reference: config.referenceSourceID, dataset: config.selectedDatasetID))
    }

    private func scanCurrent() {
        stop(); scanTask?.cancel()
        scanRevision = UUID()
        let revision = scanRevision, config = configuration
        isScanning = true; samples = []; counts = [:]; sourceAvailability = [:]
        issues = config.collection?.issues ?? []
        onSelection?()
        let key = cacheKey(config)
        if let key, let (result, date) = indexCache[key], Date().timeIntervalSince(date) < 30 {
            finishScan(result, config: config); return
        }
        scanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try DatasetScanner.scan(config) }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard let self, !Task.isCancelled, self.scanRevision == revision else { return }
                if let key {
                    if self.indexCache.count >= 12, let oldest = self.indexCache.min(by: { $0.value.1 < $1.value.1 })?.key { self.indexCache.removeValue(forKey: oldest) }
                    self.indexCache[key] = (result, Date())
                }
                self.finishScan(result, config: config)
            } catch {
                guard let self, !Task.isCancelled, self.scanRevision == revision else { return }
                self.isScanning = false
                self.errorMessage = error.localizedDescription
                self.onSelection?()
            }
        }
    }

    private func finishScan(_ result: DatasetScanResult, config: DatasetConfiguration) {
        samples = result.samples; counts = result.counts; sourceAvailability = result.availability
        issues = (config.collection?.issues ?? []) + result.issues
        position = config.currentKey.flatMap { key in result.samples.firstIndex(where: { $0.id == key }) } ?? 0
        configuration.currentKey = current?.id
        isScanning = false
        onSelection?()
    }

    var visibleDatasets: [DatasetGroup] {
        configuration.collection?.visibleDatasets(commonOnly: configuration.commonDatasetsOnly ?? false).filter {
            datasetSearch.isEmpty || $0.name.localizedStandardContains(datasetSearch)
        } ?? []
    }
    var selectedDatasetName: String? { configuration.collection?.datasets.first { $0.id == configuration.selectedDatasetID }?.name }
    var referenceUnavailable: Bool {
        guard configuration.matching == .reference, let source = configuration.sources.first(where: { $0.id == configuration.referenceSourceID }) ?? configuration.sources.first else { return false }
        return (sourceAvailability[source.id] ?? source.availability ?? .ready) != .ready
    }
    private func rememberPosition() {
        if let dataset = configuration.selectedDatasetID, let key = configuration.currentKey { configuration.datasetPositions?[dataset] = key }
    }

    func applyCollection(_ collection: DatasetCollection) {
        guard !collection.selectedMethods.isEmpty, collection.selectedMethods.count <= 6,
              Set(collection.methods.map(\.id)).count == collection.methods.count else {
            isScanning = false; errorMessage = L10n.string("dataset.collection.select_methods"); return
        }
        discoveryTask?.cancel(); discoveryTask = nil; discoveryRevision = UUID()
        rememberPosition()
        let previous = configuration.collection
        let sharedMethods = Set(previous?.methods.map(\.id) ?? []).intersection(collection.methods.map(\.id))
        let same = previous?.organization == collection.organization
            && (previous?.rootPath == collection.rootPath || !sharedMethods.isEmpty)
        if previous?.rootPath != collection.rootPath { indexCache.removeAll(); indexRevision = UUID() }
        if !same {
            configuration.currentKey = nil; configuration.selectedDatasetID = nil
            configuration.datasetPositions = [:]; configuration.matching = .union; configuration.commonDatasetsOnly = false
            indexCache.removeAll(); indexRevision = UUID()
        }
        configuration.collection = collection
        configuration.serial = false
        configuration.datasetPositions = configuration.datasetPositions ?? [:]
        rebuildSources()
        importDraft = nil
        scanCurrent()
    }

    private func rebuildSources() {
        guard let collection = configuration.collection else { return }
        let visible = collection.visibleDatasets(commonOnly: configuration.commonDatasetsOnly ?? false)
        let old = configuration.selectedDatasetID
        let next = visible.first(where: { $0.id == old })?.id ?? visible.first?.id
        if old != next {
            configuration.currentKey = next.flatMap { configuration.datasetPositions?[$0] }
            if old != nil { transitionNotice = L10n.string(next == nil ? "dataset.collection.no_matching_datasets" : "dataset.collection.changed_selection") }
        }
        configuration.selectedDatasetID = next
        configuration.sources = collection.sources(for: next)
        if !configuration.sources.contains(where: { $0.id == configuration.referenceSourceID }) {
            configuration.referenceSourceID = configuration.sources.first?.id
        }
    }

    func selectDataset(_ id: String) {
        guard !isDiscoveringCollection, id != configuration.selectedDatasetID,
              configuration.collection?.visibleDatasets(commonOnly: configuration.commonDatasetsOnly ?? false).contains(where: { $0.id == id }) == true else { return }
        rememberPosition()
        configuration.selectedDatasetID = id
        configuration.currentKey = configuration.datasetPositions?[id]
        search = ""; transitionNotice = nil
        rebuildSources(); scanCurrent()
    }
    var isDiscoveringCollection: Bool { isScanning && samples.isEmpty && discoveryTask != nil }

    func setCommonDatasetsOnly(_ common: Bool) {
        rememberPosition(); configuration.commonDatasetsOnly = common
        rebuildSources(); scanCurrent()
    }
    func setMethodEnabled(_ id: UUID, enabled: Bool) {
        guard var collection = configuration.collection,
              let index = collection.methods.firstIndex(where: { $0.id == id }) else { return }
        if enabled && collection.selectedMethods.count >= 6 || !enabled && collection.selectedMethods.count <= 1 { return }
        collection.methods[index].enabled = enabled
        applyCollection(collection)
    }
    func reindexCurrent() { scanCurrent() }

    func mapCurrentFolder(_ methodID: UUID) {
        guard var collection = configuration.collection, let group = collection.datasets.firstIndex(where: { $0.id == configuration.selectedDatasetID }) else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.message = L10n.string("dataset.collection.map_folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        collection.datasets[group].overrides[methodID] = url.path
        applyCollection(collection)
    }

    func missingReason(for source: DatasetSource, sample: String? = nil) -> String {
        switch sourceAvailability[source.id] ?? source.availability ?? .ready {
        case .offline: return L10n.string("dataset.offline")
        case .missingDataset:
            guard let name = selectedDatasetName else { return L10n.string("dataset.collection.no_matching_datasets") }
            return L10n.string("dataset.collection.missing_dataset", name)
        case .ready:
            if referenceUnavailable { return L10n.string("dataset.collection.reference_unavailable") }
            return sample.map { L10n.string("dataset.missing", $0) } ?? L10n.string("dataset.no_samples")
        }
    }

    func select(_ key: String) {
        guard let index = samples.firstIndex(where: { $0.id == key }) else { return }
        go(to: index)
    }

    func go(to index: Int) {
        guard !isScanning, samples.indices.contains(index) else { return }
        position = index
        configuration.currentKey = current?.id
        onSelection?()
    }

    func step(_ delta: Int) { direction = delta < 0 ? -1 : 1; go(to: position + delta) }

    func togglePlayback() {
        if isPlaying { stop(); return }
        guard !isScanning, !samples.isEmpty else { return }
        if direction > 0 && position == samples.count - 1 { go(to: 0) }
        if direction < 0 && position == 0 { go(to: samples.count - 1) }
        isPlaying = true
        playbackTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let seconds = min(max(self.configuration.interval.isFinite ? self.configuration.interval : 1, 0.1), 60)
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard !Task.isCancelled else { return }
                if self.canAdvance?() == false { continue }
                let next = self.position + self.direction
                guard self.samples.indices.contains(next) else { self.stop(); return }
                self.go(to: next)
            }
        }
    }

    func stop() { playbackTask?.cancel(); playbackTask = nil; isPlaying = false }

    func close() {
        stop()
        scanTask?.cancel()
        scanRevision = UUID()
        indexRevision = UUID()
        discoveryTask?.cancel(); discoveryTask = nil; discoveryRevision = UUID()
        indexCache.removeAll(); sourceAvailability = [:]; importDraft = nil; datasetSearch = ""; transitionNotice = nil
        configuration = DatasetConfiguration()
        samples = []; counts = [:]; issues = []; position = 0; search = ""; isScanning = false
        onSelection?()
    }
}
