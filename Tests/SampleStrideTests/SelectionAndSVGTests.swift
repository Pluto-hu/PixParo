import AppKit
import Foundation
import Testing
@testable import SampleStride

private func exportImage(width: Int = 40, height: Int = 20) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

@Test func imageZoomCannotShrinkBelowWholeImageBaseline() {
    for size in [CGSize(width: 640, height: 480), CGSize(width: 16000, height: 12000), CGSize(width: 1, height: 1)] {
        for rotation in 0..<4 {
            var viewport = ViewportState(rotationQuarterTurns: rotation)
            let bounds = CGSize(width: 320, height: 240)
            for factor: CGFloat in [0.5, 2, 0.01, 1.5, 0.0001] {
                let geometry = ImageViewportGeometry(imageSize: size, containerSize: bounds, viewport: viewport, sizing: .fit)
                viewport = geometry.zoomed(by: factor)
                let next = ImageViewportGeometry(imageSize: size, containerSize: bounds, viewport: viewport, sizing: .fit)
                #expect(next.scale + 0.000001 >= next.wholeImageScale)
                if viewport.zoomMode == .fit { #expect(next.visibleRect == CGRect(x: 0, y: 0, width: 1, height: 1)) }
            }
        }
    }
}

@Test @MainActor func blankClickDeselectsAndMarqueeSelectsMultipleImages() async {
    let previous = UserDefaults.standard.data(forKey: "presentation.settings")
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: "presentation.settings") }
        else { UserDefaults.standard.removeObject(forKey: "presentation.settings") }
    }
    let store = WorkspaceStore(defaults: nil)
    store.presentation = PresentationSettings(customGrid: true, rows: 2, columns: 2)
    store.comparisonCanvasSize = CGSize(width: 808, height: 700)
    for pane in store.panes.prefix(4) {
        let image = exportImage()
        pane.loadedImage = LoadedImage(url: URL(fileURLWithPath: "/tmp/selection-\(pane.slot).png"), cgImage: image,
            metadata: ImageMetadata(fileName: "\(pane.slot).png", fileType: "png", pixelWidth: 40, pixelHeight: 20,
                fileSizeBytes: 0, colorModel: "RGB", profileName: nil, usesRawPipeline: false, exifFields: []), isPreview: false)
    }
    store.chooseLayout(.four)
    store.presentation.customGrid = true
    let grid = store.presentationGeometry(viewportWidth: 808)
    store.selectPane(store.panes[0].id)
    #expect(store.isSelected(store.panes[0]))
    store.handleCanvasClick(at: CGPoint(x: 404, y: 20)) // Eight-pixel column gap.
    await Task.yield()
    #expect(store.selectedPaneIDs.isEmpty)
    store.selectPanes(intersecting: grid.cellRect(at: 0).union(grid.cellRect(at: 1)))
    #expect(store.selectedPaneIDs == Set(store.panes.prefix(2).map(\.id)))
    store.handleCanvasClick(at: CGPoint(x: 20, y: 20), toggling: true)
    #expect(store.selectedPaneIDs == [store.panes[1].id])
}

@Test @MainActor func commandDragConsumesMouseEventsAndReportsDocumentRectangle() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let scroll = ComparisonScrollView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
    window.contentView = scroll
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
    scroll.documentView = root
    var rectangle: CGRect?
    scroll.onMarqueeSelection = { rectangle = $0 }
    func event(_ type: NSEvent.EventType, point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: root.convert(point, to: nil), modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    #expect(scroll.handleSelectionEvent(try event(.leftMouseDown, point: CGPoint(x: 20, y: 30))))
    #expect(scroll.handleSelectionEvent(try event(.leftMouseDragged, point: CGPoint(x: 420, y: 230))))
    #expect(scroll.handleSelectionEvent(try event(.leftMouseUp, point: CGPoint(x: 420, y: 230))))
    #expect(rectangle == CGRect(x: 20, y: 30, width: 400, height: 200))
    scroll.stopSelectionMonitoring()
}

