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
        let frame = MagnifierGeometry.previewFrame(imageSize: size, cropSize: CGSize(width: 40, height: 30), mainScale: 0.5, settings: settings)
        if placement == .below { #expect(frame.minY == size.height + 8 && frame.width == size.width && frame.height == size.width * 0.75) }
        else { #expect(CGRect(origin: .zero, size: size).contains(frame)) }
        let normal = MagnifierGeometry.drawingRect(cropSize: CGSize(width: 40, height: 30), mainScale: 0.5, factor: 2, frame: frame)
        let enlarged = MagnifierGeometry.drawingRect(cropSize: CGSize(width: 40, height: 30), mainScale: 0.5, factor: 8, frame: frame)
        #expect(enlarged.width >= normal.width && enlarged.midX == frame.midX)
        #expect(enlarged.width <= frame.width && enlarged.height <= frame.height)
    }
    let settings = PresentationSettings()
    let base = PresentationGeometry(settings: settings, paneCount: 4, presetColumns: 2, viewportWidth: 808, imageAspect: 1.25)
    let below = PresentationGeometry(settings: settings, paneCount: 4, presetColumns: 2, viewportWidth: 808, imageAspect: 1.25, magnifierHeight: 128)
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

@Test @MainActor func magnifierRegionsFollowLinkModeAndRemainVisibleAfterExitingSelection() {
    let previous = UserDefaults.standard.data(forKey: "magnifier.settings")
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: "magnifier.settings") }
        else { UserDefaults.standard.removeObject(forKey: "magnifier.settings") }
    }
    let store = WorkspaceStore(defaults: nil)
    for pane in store.panes.prefix(2) {
        pane.loadedImage = LoadedImage(url: URL(fileURLWithPath: "/tmp/lens-\(pane.slot).png"), cgImage: quadrantImage(),
            metadata: ImageMetadata(fileName: "lens.png", fileType: "png", pixelWidth: 100, pixelHeight: 80,
                fileSizeBytes: 0, colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    }
    store.magnifier.isEnabled = true
    let region = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.2)
    store.setMagnifierRegion(region, from: store.panes[0].id)
    #expect(store.magnifierRegions(for: store.panes[1]).first?.rect == region.clampedUnit())
    store.linkMode = .unlinked
    let other = CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)
    store.setMagnifierRegion(other, from: store.panes[1].id)
    #expect(store.magnifierRegions(for: store.panes[0]).first?.rect == region.clampedUnit())
    store.magnifier.isEnabled = false
    #expect(store.magnifierRegions(for: store.panes[0]).first?.rect == region.clampedUnit())
    store.clearMagnifierRegions()
    #expect(store.magnifierRegions.isEmpty)
}

@Test @MainActor func svgAndPNGIncludeMagnifierAtMatchingPosition() throws {
    for placement in [MagnifierSettings.Placement.below, .bottomRight] {
        let settings = PresentationSettings()
        let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 1.25, magnifierHeight: placement == .below ? 168 : 0)
        let spec = MagnifierRegion(rect: CGRect(x: 0, y: 0, width: 0.3, height: 0.3), settings: MagnifierSettings(isEnabled: true, placement: placement, factor: 4))
        let image = quadrantImage()
        let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "Lens", image: image, viewport: ViewportState(), magnifiers: [spec])
        let svg = try #require(SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings))
        let xml = try XMLDocument(xmlString: svg)
        let frameNode = try #require(try xml.nodes(forXPath: "//*[@data-role='magnifier-frame']").first as? XMLElement)
        let frame = MagnifierGeometry.previewFrame(imageSize: geometry.imageSize, cropSize: CGSize(width: 30, height: 24), mainScale: 2, settings: spec.settings)
        let x = try #require(Double(frameNode.attribute(forName: "x")!.stringValue!))
        let y = try #require(Double(frameNode.attribute(forName: "y")!.stringValue!))
        #expect(abs(x - frame.minX - 1) < 0.000001 && abs(y - frame.minY - 1) < 0.000001)
        #expect(try xml.nodes(forXPath: "//*[local-name()='image']").count == 2)
        let png = try #require(ComparisonExportRenderer.renderPresentation(panes: [.init(title: "Lens", image: image, magnifiers: [spec])], geometry: geometry, settings: settings))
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

