import Foundation

/// Mirrors only live LRU entries so the UI can use fresh prefetched pixels synchronously.
/// The lock is never held across file I/O, decoding, rendering or an await.
final class FreshImageSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: LoadedImageCache.Entry] = [:]

    func replace(with entries: [String: LoadedImageCache.Entry]) {
        lock.lock()
        self.entries = entries
        lock.unlock()
    }

    func image(at path: String, now: TimeInterval, validationInterval: TimeInterval) -> LoadedImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[path], now - entry.validatedAt < validationInterval else { return nil }
        return entry.result.image
    }
}
