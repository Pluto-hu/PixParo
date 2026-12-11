import AppKit
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

enum LinkMode: String, CaseIterable, Identifiable, Codable {
    case unlinked = "Free"
    case synced = "Synced"

    var id: String { rawValue }
}

private final class KeyMonitorHandle {
    private let monitor: Any

    init(_ monitor: Any) {
        self.monitor = monitor
    }

    deinit {
        NSEvent.removeMonitor(monitor)
    }
}

@Observable
@MainActor
final class WorkspaceStore {
    var layout: ComparisonLayout = .two {
        didSet {
            selectedPaneIDs.formIntersection(Set(visiblePanes.map(\.id)))
            if !visiblePanes.contains(where: { $0.id == activePaneID }) {
                activePaneID = visiblePanes.first?.id
            }
            publishOnNextMainTurn { [weak self] in
                self?.sanitizeCompareModeForLayout()
                self?.updateBlinkTimer()
            }
            scheduleWorkspaceSnapshotSave()
        }
    }
    var linkMode: LinkMode = .synced {
        didSet {
            scheduleWorkspaceSnapshotSave()
        }
    }
    var presentation = PresentationSettings.load() {
        didSet {
            presentation.save()
            scheduleDatasetPageLoad()
            if presentation.rows != oldValue.rows || presentation.columns != oldValue.columns || presentation.customGrid != oldValue.customGrid { layoutPage = 0 }
            scheduleWorkspaceSnapshotSave()
        }
    }
    var magnifier = MagnifierSettings.load() {
        didSet {
            if oldValue.placement != magnifier.placement {
                for pane in Array(magnifierRegions.keys) {
                    for index in magnifierRegions[pane]!.indices { magnifierRegions[pane]![index].previewOrigin = nil }
                }
            }
            if oldValue.multipleRegions && !magnifier.multipleRegions {
                for (pane, regions) in magnifierRegions {
                    let keep = regions.first(where: { $0.id == selectedMagnifierRegionID }) ?? regions.last
                    magnifierRegions[pane] = keep.map { [$0] } ?? []
                }
                if selectedMagnifierRegion == nil { selectMagnifierRegion(nil) }
            }
            magnifier.save()
        }
    }
    private(set) var magnifierRegions: [UUID: [MagnifierRegion]] = [:]
    private(set) var selectedMagnifierRegionID: UUID?
    private var selectedMagnifierPaneID: UUID?

    var selectedMagnifierRegion: MagnifierRegion? {
        guard let pane = panes.first(where: { $0.id == selectedMagnifierPaneID }) else { return nil }
        return magnifierRegions(for: pane).first(where: { $0.id == selectedMagnifierRegionID })
    }

    func selectMagnifierRegion(_ id: UUID?, from paneID: UUID? = nil) {
        selectedMagnifierRegionID = id
        selectedMagnifierPaneID = id == nil ? nil : paneID
    }

    func setMagnifierRegion(_ rect: CGRect, from paneID: UUID) {
        guard rect.width > 0, rect.height > 0, panes.contains(where: { $0.id == paneID && $0.loadedImage != nil }) else { return }
        let number = (magnifierRegions.values.flatMap { $0 }.map(\.number).max() ?? 0) + 1
        let region = MagnifierRegion(rect: rect.clampedUnit(), settings: magnifier.sanitized(), number: magnifier.multipleRegions ? number : 1)
        let targets = linkMode == .synced ? visiblePanes.filter { $0.loadedImage != nil }.map(\.id) : [paneID]
        for id in targets {
            if magnifier.multipleRegions { magnifierRegions[id, default: []].append(region) }
            else { magnifierRegions[id] = [region] }
        }
        selectMagnifierRegion(region.id, from: paneID)
    }

    func magnifierRegions(for pane: ImagePaneState) -> [MagnifierRegion] {
        guard pane.loadedImage != nil else { return [] }
        return (magnifierRegions[pane.id] ?? []).map { region in
            var spec = region
            if !spec.hasCustomStyle {
                spec.settings = magnifier.sanitized()
                if magnifier.multipleRegions {
                    spec.settings.sourceColor = MagnifierGeometry.automaticColor(number: spec.number)
                    spec.settings.borderColor = spec.settings.sourceColor
                }
            }
            spec.settings.multipleRegions = magnifier.multipleRegions
            spec.settings.placement = magnifier.placement
            return spec
        }
    }

    private func editMagnifier(_ id: UUID, from paneID: UUID, _ edit: (inout MagnifierRegion) -> Void) {
        let targets = linkMode == .synced ? Array(magnifierRegions.keys) : [paneID]
        for target in targets {
            guard let index = magnifierRegions[target]?.firstIndex(where: { $0.id == id }) else { continue }
            edit(&magnifierRegions[target]![index])
        }
    }

    func updateMagnifierRect(_ id: UUID, from paneID: UUID, rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        editMagnifier(id, from: paneID) { $0.rect = rect.clampedUnit() }
    }

    func moveMagnifierPreview(_ id: UUID, from paneID: UUID, origin: CGPoint) {
        editMagnifier(id, from: paneID) { $0.previewOrigin = CGPoint(x: min(max(origin.x, 0), 1), y: min(max(origin.y, 0), 1)) }
    }

    var editingMagnifierSettings: MagnifierSettings { selectedMagnifierRegion?.settings ?? magnifier }
    func setEditingMagnifierSettings(_ settings: MagnifierSettings) {
        guard let id = selectedMagnifierRegionID, let paneID = selectedMagnifierPaneID, selectedMagnifierRegion != nil else { magnifier = settings; return }
        editMagnifier(id, from: paneID) { $0.settings = settings.sanitized(); $0.hasCustomStyle = true }
    }

    func deleteSelectedMagnifierRegion() {
        guard let id = selectedMagnifierRegionID, let paneID = selectedMagnifierPaneID else { return }
        let targets = linkMode == .synced ? Array(magnifierRegions.keys) : [paneID]
        for target in targets {
            magnifierRegions[target]?.removeAll { $0.id == id }
            if magnifierRegions[target]?.isEmpty == true { magnifierRegions.removeValue(forKey: target) }
        }
        selectMagnifierRegion(nil)
    }

    func clearMagnifierRegions() { magnifierRegions.removeAll(); selectMagnifierRegion(nil) }

    var layoutPage = 0 {
        didSet { if layoutPage != oldValue { clearSelection(); scheduleWorkspaceSnapshotSave(); scheduleDatasetPageLoad() } }
    }
    var highlightRect: CGRect?
    var showInspector = true { didSet { scheduleWorkspaceSnapshotSave() } }
    var selectedTopInfoFieldIDs = TopInfoOverlayPreferences.loadSelectedFieldIDs() {
        didSet {
            guard selectedTopInfoFieldIDs != oldValue else {
                return
            }

            TopInfoOverlayPreferences.saveSelectedFieldIDs(selectedTopInfoFieldIDs)
        }
    }
    var selectedExifFieldIDs = ExifOverlayPreferences.loadSelectedFieldIDs() {
        didSet {
            guard selectedExifFieldIDs != oldValue else {
                return
            }

            ExifOverlayPreferences.saveSelectedFieldIDs(selectedExifFieldIDs)
        }
    }
    var adjustments = ComparisonAdjustments() {
        didSet {
            guard adjustments != oldValue else {
                return
            }

            let previous = oldValue
            let current = adjustments
            publishOnNextMainTurn { [weak self] in
                self?.processAdjustmentsChange(from: previous, to: current)
            }
        }
    }
    var activeHistogram: ImageHistogram?
    var activePixelReadout: PixelReadout?
    var referencePixelReadout: PixelReadout?
    var activePixelDeltaE: Double?
    var comparisonCanvasSize: CGSize = .zero
    var blinkShowsSecondary = false
    private(set) var emphasizesClippingIndicators = false
    var savedPresets: [SavedAdjustmentPreset] = AdjustmentPresetStore.loadPresets()
    private(set) var recentSessions: [URL] = RecentSessionsStore.load()
    var statusMessage = L10n.string("status.open_images")

    let dataset: DatasetBrowser
    @ObservationIgnored private let defaults: UserDefaults?
    private(set) var workspacePresets: [SavedWorkspacePreset] = []
    private var datasetPaneLoadTasks: [Int: Task<Void, Never>] = [:]
    private var datasetPendingPaths: [Int: String] = [:]
    private var datasetWorkingSetTask: Task<Void, Never>?
    private var datasetPrefetchedPaths: [String]?
    private var datasetCacheReady = false
    private var datasetPrefetchTask: Task<Void, Never>?
    private var datasetCacheResetTask: Task<Void, Never>?
    private var datasetIndexRevision: UUID?
    private var displayedDatasetPaneCount: Int?
    private var displayedDatasetSourceIDs: [UUID] = []
    private var displayedDatasetSampleID: String?
    private var datasetPageSignature: DatasetPageSignature?
    private var datasetPageJobID = UUID()
    private var datasetSamplePaths: [UUID: String] = [:]
    private var datasetPageRequestScheduled = false
    private(set) var datasetPageCompleted = 0
    private(set) var datasetPageTotal = 0
    private(set) var isDatasetLoading = false
    private(set) var displayedSampleName: String?
    private var histogramTask: Task<Void, Never>?
    private var datasetRevision = UUID()
    private var didRestoreOnLaunch = false
    private(set) var panes: [ImagePaneState]

    private let imageLoader: ImageLoader
    private let imageAdjustmentRenderer = ImageAdjustmentRenderer.shared
    private let imageAnalysisRenderer = ImageAnalysisRenderer.shared
    private let twoPaneAnalysisRenderer = TwoPaneAnalysisRenderer.shared
    private(set) var selectedPaneIDs: Set<UUID> = []
    private var activePaneID: UUID?
    private var adjustmentDispatchTask: Task<Void, Never>?
    private var blinkTimer: Timer?
    private var bypassKeyMonitorHandle: KeyMonitorHandle?
    private(set) var temporaryBypassPreview = false
    private var adjustedImageCache: [UUID: CGImage] = [:]
    private var adjustmentDragCount = 0
    private var usesPreviewQuality = false
    private var autosaveTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var opticsByFilePath: [String: OpticsAdjustments] = PaneOpticsStore.load()
    private var syncingOpticsFromPaneChange = false
    private var pendingAdjustments: ComparisonAdjustments?
    private var isAdjustmentCommitScheduled = false

