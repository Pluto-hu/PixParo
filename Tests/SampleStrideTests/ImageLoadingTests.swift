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

@Test @MainActor func navigationShowsNewSamplePlaceholdersAndRefreshInvalidatesCache() async throws {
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
        if store.displayedSampleName == "1.png" && store.panes[0].loadedImage != nil { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.displayedSampleName == "1.png")
    #expect(store.panes[0].loadedImage != nil)
    store.dataset.go(to: 1)
    #expect(store.isDatasetLoading)
    #expect(store.panes[0].loadedImage == nil)
    #expect(store.panes[0].loadState == .loading)
    #expect(store.displayedSampleName == "2.png")
    store.dataset.go(to: 2)
    for _ in 0..<400 {
        if store.displayedSampleName == "3.png" && store.panes[0].loadedImage != nil { break }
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
    let blockingReader = LoadingTestGate(blocked: ["first"])
    let first = Task { try await gate.run(priority: .foreground) { try await blockingReader.wait("first") } }
    defer { Task { await blockingReader.releaseAll() } }
    for _ in 0..<1000 {
        if await !blockingReader.started.isEmpty { break }
        try await Task.sleep(for: .milliseconds(2))
    }
    guard await !blockingReader.started.isEmpty else {
        Issue.record("First operation did not acquire the gate")
        return
    }
    let cancelled = Task { try await gate.run(priority: .prefetch) { 99 } }
    try await Task.sleep(for: .milliseconds(5))
    cancelled.cancel()
    do { _ = try await cancelled.value; Issue.record("Cancelled gate waiter must throw") } catch {}
    await blockingReader.release("first")
    try await first.value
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

/// Deterministic slow remote I/O: no wall-clock races and no real network access.
private actor LoadingTestGate {
    var started: [String] = []
    var blocked: Set<String>
    private var waiters: [UUID: (String, CheckedContinuation<Void, Error>)] = [:]
    init(blocked: Set<String> = []) { self.blocked = blocked }
    func wait(_ key: String) async throws {
        started.append(key)
        guard blocked.contains(key) else { return }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiters[token] = (key, continuation) }
            }
        } onCancel: { Task { await self.cancel(token) } }
    }
    private func cancel(_ token: UUID) { waiters.removeValue(forKey: token)?.1.resume(throwing: CancellationError()) }
    func release(_ key: String) {
        blocked.remove(key)
        let tokens = waiters.filter { $0.value.0 == key }.map(\.key)
        for token in tokens { waiters.removeValue(forKey: token)?.1.resume() }
    }
    func releaseAll() {
        blocked.removeAll()
        let pending = waiters.values; waiters.removeAll()
        for (_, continuation) in pending { continuation.resume() }
    }
}

@MainActor private func awaitLoadingCondition(_ condition: () -> Bool) async throws {
    for _ in 0..<500 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Loading condition did not complete")
}

private func syntheticSources(_ names: [String]) -> [DatasetSource] {
    let root = "/tmp/SampleStride-loading-\(UUID())"
    return names.map { DatasetSource(name: $0, path: root + "/" + $0) }
}

@Test @MainActor func fastImageIsDisplayedWhileAnotherImageOnTheSamePageIsStillBlocked() async throws {
    let gate = LoadingTestGate(blocked: ["B/1.png"])
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let loader = ImageLoader(reader: { url in
        try await gate.wait(url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent)
        return imageResult(url)
    })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation; Task { await gate.releaseAll() } }
    store.presentation.customGrid = false
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B"])))
    try await awaitLoadingCondition { store.panes[0].loadedImage != nil && !store.dataset.isScanning }
    #expect(store.panes[0].loadState == .ready)
    #expect(store.panes[1].loadedImage == nil && store.panes[1].loadState == .loading)
    #expect(store.isDatasetLoading && store.datasetPageCompleted == 1 && store.datasetPageTotal == 2)
    await gate.release("B/1.png")
    try await awaitLoadingCondition { !store.isDatasetLoading }
    #expect(store.panes[1].loadState == .ready && store.datasetPageCompleted == 2)
    store.dataset.close()
}