@Test func overlayMagnifierShrinksForNewSmallRegionWithoutLetterboxing() {
    let size = CGSize(width: 400, height: 300)
    let settings = MagnifierSettings(isEnabled: true, factor: 4)
    let large = MagnifierGeometry.previewFrame(imageSize: size, cropSize: CGSize(width: 100, height: 80), mainScale: 0.5, settings: settings)
    let small = MagnifierGeometry.previewFrame(imageSize: size, cropSize: CGSize(width: 4, height: 3), mainScale: 0.5, settings: settings)
    #expect(small.size == CGSize(width: 8, height: 6))
    #expect(small.width < large.width && small.height < large.height)
    let draw = MagnifierGeometry.drawingRect(cropSize: CGSize(width: 4, height: 3), mainScale: 0.5, factor: 4, frame: small)
    #expect(draw == small)
    #expect(small.maxX == large.maxX && small.maxY == large.maxY)
}

@Test func belowMagnifierFitsVisibleMainImageWidthAndIgnoresConfiguredFactor() {
    let main = CGSize(width: 400, height: 300)
    let visible = CGRect(x: 50, y: 0, width: 300, height: 300)
    let crop = CGSize(width: 60, height: 20)
    let settings = MagnifierSettings(isEnabled: true, placement: .below, factor: 2)
    let frame = MagnifierGeometry.previewFrame(imageSize: main, cropSize: crop, mainScale: 0.5, settings: settings, visibleImageRect: visible)
    #expect(frame == CGRect(x: 50, y: 308, width: 300, height: 100))
    for factor in [1.25, 4, 16] {
        let draw = MagnifierGeometry.drawingRect(cropSize: crop, mainScale: 0.5, factor: factor, frame: frame, placement: .below)
        #expect(draw == frame)
        #expect(draw.width / draw.height == crop.width / crop.height)
    }
    #expect(MagnifierGeometry.effectiveFactor(cropSize: crop, mainScale: 0.5, frame: frame, settings: settings) == 10)
}

@Test @MainActor func magnifierStyleControlsPersistAndApplyToSVG() throws {
    var settings = MagnifierSettings(isEnabled: true, factor: 4)
    settings.sourceColor = CaptionColor(red: 0, green: 1, blue: 0)
    settings.borderColor = CaptionColor(red: 0, green: 0, blue: 1)
    let encoded = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(MagnifierSettings.self, from: encoded) == settings)
    let previous = Data("{\"isEnabled\":true,\"placement\":\"topLeft\",\"factor\":8}".utf8)
    let decoded = try JSONDecoder().decode(MagnifierSettings.self, from: previous)
    #expect(decoded.placement == .topLeft && decoded.factor == 8 && decoded.showsBorder && decoded.showsFactor)
    let presentation = PresentationSettings()
    let geometry = PresentationGeometry(settings: presentation, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 1.25)
    func svg(_ options: MagnifierSettings) throws -> XMLDocument {
        let spec = MagnifierRegion(rect: CGRect(x: 0, y: 0, width: 0.2, height: 0.2), settings: options)
        let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "Styled", image: quadrantImage(), viewport: ViewportState(), magnifiers: [spec])
        return try XMLDocument(xmlString: try #require(SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: presentation)))
    }
    let decorated = try svg(settings)
    #expect(try decorated.nodes(forXPath: "//*[@data-magnifier]/*[local-name()='rect' and @stroke='#00FF00']").count == 1)
    #expect(try decorated.nodes(forXPath: "//*[@data-role='magnifier-frame' and @stroke='#0000FF']").count == 1)
    #expect(try decorated.nodes(forXPath: "//*[@data-role='magnifier-factor']").count == 1)
    settings.showsBorder = false
    settings.showsFactor = false
    let plain = try svg(settings)
    #expect(try plain.nodes(forXPath: "//*[@data-role='magnifier-frame']").isEmpty)
    #expect(try plain.nodes(forXPath: "//*[@data-role='magnifier-factor']").isEmpty)
    #expect(try plain.nodes(forXPath: "//*[@data-role='magnified-image']").count == 1)
}

