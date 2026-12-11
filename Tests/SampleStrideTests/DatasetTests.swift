import Foundation
import CoreGraphics
import Testing
@testable import SampleStride

private struct DatasetFixture {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SampleStride-tests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func file(_ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0]).write(to: url)
    }
    func source(_ name: String) -> DatasetSource { DatasetSource(name: name, path: root.appendingPathComponent(name).path) }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func datasetMatchesByNameWithNaturalSortingAndMissingResults() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    for path in ["A/10.png", "A/2.png", "A/1.png", "B/2.png", "B/extra.png"] { try fixture.file(path) }
    let a = fixture.source("A"), b = fixture.source("B")
    var config = DatasetConfiguration(sources: [a, b])
    let reference = try DatasetScanner.scan(config)
    #expect(reference.samples.map(\.name) == ["1.png", "2.png", "10.png"])
    #expect(reference.samples[0].paths[b.id] == nil)
    #expect(reference.samples[1].paths[b.id]?.hasSuffix("B/2.png") == true)
    config.matching = .intersection
    #expect(try DatasetScanner.scan(config).samples.map(\.name) == ["2.png"])
    config.matching = .union
    #expect(try DatasetScanner.scan(config).samples.map(\.name) == ["1.png", "2.png", "10.png", "extra.png"])
}

@Test func datasetRecursivePathsDoNotCollapseSameBasenames() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    for path in ["A/scene1/x.png", "A/scene2/x.png", "A/top.png", "A/.hidden.png", "A/readme.txt"] { try fixture.file(path) }
    var config = DatasetConfiguration(sources: [fixture.source("A")])
    #expect(try DatasetScanner.scan(config).samples.map(\.name) == ["scene1/x.png", "scene2/x.png", "top.png"])
    config.recursive = false
    #expect(try DatasetScanner.scan(config).samples.map(\.name) == ["top.png"])
}

@Test func datasetExtensionMatchingReportsAmbiguityInsteadOfChoosingArbitrarily() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    for path in ["A/a.png", "A/a.jpg", "A/b.png", "B/a.png", "B/b.jpg"] { try fixture.file(path) }
    let config = DatasetConfiguration(sources: [fixture.source("A"), fixture.source("B")], matching: .intersection, ignoreExtension: true)
    let result = try DatasetScanner.scan(config)
    #expect(result.samples.map(\.name) == ["b"])
    #expect(result.issues.count == 1)
}

@Test func datasetOfflineSourceRetainsOtherSamples() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    try fixture.file("A/1.png")
    let missing = fixture.source("offline")
    let result = try DatasetScanner.scan(DatasetConfiguration(sources: [fixture.source("A"), missing]))
    #expect(result.samples.count == 1)
    #expect(result.samples[0].paths[missing.id] == nil)
    #expect(result.issues.count == 1)
}

@Test func datasetSerialModeKeepsSourcesAndOrderDistinct() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    for path in ["A/1.png", "A/2.png", "B/1.png"] { try fixture.file(path) }
    let result = try DatasetScanner.scan(DatasetConfiguration(sources: [fixture.source("A"), fixture.source("B")], serial: true))
    #expect(result.samples.map(\.name) == ["A/1.png", "A/2.png", "B/1.png"])
    #expect(Set(result.samples.map(\.id)).count == 3)
    #expect(result.samples.allSatisfy { $0.paths.count == 1 })
}

@Test func datasetFileListResolvesRelativePathsAndPreservesExplicitOrder() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    let list = fixture.root.appendingPathComponent("images.csv")
    try "\u{FEFF}path\n\"A/10,detail.png\"\nA/2.png\n".write(to: list, atomically: true, encoding: .utf8)
    let source = try DatasetScanner.readFileList(list)
    let result = try DatasetScanner.scan(DatasetConfiguration(sources: [source]))
    #expect(result.samples[0].paths[source.id] == fixture.root.appendingPathComponent("A/10,detail.png").path)
    #expect(result.samples[1].paths[source.id] == fixture.root.appendingPathComponent("A/2.png").path)
}

@Test func datasetFileListRejectsDuplicateAndMultiColumnEntries() throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    let list = fixture.root.appendingPathComponent("images.csv")
    try "a.png\na.png".write(to: list, atomically: true, encoding: .utf8)
    #expect(throws: DatasetError.self) { try DatasetScanner.readFileList(list) }
    try "a.png,label".write(to: list, atomically: true, encoding: .utf8)
    #expect(throws: DatasetError.self) { try DatasetScanner.readFileList(list) }
}