@Test @MainActor func svgEmbedsImageAndMatchesViewportPlacementAndCaption() throws {
    let settings = PresentationSettings(rows: 1, columns: 1, fontSize: 18)
    let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 2)
    let viewport = ViewportState(zoomMode: .manual, zoomScale: 10, normalizedCenter: CGPoint(x: 0.75, y: 0.5))
    let image = exportImage()
    let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "A & <B>", image: image, viewport: viewport)
    let svg = try #require(SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings))
    let document = try XMLDocument(xmlString: svg)
    let root = try #require(document.rootElement())
    let images = try root.nodes(forXPath: "//*[local-name()='image']")
    let node = try #require(images.first as? XMLElement)
    let destination = ImageViewportGeometry(imageSize: CGSize(width: 40, height: 20), containerSize: geometry.imageSize, viewport: viewport, sizing: .fit).imageRect
    #expect(Double(node.attribute(forName: "x")!.stringValue!) == Double(destination.minX))
    #expect(Double(node.attribute(forName: "width")!.stringValue!) == Double(destination.width))
    let embedded = try #require(node.attribute(forName: "href")?.stringValue?.components(separatedBy: ",").last)
    let data = try #require(Data(base64Encoded: embedded))
    #expect(NSBitmapImageRep(data: data)?.pixelsWide == 40)
    #expect(svg.contains("clip-path=\"url(#image-0)\""))
    #expect(svg.contains("A &amp; &lt;B&gt;"))
    #expect(!svg.contains("/tmp/") && !svg.contains("stroke="))
}

@Test @MainActor func selectedSVGKeepsEmptySlotsAndOriginalRowColumnOffsets() throws {
    let settings = PresentationSettings(customGrid: true, rows: 2, columns: 3, horizontalGap: 10, verticalGap: 20)
    let geometry = PresentationGeometry(settings: settings, paneCount: 6, presetColumns: 3, viewportWidth: 620, imageAspect: 2)
    let panes = (0..<6).map { SVGComparisonExporter.Pane(id: UUID(), index: $0, title: "\($0)", image: exportImage(), viewport: ViewportState()) }
    let selected: Set<UUID> = [panes[1].id, panes[5].id]
    let svg = try #require(SVGComparisonExporter.export(panes: panes, geometry: geometry, settings: settings, selectedIDs: selected))
    let xml = try XMLDocument(xmlString: svg)
    let root = try #require(xml.rootElement())
    let bounds = geometry.cellRect(at: 1).union(geometry.cellRect(at: 5))
    #expect(Double(root.attribute(forName: "width")!.stringValue!) == Double(bounds.width))
    #expect(Double(root.attribute(forName: "height")!.stringValue!) == Double(bounds.height))
    #expect(try root.nodes(forXPath: "//*[local-name()='image']").count == 2)
    let clips = try root.nodes(forXPath: "//*[local-name()='clipPath']/*[local-name()='rect']").compactMap { $0 as? XMLElement }
    #expect(Double(clips[0].attribute(forName: "x")!.stringValue!) == 0)
    #expect(Double(clips[1].attribute(forName: "x")!.stringValue!) == Double(geometry.cellRect(at: 5).minX - bounds.minX))
    #expect(Double(clips[1].attribute(forName: "y")!.stringValue!) == Double(geometry.cellRect(at: 5).minY - bounds.minY))
}

@Test @MainActor func svgRotationUsesRotatedBitmapAndExportIgnoresTheme() throws {
    let settings = PresentationSettings()
    let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 0.5)
    let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "Rotated", image: exportImage(), viewport: ViewportState(rotationQuarterTurns: 1))
    var light: String?, dark: String?
    NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
        light = SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings)
    }
    NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
        dark = SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings)
    }
    #expect(light == dark)
    #expect(settings.captionColor(dark: true) != settings.captionColor(dark: false))
    let xml = try XMLDocument(xmlString: try #require(dark))
    let node = try #require(try xml.nodes(forXPath: "//*[local-name()='image']").first as? XMLElement)
    let payload = try #require(node.attribute(forName: "href")?.stringValue?.components(separatedBy: ",").last)
    let decoded = try #require(Data(base64Encoded: payload))
    let bitmap = try #require(NSBitmapImageRep(data: decoded))
    #expect(bitmap.pixelsWide == 20 && bitmap.pixelsHigh == 40)
}

