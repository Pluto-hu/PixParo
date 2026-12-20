import AppKit
import SwiftUI

/// A fixed-size viewport. Drawing uses the actual pane bounds rather than an
/// NSScrollView document's intrinsic pixel dimensions, so resizing cannot leave
/// the image stranded at the top-left of a much larger black document.
struct ImageCanvasView: NSViewRepresentable {
    let loadedImage: LoadedImage
    let displayCGImage: CGImage
    let viewport: ViewportState
    let highlightRect: CGRect?
    let showCropOverlay: Bool
    let cropRectNormalized: CGRect
    let allowsCropEditing: Bool
    let locksCropAspect: Bool
    let onViewportChange: (ViewportState) -> Void
    let onSelect: () -> Void
    var onCropRectChange: ((CGRect) -> Void)?
    var sizing: ImageSizing = .fit
    var onImageCursorMove: ((CGPoint) -> Void)?
    var allowsMagnifierSelection = false
    var magnifierSettings = MagnifierSettings()
    var magnifierRegions: [MagnifierRegion] = []
    var onMagnifierRegionChange: ((CGRect) -> Void)?
    var selectedMagnifierID: UUID?
    var onSelectMagnifier: (UUID?) -> Void = { _ in }
    var onEditMagnifier: (UUID, CGRect) -> Void = { _, _ in }
    var onMoveMagnifier: (UUID, CGPoint) -> Void = { _, _ in }
    var onDeleteMagnifier: () -> Void = {}
    var onExitMagnifier: () -> Void = {}
    var onGeometryChange: ((ViewportState, ViewportState) -> Void)?

    func makeNSView(context: Context) -> ComparisonCanvasSurface { ComparisonCanvasSurface() }

    func updateNSView(_ view: ComparisonCanvasSurface, context: Context) {
        view.prepareForImage(loadedImage.url)
        view.image = NSImage(cgImage: displayCGImage, size: NSSize(width: displayCGImage.width, height: displayCGImage.height))
        view.sourceCGImage = displayCGImage
        view.imageSize = CGSize(width: displayCGImage.width, height: displayCGImage.height)
        view.viewport = viewport.clamped()
        view.sizing = sizing
        view.highlightRectNormalized = highlightRect
        view.showCropOverlay = showCropOverlay
        view.cropRectNormalized = cropRectNormalized
        view.allowsCropEditing = allowsCropEditing
        view.locksCropAspect = locksCropAspect
        view.onGeometryChange = onGeometryChange
        view.onViewportChange = onViewportChange
        view.onSelect = onSelect
        view.onCropRectChange = onCropRectChange
        view.onImageCursorMove = onImageCursorMove
        view.allowsMagnifierSelection = allowsMagnifierSelection
        view.magnifierSettings = magnifierSettings
        view.magnifierRegions = magnifierRegions
        view.selectedMagnifierID = selectedMagnifierID
        view.onSelectMagnifier = onSelectMagnifier
        view.onEditMagnifier = onEditMagnifier
        view.onMoveMagnifier = onMoveMagnifier
        view.onDeleteMagnifier = onDeleteMagnifier
        view.onExitMagnifier = onExitMagnifier
        view.onMagnifierRegionChange = onMagnifierRegionChange
        view.window?.invalidateCursorRects(for: view)
        view.needsDisplay = true
        view.scheduleGeometryReport()
    }

    static func dismantleNSView(_ view: ComparisonCanvasSurface, coordinator: ()) {
        view.onGeometryChange = nil
        view.onViewportChange = { _ in }
        view.onImageCursorMove = nil
        view.onSelect = {}
        view.onCropRectChange = nil
        view.onMagnifierRegionChange = nil
        view.onSelectMagnifier = { _ in }; view.onEditMagnifier = { _, _ in }
        view.onMoveMagnifier = { _, _ in }; view.onDeleteMagnifier = {}; view.onExitMagnifier = {}
    }
}

