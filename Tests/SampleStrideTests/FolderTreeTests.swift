import Foundation
import Testing
@testable import SampleStride

private struct FolderFixture {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SampleStride-tree-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func directory(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func file(_ path: String, validImage: Bool = false) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        try (validImage ? png : Data([0])).write(to: url)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor private func finishTreeLoad(_ node: FolderTreeNode) async throws {
    for _ in 0..<500 {
        if !node.isLoading { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Folder listing did not complete")
}
@MainActor private func finishImageIndex(_ browser: DatasetBrowser) async throws {
    for _ in 0..<500 {
        if !browser.isScanning { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Image index did not complete")
}

@Test func folderTreeReadsOnlyImmediateDirectoriesAndSkipsFilesPackagesAndLinks() throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    for path in ["Method10", "Method2", "Method1/Deep/Nested", ".hidden", "NotData.app/Contents"] { _ = try fixture.directory(path) }
    try fixture.file("model.pth"); try fixture.file("image.png")
    try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("loop"), withDestinationURL: fixture.root)
    let children = try FolderTreeScanner.children(of: fixture.root)
    #expect(children.map(\.lastPathComponent) == ["Method1", "Method2", "Method10"])
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("image.png")) == Data([0]))
}

@Test @MainActor func embeddedFolderTreeLoadsEachLevelOnlyWhenExpanded() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    _ = try fixture.directory("Method/Dataset/Checkpoint")
    let tree = FolderTreeBrowser(); tree.open(fixture.root)
    let root = try #require(tree.root)
    try await finishTreeLoad(root)
    let method = try #require(root.children?.first)
    #expect(method.children == nil && !method.isExpanded)
    #expect(tree.rows.map(\.depth) == [0, 1])
    method.toggle(); try await finishTreeLoad(method)
    let dataset = try #require(method.children?.first)
    #expect(dataset.children == nil)
    #expect(tree.rows.map(\.depth) == [0, 1, 2])
    dataset.toggle(); try await finishTreeLoad(dataset)
    #expect(tree.rows.map { $0.node.name }.suffix(3) == ["Method", "Dataset", "Checkpoint"])
    #expect(tree.rows.map(\.depth) == [0, 1, 2, 3])
    method.toggle()
    #expect(tree.rows.map(\.depth) == [0, 1])
    method.toggle()
    #expect(!method.isLoading) // A quick re-expansion reuses the loaded directory list.
    #expect(tree.rows.map(\.depth) == [0, 1, 2, 3])
    root.cancel()
}

@Test @MainActor func folderRefreshPreservesExpandedNodesAndRootChangesDiscardOldResults() async throws {
    let first = try FolderFixture(); defer { first.remove() }
    let second = try FolderFixture(); defer { second.remove() }
    _ = try first.directory("Method/D1"); _ = try second.directory("Other")
    let tree = FolderTreeBrowser(); tree.open(first.root)
    let root = try #require(tree.root); try await finishTreeLoad(root)
    let method = try #require(root.children?.first); method.toggle(); try await finishTreeLoad(method)
    _ = try first.directory("Method/D2")
    tree.refresh(); try await finishTreeLoad(root); try await finishTreeLoad(method)
    #expect(root.children?.first === method)
    #expect(method.isExpanded && method.children?.map(\.name) == ["D1", "D2"])
    tree.open(first.root); tree.open(second.root)
    let latest = try #require(tree.root); try await finishTreeLoad(latest)
    #expect(latest.url == second.root.standardizedFileURL)
    #expect(latest.children?.map(\.name) == ["Other"])
    tree.restore(nil)
    #expect(tree.root == nil && tree.rows.isEmpty)
}

@Test @MainActor func folderReadErrorsAreInlineAndCanBeRetriedWithoutChangingRoot() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let missing = fixture.root.appendingPathComponent("offline")
    let tree = FolderTreeBrowser(); tree.open(missing)
    let root = try #require(tree.root); try await finishTreeLoad(root)
    #expect(root.error != nil)
    _ = try fixture.directory("offline/Dataset")
    root.reload(); try await finishTreeLoad(root)
    #expect(root.error == nil && root.children?.map(\.name) == ["Dataset"])
}