@Test func datasetWorkspaceRoundTripRetainsMatchingAndProgress() throws {
    var config = DatasetConfiguration(sources: [DatasetSource(name: "GT", path: "/tmp/GT")], matching: .union, ignoreExtension: true)
    config.currentKey = "scene/2"
    config.preserveViewport = false
    config.interval = 2.5
    let document = ComparisonSessionDocument(dataset: config)
    let restored = try JSONDecoder().decode(ComparisonSessionDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.dataset == config)
    #expect(restored.version == 2)
}

@Test func datasetLegacySessionsStillDecodeWithoutDatasetField() throws {
    let document = ComparisonSessionDocument()
    let data = try JSONEncoder().encode(document)
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    fields["version"] = 1
    fields.removeValue(forKey: "dataset")
    let legacy = try JSONDecoder().decode(ComparisonSessionDocument.self, from: JSONSerialization.data(withJSONObject: fields))
    #expect(legacy.dataset == nil)
    #expect(legacy.panes.isEmpty)
}

@Test @MainActor func datasetBrowserRejectsStaleScansAndRestoresCurrentSample() async throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    for path in ["A/1.png", "A/2.png", "B/3.png"] { try fixture.file(path) }
    let browser = DatasetBrowser(defaults: nil)
    browser.restore(DatasetConfiguration(sources: [fixture.source("A")]))
    browser.restore(DatasetConfiguration(sources: [fixture.source("B")], currentKey: "3.png"))
    for _ in 0..<200 {
        if !browser.isScanning { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(!browser.isScanning)
    #expect(browser.samples.map(\.name) == ["3.png"])
    #expect(browser.current?.name == "3.png")
    browser.go(to: 100)
    #expect(browser.position == 0)
    browser.close()
    #expect(!browser.isActive)
    #expect(browser.samples.isEmpty)
}

@Test @MainActor func datasetRapidNavigationCommitsOnlyCurrentSampleAndClearsMissingPanes() async throws {
    let fixture = try DatasetFixture(); defer { fixture.remove() }
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    for name in ["A/1.png", "A/2.png", "A/10.png", "B/1.png", "B/2.png"] {
        try fixture.file(name)
        try png.write(to: fixture.root.appendingPathComponent(name))
    }
    let store = WorkspaceStore(defaults: nil)
    let a = fixture.source("A"), b = fixture.source("B")
    let viewport = ViewportState(zoomMode: .actual, zoomScale: 1, normalizedCenter: CGPoint(x: 0.25, y: 0.25))
    var config = DatasetConfiguration(sources: [a, b])
    config.viewports = [viewport] // Also verifies safe restoration of a partial viewport list.
    store.dataset.restore(config)
    for _ in 0..<400 {
        if !store.dataset.isScanning { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(!store.dataset.isScanning)
    store.dataset.go(to: 2)
    store.dataset.go(to: 1)
    store.dataset.go(to: 2)
    for _ in 0..<400 {
        if store.panes[0].loadedImage?.url.lastPathComponent == "10.png" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.panes[0].loadedImage?.url.lastPathComponent == "10.png")
    #expect(store.panes[1].loadedImage == nil)
    if case .missing = store.panes[1].loadState {} else { Issue.record("Missing image must have a placeholder") }
    #expect(store.panes[0].viewport == viewport)
    store.magnifier = MagnifierSettings(isEnabled: true)
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), from: store.panes[0].id)
    #expect(!store.magnifierRegions.isEmpty)
    store.dataset.go(to: 1)
    #expect(store.magnifierRegions.isEmpty)
    for _ in 0..<400 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.panes[0].loadedImage?.url.lastPathComponent == "2.png")
    #expect(store.magnifierRegions.isEmpty)
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.25, height: 0.25), from: store.panes[0].id)
    #expect(!store.magnifierRegions.isEmpty)
    store.dataset.go(to: 2)
    #expect(store.magnifierRegions.isEmpty)
    for _ in 0..<400 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.panes[0].loadedImage?.url.lastPathComponent == "10.png")
    #expect(store.magnifierRegions.isEmpty)
    store.dataset.close()
    try await Task.sleep(for: .milliseconds(30))
    #expect(store.panes.allSatisfy { $0.loadedImage == nil && $0.renderedCGImage == nil })
    #expect(store.activeHistogram == nil)
}
