import AppKit
import Foundation
import Testing
@testable import SampleStride

private func quadrantImage() -> CGImage {
    var bytes = [UInt8](repeating: 0, count: 100 * 80 * 4)
    for y in 0..<80 {
        for x in 0..<100 {
            let i = (y * 100 + x) * 4
            bytes[i] = y < 40 ? 255 : 0
            bytes[i + 1] = y >= 40 ? 255 : 0
            bytes[i + 2] = x >= 50 ? 255 : 0
            bytes[i + 3] = 255
        }
    }
    return CGImage(width: 100, height: 80, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 400,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

@Test func magnifierCoordinatesRespectRotationPanZoomAndReverseDrags() throws {
    for rotation in 0..<4 {
        let geometry = ImageViewportGeometry(imageSize: CGSize(width: 100, height: 80), containerSize: CGSize(width: 300, height: 200),
            viewport: ViewportState(zoomMode: .manual, zoomScale: 4, normalizedCenter: CGPoint(x: 0.4, y: 0.6), rotationQuarterTurns: rotation), sizing: .fit)
        for source in [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.8, y: 0.7)] {
            let projected = geometry.sourceRectInView(CGRect(origin: source, size: .zero)).origin
            let restored = try #require(geometry.sourcePoint(at: projected))
            #expect(abs(restored.x - source.x) < 0.000001)
            #expect(abs(restored.y - source.y) < 0.000001)
        }
    }
    let reversed = MagnifierGeometry.region(from: CGPoint(x: 0.8, y: 0.7), to: CGPoint(x: 0.1, y: 0.2))
    #expect(abs(reversed.width - 0.7) < 0.000001 && abs(reversed.height - 0.5) < 0.000001)
    #expect(MagnifierGeometry.pixelRect(region: .zero, imageSize: CGSize(width: 100, height: 80)) == nil)
}

@Test @MainActor func magnifierCropUsesTopLeftSourcePixelsAndPreservesOrientation() throws {
    let crop = try #require(MagnifierRenderer.crop(quadrantImage(), region: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), rotation: 0))
    #expect(crop.width == 50 && crop.height == 40)
    let color = try #require(NSBitmapImageRep(cgImage: crop).colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
    #expect(color.redComponent > 0.95 && color.greenComponent < 0.05 && color.blueComponent < 0.05)
    let rotated = try #require(MagnifierRenderer.crop(quadrantImage(), region: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), rotation: 1))
    #expect(rotated.width == 40 && rotated.height == 50)
}

@Test func magnifierPlacementAndFactorUseBoundedWindowsWithoutChangingMainImage() {
    let size = CGSize(width: 400, height: 300)
    for placement in MagnifierSettings.Placement.allCases {
        let settings = MagnifierSettings(isEnabled: true, placement: placement, factor: 4)
        let frame = MagnifierGeometry.previewFrame(imageSize: size, belowHeight: 128, settings: settings)
        if placement == .below { #expect(frame.minY > size.height && frame.maxY == size.height + 128) }
        else { #expect(CGRect(origin: .zero, size: size).contains(frame)) }
        let normal = MagnifierGeometry.drawingRect(cropSize: CGSize(width: 40, height: 30), mainScale: 0.5, factor: 2, frame: frame)
        let enlarged = MagnifierGeometry.drawingRect(cropSize: CGSize(width: 40, height: 30), mainScale: 0.5, factor: 8, frame: frame)
        #expect(enlarged.width == normal.width * 4 && enlarged.midX == frame.midX)
    }
    let settings = PresentationSettings()
    let base = PresentationGeometry(settings: settings, paneCount: 4, presetColumns: 2, viewportWidth: 808, imageAspect: 1.25)
    let below = PresentationGeometry(settings: settings, paneCount: 4, presetColumns: 2, viewportWidth: 808, imageAspect: 1.25, magnifierBelow: true)
    #expect(base.imageSize == below.imageSize && below.magnifierHeight > 0)
    #expect(below.cellSize.height == base.cellSize.height + below.magnifierHeight)
    #expect(MagnifierSettings(factor: .nan).sanitized().factor == 4)
    #expect(MagnifierSettings(factor: 100).sanitized().factor == 16)
}

@Test @MainActor func localRegionSelectionDoesNotPanAndReportsSourceCoordinates() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 160), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 200, height: 160))
    window.contentView = canvas
    canvas.image = NSImage(cgImage: quadrantImage(), size: CGSize(width: 100, height: 80))
    canvas.imageSize = CGSize(width: 100, height: 80)
    canvas.allowsMagnifierSelection = true
    var selected: CGRect?
    canvas.onMagnifierRegionChange = { selected = $0 }
    func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    let initial = canvas.viewport
    canvas.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 20, y: 16)))
    canvas.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 80, y: 64)))
    canvas.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 80, y: 64)))
    let rect = try #require(selected)
    #expect(abs(rect.minX - 0.1) < 0.000001 && abs(rect.minY - 0.1) < 0.000001)
    #expect(abs(rect.width - 0.3) < 0.000001 && abs(rect.height - 0.3) < 0.000001)
    #expect(canvas.viewport == initial)
    selected = nil
    canvas.prepareForImage(URL(fileURLWithPath: "/tmp/before.png"))
    canvas.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 20, y: 16)))
    canvas.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 80, y: 64)))
    canvas.prepareForImage(URL(fileURLWithPath: "/tmp/after.png"))
    canvas.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 80, y: 64)))
    #expect(selected == nil)
}

