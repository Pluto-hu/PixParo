import AppKit
import Foundation

/// Photos stay raster images embedded as PNG data; geometry and captions are SVG.
@MainActor enum SVGComparisonExporter {
    struct Pane {
        let id: UUID
        let index: Int
        let title: String
        let image: CGImage?
        let viewport: ViewportState
        var magnifier: MagnifierRegion? = nil
    }

    static func export(panes: [Pane], geometry: PresentationGeometry, settings: PresentationSettings,
                       selectedIDs: Set<UUID>? = nil) -> String? {
        let included = panes.filter { selectedIDs?.contains($0.id) ?? true }
        guard included.contains(where: { $0.image != nil }) else { return nil }
        // Grid capacity can include unused rows/columns. Export only occupied
        // cell bounds while retaining every relative slot position and inner gap.
        let bounds = included.reduce(CGRect.null) { $0.union(geometry.cellRect(at: $1.index)) }
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return nil }
        let textColor = settings.textColor.hex
        var svg = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
                   "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(n(bounds.width))\" height=\"\(n(bounds.height))\" viewBox=\"0 0 \(n(bounds.width)) \(n(bounds.height))\">"]
        for pane in included {
            let cell = geometry.cellRect(at: pane.index).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            let imageBox = CGRect(origin: cell.origin, size: geometry.imageSize)
            let clipID = "image-\(pane.index)"
            svg.append("<g data-slot=\"\(pane.index)\"><defs><clipPath id=\"\(clipID)\"><rect \(rect(imageBox))/></clipPath></defs>")
            if let image = pane.image {
                let rotated = ComparisonExportViewportRenderer.rasterizedImage(image, rotationQuarterTurns: pane.viewport.rotationQuarterTurns, background: nil) ?? image
                guard let png = NSBitmapImageRep(cgImage: rotated).representation(using: .png, properties: [:]) else { return nil }
                let viewport = ImageViewportGeometry(imageSize: CGSize(width: image.width, height: image.height), containerSize: geometry.imageSize, viewport: pane.viewport, sizing: settings.sizing)
                let destination = viewport.imageRect.offsetBy(dx: imageBox.minX, dy: imageBox.minY)
                svg.append("<image \(rect(destination)) preserveAspectRatio=\"none\" clip-path=\"url(#\(clipID))\" href=\"data:image/png;base64,\(png.base64EncodedString())\"/>")
                if let spec = pane.magnifier, let crop = MagnifierRenderer.crop(image, region: spec.rect, rotation: pane.viewport.rotationQuarterTurns),
                   let png = NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]) {
                    let source = viewport.sourceRectInView(spec.rect).offsetBy(dx: cell.minX, dy: cell.minY)
                    let frame = MagnifierGeometry.previewFrame(imageSize: geometry.imageSize, belowHeight: geometry.magnifierHeight, settings: spec.settings).offsetBy(dx: cell.minX, dy: cell.minY)
                    let draw = MagnifierGeometry.drawingRect(cropSize: CGSize(width: crop.width, height: crop.height), mainScale: viewport.scale, factor: spec.settings.factor, frame: frame)
                    let lensClip = "magnifier-\(pane.index)"
                    svg.append("<g data-magnifier=\"\(pane.index)\" data-factor=\"\(n(spec.settings.factor))\"><rect \(rect(source)) fill=\"none\" stroke=\"#FF8C00\" stroke-width=\"1.5\" clip-path=\"url(#\(clipID))\"/>")
                    svg.append("<defs><clipPath id=\"\(lensClip)\"><rect \(rect(frame))/></clipPath></defs>")
                    svg.append("<image data-role=\"magnified-image\" \(rect(draw)) preserveAspectRatio=\"none\" clip-path=\"url(#\(lensClip))\" href=\"data:image/png;base64,\(png.base64EncodedString())\"/>")
                    svg.append("<rect data-role=\"magnifier-frame\" \(rect(frame.insetBy(dx: 1, dy: 1))) fill=\"none\" stroke=\"#FF8C00\" stroke-width=\"2\"/>")
                    svg.append("<text x=\"\(n(frame.minX + 5))\" y=\"\(n(frame.minY + 14))\" font-family=\"system-ui, sans-serif\" font-size=\"11\" fill=\"#FF8C00\">\(String(format: "%g×", spec.settings.factor))</text></g>")
                }
            }
            if geometry.captionHeight > 0 {
                let caption = CGRect(x: cell.minX, y: imageBox.maxY + geometry.magnifierHeight, width: cell.width, height: geometry.captionHeight)
                let font = settings.captionFont
                let family = settings.fontFamily == "System" ? "system-ui, -apple-system, sans-serif" : (font.familyName ?? font.fontName)
                let baseline = caption.midY + (font.ascender + font.descender) / 2
                let title = truncatedTitle(pane.title, font: font, width: max(0, cell.width - 8))
                svg.append("<text x=\"\(n(caption.midX))\" y=\"\(n(baseline))\" text-anchor=\"middle\" font-family=\"\(escape(family))\" font-size=\"\(n(settings.fontSize))\" fill=\"\(textColor)\">\(escape(title))</text>")
            }
            svg.append("</g>")
        }
        svg.append("</svg>")
        return svg.joined(separator: "\n")
    }

    private static func n(_ value: CGFloat) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(value)) }
    private static func rect(_ r: CGRect) -> String { "x=\"\(n(r.minX))\" y=\"\(n(r.minY))\" width=\"\(n(r.width))\" height=\"\(n(r.height))\"" }
    private static func escape(_ value: String) -> String {
        let valid = String(String.UnicodeScalarView(value.unicodeScalars.filter {
            $0.value == 9 || $0.value == 10 || $0.value == 13 || (0x20...0xD7FF).contains($0.value)
                || (0xE000...0xFFFD).contains($0.value) || (0x10000...0x10FFFF).contains($0.value)
        }))
        return valid.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
    private static func truncatedTitle(_ title: String, font: NSFont, width: CGFloat) -> String {
        let title = title.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: font]).width <= width }
        if fits(title) { return title }
        let characters = Array(title)
        var low = 0, high = characters.count
        while low < high {
            let count = (low + high + 1) / 2
            let candidate = String(characters.prefix((count + 1) / 2)) + "…" + String(characters.suffix(count / 2))
            if fits(candidate) { low = count } else { high = count - 1 }
        }
        return fits("…") ? String(characters.prefix((low + 1) / 2)) + "…" + String(characters.suffix(low / 2)) : ""
    }
}