@Test @MainActor func manualFolderItemsAddOnceUseRelativeLabelsAndSurviveRemovingLastItem() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("Method1/Output/a.png"); try fixture.file("Method2/Output/a.jpg")
    let browser = DatasetBrowser(defaults: nil)
    browser.setFolderBrowserRoot(fixture.root.path)
    let root = try #require(browser.folderTree.root); try await finishTreeLoad(root)
    let method = try #require(root.children?.first); method.toggle(); try await finishTreeLoad(method)
    let output = try #require(method.children?.first)
    #expect(!browser.isActive && browser.showsFolderTree)
    browser.addComparisonFolder(output.url)
    browser.addComparisonFolder(output.url.appendingPathComponent("."))
    #expect(browser.configuration.sources.count == 1)
    #expect(browser.configuration.sources[0].name == "Method1/Output")
    #expect(browser.configuration.ignoreExtension && browser.configuration.matching == .union)
    browser.addComparisonFolder(fixture.root.appendingPathComponent("Method2/Output"))
    try await finishImageIndex(browser)
    #expect(browser.samples.count == 1 && browser.samples[0].paths.count == 2)
    #expect(browser.configuration.sources.map(\.name) == ["Method1/Output", "Method2/Output"])
    browser.toggleComparisonFolder(output.url)
    #expect(browser.configuration.sources.count == 1)
    browser.remove(browser.configuration.sources[0])
    #expect(!browser.isActive && browser.folderTree.root === root && browser.showsFolderTree)
    #expect(browser.configuration.folderBrowserRoot == root.url.path)
    #expect(browser.samples.isEmpty)
    browser.addComparisonFolder(output.url)
    try await finishImageIndex(browser)
    #expect(browser.samples.map(\.name) == ["a"])
    root.cancel()
}

@Test @MainActor func manualTreeSupportsMoreThanSixItemsRemovingAndRootChangesWithoutReplacingComparisons() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let browser = DatasetBrowser(defaults: nil); browser.setFolderBrowserRoot(fixture.root.path)
    for index in 1...7 { try fixture.file("Method\(index)/1.png") }
    for index in 1...7 { browser.addComparisonFolder(fixture.root.appendingPathComponent("Method\(index)")) }
    #expect(browser.configuration.sources.count == 7 && browser.errorMessage == nil)
    let originalIDs = browser.configuration.sources.map(\.id)
    browser.setFolderBrowserRoot(fixture.root.appendingPathComponent("Method7").path)
    #expect(browser.configuration.sources.map(\.id) == originalIDs)
    browser.remove(browser.configuration.sources[1])
    browser.addComparisonFolder(fixture.root.appendingPathComponent("Method7"))
    try await finishImageIndex(browser)
    #expect(browser.configuration.sources.count == 6)
    #expect(browser.configuration.sources.contains { $0.name == "Method7" })
    let first = browser.configuration.sources[0]
    browser.move(first, offset: 1)
    #expect(browser.configuration.sources[1].id == first.id)
    browser.close(); browser.folderTree.root?.cancel()
}

@Test @MainActor func folderBrowserRootAndItemsPersistInWorkspaceWithoutInferringDatasets() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("Method/Dataset/Version/1.png")
    let browser = DatasetBrowser(defaults: nil); browser.setFolderBrowserRoot(fixture.root.path)
    browser.addComparisonFolder(fixture.root.appendingPathComponent("Method/Dataset/Version"))
    try await finishImageIndex(browser)
    let config = try JSONDecoder().decode(DatasetConfiguration.self, from: JSONEncoder().encode(browser.configuration))
    let restored = DatasetBrowser(defaults: nil); restored.restore(config)
    try await finishImageIndex(restored)
    #expect(restored.showsFolderTree)
    #expect(restored.folderTree.root?.url.path == fixture.root.standardizedFileURL.path)
    #expect(restored.configuration.sources == config.sources)
    #expect(restored.samples.map(\.name) == ["1"])
    browser.close(); restored.close()
    browser.folderTree.root?.cancel(); restored.folderTree.root?.cancel()
}