@Test @MainActor func currentPageLoadsLazilyAndSwitchingPagesCancelsUnneededReads() async throws {
    let gate = LoadingTestGate(blocked: ["C/1.png"])
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let loader = ImageLoader(reader: { url in
        try await gate.wait(url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent)
        return imageResult(url)
    })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation; Task { await gate.releaseAll() } }
    store.presentation.customGrid = true; store.presentation.rows = 1; store.presentation.columns = 1
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B", "C"])))
    try await awaitLoadingCondition { !store.dataset.isScanning && store.panes[0].loadedImage != nil && !store.isDatasetLoading }
    #expect(await gate.started.allSatisfy { $0 == "A/1.png" })
    #expect(store.panes[1].loadedImage == nil && store.panes[2].loadedImage == nil)
    store.layoutPage = 2
    for _ in 0..<500 {
        if await gate.started.contains("C/1.png") { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.isDatasetLoading)
    store.layoutPage = 1
    try await awaitLoadingCondition { store.panes[1].loadedImage != nil && !store.isDatasetLoading }
    #expect(store.panes[1].loadState == .ready && store.panes[2].loadedImage == nil)
    #expect(store.panes[0].loadedImage == nil)
    store.layoutPage = 0
    try await awaitLoadingCondition { store.panes[0].loadedImage != nil && !store.isDatasetLoading }
    #expect(await gate.started.filter { $0 == "A/1.png" }.count == 1)
    await gate.release("C/1.png")
    try await Task.sleep(for: .milliseconds(20))
    #expect(store.panes[2].loadedImage == nil) // A cancelled page cannot publish late pixels.
    store.layoutPage = 2
    try await awaitLoadingCondition { store.panes[2].loadedImage != nil && !store.isDatasetLoading }
    #expect(store.panes[2].loadState == .ready)
    store.dataset.close()
}

@Test @MainActor func firstPageCanDisplayBeforeOtherFoldersFinishIndexingAndScanPrioritizesVisiblePage() async throws {
    let indexGate = LoadingTestGate(blocked: ["B"])
    let images = LoadingTestGate()
    let cache = DatasetIndexCache(reader: { source, _ in
        try await indexGate.wait(source.name)
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let loader = ImageLoader(reader: { url in
        try await images.wait(url.deletingLastPathComponent().lastPathComponent)
        return imageResult(url)
    })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation; Task { await indexGate.releaseAll() } }
    store.presentation.customGrid = true; store.presentation.rows = 1; store.presentation.columns = 1
    store.layoutPage = 2
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B", "C"])))
    try await awaitLoadingCondition { store.panes[2].loadedImage != nil }
    #expect(store.dataset.isScanning && !store.isDatasetLoading)
    #expect(await indexGate.started == ["A", "C", "B"])
    #expect(await images.started.allSatisfy { $0 == "C" })
    await indexGate.release("B")
    try await awaitLoadingCondition { !store.dataset.isScanning }
    #expect(store.panes[2].loadState == .ready)
    store.dataset.close()
}

@Test @MainActor func failedImageDoesNotDiscardOtherImagesOrKeepPageLoadingForever() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let loader = ImageLoader(reader: { url in
        if url.deletingLastPathComponent().lastPathComponent == "B" { throw CocoaError(.fileReadNoPermission) }
        return imageResult(url)
    })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation }
    store.presentation.customGrid = false
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B"])))
    try await awaitLoadingCondition { !store.dataset.isScanning && !store.isDatasetLoading }
    #expect(store.panes[0].loadedImage != nil)
    if case .failed = store.panes[1].loadState {} else { Issue.record("Failed image needs its own error placeholder") }
    #expect(store.datasetPageCompleted == 2)
    store.dataset.close()
}

@Test func directoryIndicesAreReusedForMatchingOrderVisibilityAndOnlyChangedSourcesAreScanned() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png", "2.jpg"])
    })
    var config = DatasetConfiguration(sources: syntheticSources(["A", "B"]))
    _ = try await cache.scan(config, force: false) { _ in }
    #expect(await cache.statistics.directoryScans == 2)
    config.sources.reverse(); config.matching = .intersection; config.ignoreExtension = true; config.serial = true
    _ = try await cache.scan(config, force: false) { _ in }
    config.sources[0].isEnabled = false
    _ = try await cache.scan(config, force: false) { _ in }
    config.sources[0].isEnabled = true; config.sources[0].alias = "Renamed"
    _ = try await cache.scan(config, force: false) { _ in }
    #expect(await cache.statistics.directoryScans == 2)
    config.sources += syntheticSources(["C"])
    _ = try await cache.scan(config, force: false) { _ in }
    #expect(await cache.statistics.directoryScans == 3)
    config.sources[0].path += "/relocated"
    _ = try await cache.scan(config, force: false) { _ in }
    #expect(await cache.statistics.directoryScans == 4)
    config.recursive = false
    _ = try await cache.scan(config, force: false) { _ in }
    #expect(await cache.statistics.directoryScans == 7)
    _ = try await cache.scan(config, force: true) { _ in }
    #expect(await cache.statistics.directoryScans == 10)
}

