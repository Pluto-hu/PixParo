import Foundation

struct ImageFileSignature: Equatable, Sendable {
    let byteCount: Int64
    let modified: Date?

    static func read(_ url: URL) throws -> Self {
        let freshURL = URL(fileURLWithPath: url.path)
        let values = try freshURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return Self(byteCount: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
    }
}

struct ImageReadResult: Sendable {
    let image: LoadedImage
    let signature: ImageFileSignature
}

enum ImageLoadPolicy: Sendable { case cached, reload }
enum ImageLoadPriority: Sendable { case foreground, prefetch }

struct ImageLoaderStatistics: Sendable {
    var cacheHits = 0
    var reads = 0
    var validations = 0
    var coalesced = 0
    var residentBytes = 0
    var entryCount = 0
    var evictions = 0
}

/// One budget for full decoded images AND metadata. No file I/O on a fresh hit.
struct LoadedImageCache {
    struct Entry: Sendable {
        let result: ImageReadResult
        let validatedAt: TimeInterval
        let cost: Int
    }
    let byteLimit: Int
    let entryLimit: Int
    private(set) var entries: [String: Entry] = [:]
    private var order: [String] = []
    private(set) var residentBytes = 0
    private(set) var evictions = 0
    var protectedPaths: Set<String> = []

    init(byteLimit: Int, entryLimit: Int = 128) {
        self.byteLimit = max(0, byteLimit)
        self.entryLimit = max(1, entryLimit)
    }

    mutating func get(_ path: String) -> Entry? {
        guard let entry = entries[path] else { return nil }
        order.removeAll { $0 == path }; order.append(path)
        return entry
    }

    func canPrefetch(estimatedCost: Int) -> Bool {
        let protectedBytes = entries.filter { protectedPaths.contains($0.key) }.values.reduce(0) { $0 + $1.cost }
        return byteLimit - protectedBytes >= max(1, estimatedCost)
    }

    mutating func insert(_ result: ImageReadResult, path: String, validatedAt: TimeInterval) {
        let cost = result.image.cgImage.bytesPerRow * result.image.cgImage.height
        guard cost <= byteLimit else { return }
        remove(path)
        while residentBytes + cost > byteLimit || entries.count >= entryLimit {
            guard let victim = order.first(where: { !protectedPaths.contains($0) }) else { return }
            remove(victim); evictions += 1
        }
        entries[path] = Entry(result: result, validatedAt: validatedAt, cost: cost)
        order.append(path); residentBytes += cost
    }

    mutating func remove(_ path: String) {
        if let old = entries.removeValue(forKey: path) { residentBytes -= old.cost }
        order.removeAll { $0 == path }
    }

    mutating func clear() {
        entries.removeAll(); order.removeAll(); protectedPaths.removeAll(); residentBytes = 0
    }
}

/// Bound blocking NFS reads and decodes. Foreground work jumps ahead of queued
/// prefetches, and cancelled waiters never consume a permit.
actor ImageLoadGate {
    private struct Waiter {
        let id: UUID
        let priority: ImageLoadPriority
        let continuation: CheckedContinuation<Void, any Error>
    }
    private let limit: Int
    private var active = 0
    private var waiters: [Waiter] = []

    init(limit: Int) { self.limit = max(1, limit) }

    func run<T: Sendable>(priority: ImageLoadPriority, operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire(priority: priority)
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire(priority: ImageLoadPriority) async throws {
        try Task.checkCancellation()
        if active < limit { active += 1; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                let waiter = Waiter(id: id, priority: priority, continuation: continuation)
                if priority == .foreground, let first = waiters.firstIndex(where: { $0.priority == .prefetch }) {
                    waiters.insert(waiter, at: first)
                } else { waiters.append(waiter) }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if !waiters.isEmpty { waiters.removeFirst().continuation.resume() }
        else { active -= 1 }
    }
}
