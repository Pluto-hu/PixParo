import Foundation
import os.log

struct DatasetSourceListing: Sendable {
    var root: URL
    var names: [String]
    var issues: [String] = []
    var offline = false
}

struct DatasetIndexProgress: Sendable {
    var result: DatasetScanResult
    var indexedSourceIDs: Set<UUID>
}

struct DatasetIndexStatistics: Sendable {
    var directoryScans = 0
    var cacheHits = 0
}

/// Session-local filename indices. Refresh invalidates them; UI rearrangements do not.
actor DatasetIndexCache {
    struct Key: Hashable {
        let path: String
        let files: [String]?
        let recursive: Bool
        init(_ source: DatasetSource, recursive: Bool) {
            path = URL(fileURLWithPath: source.path).standardizedFileURL.path
            files = source.files
            self.recursive = recursive
        }
    }
    private var cache: [Key: DatasetSourceListing] = [:]
    private var generation = UUID()
    private(set) var statistics = DatasetIndexStatistics()
    private let reader: @Sendable (DatasetSource, Bool) async throws -> DatasetSourceListing
    private static let logger = Logger(subsystem: "com.samplestride.app", category: "dataset-index")

    init(reader: @escaping @Sendable (DatasetSource, Bool) async throws -> DatasetSourceListing = { source, recursive in
        let worker = Task.detached(priority: .userInitiated) { try DatasetScanner.list(source, recursive: recursive) }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }) { self.reader = reader }

    func scan(_ config: DatasetConfiguration, force: Bool, preferred: [UUID] = [],
              progress: @escaping @Sendable (DatasetIndexProgress) async -> Void) async throws -> DatasetIndexProgress {
        try Task.checkCancellation()
        generation = UUID()
        if force { cache.removeAll() }
        let epoch = generation
        let sources = config.activeSources
        // Keep hidden sources warm, but release listings for removed/relocated sources.
        let retained = Set(config.sources.map { Key($0, recursive: config.recursive) })
        cache = cache.filter { retained.contains($0.key) }
        var listings: [UUID: DatasetSourceListing] = [:]
        for source in sources {
            if let listing = cache[Key(source, recursive: config.recursive)] {
                listings[source.id] = listing; statistics.cacheHits += 1
            }
        }
        func snapshot() throws -> DatasetIndexProgress {
            DatasetIndexProgress(result: try DatasetScanner.assemble(config, listings: listings), indexedSourceIDs: Set(listings.keys))
        }
        // Reference order must be known before provisional samples can be shown.
        let reference = sources.first?.id
        if !listings.isEmpty, reference.map({ listings[$0] != nil }) ?? true { try Task.checkCancellation(); await progress(try snapshot()) }
        let priorities = Dictionary(uniqueKeysWithValues: preferred.enumerated().map { ($0.element, $0.offset) })
        let pending = sources.filter { listings[$0.id] == nil }.enumerated().sorted { left, right in
            func rank(_ source: DatasetSource, _ index: Int) -> Int {
                if source.id == reference { return -1 }
                return priorities[source.id] ?? (preferred.count + index)
            }
            return rank(left.element, left.offset) < rank(right.element, right.offset)
        }.map(\.element)
        for source in pending {
            try Task.checkCancellation()
            let started = ProcessInfo.processInfo.systemUptime
            let listing = try await reader(source, config.recursive)
            try Task.checkCancellation()
            guard generation == epoch else { throw CancellationError() }
            cache[Key(source, recursive: config.recursive)] = listing
            listings[source.id] = listing
            statistics.directoryScans += 1
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            Self.logger.info("Indexed source \(source.name, privacy: .public): \(listing.names.count) files, \(elapsed) seconds")
            if listings.count < sources.count { await progress(try snapshot()) }
        }
        try Task.checkCancellation()
        return try snapshot()
    }
}