@Test @MainActor func belowLayoutHeightTracksNewRegionAspectWithoutResizingMainImage() {
    let oldMagnifier = UserDefaults.standard.data(forKey: "magnifier.settings")
    let oldPresentation = UserDefaults.standard.data(forKey: "presentation.settings")
    defer {
        if let oldMagnifier { UserDefaults.standard.set(oldMagnifier, forKey: "magnifier.settings") }
        else { UserDefaults.standard.removeObject(forKey: "magnifier.settings") }
        if let oldPresentation { UserDefaults.standard.set(oldPresentation, forKey: "presentation.settings") }
        else { UserDefaults.standard.removeObject(forKey: "presentation.settings") }
    }
    let store = WorkspaceStore(defaults: nil)
    store.presentation = PresentationSettings()
    store.magnifier = MagnifierSettings(isEnabled: true, placement: .below, factor: 2)
    let pane = store.panes[0]
    pane.loadedImage = LoadedImage(url: URL(fileURLWithPath: "/tmp/region-aspect.png"), cgImage: quadrantImage(),
        metadata: ImageMetadata(fileName: "region-aspect.png", fileType: "png", pixelWidth: 100, pixelHeight: 80,
            fileSizeBytes: 0, colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    let original = store.presentationGeometry(viewportWidth: 808)
    #expect(original.magnifierHeight == 0)
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.5, height: 0.25), from: pane.id)
    let wide = store.presentationGeometry(viewportWidth: 808)
    #expect(abs(wide.magnifierHeight - (wide.imageSize.width * 20 / 50 + 8)) < 0.000001)
    store.magnifier.factor = 16
    #expect(store.presentationGeometry(viewportWidth: 808) == wide)
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.25, height: 0.5), from: pane.id)
    let tall = store.presentationGeometry(viewportWidth: 808)
    #expect(tall.imageSize == original.imageSize)
    #expect(abs(tall.magnifierHeight - (tall.imageSize.width * 40 / 25 + 8)) < 0.000001)
    #expect(tall.magnifierHeight > wide.magnifierHeight)
}


@Test func boundedOverlayKeepsEntireSelectionAndReportsActualFactor() {
    for crop in [CGSize(width: 280, height: 140), CGSize(width: 140, height: 280)] {
        for placement in [MagnifierSettings.Placement.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let settings = MagnifierSettings(isEnabled: true, placement: placement, factor: 4)
            let frame = MagnifierGeometry.previewFrame(imageSize: CGSize(width: 750, height: 1000), cropSize: crop, mainScale: 1, settings: settings)
            let draw = MagnifierGeometry.drawingRect(cropSize: crop, mainScale: 1, factor: 4, frame: frame)
            #expect(abs(frame.width / frame.height - crop.width / crop.height) < 0.000001)
            #expect(abs(draw.minX - frame.minX) < 0.000001)
            #expect(abs(draw.minY - frame.minY) < 0.000001)
            #expect(abs(draw.width - frame.width) < 0.000001)
            #expect(abs(draw.height - frame.height) < 0.000001)
            let actual = MagnifierGeometry.effectiveFactor(cropSize: crop, mainScale: 1, frame: frame, settings: settings)
            #expect(actual < settings.factor)
            #expect(abs(actual - frame.width / crop.width) < 0.000001)
        }
    }
}