@Test @MainActor func folderComparisonKeepsSlotsAndClearsRemovedImagesAndMagnifiers() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    for path in ["A/1.png", "B/1.png"] { try fixture.file(path, validImage: true) }
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    let originalPresentation = store.presentation
    defer { store.presentation = originalPresentation }
    store.presentation = PresentationSettings()
    store.dataset.setFolderBrowserRoot(fixture.root.path)
    store.dataset.addComparisonFolder(fixture.root.appendingPathComponent("A"))
    try await finishImageIndex(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let firstImage = try #require(store.panes[0].loadedImage?.cgImage)
    let revision = store.dataset.indexRevision
    store.dataset.addComparisonFolder(fixture.root.appendingPathComponent("B"))
    try await finishImageIndex(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.visiblePanes.map(\.title) == ["A", "B"])
    #expect(store.visiblePanes.allSatisfy { $0.loadedImage != nil })
    #expect(store.dataset.indexRevision == revision)
    #expect(store.panes[0].loadedImage?.cgImage === firstImage)
    store.dataset.showsFolderTree = false
    #expect(store.dataset.usesFolderBrowser)
    store.magnifier.isEnabled = true
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), from: store.panes[0].id)
    store.dataset.remove(store.dataset.configuration.sources[0])
    #expect(store.magnifierRegions.isEmpty)
    try await finishImageIndex(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.visiblePanes.map(\.title) == ["B"])
    #expect(store.panes[1].loadedImage == nil)
    store.dataset.remove(store.dataset.configuration.sources[0])
    #expect(store.panes.allSatisfy { $0.loadedImage == nil })
    #expect(store.dataset.folderTree.root != nil)
    store.dataset.folderTree.root?.cancel()
}

@Test func hiddenSourcesDoNotAffectMatchingOrTouchOfflineDirectories() throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("A/1.png"); try fixture.file("A/2.png"); try fixture.file("B/2.png")
    let hidden = DatasetSource(name: "Offline", path: fixture.root.appendingPathComponent("offline").path, isEnabled: false)
    let a = DatasetSource(name: "A", path: fixture.root.appendingPathComponent("A").path)
    let b = DatasetSource(name: "B", path: fixture.root.appendingPathComponent("B").path)
    for mode in DatasetMatchMode.allCases {
        let config = DatasetConfiguration(sources: [hidden, a, b], matching: mode)
        let result = try DatasetScanner.scan(config)
        #expect(result.issues.isEmpty)
        #expect(result.counts[hidden.id] == nil)
        #expect(result.samples.map(\.name) == (mode == .intersection ? ["2.png"] : ["1.png", "2.png"]))
        #expect(result.samples.allSatisfy { $0.paths[hidden.id] == nil })
    }
    let serial = try DatasetScanner.scan(DatasetConfiguration(sources: [hidden, a, b], serial: true))
    #expect(serial.samples.count == 3)
    #expect(try DatasetScanner.scan(DatasetConfiguration(sources: [hidden])).samples.isEmpty)
}

