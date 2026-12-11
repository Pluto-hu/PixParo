import AppKit
import SwiftUI
import Foundation
import Testing
@testable import SampleStride

@Test func layoutWheelStepsAreSmallBoundedAndReversible() {
    for precise in [false, true] {
        for delta: CGFloat in [0.1, 1, 10, 1000] {
            let up = WheelZoom.factor(deltaY: delta, precise: precise, target: .layout)
            let down = WheelZoom.factor(deltaY: -delta, precise: precise, target: .layout)
            #expect(up > 1 && up <= exp(0.01) + 0.000001)
            #expect(down < 1 && down >= exp(-0.01) - 0.000001)
            #expect(abs(up * down - 1) < 0.000001)
        }
    }
    #expect(WheelZoom.factor(deltaY: 1, precise: true, target: .layout) < WheelZoom.factor(deltaY: 10, precise: true, target: .layout))
    #expect(WheelZoom.factor(deltaY: .nan, precise: true, target: .layout) == 1)
    #expect(WheelZoom.factor(deltaY: 0, precise: false, target: .image) == 1)
}

@Test func defaultFitShowsWholePortraitLandscapeAndRotatedImages() {
    #expect(PresentationSettings().sizing == .fit)
    for size in [CGSize(width: 640, height: 480), CGSize(width: 400, height: 1200), CGSize(width: 4000, height: 300)] {
        for rotation in 0..<4 {
            let bounds = CGSize(width: 320, height: 240)
            let geometry = ImageViewportGeometry(imageSize: size, containerSize: bounds,
                viewport: ViewportState(rotationQuarterTurns: rotation), sizing: PresentationSettings().sizing)
            let rect = geometry.imageRect
            #expect(rect.minX >= -0.000001 && rect.minY >= -0.000001)
            #expect(rect.maxX <= bounds.width + 0.000001 && rect.maxY <= bounds.height + 0.000001)
            #expect(abs(geometry.visibleRect.width - 1) < 0.000001)
            #expect(abs(geometry.visibleRect.height - 1) < 0.000001)
        }
    }
}

@Test @MainActor func scrollRoutingDistinguishesImagePixelsFromLetterboxGapsAndHiddenPanes() {
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 10, y: 100, width: 320, height: 320))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    root.addSubview(canvas)
    let imagePoint = canvas.convert(CGPoint(x: 160, y: 160), to: root)
    #expect(ComparisonScrollView.imageCanvas(at: imagePoint, in: root) === canvas)
    let letterboxPoint = canvas.convert(CGPoint(x: 160, y: 10), to: root)
    #expect(ComparisonScrollView.imageCanvas(at: letterboxPoint, in: root) == nil)
    #expect(ComparisonScrollView.imageCanvas(at: CGPoint(x: 700, y: 500), in: root) == nil)
    canvas.isHidden = true
    #expect(ComparisonScrollView.imageCanvas(at: imagePoint, in: root) == nil)
}

@Test @MainActor func imageWheelZoomKeepsFrameFixedAndSelectsTheHoveredPane() {
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    var selections = 0
    var reported: ViewportState?
    canvas.onSelect = { selections += 1 }
    canvas.onViewportChange = { reported = $0 }
    let frame = canvas.frame
    canvas.commandScroll(at: CGPoint(x: 160, y: 120), deltaY: 1, precise: false)
    #expect(selections == 1)
    #expect(reported?.zoomMode == .manual)
    #expect(abs((reported?.zoomScale ?? 0) - 0.5 * exp(0.04)) < 0.000001)
    #expect(canvas.frame == frame)
    canvas.commandScroll(at: CGPoint(x: 160, y: 120), deltaY: -1, precise: false)
    #expect(canvas.viewport.zoomMode == .fit)
}