@Test @MainActor func boundedMagnifierRetainsSelectionEdgePixelsInPNGAndSVG() throws {
    // Distinct outer bands detect center clipping: the selected edges must stay
    // red and blue even when a requested 4x preview exceeds the pane bounds.
    var bytes = [UInt8](repeating: 0, count: 100 * 80 * 4)
    for y in 0..<80 {
        for x in 0..<100 {
            let i = (y * 100 + x) * 4
            bytes[i + (x < 25 ? 0 : x >= 75 ? 2 : 1)] = 255
            bytes[i + 3] = 255
        }
    }
    let image = try #require(CGImage(width: 100, height: 80, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 400,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let settings = PresentationSettings()
    for rotation in 0..<4 {
        let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 1.25)
        let viewport = ViewportState(rotationQuarterTurns: rotation)
        let spec = MagnifierRegion(rect: CGRect(x: 0.1, y: 0.25, width: 0.8, height: 0.5), settings:
            MagnifierSettings(isEnabled: true, placement: .topLeft, factor: 4, showsBorder: false, showsFactor: false))
        let crop = try #require(MagnifierRenderer.crop(image, region: spec.rect, rotation: rotation))
        let cropSize = CGSize(width: crop.width, height: crop.height)
        let main = ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: geometry.imageSize, viewport: viewport, sizing: settings.sizing)
        let frame = MagnifierGeometry.previewFrame(imageSize: geometry.imageSize, cropSize: cropSize, mainScale: main.scale, settings: spec.settings, visibleImageRect: main.imageRect.intersection(CGRect(origin: .zero, size: geometry.imageSize)))
        let png = try #require(ComparisonExportRenderer.renderPresentation(panes: [.init(title: "Edge test", image: image, viewport: viewport, magnifiers: [spec])], geometry: geometry, settings: settings))
        let bitmap = NSBitmapImageRep(cgImage: png)
        let expected = NSBitmapImageRep(cgImage: crop)
        for point in [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.9)] {
            let actualColor = try #require(bitmap.colorAt(x: Int(frame.minX + frame.width * point.x), y: Int(frame.minY + frame.height * point.y))?.usingColorSpace(.sRGB))
            let expectedColor = try #require(expected.colorAt(x: Int(cropSize.width * point.x), y: Int(cropSize.height * point.y))?.usingColorSpace(.sRGB))
            #expect((actualColor.redComponent > 0.5) == (expectedColor.redComponent > 0.5))
            #expect((actualColor.greenComponent > 0.5) == (expectedColor.greenComponent > 0.5))
            #expect((actualColor.blueComponent > 0.5) == (expectedColor.blueComponent > 0.5))
        }
        let svg = try #require(SVGComparisonExporter.export(panes: [.init(id: UUID(), index: 0, title: "Edge test", image: image, viewport: viewport, magnifiers: [spec])], geometry: geometry, settings: settings))
        let xml = try XMLDocument(xmlString: svg)
        let node = try #require(try xml.nodes(forXPath: "//*[@data-role='magnified-image']").first as? XMLElement)
        for (key, value) in [("x", frame.minX), ("y", frame.minY), ("width", frame.width), ("height", frame.height)] {
            let exported = try #require(Double(node.attribute(forName: key)!.stringValue!))
            #expect(abs(exported - value) < 0.0001)
        }
    }
}


@Test func overlayUsesAvailableImageBoundsBeforeReducingMagnification() {
    let visible = CGRect(x: 40, y: 20, width: 750, height: 1000)
    let settings = MagnifierSettings(isEnabled: true, placement: .topRight, factor: 4)
    let crop = CGSize(width: 180, height: 90)
    let frame = MagnifierGeometry.previewFrame(imageSize: CGSize(width: 830, height: 1040), cropSize: crop, mainScale: 1, settings: settings, visibleImageRect: visible)
    #expect(frame.size == CGSize(width: 720, height: 360))
    #expect(frame.minY == visible.minY && frame.maxX == visible.maxX)
    #expect(MagnifierGeometry.effectiveFactor(cropSize: crop, mainScale: 1, frame: frame, settings: settings) == 4)
    let wideCrop = CGSize(width: 300, height: 90)
    let capped = MagnifierGeometry.previewFrame(imageSize: CGSize(width: 830, height: 1040), cropSize: wideCrop, mainScale: 1, settings: settings, visibleImageRect: visible)
    #expect(abs(capped.width - visible.width) < 0.000001)
    #expect(abs(capped.width / capped.height - wideCrop.width / wideCrop.height) < 0.000001)
}