    init(imageLoader: ImageLoader = .shared, defaults: UserDefaults? = .standard, indexCache: DatasetIndexCache = DatasetIndexCache()) {
        self.defaults = defaults
        self.dataset = DatasetBrowser(defaults: defaults, indexCache: indexCache)
        self.workspacePresets = WorkspacePresetStore.load(from: defaults)
        self.imageLoader = imageLoader
        panes = (0..<6).map { ImagePaneState(slot: $0) }
        activePaneID = panes.first?.id
        var initial = ComparisonAdjustments()
        initial.inspector.expandedSections = InspectorPreferences.loadExpandedSections()
        initial.inspector.histogramDisplayMode = InspectorPreferences.loadHistogramDisplayMode()
        let autosaved = AdjustmentSessionPersistence.loadValues(from: defaults)
        let restoredAutosave = autosaved != nil
        if let autosaved {
            initial = autosaved.applying(to: initial)
            initial.inspector.expandedSections = InspectorPreferences.loadExpandedSections()
        }
        adjustments = initial
        installBypassKeyMonitor()
        dataset.onSelection = { [weak self] in self?.loadDatasetSample() }
        dataset.preferredSourceIDs = { [weak self] in
            guard let self else { return [] }
            let sources = self.dataset.activeSources
            let geometry = PresentationGeometry(settings: self.presentation, paneCount: sources.count,
                presetColumns: ComparisonLayout.bestFit(forPaneCount: sources.count).columnCount,
                viewportWidth: max(self.comparisonCanvasSize.width, 1), imageAspect: 4.0 / 3.0)
            return sources[geometry.range(page: self.layoutPage, paneCount: sources.count)].map(\.id)
        }
        dataset.onConfiguration = { [weak self] in
            self?.refreshDatasetTitles()
            self?.scheduleWorkspaceSnapshotSave()
        }
        dataset.canAdvance = { [weak self] in
            guard let self else { return false }
            return !self.isDatasetLoading && !self.visiblePanes.contains { $0.loadState == .loading }
        }

        if restoredAutosave {
            statusMessage = L10n.string("status.autosave_restored")
        }
    }


    func refreshLocalizedStatus() {
        if dataset.isScanning {
            statusMessage = L10n.string("dataset.scanning")
        } else if isDatasetLoading, let sample = dataset.current {
            statusMessage = L10n.string("dataset.loading_sample", sample.name)
        } else if dataset.isActive, let sample = dataset.current {
            statusMessage = L10n.string("dataset.current_sample", dataset.position + 1, dataset.samples.count, sample.name)
        } else if dataset.isActive {
            statusMessage = L10n.string("dataset.no_samples")
        } else if let image = activePane?.loadedImage {
            statusMessage = L10n.string(image.isPreview ? "status.loaded_preview" : "status.loaded_file", image.metadata.fileName)
        } else {
            statusMessage = L10n.string("status.open_images")
        }
    }

    var visiblePanes: [ImagePaneState] {
        let count = dataset.isActive ? (displayedDatasetPaneCount ?? (dataset.configuration.serial ? min(1, dataset.activeSources.count) : dataset.activeSources.count)) : layout.paneCount
        return Array(panes.prefix(count))
    }

    var activePane: ImagePaneState? {
        if let activePaneID {
            return panes.first(where: { $0.id == activePaneID })
        }

        return visiblePanes.first
    }

    func isSelected(_ pane: ImagePaneState) -> Bool {
        selectedPaneIDs.contains(pane.id)
    }

    func selectPane(_ paneID: UUID) {
        selectedPaneIDs = [paneID]
        guard activePaneID != paneID else {
            return
        }

        publishOnNextMainTurn { [weak self] in
            self?.applySelectPane(paneID)
        }
    }

    private func applySelectPane(_ paneID: UUID) {
        guard activePaneID != paneID else {
            return
        }

        persistOpticsForActivePane()
        activePaneID = paneID
        loadOpticsForActivePane()
        refreshActiveHistogram()
    }

    func openImages(replacing paneID: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = paneID == nil
        panel.message = L10n.string("open_panel.message")

        if panel.runModal() == .OK {
            importImages(urls: panel.urls, replacing: paneID)
        }
    }

    func importImages(urls: [URL], replacing paneID: UUID? = nil) {
        let normalizedURLs = urls.filter { !$0.pathExtension.isEmpty && !$0.hasDirectoryPath }
        guard !normalizedURLs.isEmpty else {
            statusMessage = L10n.string("status.no_loadable_files")
            return
        }

        if dataset.isActive { dataset.close() }
        if let paneID, let pane = panes.first(where: { $0.id == paneID }), let firstURL = normalizedURLs.first {
            load(url: firstURL, into: pane)
            return
        }

        if normalizedURLs.count == 1, let activePane, visiblePanes.contains(where: { $0.id == activePane.id }) {
            load(url: normalizedURLs[0], into: activePane)
            return
        }

        let targets = Array(visiblePanes.prefix(normalizedURLs.count))
        for (pane, url) in zip(targets, normalizedURLs) {
            load(url: url, into: pane)
        }

        if normalizedURLs.count > targets.count {
            statusMessage = L10n.string("status.loaded_first_n_files", targets.count, layout.paneCount)
        }
    }