@Test @MainActor func layoutZoomScalesFramesAndManualContentsTogetherWithLimits() {
    let previous = UserDefaults.standard.data(forKey: "presentation.settings")
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: "presentation.settings") }
        else { UserDefaults.standard.removeObject(forKey: "presentation.settings") }
    }
    let store = WorkspaceStore(defaults: nil)
    store.presentation = PresentationSettings()
    store.panes[0].viewport = ViewportState(zoomMode: .manual, zoomScale: 2)
    let before = store.presentationGeometry(viewportWidth: 800).imageSize
    store.scalePresentation(by: exp(0.01))
    #expect(abs(store.presentation.scale - exp(0.01)) < 0.000001)
    #expect(abs(store.panes[0].viewport.zoomScale - 2 * exp(0.01)) < 0.000001)
    #expect(store.panes[1].viewport.zoomMode == .fit)
    let after = store.presentationGeometry(viewportWidth: 800).imageSize
    #expect(abs(after.width / before.width - exp(0.01)) < 0.000001)
    store.scalePresentation(by: 100)
    #expect(store.presentation.scale == 3)
    store.scalePresentation(by: 0.0001)
    #expect(store.presentation.scale == 0.25)
    store.presentation.sizing = .fill
    store.fitAllImages()
    #expect(store.presentation.sizing == .fit)
    #expect(store.panes.allSatisfy { $0.viewport.zoomMode == .fit })
}

@Test func startupDisplayDropsAutomaticCroppingButKeepsLayoutAndRotation() {
    var settings = PresentationSettings(customGrid: true, rows: 2, columns: 3, scale: 1.2)
    settings.sizing = .fill
    let initial = settings.initialDisplay()
    #expect(initial.sizing == .fit)
    #expect(initial.rows == 2 && initial.columns == 3 && initial.scale == 1.2)
    let saved = ViewportState(zoomMode: .manual, zoomScale: 4, normalizedCenter: CGPoint(x: 0.1, y: 0.9), rotationQuarterTurns: 3)
    let fitted = saved.fittingWholeImage()
    #expect(fitted.zoomMode == .fit)
    #expect(fitted.normalizedCenter == CGPoint(x: 0.5, y: 0.5))
    #expect(fitted.rotationQuarterTurns == 3)
}

@Test @MainActor func firstWheelStepOnLargeImageDoesNotJumpToFivePercentScale() {
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    canvas.image = NSImage(size: CGSize(width: 16000, height: 12000))
    canvas.imageSize = CGSize(width: 16000, height: 12000)
    canvas.commandScroll(at: CGPoint(x: 160, y: 120), deltaY: 1, precise: false)
    #expect(abs(canvas.viewport.zoomScale - 0.02 * exp(0.04)) < 0.000001)
}

private func commandWheelEvent() throws -> NSEvent {
    let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
    cg.flags = .maskCommand
    return try #require(NSEvent(cgEvent: cg))
}

@Test @MainActor func nativeScrollViewReceivesActualCommandWheelEventsOverBlankSpace() throws {
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    scroll.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    var factors: [CGFloat] = []
    scroll.onLayoutZoom = { factors.append($0) }
    let event = try commandWheelEvent()
    #expect(event.modifierFlags.contains(.command))
    #expect(event.type == .scrollWheel)
    scroll.scrollWheel(with: event)
    #expect(factors.count == 1)
    #expect(abs((factors.first ?? 0) - exp(0.01)) < 0.000001)
}

@Test @MainActor func letterboxWheelEventsBubbleFromCanvasIntoNativeLayoutScroll() throws {
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
    let root = ComparisonDocumentView(rootView: AnyView(Color.clear))
    root.sizingOptions = []
    root.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 320))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    root.addSubview(canvas)
    scroll.documentView = root
    #expect(canvas.nextResponder === root)
    var factors: [CGFloat] = []
    scroll.onLayoutZoom = { factors.append($0) }
    let event = try commandWheelEvent()
    #expect(!canvas.containsImage(at: canvas.convert(event.locationInWindow, from: nil)))
    canvas.scrollWheel(with: event)
    #expect(factors.count == 1)
    #expect(canvas.viewport.zoomMode == .fit)
}