final class ComparisonCanvasSurface: NSView {
    var image: NSImage?
    var sourceCGImage: CGImage?
    var allowsMagnifierSelection = false
    var magnifierSettings = MagnifierSettings()
    var magnifierRegions: [MagnifierRegion] = []
    var onMagnifierRegionChange: ((CGRect) -> Void)?
    private var regionStart: CGPoint?
    private var regionPreview: CGRect?
    private var contentURL: URL?
    private let magnifierCache = MagnifierCropCache()
    private enum RegionDrag {
        case move(UUID, CGRect, CGPoint)
        case resize(UUID, CGPoint)
        case preview(UUID, CGRect, CGPoint)
    }
    private var regionDrag: RegionDrag?
    var imageSize = CGSize(width: 1, height: 1)
    var viewport = ViewportState()
    var sizing: ImageSizing = .fit
    var highlightRectNormalized: CGRect?
    var showCropOverlay = false
    var cropRectNormalized = GeometryAdjustments.defaultCropRect
    var allowsCropEditing = false
    var locksCropAspect = true
    var selectedMagnifierID: UUID?
    var onSelectMagnifier: (UUID?) -> Void = { _ in }
    var onEditMagnifier: (UUID, CGRect) -> Void = { _, _ in }
    var onMoveMagnifier: (UUID, CGPoint) -> Void = { _, _ in }
    var onDeleteMagnifier: () -> Void = {}
    var onExitMagnifier: () -> Void = {}
    var onGeometryChange: ((ViewportState, ViewportState) -> Void)?
    var onViewportChange: (ViewportState) -> Void = { _ in }
    var onSelect: () -> Void = {}
    var onCropRectChange: ((CGRect) -> Void)?
    var onImageCursorMove: ((CGPoint) -> Void)?
    private var lastDrag: CGPoint?
    private var cropDragStartNormalized: CGPoint?
    private var cropDragPreviewRect: CGRect?
    private var reportScheduled = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    private var geometry: ImageViewportGeometry { ImageViewportGeometry(imageSize: imageSize, containerSize: bounds.size, viewport: viewport, sizing: sizing) }
    private var displayScale: CGFloat { geometry.scale }

    func prepareForImage(_ url: URL) {
        if contentURL != url {
            regionStart = nil; regionPreview = nil; lastDrag = nil; regionDrag = nil
            cropDragStartNormalized = nil; cropDragPreviewRect = nil
        }
        contentURL = url
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
        scheduleGeometryReport()
    }