    func loadDroppedItemProviders(_ providers: [NSItemProvider], into paneID: UUID) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] data, _ in
            guard
                let self,
                let data,
                let url = URL(dataRepresentation: data, relativeTo: nil)
            else {
                return
            }

            Task { @MainActor in
                if url.hasDirectoryPath {
                    self.dataset.restore(DatasetConfiguration(sources: [DatasetSource(name: url.lastPathComponent, path: url.path)]))
                } else {
                    self.importImages(urls: [url], replacing: paneID)
                }
            }
        }

        return true
    }

    func updateViewport(from paneID: UUID, viewport: ViewportState) {
        // Input callbacks run outside SwiftUI layout. Commit synchronously so
        // the next render cannot replace a newer wheel step with an older one.
        applyViewportUpdate(from: paneID, viewport: viewport)
    }

    func updateViewportGeometry(from paneID: UUID, previous: ViewportState, resolved: ViewportState) {
        guard let pane = panes.first(where: { $0.id == paneID }) else { return }
        let token = pane.loadToken
        publishOnNextMainTurn {
            // A queued geometry report must never undo a subsequent input or
            // reset. Each pane resolves its own bounds without broadcasting.
            guard pane.loadToken == token, pane.viewport == previous else { return }
            pane.viewport = resolved.clamped()
        }
    }

    func zoomIn() { zoomActiveImage(by: 1.25) }
    func zoomOut() { zoomActiveImage(by: 1 / 1.25) }

    private func zoomActiveImage(by factor: CGFloat) {
        guard let pane = activePane, let image = displayCGImage(for: pane) else { return }
        let grid = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        let geometry = ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: grid.imageSize, viewport: pane.viewport, sizing: presentation.sizing)
        let next = geometry.zoomed(by: factor)
        mutateActiveViewport { $0 = next }
    }

    func resetImageZoom() { fitAllImages() }

    func clearSelection() { selectedPaneIDs.removeAll(); selectMagnifierRegion(nil) }

    func handleCanvasClick(at point: CGPoint, toggling: Bool = false) {
        let grid = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        let range = grid.range(page: layoutPage, paneCount: visiblePanes.count)
        for (index, pane) in visiblePanes[range].enumerated() {
            guard let image = displayCGImage(for: pane) else { continue }
            let cell = grid.cellRect(at: index)
            let local = CGPoint(x: point.x - cell.minX, y: point.y - cell.minY)
            let viewport = ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: grid.imageSize, viewport: pane.viewport, sizing: presentation.sizing)
            let imageBounds = CGRect(origin: .zero, size: grid.imageSize)
            let caption = CGRect(x: 0, y: grid.imageSize.height + grid.magnifierHeight, width: cell.width, height: grid.captionHeight)
            if (imageBounds.contains(local) && viewport.imageRect.contains(local)) || caption.contains(local) {
                if toggling {
                    if selectedPaneIDs.contains(pane.id) { selectedPaneIDs.remove(pane.id) }
                    else { selectedPaneIDs.insert(pane.id) }
                    applySelectPane(pane.id)
                } else { selectPane(pane.id) }
                return
            }
        }
        if !toggling { clearSelection() }
    }

    func selectPanes(intersecting rect: CGRect) {
        let grid = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        let range = grid.range(page: layoutPage, paneCount: visiblePanes.count)
        selectedPaneIDs = Set(visiblePanes[range].enumerated().compactMap { index, pane in
            pane.loadedImage != nil && grid.cellRect(at: index).intersects(rect) ? pane.id : nil
        })
    }

    private func effectiveActiveZoomScale() -> CGFloat {
        guard let pane = activePane, let image = displayCGImage(for: pane) else { return 1 }
        let grid = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        return ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: grid.imageSize, viewport: pane.viewport, sizing: presentation.sizing).scale
    }

    func setPresentationScale(_ scale: Double) {
        guard scale.isFinite else { return }
        let current = presentation.sanitized().scale
        scalePresentation(by: min(max(scale, 0.25), 3) / current)
    }

    func resetPresentationScale() {
        setPresentationScale(1)
    }

    func scalePresentation(by factor: CGFloat) {
        guard factor.isFinite, factor > 0, factor != 1 else { return }
        let oldScale = presentation.sanitized().scale
        let newScale = min(max(oldScale * factor, 0.25), 3)
        let ratio = newScale / oldScale
        guard ratio != 1 else { return }
        // Zoomed content grows with its frame; fit viewports remain automatic.
        for pane in panes where pane.viewport.zoomMode != .fit {
            var viewport = pane.viewport
            viewport.zoomScale = (viewport.zoomMode == .actual ? 1 : viewport.zoomScale) * ratio
            viewport.zoomMode = .manual
            pane.viewport = viewport.clamped()
        }
        presentation.scale = newScale
    }

    func fitAllImages() {
        presentation.sizing = .fit
        for pane in panes {
            pane.viewport = pane.viewport.fittingWholeImage()
        }
        scheduleWorkspaceSnapshotSave()
    }

    func fitToWindow() {
        presentation.sizing = .fit
        mutateActiveViewport { viewport in
            viewport.zoomMode = .fit
        }
    }

    func actualPixels() {
        mutateActiveViewport { viewport in
            viewport.zoomMode = .actual
            viewport.zoomScale = 1.0
        }
    }

    func rotateLeft() {
        mutateActiveViewport { viewport in
            viewport.rotationQuarterTurns -= 1
        }
    }

    func rotateRight() {
        mutateActiveViewport { viewport in
            viewport.rotationQuarterTurns += 1
        }
    }

    func captureHighlightFromActivePane() {
        guard let activePane else {
            return
        }

        let rect = activePane.viewport.visibleRectNormalized.clampedUnit()
        guard rect.width > 0, rect.height > 0 else {
            statusMessage = L10n.string("status.no_visible_region")
            return
        }

        highlightRect = rect
        statusMessage = L10n.string("status.captured_region", activePane.title)
    }

    func clearHighlight() {
        highlightRect = nil
        statusMessage = L10n.string("status.cleared_region")
    }

    func updateAdjustmentValue(_ keyPath: WritableKeyPath<ComparisonAdjustments, Double>, to value: Double) {
        var next = adjustments
        guard next[keyPath: keyPath] != value else {
            return
        }
        next[keyPath: keyPath] = value
        commitAdjustments(next)
    }

    func updateAdjustmentFlag(_ keyPath: WritableKeyPath<ComparisonAdjustments, Bool>, to value: Bool) {
        var next = adjustments
        guard next[keyPath: keyPath] != value else {
            return
        }
        next[keyPath: keyPath] = value
        commitAdjustments(next)
    }

    func mutateAdjustments(_ transform: (inout ComparisonAdjustments) -> Void) {
        var next = adjustments
        transform(&next)
        commitAdjustments(next)
    }

    func resetAdjustments() {
        resetAllAdjustments()
    }

    func resetAllAdjustments() {
        var next = adjustments
        next.resetAllAdjustments()
        commitAdjustments(next)
    }

    func resetSection(_ section: AdjustmentSectionID, optionKey: Bool = false) {
        var next = adjustments
        next.resetSection(section)
        if optionKey {
            if section.isAdjustmentSection {
                next.inspector.enabledSections.insert(section)
            } else {
                next.inspector.enabledSections = InspectorPresentationState.default.enabledSections
            }
        }
        commitAdjustments(next)
    }

    func resetControl(_ keyPath: WritableKeyPath<ComparisonAdjustments, Double>) {
        var next = adjustments
        next[keyPath: keyPath] = ComparisonAdjustments.neutral[keyPath: keyPath]
        commitAdjustments(next)
    }

    func toggleSectionExpanded(_ section: AdjustmentSectionID, optionKey: Bool) {
        var next = adjustments
        if optionKey {
            next.inspector.expandedSections = [section]
        } else if next.inspector.expandedSections.contains(section) {
            next.inspector.expandedSections.remove(section)
        } else {
            next.inspector.expandedSections.insert(section)
        }
        commitAdjustments(next)
    }

    func toggleSectionEnabled(_ section: AdjustmentSectionID) {
        guard section.isAdjustmentSection else {
            return
        }

        var next = adjustments
        if next.inspector.enabledSections.contains(section) {
            next.inspector.enabledSections.remove(section)
        } else {
            next.inspector.enabledSections.insert(section)
        }
        commitAdjustments(next)
    }

    func setBypassAllAdjustments(_ bypass: Bool) {
        var next = adjustments
        next.inspector.bypassAllAdjustments = bypass
        commitAdjustments(next)
    }

    func setMonochromeCompare(_ enabled: Bool) {
        var next = adjustments
        next.blackAndWhite.monochromeCompare = enabled
        if enabled, next.compareMode.mode == .lumaOnly {
            next.compareMode.mode = .normal
        }
        commitAdjustments(next)
    }

    func setCompareMode(_ mode: CompareMode) {
        var next = adjustments
        guard !next.blackAndWhite.monochromeCompare || mode != .lumaOnly else {
            return
        }
        guard CompareMode.cases(for: layout).contains(mode) else {
            return
        }
        next.compareMode.mode = mode
        commitAdjustments(next)
        updateBlinkTimer()
        remindActualPixelsIfNeeded(for: mode)
    }

    func setNoiseEmphasisPreview(_ enabled: Bool) {
        var next = adjustments
        next.noise.noiseEmphasisPreview = enabled
        commitAdjustments(next)
        if enabled {
            remindActualPixelsIfNeeded(for: .noiseEmphasis)
        }
    }

    func displayCGImage(for pane: ImagePaneState) -> CGImage? {
        if isBlinkCompareActive {
            let sources = visiblePanes.prefix(2).compactMap { adjustedImageCache[$0.id] ?? $0.renderedCGImage ?? $0.loadedImage?.cgImage }
            guard sources.count == 2 else {
                return pane.renderedCGImage ?? pane.loadedImage?.cgImage
            }
            return blinkShowsSecondary ? sources[1] : sources[0]
        }

        return pane.renderedCGImage ?? pane.loadedImage?.cgImage
    }

    var isBlinkCompareActive: Bool {
        layout == .two && adjustments.compareMode.mode == .blink
    }

    var isWipeCompareActive: Bool {
        layout == .two && adjustments.compareMode.mode == .wipe
    }

    func setAdjustmentDragActive(_ active: Bool) {
        if active {
            adjustmentDragCount += 1
        } else {
            adjustmentDragCount = max(0, adjustmentDragCount - 1)
        }

        let nextPreview = adjustmentDragCount > 0
        guard usesPreviewQuality != nextPreview else {
            if active {
                scheduleAdjustmentRefresh()
            }
            return
        }

        usesPreviewQuality = nextPreview
        scheduleAdjustmentRefresh()
    }

    func setLightClippingPreviewActive(_ active: Bool) {
        guard emphasizesClippingIndicators != active else {
            return
        }
        publishOnNextMainTurn { [weak self] in
            self?.emphasizesClippingIndicators = active
        }
    }

    func setWipePosition(_ position: Double) {
        var next = adjustments
        next.compareMode.wipePosition = min(max(position, 0), 1)
        commitAdjustments(next)
    }

    func loadDefaultAdjustmentPreset() {
        var next = ComparisonAdjustments()
        next.inspector = adjustments.inspector
        commitAdjustments(next)
        statusMessage = L10n.string("status.preset_default_loaded")
    }

    func copySectionAdjustments(_ section: AdjustmentSectionID) {
        guard section.isAdjustmentSection else {
            return
        }

        SectionClipboard.copy(SectionClipboardPayload(section: section, from: adjustments))
        statusMessage = L10n.string("status.section_copied", L10n.string(section.titleKey))
    }

    func pasteSectionAdjustments() {
        guard let payload = SectionClipboard.paste() else {
            statusMessage = L10n.string("status.section_paste_failed")
            return
        }

        commitAdjustments(payload.applying(to: adjustments))
        statusMessage = L10n.string("status.section_pasted", L10n.string(payload.section.titleKey))
    }

    func saveSessionToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.sampleStrideSession]
        panel.nameFieldStringValue = SampleStrideSessionFile.defaultFilenameWithTimestamp()
        panel.message = L10n.string("session.save_panel_message")

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        persistSession(to: url)
    }

    func openSessionFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.sampleStrideSession]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.string("session.open_panel_message")

        guard panel.runModal() == .OK, let url = panel.urls.first else {
            return
        }

        loadSession(from: url)
    }

    func showsCropOverlay(for pane: ImagePaneState) -> Bool {
        adjustments.inspector.enabledSections.contains(.geometry)
            && adjustments.geometry.showCropOverlay
    }

    func allowsCropEditing(for pane: ImagePaneState) -> Bool {
        showsCropOverlay(for: pane) && isSelected(pane)
    }

    var cropRectNormalized: CGRect {
        adjustments.geometry.cropRectNormalized.clampedUnit()
    }

    func setCropRectNormalized(_ rect: CGRect) {
        var next = adjustments
        next.geometry.cropRectNormalized = rect.clampedUnit()
        commitAdjustments(next)
    }

    func resetCropRect() {
        var next = adjustments
        next.geometry.cropRectNormalized = GeometryAdjustments.defaultCropRect
        commitAdjustments(next)
    }

    func reloadRecentSessions() {
        recentSessions = RecentSessionsStore.load()
    }

    func openRecentSession(at url: URL) {
        loadSession(from: url)
    }

    func removeRecentSession(at url: URL) {
        RecentSessionsStore.remove(url)
        reloadRecentSessions()
    }

    func clearRecentSessions() {
        RecentSessionsStore.clear()
        reloadRecentSessions()
    }

    var showsTwoPaneDeltaReadout: Bool {
        layout == .two && (adjustments.compareMode.mode == .deltaE || adjustments.compareMode.mode == .absoluteDifference)
    }

    var showTopInfoBar: Bool {
        !selectedTopInfoFieldIDs.isEmpty
    }

    var topInfoOverlayFields: [TopInfoOverlayField] {
        TopInfoOverlayField.allCases
    }

    var canSelectAllTopInfoOverlayFields: Bool {
        Set(TopInfoOverlayField.allCases.map(\.id)) != selectedTopInfoFieldIDs
    }

    var showExifOverlay: Bool {
        !selectedExifFieldIDs.isEmpty
    }

    var exifOverlayFields: [ExifOverlayField] {
        ExifOverlayField.allCases
    }

    var availableExifOverlayFieldIDs: Set<String> {
        guard let metadata = activePane?.loadedImage?.metadata else {
            return Set(ExifOverlayField.allCases.map(\.id))
        }

        return Set(metadata.exifFields.map(\.id))
    }

    var canSelectAllExifOverlayFields: Bool {
        !availableExifOverlayFieldIDs.isSubset(of: selectedExifFieldIDs)
    }

    func hasLensMetadata(for pane: ImagePaneState?) -> Bool {
        guard let pane, let metadata = pane.loadedImage?.metadata else {
            return false
        }

        return metadata.exifFields.contains { field in
            (field.id == "lens_model" || field.id == "focal_length") && !field.value.isEmpty
        }
    }

    func isTopInfoOverlayFieldSelected(_ field: TopInfoOverlayField) -> Bool {
        selectedTopInfoFieldIDs.contains(field.id)
    }

    func selectAllTopInfoOverlayFields() {
        selectedTopInfoFieldIDs = Set(TopInfoOverlayField.allCases.map(\.id))
    }

    func clearTopInfoOverlayFields() {
        selectedTopInfoFieldIDs.removeAll()
    }

    func setTopInfoOverlayField(_ field: TopInfoOverlayField, isSelected: Bool) {
        if isSelected {
            selectedTopInfoFieldIDs.insert(field.id)
        } else {
            selectedTopInfoFieldIDs.remove(field.id)
        }
    }

    func topInfoLines(for pane: ImagePaneState) -> [String] {
        guard let metadata = pane.loadedImage?.metadata else {
            return selectedTopInfoFieldIDs.contains(TopInfoOverlayField.paneTitle.rawValue) ? [pane.title] : []
        }

        return metadata.topInfoLines(for: selectedTopInfoFieldIDs, paneTitle: pane.title)
    }

    func isExifOverlayFieldSelected(_ field: ExifOverlayField) -> Bool {
        selectedExifFieldIDs.contains(field.id)
    }

    func isExifOverlayFieldAvailable(_ field: ExifOverlayField) -> Bool {
        availableExifOverlayFieldIDs.contains(field.id)
    }

    func selectAllExifOverlayFields() {
        selectedExifFieldIDs.formUnion(availableExifOverlayFieldIDs)
    }

    func clearExifOverlayFields() {
        selectedExifFieldIDs.removeAll()
    }

    func setExifOverlayField(_ field: ExifOverlayField, isSelected: Bool) {
        if isSelected {
            selectedExifFieldIDs.insert(field.id)
        } else {
            selectedExifFieldIDs.remove(field.id)
        }
    }

    func exifSummary(for metadata: ImageMetadata) -> String? {
        metadata.exifSummary(for: selectedExifFieldIDs)
    }

    func setTemporaryBypassPreview(_ enabled: Bool) {
        guard temporaryBypassPreview != enabled else {
            return
        }

        publishOnNextMainTurn { [weak self] in
            guard let self, self.temporaryBypassPreview != enabled else {
                return
            }
            self.temporaryBypassPreview = enabled
            self.applyAdjustmentsToLoadedPanes()
        }
    }

    func resetAllAdjustmentsIncludingInspector() {
        var next = ComparisonAdjustments()
        next.inspector.expandedSections = adjustments.inspector.expandedSections
        next.inspector.histogramDisplayMode = adjustments.inspector.histogramDisplayMode
        next.inspector.pixelSampleSize = adjustments.inspector.pixelSampleSize
        commitAdjustments(next)
    }

    func setToneCurvePreset(_ preset: ToneCurvePreset, channel: ToneCurveChannel) {
        var next = adjustments
        next.toneCurve.setPreset(preset, for: channel)
        commitAdjustments(next)
    }

    func setToneCurveCustomPoints(_ points: ToneCurvePoints, channel: ToneCurveChannel) {
        var next = adjustments
        var stored = points
        stored.clampMonotonic()
        if stored.isLinear {
            next.toneCurve.setCustomPoints(nil, for: channel)
        } else {
            next.toneCurve.setCustomPoints(stored, for: channel)
        }
        commitAdjustments(next)
    }

    func resetToneCurveMaster() {
        var next = adjustments
        next.toneCurve.resetMaster()
        commitAdjustments(next)
    }

    func resetToneCurveRGB() {
        var next = adjustments
        next.toneCurve.resetRGB()
        commitAdjustments(next)
    }

    func setPixelSampleSize(_ size: PixelSampleSize) {
        var next = adjustments
        next.inspector.pixelSampleSize = size
        commitAdjustments(next)
    }

    func setHistogramDisplayMode(_ mode: HistogramDisplayMode) {
        var next = adjustments
        next.inspector.histogramDisplayMode = mode
        commitAdjustments(next)
    }

    func exportSVGToFile(selectedOnly: Bool = false) {
        guard !isDatasetLoading else { return }
        let grid = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        let displayed = visiblePanes[grid.range(page: layoutPage, paneCount: visiblePanes.count)]
        let values = displayed.enumerated().map { index, pane in
            SVGComparisonExporter.Pane(id: pane.id, index: index, title: pane.title,
                image: displayCGImage(for: pane) ?? pane.loadedImage?.cgImage, viewport: pane.viewport, magnifiers: magnifierRegions(for: pane))
        }
        guard let svg = SVGComparisonExporter.export(panes: values, geometry: grid, settings: presentation,
                selectedIDs: selectedOnly ? selectedPaneIDs : nil) else {
            statusMessage = L10n.string("status.export_no_images")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = TimestampedFilename.make(fromDefaultFilename: "SampleStride.svg")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try svg.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = L10n.string("status.export_saved", url.lastPathComponent)
        } catch { statusMessage = L10n.string("status.export_failed") }
    }

    func exportComparisonToFile() {
        guard !isDatasetLoading else { return }
        let geometry = presentationGeometry(viewportWidth: comparisonCanvasSize.width)
        let displayed = visiblePanes[geometry.range(page: layoutPage, paneCount: visiblePanes.count)]
        guard displayed.contains(where: { $0.loadedImage != nil }) else {
            statusMessage = L10n.string("status.export_no_images")
            return
        }
        let loaded = displayed.map { pane in
            ComparisonExportRenderer.PresentationPane(
                title: pane.title,
                image: displayCGImage(for: pane) ?? pane.loadedImage?.cgImage,
                viewport: pane.viewport, magnifiers: magnifierRegions(for: pane)
            )
        }
        guard let composite = ComparisonExportRenderer.renderPresentation(panes: loaded, geometry: geometry, settings: presentation) else {
            statusMessage = L10n.string("status.export_failed")
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .tiff]
        panel.nameFieldStringValue = TimestampedFilename.make(
            fromDefaultFilename: L10n.string("export.default_filename")
        )
        panel.message = L10n.string("export.save_panel_message")

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        let type = UTType(filenameExtension: url.pathExtension) ?? .png
        let success: Bool
        if type.conforms(to: .tiff) {
            success = writeTIFF(cgImage: composite, to: url)
        } else {
            success = writePNG(cgImage: composite, to: url)
        }

        statusMessage = success
            ? L10n.string("status.export_saved", url.lastPathComponent)
            : L10n.string("status.export_failed")
    }

    func toggleInspector() {
        showInspector.toggle()
    }

    func autoBalanceColorFromActivePane() {
        guard
            let activePane,
            let cgImage = adjustedImageCache[activePane.id] ?? activePane.loadedImage?.cgImage,
            let estimate = ColorBalanceEstimator.estimate(from: cgImage)
        else {
            statusMessage = L10n.string("status.auto_balance_failed")
            return
        }

        var next = adjustments
        next.color.temperature = estimate.temperature
        next.color.tint = estimate.tint
        commitAdjustments(next)
        statusMessage = L10n.string("status.auto_balance_applied")
    }

    func openMostRecentSession() {
        guard let url = recentSessions.first else {
            statusMessage = L10n.string("status.no_recent_session")
            return
        }

        loadSession(from: url)
    }

    func tryOpenLastSessionOnLaunch() {
        guard !didRestoreOnLaunch else { return }
        didRestoreOnLaunch = true
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "--dataset"), arguments.indices.contains(flag + 1) {
            let parent = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
            if let urls = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                    .sorted { DatasetScanner.naturalOrder($0.lastPathComponent, $1.lastPathComponent) }
                if !folders.isEmpty { dataset.restore(DatasetConfiguration(sources: folders.map { DatasetSource(name: $0.lastPathComponent, path: $0.path) })); return }
            }
        }
        guard visiblePanes.allSatisfy({ $0.loadedImage == nil }) else {
            return
        }

        if WorkspaceSnapshotPersistence.load(from: defaults) != nil {
            restoreWorkspaceSnapshotIfNeeded()
            return
        }
        if LaunchWorkspacePreferences.openLastSessionOnLaunch,
           let url = RecentSessionsStore.load().first {
            loadSession(from: url)
            statusMessage = L10n.string("status.opened_last_session", url.lastPathComponent)
            return
        }

        restoreWorkspaceSnapshotIfNeeded()
    }

    func updateComparisonCanvasSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite else {
            return
        }

        let normalized = CGSize(width: max(size.width, 0), height: max(size.height, 0))
        guard comparisonCanvasSize != normalized else {
            return
        }

        comparisonCanvasSize = normalized
    }

    func autoLightToneFromActivePane() {
        guard
            let activePane,
            let cgImage = adjustedImageCache[activePane.id] ?? activePane.loadedImage?.cgImage,
            let estimate = LightToneEstimator.estimate(from: cgImage)
        else {
            statusMessage = L10n.string("status.auto_light_failed")
            return
        }

        var next = adjustments
        next.light.exposureEV = estimate.exposureEV
        next.light.gamma = estimate.gamma
        commitAdjustments(next)
        statusMessage = L10n.string("status.auto_light_applied")
    }

    func copyActivePanePathToPasteboard() {
        guard let path = activePane?.loadedImage?.url.path else {
            statusMessage = L10n.string("status.copy_path_failed")
            return
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        statusMessage = L10n.string("status.copy_path_success")
    }

    var histogramReferenceLabel: String? {
        guard showsTwoPaneDeltaReadout, visiblePanes.count >= 2 else {
            return nil
        }

        let index = adjustments.compareMode.referencePane == .first ? 0 : 1
        return visiblePanes[index].title
    }

    func updatePixelReadout(normalizedPoint: CGPoint, from paneID: UUID) {
        guard activePane?.id == paneID else {
            return
        }

        guard
            let activePane,
            let cgImage = adjustedImageCache[activePane.id] ?? activePane.loadedImage?.cgImage
        else {
            publishPixelReadoutState(active: nil, reference: nil, deltaE: nil)
            return
        }

        let activeReadout = PixelSampler.sample(
            cgImage: cgImage,
            normalizedPoint: normalizedPoint,
            sampleSize: adjustments.inspector.pixelSampleSize
        )

        guard showsTwoPaneDeltaReadout, visiblePanes.count >= 2 else {
            publishPixelReadoutState(active: activeReadout, reference: nil, deltaE: nil)
            return
        }

        let referencePane = visiblePanes[adjustments.compareMode.referencePane == .first ? 0 : 1]
        guard let referenceImage = adjustedImageCache[referencePane.id] ?? referencePane.loadedImage?.cgImage else {
            publishPixelReadoutState(active: activeReadout, reference: nil, deltaE: nil)
            return
        }

        let referenceReadout = PixelSampler.sample(
            cgImage: referenceImage,
            normalizedPoint: normalizedPoint,
            sampleSize: adjustments.inspector.pixelSampleSize
        )

        let deltaE: Double?
        if referenceReadout != .empty {
            deltaE = PixelDelta.deltaE(readoutA: referenceReadout, readoutB: activeReadout)
        } else {
            deltaE = nil
        }

        publishPixelReadoutState(active: activeReadout, reference: referenceReadout, deltaE: deltaE)
    }

    func clearPixelReadout() {
        publishPixelReadoutState(active: nil, reference: nil, deltaE: nil)
    }

    func copyAdjustmentsToPasteboard() {
        AdjustmentPresetStore.copyToPasteboard(adjustments.adjustmentValues)
        statusMessage = L10n.string("status.adjustments_copied")
    }

    func pasteAdjustmentsFromPasteboard() {
        guard let values = AdjustmentPresetStore.pasteFromPasteboard() else {
            statusMessage = L10n.string("status.adjustments_paste_failed")
            return
        }

        commitAdjustments(values.applying(to: adjustments))
        statusMessage = L10n.string("status.adjustments_pasted")
    }

    func saveCurrentAdjustmentsAsPreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }

        let preset = SavedAdjustmentPreset(name: trimmed, values: adjustments.adjustmentValues)
        savedPresets.append(preset)
        AdjustmentPresetStore.savePresets(savedPresets)
        statusMessage = L10n.string("status.preset_saved", trimmed)
    }

    func loadPreset(_ preset: SavedAdjustmentPreset) {
        commitAdjustments(preset.values.applying(to: adjustments))
        statusMessage = L10n.string("status.preset_loaded", preset.name)
    }

    func deletePreset(_ preset: SavedAdjustmentPreset) {
        savedPresets.removeAll { $0.id == preset.id }
        AdjustmentPresetStore.savePresets(savedPresets)
    }

    var activePaneIsBelowActualPixels: Bool {
        guard let viewport = activePane?.viewport else {
            return true
        }

        return viewport.zoomMode != .actual && viewport.zoomScale < 0.999
    }

    private func resampleActivePixelReadout() {
        guard
            let paneID = activePane?.id,
            let readout = activePixelReadout
        else {
            return
        }

        updatePixelReadout(
            normalizedPoint: CGPoint(x: readout.normalizedX, y: readout.normalizedY),
            from: paneID
        )
    }

    private func load(url: URL, into pane: ImagePaneState, restoringViewport: ViewportState? = nil) {
        pane.loadToken = UUID()
        let loadToken = pane.loadToken
        pane.adjustmentRevision += 1
        magnifierRegions.removeValue(forKey: pane.id)
        if selectedMagnifierPaneID == pane.id { selectMagnifierRegion(nil) }
        activePaneID = pane.id
        selectedPaneIDs = [pane.id]

        publishOnNextMainTurn { [weak self] in
            guard pane.loadToken == loadToken else {
                return
            }
            pane.loadState = .loading
            pane.loadedImage = nil
            pane.renderedCGImage = nil
            pane.viewport = restoringViewport ?? ViewportState()
            self?.adjustedImageCache.removeValue(forKey: pane.id)
            self?.statusMessage = L10n.string("status.loading_file", url.lastPathComponent)
        }

        Task {
            do {
                let image = try await imageLoader.loadImage(from: url, policy: .reload)
                await MainActor.run { [weak self] in
                    guard let self, pane.loadToken == loadToken else {
                        return
                    }

                    self.publishOnNextMainTurn { [weak self] in
                        guard let self, pane.loadToken == loadToken else {
                            return
                        }

                        pane.loadedImage = image
                        pane.renderedCGImage = image.cgImage
                        pane.loadState = .ready
                        pane.viewport = (restoringViewport ?? ViewportState()).clamped()
                        self.statusMessage = image.isPreview
                            ? L10n.string("status.loaded_preview", image.metadata.fileName)
                            : L10n.string("status.loaded_file", image.metadata.fileName)
                        if pane.id == self.activePane?.id {
                            self.loadOpticsForActivePane()
                        }
                        self.scheduleWorkspaceSnapshotSave()
                        self.applyAdjustmentsToLoadedPanes()
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, pane.loadToken == loadToken else {
                        return
                    }

                    self.publishOnNextMainTurn { [weak self] in
                        guard let self, pane.loadToken == loadToken else {
                            return
                        }
                        pane.loadState = .failed(error.localizedDescription)
                        pane.renderedCGImage = nil
                        self.statusMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func mutateActiveViewport(_ transform: (inout ViewportState) -> Void) {
        applyMutateActiveViewport(transform)
    }

    private func scheduleAdjustmentRefresh() {
        adjustmentDispatchTask?.cancel()
        let delayNanoseconds: UInt64 = usesPreviewQuality ? 75_000_000 : 100_000_000
        let preview = usesPreviewQuality
        adjustmentDispatchTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }

            self?.applyAdjustmentsToLoadedPanes(preview: preview)
        }
    }

    private func applyAdjustmentsToLoadedPanes(preview: Bool = false, only paneIDs: Set<UUID>? = nil) {
        let currentAdjustments = adjustments
        let bypass = temporaryBypassPreview || currentAdjustments.inspector.bypassAllAdjustments
        let twoPaneMode = layout == .two && currentAdjustments.compareMode.mode.requiresTwoPanes
        let loadedPanes = visiblePanes.compactMap { pane -> (ImagePaneState, LoadedImage)? in
            guard paneIDs == nil || paneIDs!.contains(pane.id) || twoPaneMode,
                  let loadedImage = pane.loadedImage else { return nil }
            return (pane, loadedImage)
        }

        guard !loadedPanes.isEmpty else {
            return
        }

        for (pane, _) in loadedPanes {
            pane.adjustmentRevision += 1
        }

        let revisions = Dictionary(uniqueKeysWithValues: loadedPanes.map { ($0.0.id, $0.0.adjustmentRevision) })

        Task {
            let opticsSnapshot = opticsByFilePath
            var perPaneAdjusted: [UUID: CGImage] = [:]
            await withTaskGroup(of: (UUID, CGImage).self) { group in
                for (pane, loadedImage) in loadedPanes {
                    var paneAdjustments = currentAdjustments
                    paneAdjustments.optics = opticsSnapshot[loadedImage.url.path] ?? currentAdjustments.optics
                    let paneID = pane.id
                    group.addTask {
                        let adjusted = await self.imageAdjustmentRenderer.render(
                            loadedImage,
                            adjustments: paneAdjustments,
                            forceBypass: bypass,
                            maxPreviewDimension: preview ? 1024 : nil
                        ) ?? loadedImage.cgImage
                        return (paneID, adjusted)
                    }
                }
                for await (id, image) in group {
                    perPaneAdjusted[id] = image
                }
            }

            var displayImages = perPaneAdjusted
            if twoPaneMode, loadedPanes.count >= 2, currentAdjustments.compareMode.mode != .blink {
                let firstPane = loadedPanes[0].0
                let secondPane = loadedPanes[1].0
                if
                    let left = perPaneAdjusted[firstPane.id],
                    let right = perPaneAdjusted[secondPane.id]
                {
                    let composite = await twoPaneAnalysisRenderer.render(
                        leftImage: left,
                        rightImage: right,
                        mode: currentAdjustments.compareMode.mode,
                        settings: currentAdjustments.compareMode
                    )

                    if let composite {
                        displayImages[firstPane.id] = composite
                        displayImages[secondPane.id] = composite
                    }
                }
            }

            for (pane, loadedImage) in loadedPanes {
                guard let adjusted = perPaneAdjusted[pane.id] else {
                    continue
                }

                let usesComposite = twoPaneMode
                    && currentAdjustments.compareMode.mode != .blink
                    && loadedPanes.count >= 2
                let finalImage: CGImage
                if usesComposite, let display = displayImages[pane.id] {
                    finalImage = display
                } else {
                    finalImage = await imageAnalysisRenderer.render(
                        baseCGImage: adjusted,
                        adjustments: currentAdjustments,
                        forceClippingOverlay: emphasizesClippingIndicators
                    ) ?? adjusted
                }

                guard !Task.isCancelled else {
                    return
                }

                let revision = revisions[pane.id] ?? 0
                let isActivePane = pane.id == activePane?.id

                let histogram = isActivePane ? await Task.detached(priority: .utility) {
                    HistogramComputer.compute(from: finalImage)
                }.value : nil
                await MainActor.run { [weak self] in
                    guard let self else {
                        return
                    }

                    guard
                        pane.adjustmentRevision == revision,
                        pane.loadedImage?.url == loadedImage.url
                    else {
                        return
                    }

                    publishPaneRenderUpdate(
                        pane: pane,
                        renderedImage: finalImage,
                        adjustedCacheImage: adjusted,
                        histogram: histogram,
                        resampleReadout: isActivePane
                    )
                }
            }

            await MainActor.run {
                updateBlinkTimer()
            }
        }
    }

    private func sanitizeCompareModeForLayout() {
        guard !CompareMode.cases(for: layout).contains(adjustments.compareMode.mode) else {
            return
        }

        var next = adjustments
        next.compareMode.mode = .normal
        commitAdjustments(next)
    }

    private func updateBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil

        guard isBlinkCompareActive else {
            publishOnNextMainTurn { [weak self] in
                self?.blinkShowsSecondary = false
            }
            return
        }

        let interval = max(0.25, adjustments.compareMode.blinkIntervalSeconds)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.blinkShowsSecondary.toggle()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    private func scheduleAdjustmentAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
            } catch {
                return
            }

            guard let self else {
                return
            }

            AdjustmentSessionPersistence.saveValues(self.adjustments.adjustmentValues, to: self.defaults)
        }
    }

    private func persistSession(to url: URL) {
        let document = makeSessionDocument()
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(document)
            try data.write(to: url, options: .atomic)
            RecentSessionsStore.record(url)
            reloadRecentSessions()
            statusMessage = L10n.string("status.session_saved", url.lastPathComponent)
        } catch {
            statusMessage = L10n.string("status.session_save_failed", error.localizedDescription)
        }
    }

    private func loadSession(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let raw = try JSONDecoder().decode(ComparisonSessionDocument.self, from: data)
            let document = ComparisonSessionDocument.migrate(raw)
            applySessionDocument(document)
            RecentSessionsStore.record(url)
            reloadRecentSessions()
            statusMessage = L10n.string("status.session_loaded", url.lastPathComponent)
        } catch {
            statusMessage = L10n.string("status.session_load_failed", error.localizedDescription)
        }
    }

    func saveWorkspacePreset(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var next = workspacePresets
        next.append(SavedWorkspacePreset(name: name, document: makeSessionDocument()))
        persistWorkspacePresets(next)
    }

    func openWorkspacePreset(_ preset: SavedWorkspacePreset) {
        applySessionDocument(preset.document)
        scheduleWorkspaceSnapshotSave()
    }

    func renameWorkspacePreset(_ preset: SavedWorkspacePreset, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var next = workspacePresets
        guard let index = next.firstIndex(where: { $0.id == preset.id }), next[index].name != name else { return }
        next[index].name = name
        persistWorkspacePresets(next)
    }

    func updateWorkspacePreset(_ preset: SavedWorkspacePreset) {
        var next = workspacePresets
        guard let index = next.firstIndex(where: { $0.id == preset.id }) else { return }
        next[index].document = makeSessionDocument()
        persistWorkspacePresets(next)
    }

    func deleteWorkspacePreset(_ preset: SavedWorkspacePreset) {
        persistWorkspacePresets(workspacePresets.filter { $0.id != preset.id })
    }

    private func persistWorkspacePresets(_ presets: [SavedWorkspacePreset]) {
        do {
            try WorkspacePresetStore.save(presets, to: defaults)
            workspacePresets = presets
        } catch { dataset.errorMessage = error.localizedDescription }
    }

    private func restoreUI(_ ui: WorkspaceUIState?) {
        guard let ui else { return }
        dataset.showSidebar = ui.showSidebar; showInspector = ui.showInspector
        dataset.showsFolderTree = ui.showsFolderTree; dataset.search = ui.search
        ui.sidebarSizing.save(to: defaults)
        layoutPage = max(0, ui.layoutPage)
    }

    private func makeSessionDocument() -> ComparisonSessionDocument {
        persistOpticsForActivePane()
        return ComparisonSessionDocument(
            layout: layout,
            linkMode: linkMode,
            adjustments: adjustments.adjustmentValues,
            inspector: adjustments.inspector,
            opticsByFilePath: opticsByFilePath,
            dataset: savedDatasetConfiguration(),
            presentation: presentation,
            panes: panes.compactMap { pane in
                guard let path = pane.loadedImage?.url.path else {
                    return nil
                }

                return PaneSessionState(
                    slot: pane.slot,
                    filePath: path,
                    viewport: pane.viewport
                )
            },
            magnifier: magnifier,
            ui: WorkspaceUIState(showSidebar: dataset.showSidebar, showInspector: showInspector,
                showsFolderTree: dataset.showsFolderTree, search: dataset.search,
                layoutPage: layoutPage, sidebarSizing: DatasetSidebarSizing.load(from: defaults))
        )
    }

    private func applySessionDocument(_ document: ComparisonSessionDocument) {
        clearMagnifierRegions()
        dataset.close()
        dataset.folderTree.restore(nil)
        dataset.configuration.folderBrowserRoot = nil
        dataset.showsFolderTree = false
        layout = document.layout
        presentation = (document.presentation ?? PresentationSettings()).sanitized()
        layoutPage = max(0, document.ui?.layoutPage ?? 0)
        if let settings = document.magnifier { magnifier = settings.sanitized() }
        linkMode = document.linkMode

        var next = ComparisonAdjustments()
        if let inspector = document.inspector {
            next.inspector = inspector
        } else {
            next.inspector.expandedSections = InspectorPreferences.loadExpandedSections()
        }
        next = document.adjustments.applying(to: next)
        adjustments = next
        opticsByFilePath = document.opticsByFilePath
        PaneOpticsStore.save(opticsByFilePath)
        loadOpticsForActivePane()

        for pane in panes {
            pane.loadToken = UUID()
            pane.adjustmentRevision += 1
            pane.loadedImage = nil
            pane.renderedCGImage = nil
            pane.loadState = .empty
            pane.viewport = ViewportState()
        }

        if var configuration = document.dataset {
            ensureDatasetPaneCapacity(configuration.serial ? min(1, configuration.activeSources.count) : configuration.activeSources.count)
            if document.presentation == nil { configuration.viewports = Array(repeating: ViewportState(), count: panes.count) }
            for state in document.panes {
                if let viewport = state.viewport { panes.first(where: { $0.slot == state.slot })?.viewport = viewport }
            }
            dataset.restore(configuration)
            restoreUI(document.ui)
            if !configuration.sources.isEmpty { return }
        }

        restoreUI(document.ui)
        for paneState in document.panes {
            guard let pane = panes.first(where: { $0.slot == paneState.slot }) else {
                continue
            }

            let fileURL = URL(fileURLWithPath: paneState.filePath)
            if let viewport = paneState.viewport {
                pane.viewport = viewport
            }
            load(url: fileURL, into: pane, restoringViewport: paneState.viewport)
        }

        sanitizeCompareModeForLayout()
        updateBlinkTimer()
    }

    private func installBypassKeyMonitor() {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else {
                return event
            }

            // keyCode 42 = backslash on ANSI/ISO keyboards, independent of locale.
            guard event.keyCode == 42 else {
                return event
            }

            Task { @MainActor in
                switch event.type {
                case .keyDown:
                    self.setTemporaryBypassPreview(true)
                case .keyUp:
                    self.setTemporaryBypassPreview(false)
                default:
                    break
                }
            }

            return event
        }
        if let monitor {
            bypassKeyMonitorHandle = KeyMonitorHandle(monitor)
        }
    }

    private func refreshActiveHistogram() {
        histogramTask?.cancel()
        guard let pane = activePane, let image = pane.renderedCGImage ?? pane.loadedImage?.cgImage else {
            activeHistogram = nil
            return
        }
        let token = pane.loadToken, revision = pane.adjustmentRevision
        histogramTask = Task { [weak self] in
            let histogram = await Task.detached(priority: .utility) { HistogramComputer.compute(from: image) }.value
            guard let self, !Task.isCancelled, self.activePane?.id == pane.id,
                  pane.loadToken == token, pane.adjustmentRevision == revision,
                  pane.renderedCGImage === image || (pane.renderedCGImage == nil && pane.loadedImage?.cgImage === image) else { return }
            self.activeHistogram = histogram
        }
    }

    private func publishOnNextMainTurn(_ update: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            update()
        }
    }

    private func commitAdjustments(_ next: ComparisonAdjustments) {
        guard adjustments != next else {
            return
        }
        pendingAdjustments = next
        guard !isAdjustmentCommitScheduled else {
            return
        }
        isAdjustmentCommitScheduled = true
        Task { @MainActor [weak self] in
            self?.flushPendingAdjustments()
        }
    }

    private func flushPendingAdjustments() {
        isAdjustmentCommitScheduled = false
        guard let pending = pendingAdjustments else {
            return
        }
        pendingAdjustments = nil
        guard adjustments != pending else {
            return
        }
        let clearOpticsSync = syncingOpticsFromPaneChange
        adjustments = pending
        if clearOpticsSync {
            syncingOpticsFromPaneChange = false
        }
        if let pendingAdjustments, pendingAdjustments != adjustments {
            commitAdjustments(pendingAdjustments)
        }
    }

    private func processAdjustmentsChange(from oldValue: ComparisonAdjustments, to newValue: ComparisonAdjustments) {
        if newValue.inspector.expandedSections != oldValue.inspector.expandedSections {
            InspectorPreferences.saveExpandedSections(newValue.inspector.expandedSections)
        }

        if newValue.inspector.histogramDisplayMode != oldValue.inspector.histogramDisplayMode {
            InspectorPreferences.saveHistogramDisplayMode(newValue.inspector.histogramDisplayMode)
        }

        if newValue.compareMode.mode != oldValue.compareMode.mode
            || newValue.compareMode.blinkIntervalSeconds != oldValue.compareMode.blinkIntervalSeconds {
            updateBlinkTimer()
        }

        if !syncingOpticsFromPaneChange, newValue.optics != oldValue.optics {
            persistOpticsForActivePane()
        }

        if newValue.inspector.pixelSampleSize != oldValue.inspector.pixelSampleSize {
            resampleActivePixelReadout()
        }

        scheduleAdjustmentRefresh()
        scheduleAdjustmentAutosave()
    }

    private func applyViewportUpdate(from paneID: UUID, viewport: ViewportState) {
        guard let sourcePane = panes.first(where: { $0.id == paneID }) else {
            return
        }

        let clamped = viewport.clamped()
        if sourcePane.viewport != clamped {
            sourcePane.viewport = clamped
        }

        guard linkMode == .synced else {
            return
        }

        for pane in visiblePanes where pane.id != paneID && pane.loadedImage != nil {
            pane.viewport = clamped
        }
    }

    private func applyMutateActiveViewport(_ transform: (inout ViewportState) -> Void) {
        guard let activePane else {
            return
        }

        var next = activePane.viewport
        transform(&next)
        next = next.clamped()
        activePane.viewport = next

        guard linkMode == .synced else {
            return
        }

        for pane in visiblePanes where pane.id != activePane.id && pane.loadedImage != nil {
            pane.viewport = next
        }
    }

    private func publishPixelReadoutState(
        active: PixelReadout?,
        reference: PixelReadout?,
        deltaE: Double?
    ) {
        publishOnNextMainTurn { [weak self] in
            self?.activePixelReadout = active
            self?.referencePixelReadout = reference
            self?.activePixelDeltaE = deltaE
        }
    }

    private func publishPaneRenderUpdate(
        pane: ImagePaneState,
        renderedImage: CGImage,
        adjustedCacheImage: CGImage,
        histogram: ImageHistogram?,
        resampleReadout: Bool
    ) {
        let token = pane.loadToken
        let revision = pane.adjustmentRevision
        publishOnNextMainTurn { [weak self] in
            guard let self, pane.loadToken == token, pane.adjustmentRevision == revision else {
                return
            }

            pane.renderedCGImage = renderedImage
            adjustedImageCache[pane.id] = adjustedCacheImage

            if resampleReadout, self.activePane?.id == pane.id {
                activeHistogram = histogram
                resampleActivePixelReadout()
            } else if self.activePane?.id == pane.id {
                refreshActiveHistogram()
            }
        }
    }

    private func persistOpticsForActivePane() {
        guard let path = activePane?.loadedImage?.url.path else {
            return
        }

        opticsByFilePath[path] = adjustments.optics
        PaneOpticsStore.save(opticsByFilePath)
    }

    private func loadOpticsForActivePane() {
        guard let path = activePane?.loadedImage?.url.path else {
            return
        }

        let stored = opticsByFilePath[path] ?? .neutral
        guard adjustments.optics != stored else {
            return
        }

        syncingOpticsFromPaneChange = true
        var next = adjustments
        next.optics = stored
        commitAdjustments(next)
    }

    private func writePNG(cgImage: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination)
    }

    private func writeTIFF(cgImage: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            return false
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination)
    }

    private func scheduleWorkspaceSnapshotSave() {
        snapshotTask?.cancel()
        snapshotTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }

            self?.persistWorkspaceSnapshot()
        }
    }

    func flushWorkspaceState() {
        snapshotTask?.cancel()
        autosaveTask?.cancel()
        persistOpticsForActivePane()
        AdjustmentSessionPersistence.saveValues(adjustments.adjustmentValues, to: defaults)
        persistWorkspaceSnapshot()
    }

    private func persistWorkspaceSnapshot() {
        let paneStates = panes.compactMap { pane -> PaneSessionState? in
            guard let path = pane.loadedImage?.url.path else {
                return nil
            }

            return PaneSessionState(slot: pane.slot, filePath: path, viewport: pane.viewport)
        }

        WorkspaceSnapshotPersistence.save(
            WorkspaceSnapshot(layout: layout, linkMode: linkMode, dataset: savedDatasetConfiguration(), presentation: presentation, panes: paneStates, session: makeSessionDocument()), to: defaults
        )
    }

    private func restoreWorkspaceSnapshotIfNeeded() {
        guard let snapshot = WorkspaceSnapshotPersistence.load(from: defaults) else {
            return
        }

        if let session = snapshot.session {
            applySessionDocument(session)
            return
        }
        layout = snapshot.restoredLayout
        presentation = (snapshot.presentation ?? PresentationSettings()).sanitized()
        layoutPage = 0
        linkMode = snapshot.linkMode

        if var configuration = snapshot.dataset {
            ensureDatasetPaneCapacity(configuration.serial ? min(1, configuration.activeSources.count) : configuration.activeSources.count)
            configuration.viewports = panes.map { pane in
                let saved = snapshot.panes.first { $0.slot == pane.slot }?.viewport
                return (saved ?? ViewportState()).clamped()
            }
            dataset.restore(configuration)
            return
        }
        for paneState in snapshot.panes {
            guard let pane = panes.first(where: { $0.slot == paneState.slot }) else {
                continue
            }

            let fileURL = URL(fileURLWithPath: paneState.filePath)
            load(url: fileURL, into: pane, restoringViewport: (paneState.viewport ?? ViewportState()).fittingWholeImage())
        }

        statusMessage = L10n.string("status.workspace_snapshot_restored")
    }

    private func remindActualPixelsIfNeeded(for mode: CompareMode) {
        guard activePaneIsBelowActualPixels else {
            return
        }

        switch mode {
        case .noiseEmphasis, .edgeMap:
            statusMessage = L10n.string("status.zoom_hint_noise_detail")
        default:
            break
        }
    }
}


