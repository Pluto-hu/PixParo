import CoreGraphics
import Foundation
import Testing
@testable import SampleStride

private func imageResult(_ url: URL, version: Int = 1) -> ImageReadResult {
    let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let image = LoadedImage(url: url, cgImage: context.makeImage()!, metadata: ImageMetadata(
        fileName: url.lastPathComponent, fileType: "png", pixelWidth: 4, pixelHeight: 4,
        fileSizeBytes: Int64(version), colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    return ImageReadResult(image: image, signature: ImageFileSignature(byteCount: Int64(version), modified: nil))
}

private actor TestImageReader {
    var reads = 0
    var active = 0
    var peak = 0
    var version = 1
    var delay: Duration = .zero
    func setVersion(_ value: Int) { version = value }
    func setDelay(_ value: Duration) { delay = value }
    func read(_ url: URL) async throws -> ImageReadResult {
        reads += 1; active += 1; peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: delay)
        return imageResult(url, version: version)
    }
}

@Test func freshImageCacheReusesPixelsAndMetadataWithoutFilesystemAccess() async throws {
    let reader = TestImageReader()
    let loader = ImageLoader(reader: { try await reader.read($0) }, signatureReader: { _ in
        Issue.record("Fresh cache hit must not stat the file")
        throw CocoaError(.fileReadNoSuchFile)
    })
    let url = URL(fileURLWithPath: "/nonexistent/remote.png")
    let first = try await loader.loadImage(from: url)
    let second = try await loader.loadImage(from: url)
    #expect(first.cgImage === second.cgImage)
    #expect(second.metadata.fileSizeBytes == 1)
    #expect(await reader.reads == 1)
    #expect(await loader.statistics.cacheHits == 1)
}

@Test func explicitReloadAndExpiredSignatureDetectChangedFiles() async throws {
    let reader = TestImageReader()
    let loader = ImageLoader(validationInterval: 0, reader: { try await reader.read($0) }, signatureReader: { _ in
        ImageFileSignature(byteCount: 2, modified: nil)
    })
    let url = URL(fileURLWithPath: "/tmp/change.png")
    _ = try await loader.loadImage(from: url)
    await reader.setVersion(2)
    let changed = try await loader.loadImage(from: url)
    let unchanged = try await loader.loadImage(from: url)
    #expect(changed.metadata.fileSizeBytes == 2)
    #expect(changed.cgImage === unchanged.cgImage)
    #expect(await reader.reads == 2)
    await reader.setVersion(3)
    #expect(try await loader.loadImage(from: url, policy: .reload).metadata.fileSizeBytes == 3)
    #expect(await reader.reads == 3)
}

@Test func cacheEvictsLeastRecentlyUsedPixelsWithinBudgetAndPinsCurrentGroup() {
    var cache = LoadedImageCache(byteLimit: 128)
    func result(_ name: String) -> ImageReadResult { imageResult(URL(fileURLWithPath: "/tmp/" + name)) }
    cache.insert(result("a"), path: "a", validatedAt: 0)
    cache.insert(result("b"), path: "b", validatedAt: 0)
    _ = cache.get("a")
    cache.insert(result("c"), path: "c", validatedAt: 0)
    #expect(cache.get("b") == nil)
    #expect(cache.residentBytes == 128)
    cache.protectedPaths = ["a"]
    cache.insert(result("d"), path: "d", validatedAt: 0)
    #expect(cache.get("a") != nil)
    #expect(cache.get("c") == nil)
    #expect(!cache.canPrefetch(estimatedCost: 65))
    #expect(cache.evictions == 2)
}

@Test func concurrentRequestsCoalesceAndBoundReadConcurrency() async throws {
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(40))
    let loader = ImageLoader(concurrentLoads: 2, reader: { try await reader.read($0) })
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<12 {
            group.addTask { _ = try await loader.loadImage(from: URL(fileURLWithPath: "/tmp/\(index % 4).png")) }
        }
        try await group.waitForAll()
    }
    #expect(await reader.reads == 4)
    #expect(await reader.peak == 2)
    #expect(await loader.statistics.coalesced == 8)
}

@Test func prefetchWarmsNextSampleWithoutEvictingDisplayedImage() async throws {
    let reader = TestImageReader()
    let loader = ImageLoader(byteLimit: 128, reader: { try await reader.read($0) })
    let current = URL(fileURLWithPath: "/tmp/current.png"), next = URL(fileURLWithPath: "/tmp/next.png")
    let first = try await loader.loadImage(from: current)
    await loader.setWorkingSet([current])
    await loader.prefetch([next, URL(fileURLWithPath: "/tmp/too-far.png")], estimatedImageBytes: 64)
    let count = await reader.reads
    _ = try await loader.loadImage(from: next)
    let retained = try await loader.loadImage(from: current)
    #expect(await reader.reads == count)
    #expect(retained.cgImage === first.cgImage)
    #expect(count == 2)
}