@Test @MainActor func nativeScrollRoutesImageAndEmptyCellsToSeparateZoomTargets() {
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 10, y: 100, width: 320, height: 320))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    root.addSubview(canvas)
    scroll.documentView = root
    var layoutChanges = 0
    scroll.onLayoutZoom = { _ in layoutChanges += 1 }
    scroll.commandScroll(at: canvas.convert(CGPoint(x: 160, y: 160), to: root), deltaY: 1, precise: false)
    #expect(canvas.viewport.zoomMode == .manual)
    #expect(layoutChanges == 0)
    scroll.commandScroll(at: CGPoint(x: 700, y: 500), deltaY: 1, precise: false)
    #expect(layoutChanges == 1)
}

@Test @MainActor func nativeScrollDocumentFillsViewportAndRetainsScrollPositionOnResize() {
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    scroll.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 1600, height: 1200))
    scroll.documentSize = CGSize(width: 1600, height: 1200)
    scroll.resizeDocument()
    scroll.contentView.scroll(to: CGPoint(x: 100, y: 100))
    let before = scroll.contentView.bounds.origin
    scroll.documentSize = CGSize(width: 1800, height: 1400)
    scroll.resizeDocument()
    #expect(scroll.contentView.bounds.origin == before)
    scroll.documentSize = CGSize(width: 10, height: 10)
    scroll.resizeDocument()
    #expect(scroll.documentView!.frame.width >= scroll.contentSize.width)
    #expect(scroll.documentView!.frame.height >= scroll.contentSize.height)
    #expect(scroll.contentView.bounds.origin == .zero)
}

@Test @MainActor func statusBarScaleAndResetUseSameLayoutScaleAsWheel() {
    let previous = UserDefaults.standard.data(forKey: "presentation.settings")
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: "presentation.settings") }
        else { UserDefaults.standard.removeObject(forKey: "presentation.settings") }
    }
    let store = WorkspaceStore(defaults: nil)
    store.presentation = PresentationSettings()
    store.setPresentationScale(1.86)
    #expect(abs(store.presentation.scale - 1.86) < 0.000001)
    store.panes[0].viewport = ViewportState(zoomMode: .manual, zoomScale: 3.72)
    store.resetPresentationScale()
    #expect(store.presentation.scale == 1)
    #expect(store.panes[0].viewport.zoomMode == .manual)
    #expect(abs(store.panes[0].viewport.zoomScale - 2) < 0.000001)
    store.setPresentationScale(.nan)
    #expect(store.presentation.scale == 1)
    store.setPresentationScale(100)
    #expect(store.presentation.scale == 3)
    store.setPresentationScale(0)
    #expect(store.presentation.scale == 0.25)
}

@Test func translatedPinchMagnificationKeepsFineLayoutSteps() {
    for delta: CGFloat in [0.0001, 0.01, 0.5, 10] {
        let increase = WheelZoom.magnificationFactor(delta, target: .layout)
        let decrease = WheelZoom.magnificationFactor(-delta, target: .layout)
        #expect(increase > 1 && increase <= exp(0.01) + 0.000001)
        #expect(decrease < 1 && decrease >= exp(-0.01) - 0.000001)
    }
    #expect(WheelZoom.magnificationFactor(.nan, target: .layout) == 1)
    #expect(WheelZoom.magnificationFactor(0, target: .image) == 1)
    #expect(WheelZoom.magnificationFactor(0.0001, target: .layout) < WheelZoom.magnificationFactor(0.01, target: .layout))
}

