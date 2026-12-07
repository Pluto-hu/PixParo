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

    static func drawPreview(_ crop: CGImage, frame: CGRect, mainScale: CGFloat, settings: MagnifierSettings) {
        guard frame.width > 0, frame.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        NSColor.black.setFill()
        NSBezierPath(rect: frame).fill()
        let draw = MagnifierGeometry.drawingRect(cropSize: CGSize(width: crop.width, height: crop.height), mainScale: mainScale, factor: settings.factor, frame: frame, placement: settings.placement)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: crop, size: NSSize(width: crop.width, height: crop.height))
            .draw(in: draw, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if settings.showsFactor {
            let cropSize = CGSize(width: crop.width, height: crop.height)
            let factor = MagnifierGeometry.effectiveFactor(cropSize: cropSize, mainScale: mainScale, frame: frame, settings: settings)
            let label = String(format: "%g×", factor) as NSString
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