@Test func clearRejectsPendingResultsSoRefreshCannotResurrectOldPixels() async throws {
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(100))
    let loader = ImageLoader(reader: { try await reader.read($0) })
    let url = URL(fileURLWithPath: "/tmp/pending.png")
    let old = Task { try await loader.loadImage(from: url) }
    for _ in 0..<100 {
        if await reader.reads > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    await loader.clear()
    await reader.setVersion(2)
    do { _ = try await old.value; Issue.record("Invalidated read must not succeed") } catch {}
    #expect(try await loader.loadImage(from: url).metadata.fileSizeBytes == 2)
}

@Test @MainActor func navigationKeepsOldGroupUntilCommitAndRefreshInvalidatesCache() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["1.png", "2.png", "3.png"] { try Data().write(to: root.appendingPathComponent(name)) }
    let reader = TestImageReader()
    let loader = ImageLoader(byteLimit: 64, reader: { url in
        if url.lastPathComponent == "2.png" { try await Task.sleep(for: .milliseconds(200)) }
        return try await reader.read(url)
    })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil)
    store.dataset.restore(DatasetConfiguration(sources: [DatasetSource(name: "Source", path: root.path)]))
    for _ in 0..<400 {
        if store.displayedSampleName == "1.png" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.displayedSampleName == "1.png")
    let first = try #require(store.panes[0].loadedImage)
    store.dataset.go(to: 1)
    #expect(store.isDatasetLoading)
    #expect(store.panes[0].loadedImage?.cgImage === first.cgImage)
    #expect(store.displayedSampleName == "1.png")
    store.dataset.go(to: 2)
    for _ in 0..<400 {
        if store.displayedSampleName == "3.png" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    try await Task.sleep(for: .milliseconds(250))
    #expect(store.displayedSampleName == "3.png")
    #expect(store.panes[0].loadedImage?.url.lastPathComponent == "3.png")
    await reader.setVersion(2)
    store.dataset.rescan()
    for _ in 0..<400 {
        if !store.isDatasetLoading && !store.dataset.isScanning { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.panes[0].loadedImage?.metadata.fileSizeBytes == 2)
    store.dataset.close()
    #expect(store.panes.allSatisfy { $0.loadedImage == nil })
}

@Test func speculativeLoadsRemainSerialAcrossCancelledPrefetchBatches() async throws {
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(40))
    let loader = ImageLoader(reader: { try await reader.read($0) })
    let batch = Task { await loader.prefetch([URL(fileURLWithPath: "/tmp/spec-a.png")], estimatedImageBytes: 64) }
    for _ in 0..<100 {
        if await reader.reads > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    batch.cancel()
    await loader.prefetch([URL(fileURLWithPath: "/tmp/spec-b.png")], estimatedImageBytes: 64)
    await batch.value
    #expect(await reader.peak == 1)
    #expect(await reader.reads == 2)
}

@Test func cancelledGateWaitersReleaseTheirPlaceAndErrorsReleasePermits() async throws {
    let gate = ImageLoadGate(limit: 1)
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(100))
    let first = Task { try await gate.run(priority: .foreground) { try await reader.read(URL(fileURLWithPath: "/tmp/first.png")) } }
    for _ in 0..<100 {
        if await reader.reads > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    let cancelled = Task { try await gate.run(priority: .prefetch) { 99 } }
    try await Task.sleep(for: .milliseconds(5))
    cancelled.cancel()
    do { _ = try await cancelled.value; Issue.record("Cancelled gate waiter must throw") } catch {}
    _ = try await first.value
    do {
        let _: Int = try await gate.run(priority: .foreground) { throw CocoaError(.fileReadNoSuchFile) }
        Issue.record("Operation must throw")
    } catch {}
    let value = try await gate.run(priority: .foreground) { 42 }
    #expect(value == 42)
}

@Test func cancellingPrefetchDoesNotCancelItsCoalescedForegroundConsumer() async throws {
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(100))
    let loader = ImageLoader(reader: { try await reader.read($0) })
    let url = URL(fileURLWithPath: "/tmp/shared.png")
    let speculative = Task { try await loader.loadImage(from: url, priority: .prefetch) }
    for _ in 0..<100 {
        if await reader.reads > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    let foreground = Task { try await loader.loadImage(from: url) }
    for _ in 0..<100 {
        if await loader.statistics.coalesced > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    speculative.cancel()
    #expect(try await foreground.value.url == url)
    do { _ = try await speculative.value; Issue.record("Cancelled consumer must throw") } catch {}
    #expect(await reader.reads == 1)
}

@Test func abandonedQueuedLoadsAreCancelledBeforeReadingFiles() async throws {
    let reader = TestImageReader()
    await reader.setDelay(.milliseconds(100))
    let loader = ImageLoader(concurrentLoads: 1, reader: { try await reader.read($0) })
    let first = Task { try await loader.loadImage(from: URL(fileURLWithPath: "/tmp/first.png")) }
    for _ in 0..<100 {
        if await reader.reads > 0 { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    let abandoned = Task { try await loader.loadImage(from: URL(fileURLWithPath: "/tmp/abandoned.png")) }
    try await Task.sleep(for: .milliseconds(10))
    abandoned.cancel()
    let latest = Task { try await loader.loadImage(from: URL(fileURLWithPath: "/tmp/latest.png")) }
    _ = try await first.value
    _ = try await latest.value
    do { _ = try await abandoned.value; Issue.record("Abandoned request must throw") } catch {}
    #expect(await reader.reads == 2)
}
