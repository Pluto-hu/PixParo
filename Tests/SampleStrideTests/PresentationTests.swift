import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import SampleStride

@Test func presentationGridUsesImageAspectRatherThanWindowHeight() {
    let settings = PresentationSettings()
    let geometry = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: 3, viewportWidth: 1200, imageAspect: 4.0 / 3)
    #expect(geometry.rows == 2 && geometry.columns == 3)
    #expect(abs(geometry.imageSize.width / geometry.imageSize.height - 4.0 / 3) < 0.000001)
    #expect(abs(geometry.canvasSize.width - 1200) < 0.000001)
    #expect(geometry.imageSize.height < 300)
}

@Test func captionStylingCannotChangeImageOrGridGeometry() {
    var settings = PresentationSettings()
    let before = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: 3, viewportWidth: 1200, imageAspect: 1.5)
    settings.fontFamily = "Helvetica"
    settings.fontSize = 36
    settings.textColor = CaptionColor(red: 1, green: 0, blue: 0)
    let after = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: 3, viewportWidth: 1200, imageAspect: 1.5)
    #expect(before == after)
    settings.showCaptions = false
    let hidden = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: 3, viewportWidth: 1200, imageAspect: 1.5)
    #expect(hidden.imageSize == before.imageSize)
}

@Test func customGridPagesNeverDropSources() {
    let settings = PresentationSettings(customGrid: true, rows: 1, columns: 2)
    let geometry = PresentationGeometry(settings: settings, paneCount: 5, presetColumns: 3, viewportWidth: 1000, imageAspect: 1)
    #expect(geometry.pageCount == 3)
    #expect(geometry.range(page: 0, paneCount: 5) == 0..<2)
    #expect(geometry.range(page: 1, paneCount: 5) == 2..<4)
    #expect(geometry.range(page: 2, paneCount: 5) == 4..<5)
    #expect(geometry.range(page: 99, paneCount: 5) == 4..<5)
}

@Test func gridScalingAndGapsAreIndependent() {
    var settings = PresentationSettings(horizontalGap: 0, verticalGap: 0)
    let base = PresentationGeometry(settings: settings, paneCount: 6, presetColumns: 3, viewportWidth: 900, imageAspect: 1.5)
    settings.scale = 2
    let zoomed = PresentationGeometry(settings: settings, paneCount: 6, presetColumns: 3, viewportWidth: 900, imageAspect: 1.5)
    #expect(zoomed.imageSize.width == base.imageSize.width * 2)
    #expect(zoomed.imageSize.height == base.imageSize.height * 2)
    settings.verticalGap = 40
    let spaced = PresentationGeometry(settings: settings, paneCount: 6, presetColumns: 3, viewportWidth: 900, imageAspect: 1.5)
    #expect(spaced.imageSize == zoomed.imageSize)
    #expect(spaced.canvasSize.height == zoomed.canvasSize.height + 40)
}

@Test func viewportFitIsCenteredFillsEqualAspectAndResizesWithoutFeedback() {
    let viewport = ViewportState()
    let original = ImageViewportGeometry(imageSize: CGSize(width: 640, height: 480), containerSize: CGSize(width: 320, height: 240), viewport: viewport, sizing: .fit)
    #expect(original.imageRect == CGRect(x: 0, y: 0, width: 320, height: 240))
    #expect(original.visibleRect == CGRect(x: 0, y: 0, width: 1, height: 1))
    let resized = ImageViewportGeometry(imageSize: original.imageSize, containerSize: CGSize(width: 800, height: 600), viewport: viewport, sizing: .fit)
    #expect(resized.imageRect == CGRect(x: 0, y: 0, width: 800, height: 600))
    let wide = ImageViewportGeometry(imageSize: original.imageSize, containerSize: CGSize(width: 800, height: 800), viewport: viewport, sizing: .fit)
    #expect(wide.imageRect == CGRect(x: 0, y: 100, width: 800, height: 600))
}

@Test func viewportFillPreservesProportionsAndCropIsExplicit() {
    let filled = ImageViewportGeometry(imageSize: CGSize(width: 640, height: 480), containerSize: CGSize(width: 320, height: 320), viewport: ViewportState(), sizing: .fill)
    #expect(filled.imageRect.height == 320)
    #expect(abs(filled.imageRect.width / filled.imageRect.height - 4.0 / 3) < 0.000001)
    #expect(abs(filled.visibleRect.width - 0.75) < 0.000001)
    let rotated = ImageViewportGeometry(imageSize: CGSize(width: 640, height: 480), containerSize: CGSize(width: 240, height: 320), viewport: ViewportState(rotationQuarterTurns: 1), sizing: .fit)
    #expect(rotated.imageRect == CGRect(x: 0, y: 0, width: 240, height: 320))
}

@Test func viewportPanningClampsAtImageEdges() {
    var viewport = ViewportState(zoomMode: .manual, zoomScale: 2, normalizedCenter: CGPoint(x: 0, y: 1))
    let geometry = ImageViewportGeometry(imageSize: CGSize(width: 100, height: 100), containerSize: CGSize(width: 100, height: 100), viewport: viewport, sizing: .fit)
    #expect(geometry.imageRect == CGRect(x: 0, y: -100, width: 200, height: 200))
    #expect(geometry.visibleRect == CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
    viewport.zoomMode = .actual
    let actual = ImageViewportGeometry(imageSize: CGSize(width: 20, height: 10), containerSize: CGSize(width: 100, height: 100), viewport: viewport, sizing: .fit)
    #expect(actual.imageRect == CGRect(x: 40, y: 45, width: 20, height: 10))
}

@Test func presentationSettingsRoundTripWithWorkspaceAndClampInvalidInputs() throws {
    let settings = PresentationSettings(customGrid: true, rows: 1, columns: 5, scale: 1.5, horizontalGap: 20, verticalGap: 30, fontFamily: "Helvetica", fontSize: 24, textColor: CaptionColor(red: 0.2, green: 0.4, blue: 0.8))
    let document = ComparisonSessionDocument(presentation: settings)
    let restored = try JSONDecoder().decode(ComparisonSessionDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.presentation == settings)
    let invalid = PresentationSettings(rows: 0, columns: -1, scale: .nan, horizontalGap: -.infinity, fontSize: 500).sanitized()
    #expect(invalid.rows == 1 && invalid.columns == 1 && invalid.scale == 1 && invalid.fontSize == 36)
}

@Test @MainActor func presentationExportKeepsCaptionBandAndMissingSourcePositions() throws {
    let context = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
    let image = try #require(context.makeImage())
    let settings = PresentationSettings(customGrid: true, rows: 1, columns: 2, horizontalGap: 10, fontSize: 30)
    let geometry = PresentationGeometry(settings: settings, paneCount: 2, presetColumns: 2, viewportWidth: 210, imageAspect: 1)
    let result = try #require(ComparisonExportRenderer.renderPresentation(panes: [.init(title: "A very long source title which must stay on one line", image: image), .init(title: "Missing", image: nil)], geometry: geometry, settings: settings))
    #expect(result.width == 210 && result.height == 144)
}


@Test func captionHexColorsRoundTripAndRejectInvalidValues() {
    let color = CaptionColor(hex: "#3366CC")
    #expect(color?.hex == "#3366CC")
    #expect(color?.red == 0.2)
    #expect(CaptionColor(hex: "ff0000")?.hex == "#FF0000")
    #expect(CaptionColor(hex: "not a color") == nil)
    #expect(CaptionColor(hex: "#1234567") == nil)
}
