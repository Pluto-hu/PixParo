import AppKit

@MainActor enum MagnifierRenderer {
    static func color(_ value: CaptionColor) -> NSColor {
        let value = value.clamped()
        return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
    }

    static func crop(_ image: CGImage, region: CGRect, rotation: Int) -> CGImage? {
        guard let pixels = MagnifierGeometry.pixelRect(region: region, imageSize: CGSize(width: image.width, height: image.height)),
              let cropped = image.cropping(to: pixels) else { return nil }
        return ComparisonExportViewportRenderer.rasterizedImage(cropped, rotationQuarterTurns: rotation, background: nil) ?? cropped
    }

    static func drawSource(_ rect: CGRect, settings: MagnifierSettings, number: Int? = nil) {
        color(settings.sourceColor).setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5; path.stroke()
        if let number {
            let font: CGFloat = 11
            let y = NSGraphicsContext.current?.isFlipped == true ? rect.minY + 2 : rect.maxY - font - 2
            ("\(number)" as NSString).draw(at: CGPoint(x: rect.minX + 3, y: y), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: font), .foregroundColor: color(settings.sourceColor)])
        }
    }

    static func drawPreview(_ crop: CGImage, frame: CGRect, mainScale: CGFloat, settings: MagnifierSettings, number: Int? = nil) {
        guard frame.width > 0, frame.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        NSColor.black.setFill()
        NSBezierPath(rect: frame).fill()
        let draw = MagnifierGeometry.drawingRect(cropSize: CGSize(width: crop.width, height: crop.height), mainScale: mainScale, factor: settings.factor, frame: frame, placement: settings.placement)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: crop, size: NSSize(width: crop.width, height: crop.height))
            .draw(in: draw, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if settings.showsFactor || number != nil {
            let cropSize = CGSize(width: crop.width, height: crop.height)
            let factor = MagnifierGeometry.effectiveFactor(cropSize: cropSize, mainScale: mainScale, frame: frame, settings: settings)
            let label = ((number.map { "[\($0)] " } ?? "") + (settings.showsFactor ? String(format: "%g×", factor) : "")) as NSString
            let font = MagnifierGeometry.labelFontSize(frame: frame)
            let inset = MagnifierGeometry.labelInset(frame: frame)
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: font, weight: .semibold), .foregroundColor: color(settings.borderColor)]
            let y = NSGraphicsContext.current?.isFlipped == true ? frame.minY + inset : frame.maxY - font - inset - 2
            label.draw(at: CGPoint(x: frame.minX + inset, y: y), withAttributes: attributes)
        }
        NSGraphicsContext.restoreGraphicsState()
        if settings.showsBorder {
            color(settings.borderColor).setStroke()
            let inset = min(1, min(frame.width, frame.height) / 4)
            let border = NSBezierPath(rect: frame.insetBy(dx: inset, dy: inset))
            border.lineWidth = min(2, min(frame.width, frame.height) / 2)
            border.stroke()
        }
    }
}


/// Crops are cached per region, not regenerated for every wheel/drag repaint.
@MainActor final class MagnifierCropCache {
    private struct Entry { let source: CGImage; let rect: CGRect; let rotation: Int; let crop: CGImage }
    private var entries: [UUID: Entry] = [:]
    func retainRegions(_ regions: [MagnifierRegion]) {
        let ids = Set(regions.map(\.id)); entries = entries.filter { ids.contains($0.key) }
    }
    func crop(_ image: CGImage, spec: MagnifierRegion, rotation: Int) -> CGImage? {
        if let entry = entries[spec.id], entry.source === image, entry.rect == spec.rect, entry.rotation == rotation { return entry.crop }
        guard let crop = MagnifierRenderer.crop(image, region: spec.rect, rotation: rotation) else { return nil }
        entries[spec.id] = Entry(source: image, rect: spec.rect, rotation: rotation, crop: crop)
        return crop
    }
}