@MainActor private func finishComparisonLoad(_ store: WorkspaceStore) async throws {
    try await finishImageIndex(store.dataset)
    for _ in 0..<500 {
        if !store.isDatasetLoading { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Comparison images did not complete")
}

@Test @MainActor func visibilityAliasesAndRemovalAreIndependentAndPersist() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("A/1.png", validImage: true); try fixture.file("B/1.png", validImage: true)
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    let originalPresentation = store.presentation
    defer { store.presentation = originalPresentation }
    store.presentation = PresentationSettings()
    let a = DatasetSource(name: "A", path: fixture.root.appendingPathComponent("A").path)
    let b = DatasetSource(name: "B", path: fixture.root.appendingPathComponent("B").path)
    // Automatic/manual sources use the same controls, with no folder browser required.
    store.dataset.restore(DatasetConfiguration(sources: [a, b]))
    try await finishComparisonLoad(store)
    let image = try #require(store.panes[1].loadedImage?.cgImage)
    let sampleID = store.dataset.current?.id
    let revision = store.dataset.indexRevision
    store.dataset.setAlias(b, "  My Method  ")
    #expect(store.panes[1].title == "My Method")
    #expect(!store.dataset.isScanning && !store.isDatasetLoading)
    #expect(store.panes[1].loadedImage?.cgImage === image)
    store.dataset.setVisible(a, false)
    #expect(store.visiblePanes.map(\.title) == ["My Method"])
    #expect(store.panes[0].loadedImage?.cgImage === image)
    try await finishComparisonLoad(store)
    #expect(store.dataset.configuration.sources.count == 2)
    #expect(store.dataset.current?.id == sampleID)
    #expect(store.dataset.indexRevision == revision)
    store.dataset.setVisible(b, false)
    #expect(store.visiblePanes.isEmpty)
    try await finishComparisonLoad(store)
    #expect(store.dataset.isActive && store.dataset.configuration.currentKey == sampleID)
    let saved = try JSONDecoder().decode(DatasetConfiguration.self, from: JSONEncoder().encode(store.dataset.configuration))
    #expect(saved.activeSources.isEmpty && saved.sources[1].displayName == "My Method")
    let restored = DatasetBrowser(defaults: nil); restored.restore(saved)
    try await finishImageIndex(restored)
    #expect(restored.activeSources.isEmpty && restored.configuration.sources.count == 2)
    store.dataset.setVisible(b, true)
    // Alias edits during a pending load must also be reflected when images commit.
    store.dataset.setAlias(b, "Updated")
    try await finishComparisonLoad(store)
    #expect(store.visiblePanes.map(\.title) == ["Updated"])
    #expect(store.panes[0].loadedImage?.cgImage === image)
    store.dataset.setAlias(b, " ")
    #expect(store.panes[0].title == "B")
    store.dataset.remove(a)
    #expect(store.dataset.configuration.sources.map(\.id) == [b.id])
    store.dataset.close(); restored.close()
}

@Test @MainActor func hiddenFoldersCanAllBeShownBeyondSix() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let browser = DatasetBrowser(defaults: nil)
    for i in 0..<6 { browser.addComparisonFolder(try fixture.directory("M\(i)")) }
    try await finishImageIndex(browser)
    let first = try #require(browser.configuration.sources.first)
    browser.setVisible(first, false)
    browser.addComparisonFolder(try fixture.directory("M6"))
    try await finishImageIndex(browser)
    #expect(browser.configuration.sources.count == 7 && browser.activeSources.count == 6)
    browser.setVisible(first, true)
    #expect(browser.activeSources.count == 7 && browser.configuration.sources[0].isVisible)
    let restored = DatasetBrowser(defaults: nil); restored.restore(browser.configuration)
    try await finishImageIndex(restored)
    #expect(restored.configuration.sources.count == 7 && restored.activeSources.count == 7)
    browser.close(); restored.close()
}