@Test @MainActor func magnifierRegionsFollowLinkModeAndHideWhenDisabled() {
    let previous = UserDefaults.standard.data(forKey: "magnifier.settings")
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: "magnifier.settings") }
        else { UserDefaults.standard.removeObject(forKey: "magnifier.settings") }
    }
    let store = WorkspaceStore()
    for pane in store.panes.prefix(2) {
        pane.loadedImage = LoadedImage(url: URL(fileURLWithPath: "/tmp/lens-\(pane.slot).png"), cgImage: quadrantImage(),
            metadata: ImageMetadata(fileName: "lens.png", fileType: "png", pixelWidth: 100, pixelHeight: 80,
                fileSizeBytes: 0, colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    }
    store.magnifier.isEnabled = true
    let region = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.2)
    store.setMagnifierRegion(region, from: store.panes[0].id)
    #expect(store.magnifierRegion(for: store.panes[1])?.rect == region.clampedUnit())
    store.linkMode = .unlinked
    let other = CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)
    store.setMagnifierRegion(other, from: store.panes[1].id)
    #expect(store.magnifierRegion(for: store.panes[0])?.rect == region.clampedUnit())
    store.magnifier.isEnabled = false
    #expect(store.magnifierRegion(for: store.panes[0]) == nil)
    store.clearMagnifierRegions()
    #expect(store.magnifierRegions.isEmpty)
}

@Test @MainActor func svgAndPNGIncludeMagnifierAtMatchingPosition() throws {
    for placement in [MagnifierSettings.Placement.below, .bottomRight] {
        let settings = PresentationSettings()
        let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 1.25, magnifierBelow: placement == .below)
        let spec = MagnifierRegion(rect: CGRect(x: 0, y: 0, width: 0.3, height: 0.3), settings: MagnifierSettings(isEnabled: true, placement: placement, factor: 4))
        let image = quadrantImage()
        let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "Lens", image: image, viewport: ViewportState(), magnifier: spec)
        let svg = try #require(SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings))
        let xml = try XMLDocument(xmlString: svg)
        let frameNode = try #require(try xml.nodes(forXPath: "//*[@data-role='magnifier-frame']").first as? XMLElement)
        let frame = MagnifierGeometry.previewFrame(imageSize: geometry.imageSize, belowHeight: geometry.magnifierHeight, settings: spec.settings)
        let x = try #require(Double(frameNode.attribute(forName: "x")!.stringValue!))
        let y = try #require(Double(frameNode.attribute(forName: "y")!.stringValue!))
        #expect(abs(x - frame.minX - 1) < 0.000001 && abs(y - frame.minY - 1) < 0.000001)
        #expect(try xml.nodes(forXPath: "//*[local-name()='image']").count == 2)
        let png = try #require(ComparisonExportRenderer.renderPresentation(panes: [.init(title: "Lens", image: image, magnifier: spec)], geometry: geometry, settings: settings))
        #expect(png.height == Int(ceil(geometry.canvasSize.height)))
        let color = try #require(NSBitmapImageRep(cgImage: png).colorAt(x: Int(frame.midX), y: Int(frame.midY))?.usingColorSpace(.sRGB))
        #expect(color.redComponent > 0.9 && color.greenComponent < 0.1)
    }
}

@Test @MainActor func rotatedMagnifierPixelsMatchNativeCanvasOrientation() throws {
    for rotation in 0..<4 {
        let image = quadrantImage()
        let size = rotation.isMultiple(of: 2) ? CGSize(width: 100, height: 80) : CGSize(width: 80, height: 100)
        let canvas = ComparisonCanvasSurface(frame: CGRect(origin: .zero, size: size))
        canvas.sourceCGImage = image
        canvas.image = NSImage(cgImage: image, size: CGSize(width: 100, height: 80))
        canvas.imageSize = CGSize(width: 100, height: 80)
        canvas.viewport = ViewportState(rotationQuarterTurns: rotation)
        let native = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: native)
        let crop = try #require(MagnifierRenderer.crop(image, region: CGRect(x: 0, y: 0, width: 1, height: 1), rotation: rotation))
        let bitmap = NSBitmapImageRep(cgImage: crop)
        for point in [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.25), CGPoint(x: 0.25, y: 0.75)] {
            let actual = try #require(native.colorAt(x: Int(CGFloat(native.pixelsWide) * point.x), y: Int(CGFloat(native.pixelsHigh) * point.y))?.usingColorSpace(.sRGB))
            let expected = try #require(bitmap.colorAt(x: Int(CGFloat(bitmap.pixelsWide) * point.x), y: Int(CGFloat(bitmap.pixelsHigh) * point.y))?.usingColorSpace(.sRGB))
            // Native caching uses the display profile; compare quadrant identity,
            // not exact channel values after device color-space conversion.
            #expect((actual.redComponent > 0.5) == (expected.redComponent > 0.5))
            #expect((actual.greenComponent > 0.5) == (expected.greenComponent > 0.5))
            #expect((actual.blueComponent > 0.5) == (expected.blueComponent > 0.5))
        }
    }
}