@Test @MainActor func nativeMagnificationRecognizerIsInstalledAndRoutesByPointerLocation() {
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let recognizers = scroll.gestureRecognizers.compactMap { $0 as? NSMagnificationGestureRecognizer }.filter(\.isEnabled)
    #expect(recognizers.count == 1)
    #expect(recognizers.first?.delaysMagnificationEvents == true)
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 10, y: 100, width: 320, height: 320))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    root.addSubview(canvas)
    scroll.documentView = root
    var layoutFactors: [CGFloat] = []
    scroll.onLayoutZoom = { layoutFactors.append($0) }
    scroll.magnify(at: CGPoint(x: 700, y: 500), magnification: 0.5)
    #expect(layoutFactors.count == 1)
    #expect(abs((layoutFactors.last ?? 0) - exp(0.01)) < 0.000001)
    #expect(canvas.viewport.zoomMode == .fit)
    let frame = canvas.frame
    scroll.magnify(at: canvas.convert(CGPoint(x: 160, y: 160), to: root), magnification: 0.1)
    #expect(canvas.viewport.zoomMode == .manual)
    #expect(canvas.frame == frame)
    #expect(layoutFactors.count == 1)
    scroll.magnify(at: canvas.convert(CGPoint(x: 160, y: 5), to: root), magnification: -0.1)
    #expect(layoutFactors.count == 2)
}


@Test @MainActor func repeatedWheelInputIsCommittedBeforeViewRefresh() {
    let store = WorkspaceStore(defaults: nil)
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    canvas.image = NSImage(size: CGSize(width: 640, height: 480))
    canvas.imageSize = CGSize(width: 640, height: 480)
    let pane = store.panes[0]
    canvas.onViewportChange = { store.updateViewport(from: pane.id, viewport: $0) }
    for step in 1...20 {
        canvas.commandScroll(at: CGPoint(x: 160, y: 120), deltaY: 1, precise: false)
        // Simulate SwiftUI refreshing the native canvas after each event.
        canvas.viewport = pane.viewport
        #expect(abs(canvas.viewport.zoomScale - 0.5 * exp(0.04 * Double(step))) < 0.000001)
    }
    for _ in 0..<20 {
        canvas.magnifyImage(at: CGPoint(x: 160, y: 120), magnification: exp(-0.04) - 1)
        canvas.viewport = pane.viewport
    }
    #expect(canvas.viewport.zoomMode == .fit)
}

@Test @MainActor func localGeometryReportsNeverBroadcastOrOverwriteNewerZoom() async {
    let store = WorkspaceStore(defaults: nil)
    let pane = store.panes[0]
    let peer = store.panes[1]
    let initial = ViewportState(zoomMode: .manual, zoomScale: 2, normalizedCenter: CGPoint(x: 0.3, y: 0.7))
    pane.viewport = initial
    peer.viewport = initial
    var resolved = initial
    resolved.normalizedCenter.x = 0.5
    store.updateViewportGeometry(from: pane.id, previous: initial, resolved: resolved)
    for _ in 0..<10 { await Task.yield() }
    #expect(pane.viewport == resolved)
    #expect(peer.viewport == initial)

    var newer = resolved
    newer.zoomScale = 3
    store.updateViewportGeometry(from: pane.id, previous: resolved, resolved: initial)
    store.updateViewport(from: pane.id, viewport: newer)
    for _ in 0..<10 { await Task.yield() }
    #expect(pane.viewport == newer)
}

@Test @MainActor func canvasGeometryCorrectionDoesNotEmitUserZoom() async {
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    canvas.imageSize = CGSize(width: 640, height: 480)
    canvas.viewport = ViewportState(zoomMode: .manual, zoomScale: 1, normalizedCenter: CGPoint(x: 0, y: 0))
    var inputReports = 0
    var geometryReports = 0
    canvas.onViewportChange = { _ in inputReports += 1 }
    canvas.onGeometryChange = { _, _ in geometryReports += 1 }
    canvas.scheduleGeometryReport()
    for _ in 0..<10 { await Task.yield() }
    #expect(geometryReports == 1)
    #expect(inputReports == 0)
}