@Test @MainActor func comparisonsGrowBeyondSixAndRestoreAllSourcesAndViewports() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    var sources: [DatasetSource] = []
    for i in 0..<40 {
        try fixture.file("Method\(i)/1.png", validImage: true)
        sources.append(DatasetSource(name: "Method\(i)", path: fixture.root.appendingPathComponent("Method\(i)").path))
    }
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    let originalPresentation = store.presentation
    defer { store.presentation = originalPresentation }
    store.presentation = PresentationSettings()
    store.dataset.restore(DatasetConfiguration(sources: sources))
    try await finishComparisonLoad(store)
    #expect(store.dataset.errorMessage == nil)
    #expect(store.visiblePanes.count == 40)
    #expect(store.visiblePanes.allSatisfy { $0.loadedImage != nil })
    #expect(store.visiblePanes.map(\.title) == sources.map(\.name))
    #expect(Set(store.visiblePanes.map(\.id)).count == 40)
    store.presentation.customGrid = false
    let grid = store.presentationGeometry(viewportWidth: 900)
    #expect(grid.pageCount == 1 && grid.capacity >= 40)
    let values = store.visiblePanes.enumerated().map { index, pane in
        SVGComparisonExporter.Pane(id: pane.id, index: index, title: pane.title,
            image: pane.loadedImage?.cgImage, viewport: pane.viewport)
    }
    let svg = try #require(SVGComparisonExporter.export(panes: values, geometry: grid, settings: store.presentation))
    #expect(svg.contains("data-slot=\"39\""))
    #expect(svg.contains("Method39"))
    store.presentation.customGrid = true
    store.presentation.rows = 2; store.presentation.columns = 3
    let paged = store.presentationGeometry(viewportWidth: 900)
    #expect(paged.pageCount == 7 && paged.range(page: 6, paneCount: 40) == 36..<40)
    store.panes[39].viewport.zoomScale = 2
    let config = DatasetConfiguration(sources: store.dataset.configuration.sources, viewports: store.panes.map(\.viewport))
    let saved = try JSONDecoder().decode(DatasetConfiguration.self, from: JSONEncoder().encode(config))
    let restored = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    restored.dataset.restore(saved)
    try await finishComparisonLoad(restored)
    #expect(restored.visiblePanes.count == 40 && restored.panes[39].viewport.zoomScale == 2)
    store.dataset.setVisible(sources[0], false)
    #expect(store.visiblePanes.count == 39 && store.visiblePanes.last?.title == "Method39")
    try await finishComparisonLoad(store)
    store.dataset.setVisible(sources[0], true)
    try await finishComparisonLoad(store)
    #expect(store.visiblePanes.count == 40 && store.visiblePanes.last?.title == "Method39")
    store.dataset.close(); restored.dataset.close()
}

@Test @MainActor func sourceDragReordersImagesAndHiddenSourcesWithoutInvalidatingCache() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    var sources: [DatasetSource] = []
    for name in ["A", "B", "C"] {
        for image in ["1", "2"] { try fixture.file("\(name)/\(image).png", validImage: true) }
        sources.append(DatasetSource(name: name, path: fixture.root.appendingPathComponent(name).path))
    }
    sources[1].isEnabled = false
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    let originalPresentation = store.presentation
    defer { store.presentation = originalPresentation }
    store.presentation = PresentationSettings()
    store.dataset.restore(DatasetConfiguration(sources: sources, matching: .union, currentKey: "2.png"))
    try await finishComparisonLoad(store)
    let lastImage = try #require(store.panes[1].loadedImage?.cgImage)
    let revision = store.dataset.indexRevision
    store.dataset.reorderSource(sources[2].id, relativeTo: sources[0].id, after: false)
    #expect(store.visiblePanes.map(\.title) == ["C", "A"])
    #expect(store.panes[0].loadedImage?.cgImage === lastImage)
    try await finishComparisonLoad(store)
    #expect(store.dataset.current?.id == "2.png" && store.dataset.indexRevision == revision)
    #expect(store.dataset.configuration.sources.map(\.name) == ["C", "A", "B"])
    store.dataset.reorderSource(sources[1].id, relativeTo: sources[2].id, after: false)
    try await finishComparisonLoad(store)
    #expect(store.dataset.configuration.sources.map(\.name) == ["B", "C", "A"])
    store.dataset.reorderSource(sources[2].id, relativeTo: sources[0].id, after: true)
    try await finishComparisonLoad(store)
    #expect(store.visiblePanes.map(\.title) == ["A", "C"])
    let before = store.dataset.configuration.sources
    store.dataset.reorderSource(UUID(), relativeTo: sources[0].id, after: false)
    store.dataset.reorderSource(sources[0].id, relativeTo: sources[0].id, after: true)
    #expect(store.dataset.configuration.sources == before && !store.dataset.isScanning)
    store.dataset.close()
}

