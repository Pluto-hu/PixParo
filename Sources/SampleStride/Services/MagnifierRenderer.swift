import AppKit

@MainActor enum MagnifierRenderer {
    static let color = NSColor(calibratedRed: 1, green: 0.55, blue: 0, alpha: 1)

    static func crop(_ image: CGImage, region: CGRect, rotation: Int) -> CGImage? {
        guard let pixels = MagnifierGeometry.pixelRect(region: region, imageSize: CGSize(width: image.width, height: image.height)),
              let cropped = image.cropping(to: pixels) else { return nil }
        return ComparisonExportViewportRenderer.rasterizedImage(cropped, rotationQuarterTurns: rotation, background: nil) ?? cropped
    }

    static func drawPreview(_ crop: CGImage, frame: CGRect, mainScale: CGFloat, settings: MagnifierSettings) {
        guard frame.width > 0, frame.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        NSColor.black.setFill()
        NSBezierPath(rect: frame).fill()
        let draw = MagnifierGeometry.drawingRect(cropSize: CGSize(width: crop.width, height: crop.height), mainScale: mainScale, factor: settings.factor, frame: frame)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: crop, size: NSSize(width: crop.width, height: crop.height))
            .draw(in: draw, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let label = String(format: "%g×", settings.factor) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: color]
        let y = NSGraphicsContext.current?.isFlipped == true ? frame.minY + 4 : frame.maxY - 18
        label.draw(at: CGPoint(x: frame.minX + 5, y: y), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        color.setStroke()
        let border = NSBezierPath(rect: frame.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
    }
}
