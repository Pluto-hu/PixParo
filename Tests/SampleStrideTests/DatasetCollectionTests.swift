import Foundation
import Testing
@testable import SampleStride

private struct CollectionFixture {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SampleStride-collection-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func file(_ path: String, validImage: Bool = false) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        try (validImage ? png : Data([0])).write(to: url)
    }
    func discover(_ organization: DatasetOrganization = .methodFirst, previous: DatasetCollection? = nil) throws -> DatasetCollection {
        try DatasetCollectionScanner.discover(rootPath: root.path, organization: organization, previous: previous)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

private func scanConfiguration(_ collection: DatasetCollection, dataset: String, matching: DatasetMatchMode = .union) -> DatasetConfiguration {
    var config = DatasetConfiguration(sources: collection.sources(for: dataset), matching: matching)
    config.collection = collection; config.selectedDatasetID = dataset
    return config
}

@MainActor private func awaitCollectionScan(_ browser: DatasetBrowser) async throws {
    for _ in 0..<500 {
        if !browser.isScanning { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Dataset scan did not finish")
}

@Test func methodFirstDiscoveryBuildsUnionCoverageAndKeepsSamplePathsScoped() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/scene1/1.png", "A/D1/scene2/1.png", "A/D2/1.png", "B/D1/scene1/1.png", "C/D3/1.png"] { try fixture.file(path) }
    let collection = try fixture.discover()
    #expect(collection.methods.map(\.name) == ["A", "B", "C"])
    #expect(collection.datasets.map(\.name) == ["D1", "D2", "D3"])
    #expect(collection.datasets.map { collection.coverage(of: $0) } == [2, 1, 1])
    #expect(collection.visibleDatasets(commonOnly: true).isEmpty)
    let result = try DatasetScanner.scan(scanConfiguration(collection, dataset: "D1"))
    #expect(result.samples.map(\.name) == ["scene1/1.png", "scene2/1.png"])
    #expect(result.samples.allSatisfy { $0.paths.values.allSatisfy { $0.contains("/D1/") } })
    let missing = collection.methods.first { $0.name == "C" }!
    #expect(result.availability[missing.id] == .missingDataset)
    let contents = try Data(contentsOf: fixture.root.appendingPathComponent("A/D1/scene1/1.png"))
    #expect(contents == Data([0])) // Discovery/indexing does not decode or rewrite files.
}

@Test func datasetFirstAndFlatImportsDiscoverExpectedMethodGroups() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["D1/A/1.png", "D1/B/1.png", "D2/A/1.png"] { try fixture.file(path) }
    let collection = try fixture.discover(.datasetFirst)
    #expect(collection.methods.map(\.name) == ["A", "B"])
    #expect(collection.datasets.map { collection.coverage(of: $0) } == [2, 1])
    #expect(collection.visibleDatasets(commonOnly: true).map(\.id) == ["D1"])
    let config = scanConfiguration(collection, dataset: "D2")
    #expect(config.sources.map(\.name) == ["A", "B"])
    #expect(config.sources[0].path.hasSuffix("/D2/A"))
    #expect(config.sources[1].availability == .missingDataset)
    let single = try CollectionFixture(); defer { single.remove() }
    try single.file("Method1/1.png"); try single.file("Method2/1.png")
    let flat = try single.discover(.flat)
    #expect(flat.datasets.count == 1 && flat.datasets[0].id == ".")
    #expect(flat.sources(for: ".").count == 2)
    #expect(try DatasetScanner.scan(scanConfiguration(flat, dataset: ".")).samples.count == 1)
}

@Test func collectionIntersectionUsesPresentMethodsAndMissingReferenceDoesNotFallBack() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/1.png", "A/D1/2.png", "B/D1/2.png", "C/D2/2.png"] { try fixture.file(path) }
    let collection = try fixture.discover()
    let common = try DatasetScanner.scan(scanConfiguration(collection, dataset: "D1", matching: .intersection))
    #expect(common.samples.map(\.name) == ["2.png"])
    #expect(common.samples[0].paths.count == 2)
    var reference = scanConfiguration(collection, dataset: "D1", matching: .reference)
    reference.referenceSourceID = collection.methods.first { $0.name == "C" }!.id
    #expect(try DatasetScanner.scan(reference).samples.isEmpty)
    reference.referenceSourceID = collection.methods.first { $0.name == "B" }!.id
    #expect(try DatasetScanner.scan(reference).samples.map(\.name) == ["2.png"])
}