@Test @MainActor func datasetChoicesAreDefaultsForNewComparisonsAndSurviveClosing() async throws {
    let domain = "SampleStride.preferences-test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let browser = DatasetBrowser(defaults: defaults)
    browser.configuration.matching = .intersection
    browser.configuration.recursive = false
    browser.configuration.ignoreExtension = true
    browser.configuration.serial = true
    browser.configuration.preserveViewport = false
    browser.configuration.interval = 2.5
    let expected = DatasetBrowsingPreferences(browser.configuration)
    browser.close()
    let reopened = DatasetBrowser(defaults: defaults)
    #expect(DatasetBrowsingPreferences(reopened.configuration) == expected)
    #expect(DatasetBrowsingPreferences(reopened.newConfiguration()) == expected)
    #expect(reopened.configuration.sources.isEmpty && reopened.configuration.currentKey == nil)
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("A/1.png")
    reopened.addComparisonFolder(fixture.root.appendingPathComponent("A"))
    try await finishImageIndex(reopened)
    #expect(DatasetBrowsingPreferences(reopened.configuration) == expected)
    reopened.close()
}

@Test @MainActor func namedWorkspacePresetsRoundTripFoldersParametersAndCanBeUpdatedAndDeleted() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let domain = "SampleStride.presets-test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    let originalPresentation = store.presentation, originalMagnifier = store.magnifier
    defer { store.presentation = originalPresentation; store.magnifier = originalMagnifier }
    for folder in ["A", "B", "C"] {
        for file in ["1", "2"] { try fixture.file("\(folder)/\(file).png", validImage: true) }
    }
    let sources = [DatasetSource(name: "A", path: fixture.root.appendingPathComponent("A").path, alias: "Reference"),
                   DatasetSource(name: "B", path: fixture.root.appendingPathComponent("B").path, isEnabled: false),
                   DatasetSource(name: "C", path: fixture.root.appendingPathComponent("C").path, alias: "Result")]
    store.dataset.restore(DatasetConfiguration(sources: sources, matching: .union, recursive: false,
        ignoreExtension: true, currentKey: "2", interval: 2.5, folderBrowserRoot: fixture.root.path))
    try await finishComparisonLoad(store)
    store.presentation.customGrid = true; store.presentation.rows = 1; store.presentation.columns = 1
    store.presentation.scale = 1.4
    store.layoutPage = 1; store.showInspector = false; store.dataset.search = "2"
    store.panes[1].viewport.zoomMode = .manual; store.panes[1].viewport.zoomScale = 2
    store.magnifier.factor = 3.5; store.magnifier.showsBorder = false
    store.adjustments.light.exposureEV = 0.5
    store.saveWorkspacePreset(name: "  Study  ")
    let preset = try #require(store.workspacePresets.first)
    #expect(preset.name == "Study" && preset.document.dataset?.sources == sources)
    #expect(preset.document.magnifier?.factor == 3.5)
    let reopened = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    #expect(reopened.workspacePresets.count == 1)
    reopened.openWorkspacePreset(try #require(reopened.workspacePresets.first))
    try await finishComparisonLoad(reopened)
    #expect(reopened.dataset.configuration.sources == sources)
    #expect(reopened.visiblePanes.map(\.title) == ["Reference", "Result"])
    #expect(reopened.dataset.current?.id == "2" && reopened.dataset.search == "2")
    #expect(reopened.layoutPage == 1 && reopened.presentation.scale == 1.4)
    #expect(!reopened.showInspector && reopened.dataset.showsFolderTree)
    #expect(reopened.panes[1].viewport.zoomScale == 2)
    #expect(reopened.adjustments.light.exposureEV == 0.5 && !reopened.magnifier.showsBorder)
    reopened.dataset.setAlias(sources[2], "New Result")
    reopened.updateWorkspacePreset(preset)
    let saved = try #require(WorkspacePresetStore.load(from: defaults).first)
    #expect(saved.id == preset.id && saved.document.dataset?.sources[2].alias == "New Result")
    reopened.deleteWorkspacePreset(saved)
    #expect(WorkspacePresetStore.load(from: defaults).isEmpty)
    store.dataset.close(); reopened.dataset.close()
}