extension WorkspaceStore {
    private func savedDatasetConfiguration() -> DatasetConfiguration? {
        guard dataset.isActive || dataset.configuration.folderBrowserRoot != nil else { return nil }
        var configuration = dataset.configuration
        configuration.viewports = panes.map(\.viewport)
        return configuration
    }

    /// Switch sample slots immediately, then publish each current-page image independently.
    private func loadDatasetSample() {
        let invalidated = datasetIndexRevision != dataset.indexRevision
        if invalidated {
            datasetIndexRevision = dataset.indexRevision
            datasetCacheReady = false
            let cacheRevision = dataset.indexRevision
            let previousReset = datasetCacheResetTask
            datasetCacheResetTask = Task { [weak self, imageLoader] in
                await previousReset?.value
                await imageLoader.clear()
                if self?.datasetIndexRevision == cacheRevision { self?.datasetCacheReady = true }
            }
        }
        persistOpticsForActivePane()
        let sources = dataset.activeSources
        ensureDatasetPaneCapacity(dataset.configuration.serial ? min(1, sources.count) : sources.count)
        let viewports = dataset.configuration.viewports ?? panes.map(\.viewport)
        let preserve = dataset.configuration.preserveViewport || dataset.configuration.viewports != nil
        guard dataset.isActive else {
            cancelDatasetPageLoad()
            datasetSamplePaths = [:]; displayedDatasetSampleID = nil
            displayedSampleName = nil; displayedDatasetPaneCount = nil; displayedDatasetSourceIDs = []
            isDatasetLoading = false; datasetPageCompleted = 0; datasetPageTotal = 0
            clearDatasetPanes(viewports: viewports, preserve: preserve)
            scheduleWorkspaceSnapshotSave()
            return
        }
        guard let sample = dataset.current else {
            cancelDatasetPageLoad()
            reconcileDatasetSources(sources)
            if invalidated || !dataset.isScanning {
                clearDatasetPanes(viewports: viewports, preserve: preserve)
                displayedDatasetSampleID = nil; displayedSampleName = nil; datasetSamplePaths = [:]
            }
            displayedDatasetPaneCount = dataset.configuration.serial ? min(1, sources.count) : sources.count
            displayedDatasetSourceIDs = Array(sources.prefix(displayedDatasetPaneCount ?? 0)).map(\.id)
            refreshDatasetTitles()
            for pane in visiblePanes where pane.loadedImage == nil {
                pane.loadState = dataset.isScanning ? .loading : .missing(L10n.string("dataset.no_samples"))
            }
            isDatasetLoading = dataset.isScanning && !sources.isEmpty
            statusMessage = L10n.string(sources.isEmpty ? "dataset.source.all_hidden" : (dataset.isScanning ? "dataset.scanning" : "dataset.no_samples"))
            return
        }
        let displaying = dataset.configuration.serial ? sources.filter { sample.paths[$0.id] != nil } : sources
        let ids = displaying.map(\.id)
        let sameSample = displayedDatasetSampleID == sample.id && !invalidated
        if !sameSample || ids != displayedDatasetSourceIDs {
            cancelDatasetPageLoad()
            let retained = Dictionary(uniqueKeysWithValues: displayedDatasetSourceIDs.enumerated().map { slot, id in
                let pane = panes[slot]
                return (id, (pane.loadedImage, pane.renderedCGImage, pane.viewport, pane.loadState))
            })
            clearDatasetPanes(viewports: viewports, preserve: preserve)
            displayedDatasetPaneCount = displaying.count
            displayedDatasetSourceIDs = ids
            displayedDatasetSampleID = sample.id
            layout = ComparisonLayout.bestFit(forPaneCount: displaying.count)
            if sameSample {
                for (slot, source) in displaying.enumerated() {
                    guard let saved = retained[source.id] else { continue }
                    panes[slot].viewport = saved.2
                    if saved.0?.url.path == sample.paths[source.id] {
                        panes[slot].loadedImage = saved.0; panes[slot].renderedCGImage = saved.1
                        panes[slot].loadState = saved.3
                    }
                }
            }
            dataset.configuration.viewports = nil
        }
        datasetSamplePaths = sample.paths
        displayedSampleName = sample.name
        refreshDatasetTitles()
        for (slot, source) in displaying.enumerated() {
            let pane = panes[slot]
            if let loaded = pane.loadedImage, loaded.url.path != sample.paths[source.id] {
                pane.loadToken = UUID(); pane.adjustmentRevision += 1
                pane.loadedImage = nil; pane.renderedCGImage = nil
                adjustedImageCache.removeValue(forKey: pane.id); pane.loadState = .empty
            }
            if sample.paths[source.id] == nil {
                if dataset.indexedSourceIDs.contains(source.id) {
                    pane.loadState = .missing(L10n.string("dataset.missing", sample.name))
                } else if !dataset.isScanning {
                    pane.loadState = .failed(dataset.errorMessage ?? L10n.string("dataset.offline"))
                }
            }
        }
        loadDatasetCurrentPage()
    }