@MainActor private func multiMagnifierStore() -> WorkspaceStore {
    let store = WorkspaceStore(defaults: nil)
    store.magnifier = MagnifierSettings(multipleRegions: true, isEnabled: true, placement: .topRight, factor: 1.25)
    for pane in store.panes.prefix(2) {
        pane.loadedImage = LoadedImage(url: URL(fileURLWithPath: "/tmp/multi-lens-\(pane.slot).png"), cgImage: quadrantImage(),
            metadata: ImageMetadata(fileName: "lens.png", fileType: "png", pixelWidth: 100, pixelHeight: 80,
                fileSizeBytes: 0, colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    }
    return store
}

@Test @MainActor func singleAndMultipleRegionsReplaceAppendColorAndCollapsePredictably() throws {
    let previous = UserDefaults.standard.data(forKey: "magnifier.settings")
    defer { if let previous { UserDefaults.standard.set(previous, forKey: "magnifier.settings") } else { UserDefaults.standard.removeObject(forKey: "magnifier.settings") } }
    let store = multiMagnifierStore()
    let pane = store.panes[0], peer = store.panes[1]
    let first = CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1)
    let second = CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1)
    store.magnifier.multipleRegions = false
    store.setMagnifierRegion(first, from: pane.id)
    store.setMagnifierRegion(second, from: pane.id)
    #expect(store.magnifierRegions(for: pane).count == 1)
    #expect(store.magnifierRegions(for: pane).first?.rect == second.clampedUnit())
    store.clearMagnifierRegions()
    store.magnifier.multipleRegions = true
    for index in 0..<5 {
        store.setMagnifierRegion(CGRect(x: Double(index) * 0.1, y: 0.1, width: 0.1, height: 0.1), from: pane.id)
    }
    let regions = store.magnifierRegions(for: pane)
    #expect(regions.count == 5)
    #expect(regions.map(\.id) == store.magnifierRegions(for: peer).map(\.id))
    #expect(regions.map(\.number) == [1, 2, 3, 4, 5])
    #expect(Set(regions.map { $0.settings.sourceColor.hex }).count == 5)
    #expect(regions.allSatisfy { $0.settings.sourceColor == $0.settings.borderColor })
    store.selectMagnifierRegion(regions[1].id, from: pane.id)
    store.magnifier.multipleRegions = false
    #expect(store.magnifierRegions(for: pane).map(\.id) == [regions[1].id])
    #expect(store.magnifierRegions(for: peer).map(\.id) == [regions[1].id])
    store.magnifier.isEnabled = false
    #expect(store.magnifierRegions(for: pane).count == 1)
    let data = try JSONEncoder().encode(MagnifierSettings(multipleRegions: true))
    #expect(try JSONDecoder().decode(MagnifierSettings.self, from: data).multipleRegions)
}

@Test @MainActor func regionStylesEditingDeletingAndUnlinkedChangesKeepOtherRegionsIntact() throws {
    let store = multiMagnifierStore()
    let pane = store.panes[0], peer = store.panes[1]
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.1, height: 0.1), from: pane.id)
    store.setMagnifierRegion(CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1), from: pane.id)
    let regions = store.magnifierRegions(for: pane)
    let edited = CGRect(x: 0.2, y: 0.3, width: 0.2, height: 0.3)
    store.updateMagnifierRect(regions[0].id, from: pane.id, rect: edited)
    #expect(store.magnifierRegions(for: peer)[0].rect == edited)
    #expect(store.magnifierRegions(for: peer)[1].rect == regions[1].rect)
    store.selectMagnifierRegion(regions[0].id, from: pane.id)
    var style = store.editingMagnifierSettings
    style.factor = 8; style.showsBorder = false
    store.setEditingMagnifierSettings(style)
    #expect(store.magnifierRegions(for: peer)[0].settings.factor == 8)
    #expect(store.magnifierRegions(for: peer)[1].settings.factor == 1.25)
    store.moveMagnifierPreview(regions[0].id, from: pane.id, origin: CGPoint(x: 0.25, y: 0.75))
    #expect(store.magnifierRegions(for: peer)[0].previewOrigin == CGPoint(x: 0.25, y: 0.75))
    store.magnifier.placement = .bottomLeft
    #expect(store.magnifierRegions(for: pane).allSatisfy { $0.previewOrigin == nil })
    #expect(store.magnifierRegions(for: peer).allSatisfy { $0.previewOrigin == nil })
    store.linkMode = .unlinked
    store.updateMagnifierRect(regions[0].id, from: peer.id, rect: regions[0].rect)
    #expect(store.magnifierRegions(for: pane)[0].rect == edited)
    store.selectMagnifierRegion(regions[0].id, from: peer.id)
    store.deleteSelectedMagnifierRegion()
    #expect(store.magnifierRegions(for: peer).map(\.id) == [regions[1].id])
    #expect(store.magnifierRegions(for: pane).count == 2)
    #expect(store.magnifierRegions(for: peer)[0].settings.sourceColor == regions[1].settings.sourceColor)
    store.clearMagnifierRegions()
    #expect(store.magnifierRegions.isEmpty && store.selectedMagnifierRegionID == nil)
}