@Test @MainActor func quitFlushRestoresLatestWorkspaceWithoutWaitingForDebounce() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let domain = "SampleStride.snapshot-test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    try fixture.file("A/1.png", validImage: true); try fixture.file("A/2.png", validImage: true)
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    let originalPresentation = store.presentation
    defer { store.presentation = originalPresentation }
    store.dataset.restore(DatasetConfiguration(sources: [DatasetSource(name: "A", path: fixture.root.appendingPathComponent("A").path)]))
    try await finishComparisonLoad(store)
    store.dataset.go(to: 1); try await finishComparisonLoad(store)
    store.presentation.scale = 1.7
    store.dataset.configuration.recursive = false
    store.dataset.configuration.preserveViewport = false
    store.panes[0].viewport.zoomScale = 3
    store.panes[0].viewport.zoomMode = .manual
    store.showInspector = false
    store.flushWorkspaceState()
    let snapshot = try #require(WorkspaceSnapshotPersistence.load(from: defaults))
    #expect(snapshot.session?.presentation?.scale == 1.7)
    #expect(snapshot.session?.dataset?.currentKey == "2.png")
    let reopened = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    reopened.tryOpenLastSessionOnLaunch()
    try await finishComparisonLoad(reopened)
    #expect(reopened.presentation.scale == 1.7 && !reopened.showInspector)
    #expect(!reopened.dataset.configuration.recursive && !reopened.dataset.configuration.preserveViewport)
    #expect(reopened.dataset.current?.id == "2.png")
    #expect(reopened.panes[0].viewport.zoomScale == 3)
    store.dataset.close(); reopened.dataset.close()
}

@Test @MainActor func offlineWorkspaceKeepsDirectoriesAliasesAndSampleForReconnect() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    let domain = "SampleStride.offline-test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    for key in ["1", "2"] { try fixture.file("A/\(key).png", validImage: true) }
    let source = DatasetSource(name: "A", path: fixture.root.appendingPathComponent("A").path, alias: "My method")
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    store.dataset.restore(DatasetConfiguration(sources: [source], currentKey: "2.png"))
    try await finishComparisonLoad(store)
    store.flushWorkspaceState()
    fixture.remove()
    let reopened = WorkspaceStore(imageLoader: ImageLoader(), defaults: defaults)
    reopened.tryOpenLastSessionOnLaunch()
    try await finishComparisonLoad(reopened)
    #expect(reopened.dataset.configuration.sources == [source])
    #expect(reopened.dataset.configuration.currentKey == "2.png")
    #expect(reopened.visiblePanes.first?.title == "My method")
    #expect(!reopened.dataset.issues.isEmpty)
    for key in ["1", "2"] { try fixture.file("A/\(key).png", validImage: true) }
    reopened.dataset.rescan()
    try await finishComparisonLoad(reopened)
    #expect(reopened.dataset.current?.id == "2.png")
    #expect(reopened.visiblePanes.first?.loadedImage != nil)
    store.dataset.close(); reopened.dataset.close()
}

@Test @MainActor func rootOnlyBrowserPresetRestoresOrdinaryImagesWithoutLaterClearingThem() async throws {
    let fixture = try FolderFixture(); defer { fixture.remove() }
    try fixture.file("image.png", validImage: true)
    let store = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    store.importImages(urls: [fixture.root.appendingPathComponent("image.png")])
    for _ in 0..<500 {
        if store.panes[0].loadedImage != nil { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.panes[0].loadedImage != nil)
    store.dataset.setFolderBrowserRoot(fixture.root.path)
    store.saveWorkspacePreset(name: "Image and browser")
    let preset = try #require(store.workspacePresets.first)
    let reopened = WorkspaceStore(imageLoader: ImageLoader(), defaults: nil)
    reopened.openWorkspacePreset(preset)
    for _ in 0..<500 {
        if reopened.panes[0].loadedImage != nil { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reopened.panes[0].loadedImage?.url.lastPathComponent == "image.png")
    #expect(reopened.dataset.configuration.sources.isEmpty && !reopened.dataset.isScanning)
    #expect(reopened.dataset.folderTree.root?.url.path == fixture.root.path)
    try await Task.sleep(for: .milliseconds(50))
    #expect(reopened.panes[0].loadedImage != nil)
    store.dataset.close(); reopened.dataset.close()
    store.dataset.folderTree.root?.cancel(); reopened.dataset.folderTree.root?.cancel()
}