    private func cancelDatasetPageLoad() {
        datasetPaneLoadTasks.values.forEach { $0.cancel() }
        datasetPaneLoadTasks.removeAll(); datasetPendingPaths.removeAll()
        datasetPrefetchedPaths = nil
        datasetPrefetchTask?.cancel(); datasetPrefetchTask = nil
        datasetPageJobID = UUID(); datasetPageSignature = nil
        datasetRevision = UUID()
        for pane in panes where pane.loadedImage == nil && pane.loadState == .loading { pane.loadState = .empty }
    }

    private func scheduleDatasetPageLoad() {
        guard dataset.isActive, !datasetPageRequestScheduled else { return }
        datasetPageRequestScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.datasetPageRequestScheduled = false
            self.loadDatasetCurrentPage()
        }
    }

    private func datasetPageSlots() -> Range<Int> {
        let geometry = presentationGeometry(viewportWidth: max(comparisonCanvasSize.width, 1))
        return geometry.range(page: layoutPage, paneCount: visiblePanes.count)
    }

    private func loadDatasetCurrentPage() {
        guard dataset.isActive, let sample = dataset.current, displayedDatasetSampleID == sample.id else { return }
        let slots = datasetPageSlots()
        let signature = DatasetPageSignature(sampleID: sample.id, slots: Array(slots),
            sourceIDs: slots.map { displayedDatasetSourceIDs[$0] },
            paths: slots.map { datasetSamplePaths[displayedDatasetSourceIDs[$0]] })
        if datasetPageSignature == signature { updateDatasetPageProgress(); return }
        let samePage = datasetPageSignature.map {
            $0.sampleID == signature.sampleID && $0.slots == signature.slots && $0.sourceIDs == signature.sourceIDs
        } ?? false
        let previousPaths = Dictionary(uniqueKeysWithValues: (datasetPageSignature?.slots ?? []).enumerated().map { offset, slot in
            (slot, datasetPageSignature!.paths[offset])
        })
        if !samePage {
            cancelDatasetPageLoad()
            // Only the bounded LRU retains off-page pixels, not permanent pane references.
            for (slot, pane) in panes.enumerated() where !slots.contains(slot) && pane.loadedImage != nil {
                pane.loadToken = UUID(); pane.adjustmentRevision += 1
                pane.loadedImage = nil; pane.renderedCGImage = nil; pane.loadState = .empty
                adjustedImageCache.removeValue(forKey: pane.id)
            }
        }
        datasetPageSignature = signature
        let job = datasetPageJobID, revision = datasetRevision
        let workingSet = slots.compactMap { datasetSamplePaths[displayedDatasetSourceIDs[$0]].map { URL(fileURLWithPath: $0) } }
        let reset = datasetCacheResetTask, previousWorkingSet = datasetWorkingSetTask
        let workingSetTask = Task { [imageLoader] in
            await previousWorkingSet?.value
            await reset?.value
            await imageLoader.setWorkingSet(workingSet)
        }
        datasetWorkingSetTask = workingSetTask
        var warmedPaneIDs: Set<UUID> = []
        for slot in slots {
            let sourceID = displayedDatasetSourceIDs[slot], pane = panes[slot]
            let path = datasetSamplePaths[sourceID]
            if let pending = datasetPendingPaths[slot], pending != path {
                datasetPaneLoadTasks.removeValue(forKey: slot)?.cancel()
                datasetPendingPaths.removeValue(forKey: slot)
                pane.loadToken = UUID()
            }
            guard let path else {
                if dataset.indexedSourceIDs.contains(sourceID) {
                    pane.loadState = .missing(L10n.string("dataset.missing", sample.name))
                } else { pane.loadState = dataset.isScanning ? .loading : .failed(dataset.errorMessage ?? L10n.string("dataset.offline")) }
                continue
            }
            if pane.loadedImage == nil, datasetCacheReady,
               let cached = imageLoader.cachedImage(from: URL(fileURLWithPath: path)) {
                pane.loadedImage = cached; pane.renderedCGImage = cached.cgImage; pane.loadState = .ready
                warmedPaneIDs.insert(pane.id)
            }
            guard pane.loadedImage?.url.path != path, datasetPendingPaths[slot] != path else { continue }
            if samePage, previousPaths[slot] == path, case .failed = pane.loadState { continue }
            pane.loadState = .loading
            pane.loadToken = UUID()
            let token = pane.loadToken, url = URL(fileURLWithPath: path)
            datasetPendingPaths[slot] = path
            datasetPaneLoadTasks[slot] = Task { [weak self, imageLoader] in
                await workingSetTask.value
                guard !Task.isCancelled else { return }
                let started = ProcessInfo.processInfo.systemUptime
                let result: Result<LoadedImage, Error>
                do {
                    let image = try await imageLoader.loadImage(from: url)
                    try Task.checkCancellation()
                    result = .success(image)
                } catch { result = .failure(error) }
                guard let self, !Task.isCancelled, self.datasetRevision == revision,
                      self.datasetPageJobID == job, self.dataset.current?.id == sample.id,
                      pane.loadToken == token, self.datasetSamplePaths[sourceID] == path else { return }
                self.datasetPaneLoadTasks.removeValue(forKey: slot)
                self.datasetPendingPaths.removeValue(forKey: slot)
                switch result {
                case .success(let image):
                    DatasetLoadingDiagnostics.image(slot: slot, elapsed: ProcessInfo.processInfo.systemUptime - started)
                    pane.loadedImage = image; pane.renderedCGImage = image.cgImage; pane.loadState = .ready
                    if self.linkMode == .synced, self.magnifierRegions[pane.id] == nil,
                       let regions = self.visiblePanes.compactMap({ self.magnifierRegions[$0.id] }).first {
                        self.magnifierRegions[pane.id] = regions
                    }
                    if self.activePane?.loadedImage == nil { self.activePaneID = pane.id }
                    if self.activePaneID == pane.id { self.loadOpticsForActivePane() }
                    self.applyAdjustmentsToLoadedPanes(only: [pane.id])
                case .failure(let error): pane.loadState = .failed(error.localizedDescription)
                }
                self.updateDatasetPageProgress()
                self.scheduleWorkspaceSnapshotSave()
            }
        }
        if !warmedPaneIDs.isEmpty {
            if let active = activePane, warmedPaneIDs.contains(active.id) { loadOpticsForActivePane() }
            applyAdjustmentsToLoadedPanes(only: warmedPaneIDs)
            scheduleWorkspaceSnapshotSave()
        }
        updateDatasetPageProgress()
    }

    private func updateDatasetPageProgress() {
        let slots = datasetPageSlots()
        datasetPageTotal = slots.count
        datasetPageCompleted = slots.filter { slot in
            let pane = panes[slot]
            return pane.loadState != .loading && (pane.loadedImage != nil || dataset.indexedSourceIDs.contains(displayedDatasetSourceIDs[slot]) || !dataset.isScanning)
        }.count
        isDatasetLoading = datasetPageCompleted < datasetPageTotal
        if isDatasetLoading {
            statusMessage = L10n.string("dataset.page_progress", datasetPageCompleted, datasetPageTotal)
        } else if let sample = dataset.current {
            statusMessage = L10n.string("dataset.current_sample", dataset.position + 1, dataset.samples.count, sample.name)
        }
        if !isDatasetLoading {
            let urls = datasetNeighborURLs()
            let paths = urls.map(\.path)
            if datasetPrefetchedPaths != paths {
                datasetPrefetchedPaths = paths
                prefetchDatasetNeighbors(urls)
            }
        }
    }

    /// Dataset comparisons grow on demand; the toolbar presets only choose grid columns.
    private func ensureDatasetPaneCapacity(_ count: Int) {
        guard count > panes.count else { return }
        panes += (panes.count..<count).map { ImagePaneState(slot: $0) }
    }

    private func refreshDatasetTitles() {
        for (slot, id) in displayedDatasetSourceIDs.enumerated() where panes.indices.contains(slot) {
            if let source = dataset.configuration.sources.first(where: { $0.id == id }), panes[slot].sourceName != source.displayName {
                panes[slot].sourceName = source.displayName
            }
        }
    }

    /// Remove hidden items immediately, retaining decoded images for the remaining sources.
    private func reconcileDatasetSources(_ sources: [DatasetSource]) {
        let ids = dataset.configuration.serial
            ? displayedDatasetSourceIDs.filter { id in sources.contains { $0.id == id } }
            : sources.map(\.id)
        guard ids != displayedDatasetSourceIDs else { return }
        let saved = Dictionary(uniqueKeysWithValues: displayedDatasetSourceIDs.enumerated().map { slot, id in
            let pane = panes[slot]
            return (id, (pane.loadedImage, pane.renderedCGImage ?? pane.loadedImage?.cgImage, pane.viewport, pane.loadState))
        })
        let viewports = panes.map(\.viewport)
        clearDatasetPanes(viewports: viewports, preserve: dataset.configuration.preserveViewport || dataset.configuration.viewports != nil)
        displayedDatasetSourceIDs = ids
        displayedDatasetPaneCount = ids.count
        layout = ComparisonLayout.bestFit(forPaneCount: ids.count)
        for (slot, id) in ids.enumerated() {
            if let value = saved[id] {
                panes[slot].loadedImage = value.0
                panes[slot].renderedCGImage = value.1
                panes[slot].viewport = value.2
                panes[slot].loadState = value.3
            }
        }
        refreshDatasetTitles()
    }

    private func clearDatasetPanes(viewports: [ViewportState], preserve: Bool) {
        clearMagnifierRegions()
        clearSelection()
        histogramTask?.cancel()
        for (index, pane) in panes.enumerated() {
            pane.viewport = preserve && viewports.indices.contains(index) ? viewports[index] : ViewportState()
            pane.loadToken = UUID()
            pane.adjustmentRevision += 1
            pane.loadedImage = nil
            pane.renderedCGImage = nil
            pane.sourceName = nil
            pane.loadState = .empty
        }
        adjustedImageCache.removeAll()
        activeHistogram = nil
        clearPixelReadout()
        updateBlinkTimer()
    }

    private func datasetNeighborURLs() -> [URL] {
        let position = dataset.position, samples = dataset.samples
        let ids = Set(datasetPageSlots().map { displayedDatasetSourceIDs[$0] })
        let sources = dataset.activeSources.filter { dataset.configuration.serial || ids.contains($0.id) }
        let direction = dataset.navigationDirection
        let indices = [position + direction, position + 2 * direction, position - direction]
        var seen: Set<String> = []
        return indices.filter { samples.indices.contains($0) }.flatMap { index in
            sources.compactMap { source -> URL? in
                guard let path = samples[index].paths[source.id], seen.insert(path).inserted else { return nil }
                return URL(fileURLWithPath: path)
            }
        }
    }

    private func prefetchDatasetNeighbors(_ urls: [URL]) {
        datasetPrefetchTask?.cancel()
        let images = visiblePanes.compactMap { $0.loadedImage?.cgImage }
        let estimatedBytes = images.map { $0.bytesPerRow * $0.height }.max() ?? 4 * 1024 * 1024
        datasetPrefetchTask = Task { [imageLoader] in
            await imageLoader.prefetch(urls, estimatedImageBytes: estimatedBytes)
        }
    }

}