@Test func multipleInsetsPackWithoutOverlapAndTouchAllFourImageCorners() {
    for count in [1, 2, 5, 20] {
        for placement in [MagnifierSettings.Placement.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let viewport = ImageViewportGeometry(imageSize: CGSize(width: 100, height: 80), containerSize: CGSize(width: 400, height: 400), viewport: ViewportState(), sizing: .fit)
            let regions = (0..<count).map { index in
                MagnifierRegion(rect: CGRect(x: 0.1, y: 0.1, width: index.isMultiple(of: 2) ? 0.6 : 0.3, height: 0.3), settings: MagnifierSettings(multipleRegions: true, placement: placement, factor: 4), number: index + 1)
            }
            let frames = MagnifierGeometry.frames(regions: regions, viewport: viewport)
            let available = viewport.imageRect
            #expect(frames.count == count)
            for (index, frame) in frames.enumerated() {
                #expect(available.insetBy(dx: -0.000001, dy: -0.000001).contains(frame))
                for other in frames.dropFirst(index + 1) {
                    let overlap = frame.intersection(other)
                    #expect(overlap.isNull || overlap.width < 0.000001 || overlap.height < 0.000001)
                }
                let crop = MagnifierGeometry.rotatedCropSize(imageSize: viewport.imageSize, region: regions[index].rect, rotation: 0)!
                #expect(abs(frame.width / frame.height - crop.width / crop.height) < 0.000001)
            }
            let first = frames[0]
            if placement == .topRight || placement == .bottomRight { #expect(abs(first.maxX - available.maxX) < 0.000001) }
            else { #expect(first.minX == available.minX) }
            if placement == .bottomLeft || placement == .bottomRight { #expect(abs(first.maxY - available.maxY) < 0.000001) }
            else { #expect(first.minY == available.minY) }
        }
    }
}

@Test @MainActor func multipleBelowPreviewsHaveMatchingWidthStackingAndExportFrames() throws {
    let store = multiMagnifierStore()
    store.presentation = PresentationSettings()
    store.magnifier.placement = .below
    let pane = store.panes[0]
    store.setMagnifierRegion(CGRect(x: 0, y: 0, width: 0.5, height: 0.25), from: pane.id)
    store.setMagnifierRegion(CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.5), from: pane.id)
    let image = quadrantImage()
    let geometry = store.presentationGeometry(viewportWidth: 800)
    let specs = store.magnifierRegions(for: pane)
    let viewport = ImageViewportGeometry(imageSize: CGSize(width: 100, height: 80), containerSize: geometry.imageSize, viewport: ViewportState(), sizing: .fit)
    let frames = MagnifierGeometry.frames(regions: specs, viewport: viewport)
    #expect(frames.count == 2 && frames[0].width == frames[1].width)
    #expect(frames[1].minY == frames[0].maxY + 8)
    #expect(geometry.magnifierHeight == frames[1].maxY - geometry.imageSize.height)
    for placement in [MagnifierSettings.Placement.below, .topLeft] {
        var regions = specs
        for i in regions.indices { regions[i].settings.placement = placement }
        let expected = MagnifierGeometry.frames(regions: regions, viewport: viewport)
        let svg = try #require(SVGComparisonExporter.export(panes: [.init(id: pane.id, index: 0, title: "Multi", image: image, viewport: ViewportState(), magnifiers: regions)], geometry: geometry, settings: store.presentation))
        let xml = try XMLDocument(xmlString: svg)
        let images = try xml.nodes(forXPath: "//*[@data-role='magnified-image']")
        #expect(images.count == 2)
        #expect(try xml.nodes(forXPath: "//*[@data-role='source-number']").count == 2)
        let clips = try xml.nodes(forXPath: "//*[local-name()='clipPath']").compactMap { ($0 as? XMLElement)?.attribute(forName: "id")?.stringValue }
        #expect(Set(clips).count == clips.count)
        for (node, frame) in zip(images, expected) {
            let element = try #require(node as? XMLElement)
            for (key, value) in [("x", frame.minX), ("y", frame.minY), ("width", frame.width), ("height", frame.height)] {
                let exported = try #require(Double(element.attribute(forName: key)!.stringValue!))
                #expect(abs(exported - value) < 0.0001)
            }
        }
        #expect(ComparisonExportRenderer.renderPresentation(panes: [.init(title: "Multi", image: image, magnifiers: regions)], geometry: geometry, settings: store.presentation) != nil)
    }
}

@Test @MainActor func nativeMultiRegionGesturesMoveResizePreviewAndDelete() throws {
    _ = NSApplication.shared
    let store = multiMagnifierStore()
    let pane = store.panes[0]
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 320), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 400, height: 320))
    window.contentView = canvas
    canvas.image = NSImage(cgImage: quadrantImage(), size: CGSize(width: 100, height: 80))
    canvas.sourceCGImage = quadrantImage()
    canvas.imageSize = CGSize(width: 100, height: 80)
    canvas.allowsMagnifierSelection = true
    func refresh() {
        canvas.magnifierSettings = store.magnifier
        canvas.magnifierRegions = store.magnifierRegions(for: pane)
        canvas.selectedMagnifierID = store.selectedMagnifierRegionID
    }
    canvas.onMagnifierRegionChange = { store.setMagnifierRegion($0, from: pane.id); refresh() }
    canvas.onSelectMagnifier = { store.selectMagnifierRegion($0, from: pane.id) }
    canvas.onEditMagnifier = { store.updateMagnifierRect($0, from: pane.id, rect: $1); refresh() }
    canvas.onMoveMagnifier = { store.moveMagnifierPreview($0, from: pane.id, origin: $1); refresh() }
    canvas.onDeleteMagnifier = { store.deleteSelectedMagnifierRegion(); refresh() }
    canvas.onExitMagnifier = { store.magnifier.isEnabled = false }
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    func drag(_ from: CGPoint, _ to: CGPoint) throws {
        canvas.mouseDown(with: try mouse(.leftMouseDown, from))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, to))
        canvas.mouseUp(with: try mouse(.leftMouseUp, to))
    }
    try drag(CGPoint(x: 40, y: 32), CGPoint(x: 80, y: 64))
    try drag(CGPoint(x: 120, y: 96), CGPoint(x: 160, y: 128))
    #expect(store.magnifierRegions(for: pane).count == 2)
    let first = store.magnifierRegions(for: pane)[0]
    try drag(CGPoint(x: 60, y: 48), CGPoint(x: 80, y: 80))
    let moved = store.magnifierRegions(for: pane)[0]
    #expect(moved.id == first.id && abs(moved.rect.minX - 0.15) < 0.000001 && abs(moved.rect.minY - 0.2) < 0.000001)
    try drag(CGPoint(x: 100, y: 96), CGPoint(x: 120, y: 128))
    let resized = store.magnifierRegions(for: pane)[0]
    #expect(abs(resized.rect.width - 0.15) < 0.000001 && abs(resized.rect.height - 0.2) < 0.000001)
    let viewport = ImageViewportGeometry(imageSize: canvas.imageSize, containerSize: canvas.bounds.size, viewport: canvas.viewport, sizing: .fit)
    let frame = MagnifierGeometry.frames(regions: canvas.magnifierRegions, viewport: viewport)[0]
    try drag(CGPoint(x: frame.midX, y: frame.midY), CGPoint(x: frame.midX - 60, y: frame.midY + 100))
    #expect(store.magnifierRegions(for: pane)[0].previewOrigin != nil)
    #expect(store.magnifierRegions(for: pane).count == 2)
    let delete = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 51))
    canvas.keyDown(with: delete)
    #expect(store.magnifierRegions(for: pane).count == 1)
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
    canvas.keyDown(with: escape)
    #expect(!store.magnifier.isEnabled && store.magnifierRegions(for: pane).count == 1)
}


@Test @MainActor func singleRegionCanBeReplacedWhenPreviewCoversEntireImage() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 160), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let canvas = ComparisonCanvasSurface(frame: CGRect(x: 0, y: 0, width: 200, height: 160))
    window.contentView = canvas
    canvas.image = NSImage(cgImage: quadrantImage(), size: CGSize(width: 100, height: 80))
    canvas.sourceCGImage = quadrantImage()
    canvas.imageSize = CGSize(width: 100, height: 80)
    canvas.allowsMagnifierSelection = true
    canvas.magnifierSettings = MagnifierSettings(isEnabled: true, factor: 4)
    canvas.magnifierRegions = [.init(rect: CGRect(x: 0, y: 0, width: 1, height: 1), settings: canvas.magnifierSettings)]
    var replacement: CGRect?
    canvas.onMagnifierRegionChange = { replacement = $0 }
    func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    canvas.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 20, y: 16)))
    canvas.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 60, y: 48)))
    canvas.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 60, y: 48)))
    let rect = try #require(replacement)
    #expect(abs(rect.minX - 0.1) < 0.000001 && abs(rect.minY - 0.1) < 0.000001)
    #expect(abs(rect.width - 0.2) < 0.000001 && abs(rect.height - 0.2) < 0.000001)
}