@Test func exactDatasetNamesCanBeManuallyMappedAndSurviveRefresh() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    try fixture.file("A/LOL-v1/1.png"); try fixture.file("B/LOL_v1/1.png")
    var collection = try fixture.discover()
    #expect(collection.datasets.count == 2)
    let b = collection.methods.first { $0.name == "B" }!
    let first = collection.datasets.firstIndex { $0.id == "LOL-v1" }!
    let duplicate = collection.datasets.firstIndex { $0.id == "LOL_v1" }!
    collection.datasets[first].overrides[b.id] = fixture.root.appendingPathComponent("B/LOL_v1").path
    collection.datasets[duplicate].included = false
    let refreshed = try fixture.discover(previous: collection)
    #expect(refreshed.methods.map(\.id) == collection.methods.map(\.id))
    #expect(refreshed.visibleDatasets(commonOnly: true).map(\.id) == ["LOL-v1"])
    #expect(try DatasetScanner.scan(scanConfiguration(refreshed, dataset: "LOL-v1")).samples[0].paths.count == 2)
}

@Test func offlineMethodsAndRootsRemainDistinctFromAbsentDatasets() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    try fixture.file("A/D1/1.png"); try fixture.file("B/D2/1.png")
    let collection = try fixture.discover()
    let a = collection.methods[0], b = collection.methods[1]
    try FileManager.default.moveItem(at: fixture.root.appendingPathComponent("A"), to: fixture.root.appendingPathComponent(".offline-A"))
    let refreshed = try fixture.discover(previous: collection)
    let sources = refreshed.sources(for: "D1")
    #expect(sources.first { $0.id == a.id }?.availability == .offline)
    #expect(sources.first { $0.id == b.id }?.availability == .missingDataset)
    #expect(refreshed.datasets.contains { $0.id == "D1" })
    let unavailableRoot = fixture.root.appendingPathExtension("away")
    try FileManager.default.moveItem(at: fixture.root, to: unavailableRoot)
    defer { try? FileManager.default.moveItem(at: unavailableRoot, to: fixture.root) }
    let offline = try fixture.discover(previous: refreshed)
    #expect(offline.rootUnavailable)
    #expect(offline.datasets.map(\.id) == refreshed.datasets.map(\.id))
    #expect(offline.sources(for: "D1").allSatisfy { $0.availability == .offline })
}

@Test func moreThanSixDiscoveredMethodsRequireAnExplicitSubset() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for index in 1...8 { try fixture.file("Method\(index)/D1/1.png") }
    var collection = try fixture.discover()
    #expect(collection.methods.count == 8)
    #expect(collection.selectedMethods.isEmpty)
    for index in 0..<6 { collection.methods[index].enabled = true }
    #expect(collection.sources(for: "D1").map(\.name) == ["Method1", "Method2", "Method3", "Method4", "Method5", "Method6"])
}

@Test @MainActor func datasetSwitchingRemembersPositionsAndUsesCachedIndicesUntilRefresh() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/1.png", "A/D1/2.png", "A/D2/x.png", "B/D1/1.png", "B/D2/x.png"] { try fixture.file(path) }
    let browser = DatasetBrowser()
    browser.applyCollection(try fixture.discover())
    try await awaitCollectionScan(browser)
    browser.select("2.png")
    browser.selectDataset("D2")
    try await awaitCollectionScan(browser)
    #expect(browser.current?.name == "x.png")
    try fixture.file("A/D1/new.png")
    browser.selectDataset("D1")
    #expect(!browser.isScanning)
    #expect(browser.current?.name == "2.png")
    #expect(browser.samples.map(\.name) == ["1.png", "2.png"])
    browser.rescan()
    try await awaitCollectionScan(browser)
    #expect(browser.samples.map(\.name) == ["1.png", "2.png", "new.png"])
    #expect(browser.current?.name == "2.png")
    let config = try JSONDecoder().decode(DatasetConfiguration.self, from: JSONEncoder().encode(browser.configuration))
    let restored = DatasetBrowser(); restored.restore(config)
    try await awaitCollectionScan(restored)
    #expect(restored.configuration.selectedDatasetID == "D1" && restored.current?.name == "2.png")
    #expect(restored.configuration.datasetPositions?["D1"] == "2.png")
}