private struct DatasetPageSignature: Equatable {
    var sampleID: String
    var slots: [Int]
    var sourceIDs: [UUID]
    var paths: [String?]
}


extension WorkspaceStore {
    func presentationGeometry(viewportWidth: CGFloat) -> PresentationGeometry {
        let pane = visiblePanes.first(where: { $0.loadedImage != nil })
        let image = pane?.loadedImage?.cgImage
        var aspect: CGFloat = image.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 4.0 / 3.0
        if let pane, !pane.viewport.rotationQuarterTurns.isMultiple(of: 2) { aspect = 1 / aspect }
        let base = PresentationGeometry(settings: presentation, paneCount: visiblePanes.count, presetColumns: layout.columnCount, viewportWidth: viewportWidth, imageAspect: aspect)
        guard magnifier.placement == .below else { return base }
        let range = base.range(page: layoutPage, paneCount: visiblePanes.count)
        let height = visiblePanes[range].compactMap { pane -> CGFloat? in
            guard let image = displayCGImage(for: pane) else { return nil }
            let view = ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: base.imageSize, viewport: pane.viewport, sizing: presentation.sizing)
            let frames = MagnifierGeometry.frames(regions: magnifierRegions(for: pane), viewport: view)
            return frames.last.map { $0.maxY - base.imageSize.height }
        }.max() ?? 0
        return PresentationGeometry(settings: presentation, paneCount: visiblePanes.count, presetColumns: layout.columnCount, viewportWidth: viewportWidth, imageAspect: aspect, magnifierHeight: height)
    }

    func chooseLayout(_ layout: ComparisonLayout) {
        self.layout = layout
        presentation.customGrid = false
        layoutPage = 0
    }
}