@Test @MainActor func appearancePreferencePersistsManualAndSystemModes() throws {
    let name = "SampleStride.ThemeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = AppSettingsController(updater: nil, defaults: defaults)
    settings.theme = .dark
    #expect(settings.colorScheme == .dark)
    #expect(AppSettingsController(updater: nil, defaults: defaults).theme == .dark)
    settings.theme = .light
    #expect(settings.colorScheme == .light)
    settings.theme = .system
    #expect(settings.colorScheme == nil)
    #expect(AppSettingsController(updater: nil, defaults: defaults).theme == .system)
}

@Test func explicitlyChosenBlackCaptionColorIsNotOverriddenByDarkMode() throws {
    var settings = PresentationSettings()
    #expect(settings.captionColor(dark: true) != CaptionColor())
    settings.setCaptionColor(CaptionColor())
    #expect(settings.captionColor(dark: true) == CaptionColor())
    let restored = try JSONDecoder().decode(PresentationSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored.captionColor(dark: true) == CaptionColor())
}

@Test @MainActor func fullSVGTrimsUnusedGridRowsAndColumnsWithTransparentBackground() throws {
    for columns in [5, 6] {
        for captions in [false, true] {
            var settings = PresentationSettings(customGrid: true, rows: 4, columns: columns)
            settings.showCaptions = captions
            let geometry = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: columns, viewportWidth: 1200, imageAspect: 2)
            let panes = (0..<5).map { SVGComparisonExporter.Pane(id: UUID(), index: $0, title: "\($0)", image: exportImage(), viewport: ViewportState()) }
            let svg = try #require(SVGComparisonExporter.export(panes: panes, geometry: geometry, settings: settings))
            let xml = try XMLDocument(xmlString: svg)
            let root = try #require(xml.rootElement())
            let expected = geometry.cellRect(at: 0).union(geometry.cellRect(at: 4))
            let width = try #require(Double(root.attribute(forName: "width")!.stringValue!))
            let height = try #require(Double(root.attribute(forName: "height")!.stringValue!))
            #expect(abs(width - expected.width) < 0.00001)
            #expect(abs(height - expected.height) < 0.00001)
            #expect(height < geometry.canvasSize.height)
            #expect(try xml.nodes(forXPath: "//*[local-name()='image']").count == 5)
            #expect(try xml.nodes(forXPath: "//*[local-name()='rect' and not(ancestor::*[local-name()='clipPath'])]").isEmpty)
            if captions { #expect(svg.contains("fill=\"#000000\"")) }
        }
    }
}

@Test @MainActor func svgRotatedPNGPreservesTransparentPixels() throws {
    let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 160,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.clear(CGRect(x: 0, y: 0, width: 40, height: 20))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 10, y: 5, width: 20, height: 10))
    let image = try #require(context.makeImage())
    let settings = PresentationSettings()
    let geometry = PresentationGeometry(settings: settings, paneCount: 1, presetColumns: 1, viewportWidth: 200, imageAspect: 0.5)
    let pane = SVGComparisonExporter.Pane(id: UUID(), index: 0, title: "Alpha", image: image, viewport: ViewportState(rotationQuarterTurns: 1))
    let svg = try #require(SVGComparisonExporter.export(panes: [pane], geometry: geometry, settings: settings))
    let xml = try XMLDocument(xmlString: svg)
    let node = try #require(try xml.nodes(forXPath: "//*[local-name()='image']").first as? XMLElement)
    let payload = try #require(node.attribute(forName: "href")?.stringValue?.components(separatedBy: ",").last)
    let data = try #require(Data(base64Encoded: payload))
    let bitmap = try #require(NSBitmapImageRep(data: data))
    #expect(bitmap.pixelsWide == 20 && bitmap.pixelsHigh == 40)
    #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
    #expect(bitmap.colorAt(x: 10, y: 20)?.alphaComponent == 1)
}