    func scheduleGeometryReport() {
        guard !reportScheduled else { return }
        reportScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reportScheduled = false
            guard self.bounds.width > 0, self.bounds.height > 0 else { return }
            let next = self.resolvedViewport()
            if self.differsMeaningfully(next, self.viewport) {
                let previous = self.viewport
                self.viewport = next
                // Geometry is local to this pane. Broadcasting it to linked
                // panes makes their differing aspect ratios fight over center.
                self.onGeometryChange?(previous, next)
            }
        }
    }

    private func differsMeaningfully(_ a: ViewportState, _ b: ViewportState) -> Bool {
        if a.zoomMode != b.zoomMode || a.rotationQuarterTurns != b.rotationQuarterTurns { return true }
        let values = [a.zoomScale - b.zoomScale, a.normalizedCenter.x - b.normalizedCenter.x,
                      a.normalizedCenter.y - b.normalizedCenter.y,
                      a.visibleRectNormalized.minX - b.visibleRectNormalized.minX,
                      a.visibleRectNormalized.minY - b.visibleRectNormalized.minY,
                      a.visibleRectNormalized.width - b.visibleRectNormalized.width,
                      a.visibleRectNormalized.height - b.visibleRectNormalized.height]
        return values.contains { abs($0) > 0.000001 }
    }

    private func resolvedViewport() -> ViewportState {
        let visible = geometry.visibleRect
        var next = viewport
        next.visibleRectNormalized = visible
        next.normalizedCenter = CGPoint(x: visible.midX, y: visible.midY)
        return next.clamped()
    }

    private func commit(_ next: ViewportState) {
        viewport = next.clamped()
        viewport = resolvedViewport()
        needsDisplay = true
        onViewportChange(viewport)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if allowsMagnifierSelection {
            let rect = geometry.imageRect.intersection(bounds)
            if !rect.isNull { addCursorRect(rect, cursor: .crosshair) }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect], owner: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image else { return }
        let rect = geometry.imageRect
        let scale = geometry.scale
        let drawRect = CGRect(x: -imageSize.width * scale / 2, y: -imageSize.height * scale / 2,
                              width: imageSize.width * scale, height: imageSize.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX, yBy: rect.midY)
        transform.rotate(byDegrees: CGFloat(viewport.rotationQuarterTurns * 90))
        transform.concat()
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if showCropOverlay {
            drawCompositionOverlay(in: drawRect)
            drawCropOverlay(in: drawRect, cropNormalized: cropDragPreviewRect ?? cropRectNormalized)
        }
        if let highlight = highlightRectNormalized {
            NSColor.systemYellow.setStroke()
            let path = NSBezierPath(rect: CGRect(x: drawRect.minX + highlight.minX * drawRect.width,
                                                y: drawRect.minY + highlight.minY * drawRect.height,
                                                width: highlight.width * drawRect.width, height: highlight.height * drawRect.height))
            path.lineWidth = 2
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        magnifierCache.retainRegions(magnifierRegions)
        for spec in magnifierRegions {
            let rect = geometry.sourceRectInView(spec.rect)
            MagnifierRenderer.drawSource(rect, settings: spec.settings, number: spec.settings.multipleRegions ? spec.number : nil)
            if selectedMagnifierID == spec.id && allowsMagnifierSelection {
                for point in corners(of: rect) {
                    let handle = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                    NSColor.white.setFill(); handle.fill()
                    MagnifierRenderer.color(spec.settings.sourceColor).setStroke(); NSBezierPath(rect: handle).stroke()
                }
            }
        }
        if let regionPreview { MagnifierRenderer.drawSource(geometry.sourceRectInView(regionPreview), settings: magnifierSettings) }
        let frames = MagnifierGeometry.frames(regions: magnifierRegions, viewport: geometry)
        for (spec, frame) in zip(magnifierRegions, frames) where spec.settings.placement != .below {
            guard let source = sourceCGImage, let crop = magnifierCache.crop(source, spec: spec, rotation: viewport.rotationQuarterTurns) else { continue }
            MagnifierRenderer.drawPreview(crop, frame: frame, mainScale: geometry.scale, settings: spec.settings, number: spec.settings.multipleRegions ? spec.number : nil)
        }
    }

    private func corners(of rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    private func selectRegion(_ id: UUID) {
        selectedMagnifierID = id; onSelectMagnifier(id); needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard containsImage(at: point) else { super.mouseDown(with: event); return }
        onSelect()
        let frames = MagnifierGeometry.frames(regions: magnifierRegions, viewport: geometry)
        for (spec, frame) in Array(zip(magnifierRegions, frames)).reversed() where spec.settings.placement != .below {
            if frame.contains(point) {
                selectRegion(spec.id)
                if allowsMagnifierSelection {
                    if !magnifierSettings.multipleRegions && !event.modifierFlags.contains(.option) {
                        // Single mode must allow replacement even when an inset
                        // covers the whole image. Option-drag moves that inset.
                        regionStart = geometry.sourcePoint(at: point)
                        regionPreview = nil; lastDrag = nil
                    } else { regionDrag = .preview(spec.id, frame, point) }
                }
                return
            }
        }
        if allowsMagnifierSelection {
            for spec in magnifierRegions.reversed() {
                let rect = geometry.sourceRectInView(spec.rect)
                let handles = corners(of: rect)
                if let index = handles.firstIndex(where: { hypot(point.x - $0.x, point.y - $0.y) <= 7 }),
                   let anchor = geometry.sourcePoint(at: handles[(index + 2) % 4], clamped: true) {
                    selectRegion(spec.id); regionDrag = .resize(spec.id, anchor); return
                }
                if rect.contains(point), let start = geometry.sourcePoint(at: point) {
                    selectRegion(spec.id); regionDrag = .move(spec.id, spec.rect, start); return
                }
            }
        }
        if allowsMagnifierSelection {
            selectedMagnifierID = nil; onSelectMagnifier(nil)
            regionStart = geometry.sourcePoint(at: point)
            regionPreview = nil
            lastDrag = nil
            return
        }
        if allowsCropEditing && showCropOverlay && event.modifierFlags.contains(.option) {
            cropDragStartNormalized = normalizedImagePoint(from: point)
        } else { lastDrag = point }
        reportCursor(at: event)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let drag = regionDrag {
            switch drag {
            case let .move(id, original, start):
                if let end = geometry.sourcePoint(at: point, clamped: true) {
                    let rect = CGRect(x: min(max(original.minX + end.x - start.x, 0), 1 - original.width),
                                      y: min(max(original.minY + end.y - start.y, 0), 1 - original.height), width: original.width, height: original.height)
                    editRegion(id, rect: rect)
                }
            case let .resize(id, anchor):
                if let end = geometry.sourcePoint(at: point, clamped: true) {
                    let rect = MagnifierGeometry.region(from: anchor, to: end)
                    if geometry.sourceRectInView(rect).width >= 3 && geometry.sourceRectInView(rect).height >= 3 { editRegion(id, rect: rect) }
                }
            case let .preview(id, original, start):
                let available = geometry.imageRect.intersection(bounds)
                let origin = CGPoint(x: (original.minX + point.x - start.x - available.minX) / max(available.width - original.width, 0.0001),
                                     y: (original.minY + point.y - start.y - available.minY) / max(available.height - original.height, 0.0001))
                let clamped = CGPoint(x: min(max(origin.x, 0), 1), y: min(max(origin.y, 0), 1))
                if let index = magnifierRegions.firstIndex(where: { $0.id == id }) { magnifierRegions[index].previewOrigin = clamped }
                onMoveMagnifier(id, clamped)
            }
            needsDisplay = true
        } else if let start = regionStart {
            let bounded = CGPoint(x: min(max(point.x, 0), bounds.width), y: min(max(point.y, 0), bounds.height))
            if let end = geometry.sourcePoint(at: bounded, clamped: true) {
                regionPreview = MagnifierGeometry.region(from: start, to: end)
                needsDisplay = true
            }
        } else if let start = cropDragStartNormalized, let end = normalizedImagePoint(from: point) {
            cropDragPreviewRect = cropRect(from: start, to: end)
            needsDisplay = true
        } else if let lastDrag {
            pan(CGPoint(x: point.x - lastDrag.x, y: point.y - lastDrag.y))
            self.lastDrag = point
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let rect = regionPreview {
            let selected = geometry.sourceRectInView(rect)
            if selected.width >= 3, selected.height >= 3 { onMagnifierRegionChange?(rect) }
        }
        regionStart = nil; regionPreview = nil; regionDrag = nil
        needsDisplay = true
        if let rect = cropDragPreviewRect { onCropRectChange?(rect) }
        cropDragStartNormalized = nil; cropDragPreviewRect = nil; lastDrag = nil
    }

    private func editRegion(_ id: UUID, rect: CGRect) {
        if let index = magnifierRegions.firstIndex(where: { $0.id == id }) { magnifierRegions[index].rect = rect }
        onEditMagnifier(id, rect)
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 51 || event.keyCode == 117), selectedMagnifierID != nil { onDeleteMagnifier() }
        else if event.keyCode == 53 {
            if regionStart != nil || regionDrag != nil {
                regionStart = nil; regionPreview = nil; regionDrag = nil; needsDisplay = true
            } else { onExitMagnifier() }
        } else { super.keyDown(with: event) }
    }

    override func mouseMoved(with event: NSEvent) { reportCursor(at: event) }

    override func magnify(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if containsImage(at: point) { magnifyImage(at: point, magnification: event.magnification) }
        else { super.magnify(with: event) }
    }

    func magnifyImage(at point: CGPoint, magnification: CGFloat) {
        guard containsImage(at: point) else { return }
        onSelect()
        zoom(by: WheelZoom.magnificationFactor(magnification, target: .image))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            guard event.momentumPhase.isEmpty else { return }
            let point = convert(event.locationInWindow, from: nil)
            if containsImage(at: point) {
                commandScroll(at: point, deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
            } else {
                // Letterbox space belongs to the enclosing layout, not image zoom.
                super.scrollWheel(with: event)
            }
        } else if viewport.zoomMode != .fit {
            pan(CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
        } else { super.scrollWheel(with: event) }
    }

    func containsImage(at point: CGPoint) -> Bool {
        image != nil && bounds.contains(point) && geometry.imageRect.contains(point)
    }

    func commandScroll(at point: CGPoint, deltaY: CGFloat, precise: Bool) {
        guard containsImage(at: point) else { return }
        onSelect()
        zoom(by: WheelZoom.factor(deltaY: deltaY, precise: precise, target: .image))
    }

    private func zoom(by factor: CGFloat) {
        guard factor.isFinite && factor > 0 else { return }
        commit(geometry.zoomed(by: factor))
    }

    private func pan(_ delta: CGPoint) {
        let rect = geometry.imageRect
        var next = viewport
        next.zoomScale = geometry.scale
        next.zoomMode = .manual
        next.normalizedCenter.x -= delta.x / max(rect.width, 1)
        next.normalizedCenter.y -= delta.y / max(rect.height, 1)
        commit(next)
    }

    private func reportCursor(at event: NSEvent) {
        if let point = normalizedImagePoint(from: convert(event.locationInWindow, from: nil)) { onImageCursorMove?(point) }
    }

    private func normalizedImagePoint(from point: CGPoint) -> CGPoint? {
        let rect = geometry.imageRect
        let radians = -CGFloat(viewport.rotationQuarterTurns * 90) * .pi / 180
        let x = point.x - rect.midX, y = point.y - rect.midY
        let u = (x * cos(radians) - y * sin(radians)) / max(imageSize.width * geometry.scale, 0.001) + 0.5
        let v = (x * sin(radians) + y * cos(radians)) / max(imageSize.height * geometry.scale, 0.001) + 0.5
        guard (0...1).contains(u), (0...1).contains(v) else { return nil }
        return CGPoint(x: u, y: 1 - v)
    }

    private func drawCropOverlay(in drawRect: CGRect, cropNormalized: CGRect) {
        let cropRect = CGRect(
            x: drawRect.minX + (cropNormalized.minX * drawRect.width),
            y: drawRect.minY + ((1 - cropNormalized.maxY) * drawRect.height),
            width: cropNormalized.width * drawRect.width,
            height: cropNormalized.height * drawRect.height
        )

        let dimAlpha: CGFloat = 0.42
        NSColor.black.withAlphaComponent(dimAlpha).setFill()

        if cropRect.minY > drawRect.minY {
            NSBezierPath(rect: CGRect(x: drawRect.minX, y: drawRect.minY, width: drawRect.width, height: cropRect.minY - drawRect.minY)).fill()
        }
        if cropRect.maxY < drawRect.maxY {
            NSBezierPath(rect: CGRect(x: drawRect.minX, y: cropRect.maxY, width: drawRect.width, height: drawRect.maxY - cropRect.maxY)).fill()
        }
        if cropRect.minX > drawRect.minX {
            NSBezierPath(rect: CGRect(x: drawRect.minX, y: cropRect.minY, width: cropRect.minX - drawRect.minX, height: cropRect.height)).fill()
        }
        if cropRect.maxX < drawRect.maxX {
            NSBezierPath(rect: CGRect(x: cropRect.maxX, y: cropRect.minY, width: drawRect.maxX - cropRect.maxX, height: cropRect.height)).fill()
        }

        NSColor.systemYellow.setStroke()
        let path = NSBezierPath(rect: cropRect)
        path.lineWidth = max(1.5, 2.5 / max(displayScale, 0.001))
        path.stroke()
    }

    private func cropRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        var rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )

        guard locksCropAspect, imageSize.width > 0, imageSize.height > 0 else {
            return rect.clampedUnit()
        }

        let aspect = imageSize.width / imageSize.height
        if rect.width / max(rect.height, 0.0001) > aspect {
            rect.size.height = rect.width / aspect
        } else {
            rect.size.width = rect.height * aspect
        }

        if end.x < start.x {
            rect.origin.x = start.x - rect.width
        }
        if end.y < start.y {
            rect.origin.y = start.y - rect.height
        }

        return rect.clampedUnit()
    }

    private func drawCompositionOverlay(in drawRect: CGRect) {
        NSColor.white.withAlphaComponent(0.42).setStroke()
        let lineWidth = max(0.75, 1.25 / max(displayScale, 0.001))

        for fraction in [1.0 / 3.0, 2.0 / 3.0] {
            let vertical = NSBezierPath()
            let x = drawRect.minX + (drawRect.width * fraction)
            vertical.move(to: CGPoint(x: x, y: drawRect.minY))
            vertical.line(to: CGPoint(x: x, y: drawRect.maxY))
            vertical.lineWidth = lineWidth
            vertical.stroke()

            let horizontal = NSBezierPath()
            let y = drawRect.minY + (drawRect.height * fraction)
            horizontal.move(to: CGPoint(x: drawRect.minX, y: y))
            horizontal.line(to: CGPoint(x: drawRect.maxX, y: y))
            horizontal.lineWidth = lineWidth
            horizontal.stroke()
        }

        NSColor.white.withAlphaComponent(0.2).setStroke()
        let border = NSBezierPath(rect: drawRect.insetBy(dx: 1, dy: 1))
        border.lineWidth = lineWidth
        border.stroke()
    }

}