@Test @MainActor func commonDatasetFilterMethodOrderAndRapidSwitchesRemainConsistent() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/a.png", "B/D1/a.png", "A/D2/b.png", "B/D3/c.png"] { try fixture.file(path) }
    let browser = DatasetBrowser(); browser.applyCollection(try fixture.discover())
    try await awaitCollectionScan(browser)
    browser.selectDataset("D2"); browser.selectDataset("D3")
    try await awaitCollectionScan(browser)
    #expect(browser.configuration.selectedDatasetID == "D3")
    #expect(browser.samples.map(\.name) == ["c.png"])
    browser.setCommonDatasetsOnly(true)
    try await awaitCollectionScan(browser)
    #expect(browser.configuration.selectedDatasetID == "D1")
    #expect(browser.transitionNotice != nil)
    let a = browser.configuration.sources[0]
    browser.move(a, offset: 1)
    try await awaitCollectionScan(browser)
    #expect(browser.configuration.sources.map(\.name) == ["B", "A"])
    browser.setCommonDatasetsOnly(false)
    browser.setMethodEnabled(a.id, enabled: false)
    try await awaitCollectionScan(browser)
    #expect(browser.visibleDatasets.map(\.id) == ["D1", "D3"])
    browser.setMethodEnabled(browser.configuration.sources[0].id, enabled: false)
    #expect(browser.configuration.sources.count == 1) // Cannot disable the final method.
}

@Test @MainActor func collectionWorkspaceKeepsFixedMissingSlotsAndClearsMagnifierOnDatasetSwitch() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/1.png", "B/D2/1.png", "C/D1/2.png"] { try fixture.file(path, validImage: true) }
    let store = WorkspaceStore()
    store.dataset.applyCollection(try fixture.discover())
    try await awaitCollectionScan(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.visiblePanes.map(\.title) == ["A", "B", "C"])
    #expect(store.panes[0].loadedImage != nil)
    #expect(store.panes[1].loadedImage == nil && store.panes[2].loadedImage == nil)
    let missingDataset = store.dataset.missingReason(for: store.dataset.configuration.sources[1], sample: "1.png")
    let missingSample = store.dataset.missingReason(for: store.dataset.configuration.sources[2], sample: "1.png")
    #expect(missingDataset != missingSample)
    #expect(store.panes[1].loadState.label == missingDataset)
    #expect(store.panes[2].loadState.label == missingSample)
    store.magnifier.isEnabled = true
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), from: store.panes[0].id)
    #expect(!store.magnifierRegions.isEmpty)
    store.dataset.selectDataset("D2")
    #expect(store.magnifierRegions.isEmpty)
    try await awaitCollectionScan(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.visiblePanes.map(\.title) == ["A", "B", "C"])
    #expect(store.panes[0].loadedImage == nil && store.panes[1].loadedImage != nil && store.panes[2].loadedImage == nil)
    #expect(store.panes[1].loadedImage?.url.path.contains("/B/D2/") == true)
    store.dataset.close()
}

@Test @MainActor func importPreviewRequiresExplicitSubsetAndRejectsStaleOrganizationResults() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for index in 1...8 { try fixture.file("Method\(index)/D1/1.png") }
    let draft = DatasetImportDraft(rootPath: fixture.root.path)
    draft.organization = .flat
    draft.organization = .methodFirst
    for _ in 0..<500 {
        if !draft.isScanning { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(draft.collection?.organization == .methodFirst)
    #expect(draft.collection?.datasets.map(\.id) == ["D1"])
    #expect(draft.selectedCount == 0 && !draft.canApply)
    let methods = try #require(draft.collection?.methods)
    for method in methods { draft.setMethod(method.id, enabled: true) }
    #expect(draft.selectedCount == 6 && draft.canApply)
    draft.includeDataset("D1", included: false)
    #expect(!draft.canApply)
    draft.includeDataset("D1", included: true)
    #expect(draft.canApply)
    draft.cancel()
}

@Test func manualMappingsAndMethodOrderFollowRelocatedRootWithoutChangingOriginalFiles() throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    try fixture.file("A/D1/1.png"); try fixture.file("B/Alias/1.png")
    var collection = try fixture.discover()
    let b = collection.methods.first { $0.name == "B" }!
    let index = collection.datasets.firstIndex { $0.id == "D1" }!
    collection.datasets[index].overrides[b.id] = fixture.root.appendingPathComponent("B/Alias").resolvingSymlinksInPath().path
    collection.methods.reverse()
    let relocated = fixture.root.appendingPathExtension("relocated")
    try FileManager.default.moveItem(at: fixture.root, to: relocated)
    defer { try? FileManager.default.moveItem(at: relocated, to: fixture.root) }
    let result = try DatasetCollectionScanner.discover(rootPath: relocated.path, organization: .methodFirst, previous: collection)
    #expect(result.methods.map(\.id) == collection.methods.map(\.id))
    #expect(result.datasets.first { $0.id == "D1" }?.overrides[b.id] == relocated.appendingPathComponent("B/Alias").path)
    #expect(try DatasetScanner.scan(scanConfiguration(result, dataset: "D1")).samples[0].paths.count == 2)
    #expect(try Data(contentsOf: relocated.appendingPathComponent("A/D1/1.png")) == Data([0]))
}