@Test @MainActor func browserSourceActionsReuseIndicesAndExplicitRefreshStillReindexes() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let browser = DatasetBrowser(defaults: nil, indexCache: cache)
    let sources = syntheticSources(["A", "B"])
    browser.restore(DatasetConfiguration(sources: sources))
    try await awaitLoadingCondition { !browser.isScanning }
    browser.move(sources[0], offset: 1)
    try await awaitLoadingCondition { !browser.isScanning }
    browser.setVisible(sources[0], false)
    try await awaitLoadingCondition { !browser.isScanning }
    browser.setVisible(sources[0], true)
    try await awaitLoadingCondition { !browser.isScanning }
    browser.updateOption(\.ignoreExtension, to: true)
    try await awaitLoadingCondition { !browser.isScanning }
    #expect(await cache.statistics.directoryScans == 2)
    browser.rescan()
    try await awaitLoadingCondition { !browser.isScanning }
    #expect(await cache.statistics.directoryScans == 4)
    browser.close()
}

@Test @MainActor func indexingErrorLeavesPartialImagesVisibleWithoutAnEndlessSpinner() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        if source.name == "B" { throw CocoaError(.fileReadNoPermission) }
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let store = WorkspaceStore(imageLoader: ImageLoader(reader: { imageResult($0) }), defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation }
    store.presentation.customGrid = false
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B"])))
    try await awaitLoadingCondition { !store.dataset.isScanning && !store.isDatasetLoading }
    #expect(store.panes[0].loadedImage != nil && store.dataset.errorMessage != nil)
    if case .failed = store.panes[1].loadState {} else { Issue.record("Index error needs a completed error placeholder") }
    store.dataset.close()
}

private actor IndexVersionProbe {
    var calls = 0
    let gate: LoadingTestGate
    init(gate: LoadingTestGate) { self.gate = gate }
    func listing(_ source: DatasetSource) async throws -> DatasetSourceListing {
        calls += 1
        let call = calls
        if call == 1 { try await gate.wait("old") }
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: [call == 1 ? "old.png" : "new.png"])
    }
}

