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
    func openAutomatic() { chooseDirectories(auto: true, sequential: false) }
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
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url,
              let index = configuration.sources.firstIndex(where: { $0.id == source.id }) else { return }
        configuration.sources[index].path = url.path
        rescan()
    }

    func remove(_ source: DatasetSource) {
        configuration.sources.removeAll { $0.id == source.id }
        if !isActive { close() } else { rescan() }
    }

    func move(_ source: DatasetSource, offset: Int) {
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
        search = ""
        showSidebar = true
        rescan()
    }

    func rescan() {
        stop()
        scanTask?.cancel()
        scanRevision = UUID()
        indexRevision = UUID()
        let revision = scanRevision
        let config = configuration
        isScanning = true
        samples = []
        counts = [:]
        issues = []
        onSelection?() // Immediately invalidate the previous sample and its pending renders.
        scanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try DatasetScanner.scan(config) }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard let self, !Task.isCancelled, self.scanRevision == revision else { return }
                self.samples = result.samples
                self.counts = result.counts
                self.issues = result.issues
                self.position = config.currentKey.flatMap { key in result.samples.firstIndex(where: { $0.id == key }) } ?? 0
                self.configuration.currentKey = self.current?.id
                self.isScanning = false
                self.onSelection?()
            } catch {
                guard let self, !Task.isCancelled, self.scanRevision == revision else { return }
                self.isScanning = false
                self.errorMessage = error.localizedDescription
                self.onSelection?()
            }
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
        configuration = DatasetConfiguration()
        samples = []; counts = [:]; issues = []; position = 0; search = ""; isScanning = false
        onSelection?()
    }
}