@Test @MainActor func emptyDatasetAndMissingReferenceKeepMethodNamesAndActionableStatus() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    try FileManager.default.createDirectory(at: fixture.root.appendingPathComponent("A/Empty"), withIntermediateDirectories: true)
    try fixture.file("B/D1/1.png", validImage: true)
    let store = WorkspaceStore()
    store.dataset.applyCollection(try fixture.discover())
    try await awaitCollectionScan(store.dataset)
    store.dataset.selectDataset("Empty")
    try await awaitCollectionScan(store.dataset)
    #expect(store.dataset.sourceAvailability[store.dataset.configuration.sources[0].id] == .ready)
    #expect(store.dataset.sourceAvailability[store.dataset.configuration.sources[1].id] == .missingDataset)
    #expect(store.visiblePanes.map(\.title) == ["A", "B"])
    store.dataset.selectDataset("D1")
    store.dataset.configuration.matching = .reference
    store.dataset.configuration.referenceSourceID = store.dataset.configuration.sources[0].id
    store.dataset.reindexCurrent()
    try await awaitCollectionScan(store.dataset)
    #expect(store.dataset.referenceUnavailable && store.dataset.samples.isEmpty)
    #expect(store.visiblePanes.map(\.title) == ["A", "B"])
    store.dataset.configuration.referenceSourceID = store.dataset.configuration.sources[1].id
    store.dataset.reindexCurrent()
    try await awaitCollectionScan(store.dataset)
    #expect(!store.dataset.referenceUnavailable)
    #expect(store.dataset.samples.map(\.name) == ["1.png"])
    store.dataset.close()
}

@Test @MainActor func relocatedCollectionPreservesDatasetProgressAndMatchingPreferences() async throws {
    let fixture = try CollectionFixture(); defer { fixture.remove() }
    for path in ["A/D1/1.png", "B/D1/1.png", "A/D2/a.png", "A/D2/b.png", "B/D2/b.png"] { try fixture.file(path) }
    let browser = DatasetBrowser(); browser.applyCollection(try fixture.discover())
    try await awaitCollectionScan(browser)
    browser.selectDataset("D2")
    try await awaitCollectionScan(browser)
    browser.select("b.png")
    browser.configuration.matching = .intersection
    let reference = browser.configuration.sources[1].id
    browser.configuration.referenceSourceID = reference
    let previous = try #require(browser.configuration.collection)
    let relocated = fixture.root.appendingPathExtension("relocated")
    try FileManager.default.moveItem(at: fixture.root, to: relocated)
    defer { try? FileManager.default.moveItem(at: relocated, to: fixture.root) }
    let refreshed = try DatasetCollectionScanner.discover(rootPath: relocated.path, organization: .methodFirst, previous: previous)
    browser.applyCollection(refreshed)
    try await awaitCollectionScan(browser)
    #expect(browser.configuration.selectedDatasetID == "D2" && browser.current?.name == "b.png")
    #expect(browser.configuration.matching == .intersection && browser.configuration.referenceSourceID == reference)
    let canonicalRoot = relocated.resolvingSymlinksInPath().path
    #expect(browser.configuration.sources.allSatisfy { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path.hasPrefix(canonicalRoot) })
}