@Test func staleDirectoryScanCannotOverwriteAnExplicitRefresh() async throws {
    let gate = LoadingTestGate(blocked: ["old"])
    let probe = IndexVersionProbe(gate: gate)
    let cache = DatasetIndexCache(reader: { source, _ in try await probe.listing(source) })
    let config = DatasetConfiguration(sources: syntheticSources(["A"]))
    let old = Task { try await cache.scan(config, force: false) { _ in } }
    for _ in 0..<500 {
        if await gate.started.contains("old") { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let fresh = try await cache.scan(config, force: true) { _ in }
    #expect(fresh.result.samples.map(\.name) == ["new.png"])
    await gate.release("old")
    do { _ = try await old.value; Issue.record("Old scan must be rejected after refresh") } catch is CancellationError {} catch { Issue.record("Unexpected scan error: \(error)") }
    let retained = try await cache.scan(config, force: false) { _ in }
    #expect(retained.result.samples.map(\.name) == ["new.png"])
    #expect(await probe.calls == 2)
}

@Test @MainActor func changingSamplesDuringIndexingIsNotOverwrittenByLaterIndexResults() async throws {
    let gate = LoadingTestGate(blocked: ["B"])
    let cache = DatasetIndexCache(reader: { source, _ in
        try await gate.wait(source.name)
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png", "2.png"])
    })
    let store = WorkspaceStore(imageLoader: ImageLoader(reader: { imageResult($0) }), defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation; Task { await gate.releaseAll() } }
    store.presentation.customGrid = false
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B"])))
    try await awaitLoadingCondition { store.panes[0].loadedImage?.url.lastPathComponent == "1.png" }
    #expect(store.dataset.isScanning)
    store.dataset.go(to: 1)
    try await awaitLoadingCondition { store.panes[0].loadedImage?.url.lastPathComponent == "2.png" }
    #expect(store.panes[1].loadedImage == nil)
    await gate.release("B")
    try await awaitLoadingCondition { !store.dataset.isScanning && !store.isDatasetLoading }
    #expect(store.dataset.current?.name == "2.png")
    #expect(store.visiblePanes.allSatisfy { $0.loadedImage?.url.lastPathComponent == "2.png" })
    store.dataset.close()
}

@Test @MainActor func laterFolderResultsDoNotRestartAnImageThatIsAlreadyBeingRead() async throws {
    let indexGate = LoadingTestGate(blocked: ["B", "C"])
    let images = LoadingTestGate(blocked: ["A"])
    let cache = DatasetIndexCache(reader: { source, _ in
        try await indexGate.wait(source.name)
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let store = WorkspaceStore(imageLoader: ImageLoader(reader: { url in
        try await images.wait(url.deletingLastPathComponent().lastPathComponent)
        return imageResult(url)
    }), defaults: nil, indexCache: cache)
    let presentation = store.presentation
    defer { store.presentation = presentation; Task { await images.releaseAll(); await indexGate.releaseAll() } }
    store.presentation.customGrid = false
    store.dataset.restore(DatasetConfiguration(sources: syntheticSources(["A", "B", "C"])))
    for _ in 0..<500 {
        if await images.started.contains("A") { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    await indexGate.release("B")
    try await awaitLoadingCondition { store.panes[1].loadedImage != nil }
    #expect(await images.started.filter { $0 == "A" }.count == 1)
    await images.release("A")
    try await awaitLoadingCondition { store.panes[0].loadedImage != nil }
    #expect(store.dataset.isScanning && store.panes[2].loadedImage == nil)
    await indexGate.release("C")
    try await awaitLoadingCondition { !store.dataset.isScanning && !store.isDatasetLoading }
    #expect(await images.started.filter { $0 == "A" }.count == 1)
    store.dataset.close()
}

@Test func synchronousFreshSnapshotHonorsEvictionInvalidationAndValidationAge() async throws {
    let loader = ImageLoader(byteLimit: 128, reader: { imageResult($0) })
    let urls = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/SampleStride-warm-\($0).png") }
    let first = try await loader.loadImage(from: urls[0])
    #expect(loader.cachedImage(from: urls[0])?.cgImage === first.cgImage)
    _ = try await loader.loadImage(from: urls[1])
    _ = try await loader.loadImage(from: urls[2])
    #expect(loader.cachedImage(from: urls[0]) == nil)
    #expect(loader.cachedImage(from: urls[1]) != nil)
    await loader.invalidate(urls[1])
    #expect(loader.cachedImage(from: urls[1]) == nil)
    await loader.clear()
    #expect(loader.cachedImage(from: urls[2]) == nil)
    let expired = ImageLoader(validationInterval: 0, reader: { imageResult($0) })
    _ = try await expired.loadImage(from: urls[0])
    #expect(expired.cachedImage(from: urls[0]) == nil)
}

@Test @MainActor func prefetchedGroupsAppearSynchronouslyWithoutLoadingPlaceholdersOrRereads() async throws {
    let reads = LoadingTestGate()
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png", "2.png", "3.png", "4.png"])
    })
    let loader = ImageLoader(reader: { url in try await reads.wait(url.path); return imageResult(url) })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let original = store.presentation
    defer { store.presentation = original }
    store.presentation = PresentationSettings()
    let sources = syntheticSources(["A", "B"])
    store.dataset.restore(DatasetConfiguration(sources: sources))
    let expected = ["2.png", "3.png"].flatMap { name in sources.map { URL(fileURLWithPath: $0.path).appendingPathComponent(name) } }
    try await awaitLoadingCondition { !store.dataset.isScanning && expected.allSatisfy { loader.cachedImage(from: $0) != nil } }
    store.dataset.go(to: 1)
    // These assertions intentionally run before any await or another main-loop turn.
    #expect(!store.isDatasetLoading && store.datasetPageCompleted == 2)
    #expect(store.visiblePanes.allSatisfy { $0.loadState == .ready && $0.loadedImage?.url.lastPathComponent == "2.png" })
    store.dataset.go(to: 2)
    #expect(!store.isDatasetLoading && store.visiblePanes.allSatisfy { $0.loadedImage?.url.lastPathComponent == "3.png" })
    let recorded = await reads.started
    for url in expected { #expect(recorded.filter { $0 == url.path }.count == 1) }
    store.dataset.rescan()
    #expect(store.visiblePanes.allSatisfy { $0.loadedImage == nil }) // Explicit refresh must bypass warm pixels.
    try await awaitLoadingCondition { !store.dataset.isScanning && !store.isDatasetLoading }
    #expect(store.visiblePanes.allSatisfy { $0.loadedImage?.url.lastPathComponent == "3.png" })
    store.dataset.close()
}

@Test @MainActor func prefetchCrossesSourceBoundariesInSequentialBrowsing() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let loader = ImageLoader(reader: { imageResult($0) })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let sources = syntheticSources(["A", "B"])
    store.dataset.restore(DatasetConfiguration(sources: sources, serial: true))
    let next = URL(fileURLWithPath: sources[1].path).appendingPathComponent("1.png")
    try await awaitLoadingCondition { !store.dataset.isScanning && loader.cachedImage(from: next) != nil }
    store.dataset.go(to: 1)
    #expect(!store.isDatasetLoading && store.visiblePanes.count == 1)
    #expect(store.panes[0].title == "B" && store.panes[0].loadedImage?.url == next)
    store.dataset.close()
}

@Test @MainActor func currentPagePrefetchStartsWhileUnrelatedFoldersAreStillIndexing() async throws {
    let gate = LoadingTestGate(blocked: ["B"])
    let cache = DatasetIndexCache(reader: { source, _ in
        try await gate.wait(source.name)
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png", "2.png"])
    })
    let loader = ImageLoader(reader: { imageResult($0) })
    let store = WorkspaceStore(imageLoader: loader, defaults: nil, indexCache: cache)
    let original = store.presentation
    defer { store.presentation = original; Task { await gate.releaseAll() } }
    store.presentation.customGrid = true; store.presentation.rows = 1; store.presentation.columns = 1
    store.layoutPage = 2
    let sources = syntheticSources(["A", "B", "C"])
    store.dataset.restore(DatasetConfiguration(sources: sources))
    let next = URL(fileURLWithPath: sources[2].path).appendingPathComponent("2.png")
    try await awaitLoadingCondition { loader.cachedImage(from: next) != nil }
    #expect(store.dataset.isScanning)
    store.dataset.go(to: 1)
    #expect(!store.isDatasetLoading && store.panes[2].loadedImage?.url == next)
    await gate.release("B")
    try await awaitLoadingCondition { !store.dataset.isScanning }
    store.dataset.close()
}

@Test @MainActor func playbackWrapKeepsItsDirectionAfterManualNavigation() async throws {
    let cache = DatasetIndexCache(reader: { source, _ in
        DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png", "2.png", "3.png"])
    })
    let browser = DatasetBrowser(defaults: nil, indexCache: cache)
    browser.restore(DatasetConfiguration(sources: syntheticSources(["A"])))
    try await awaitLoadingCondition { !browser.isScanning }
    browser.go(to: 2)
    browser.togglePlayback()
    #expect(browser.position == 0 && browser.navigationDirection == 1)
    browser.stop()
    browser.step(-1)
    browser.togglePlayback()
    #expect(browser.position == 2 && browser.navigationDirection == -1)
    browser.close()
}

@Test @MainActor func presetCanSaveDatasetDirectoriesBeforeIndexingCompletesAndRestoreAfterRelaunch() async throws {
    let domain = "SampleStride.dataset-preset-test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let gate = LoadingTestGate(blocked: ["A"])
    let firstCache = DatasetIndexCache(reader: { source, _ in
        try await gate.wait(source.name)
        return DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"])
    })
    let sources = syntheticSources(["A", "B"])
    var config = DatasetConfiguration(sources: sources, matching: .union, recursive: false, ignoreExtension: true)
    config.sources[1].isEnabled = false; config.sources[0].alias = "Saved alias"
    let store = WorkspaceStore(imageLoader: ImageLoader(reader: { imageResult($0) }), defaults: defaults, indexCache: firstCache)
    defer { Task { await gate.releaseAll() } }
    store.dataset.restore(config)
    #expect(store.dataset.isScanning)
    store.saveWorkspacePreset(name: "My dataset")
    let saved = try #require(WorkspacePresetStore.load(from: defaults).first)
    #expect(saved.document.dataset?.sources == config.sources)
    store.dataset.close()
    let reopened = WorkspaceStore(imageLoader: ImageLoader(reader: { imageResult($0) }), defaults: defaults,
        indexCache: DatasetIndexCache(reader: { source, _ in DatasetSourceListing(root: URL(fileURLWithPath: source.path), names: ["1.png"]) }))
    reopened.openWorkspacePreset(try #require(reopened.workspacePresets.first))
    try await awaitLoadingCondition { !reopened.dataset.isScanning && !reopened.isDatasetLoading }
    #expect(reopened.dataset.configuration.sources == config.sources)
    #expect(!reopened.dataset.configuration.recursive && reopened.dataset.configuration.ignoreExtension)
    #expect(reopened.panes[0].title == "Saved alias" && reopened.panes[0].loadedImage != nil)
    reopened.dataset.close()
}
