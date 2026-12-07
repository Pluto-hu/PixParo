import Foundation
import AppKit
import CoreGraphics

struct CaptionColor: Codable, Equatable, Sendable {
    var red: Double = 0
    var green: Double = 0
    var blue: Double = 0
}

enum ImageSizing: String, Codable, CaseIterable, Identifiable, Sendable {
    case fit, fill
    var id: String { rawValue }
    var title: String { L10n.string("dataset.layout.\(rawValue)") }
}

struct PresentationSettings: Codable, Equatable, Sendable {
    var customGrid = false
    var rows = 2
    var columns = 3
    var scale = 1.0
    var horizontalGap = 8.0
    var verticalGap = 8.0
    var showCaptions = true
    var fontFamily = "System"
    var fontSize = 18.0
    var textColor = CaptionColor()
    var sizing: ImageSizing = .fit
    var usesAdaptiveCaptionColor: Bool? = nil

    // A fixed, single-line caption band: text length, font and size cannot move images.
    static let captionHeight: CGFloat = 44

    func sanitized() -> PresentationSettings {
        var result = self
        result.rows = min(max(rows, 1), 6)
        result.columns = min(max(columns, 1), 6)
        result.scale = scale.isFinite ? min(max(scale, 0.25), 3) : 1
        result.horizontalGap = horizontalGap.isFinite ? min(max(horizontalGap, 0), 100) : 8
        result.verticalGap = verticalGap.isFinite ? min(max(verticalGap, 0), 100) : 8
        result.fontSize = fontSize.isFinite ? min(max(fontSize, 8), 36) : 18
        result.textColor.red = textColor.red.isFinite ? min(max(textColor.red, 0), 1) : 0
        result.textColor.green = textColor.green.isFinite ? min(max(textColor.green, 0), 1) : 0
        result.textColor.blue = textColor.blue.isFinite ? min(max(textColor.blue, 0), 1) : 0
        return result
    }

    func initialDisplay() -> PresentationSettings {
        var settings = sanitized()
        settings.sizing = .fit
        return settings
    }

    static func load() -> PresentationSettings {
        guard let data = UserDefaults.standard.data(forKey: "presentation.settings"),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value.initialDisplay()
    }

    func save() {
        if let data = try? JSONEncoder().encode(sanitized()) {
            UserDefaults.standard.set(data, forKey: "presentation.settings")
        }
    }
}

/// Shared by the live mosaic and export. Image dimensions depend only on the grid,
/// viewport width and image ratio; never on caption measurement or viewport height.
struct PresentationGeometry: Equatable {
    let columns: Int
    let rows: Int
    let capacity: Int
    let pageCount: Int
    let imageSize: CGSize
    let captionHeight: CGFloat
    let magnifierHeight: CGFloat
    let horizontalGap: CGFloat
    let verticalGap: CGFloat

    var cellSize: CGSize { CGSize(width: imageSize.width, height: imageSize.height + magnifierHeight + captionHeight) }
    var canvasSize: CGSize {
        CGSize(width: cellSize.width * CGFloat(columns) + horizontalGap * CGFloat(columns - 1),
               height: cellSize.height * CGFloat(rows) + verticalGap * CGFloat(rows - 1))
    }

    init(settings: PresentationSettings, paneCount: Int, presetColumns: Int, viewportWidth: CGFloat, imageAspect: CGFloat, magnifierBelow: Bool = false) {
        let settings = settings.sanitized()
        columns = settings.customGrid ? settings.columns : min(max(paneCount, 1), max(1, presetColumns))
        rows = settings.customGrid ? settings.rows : max(1, (paneCount + columns - 1) / columns)
        capacity = columns * rows
        pageCount = max(1, (paneCount + capacity - 1) / capacity)
        horizontalGap = CGFloat(settings.horizontalGap)
        verticalGap = CGFloat(settings.verticalGap)
        let safeWidth = viewportWidth.isFinite ? max(viewportWidth, 1) : 1
        let width = max(40, (safeWidth - horizontalGap * CGFloat(columns - 1)) / CGFloat(columns)) * CGFloat(settings.scale)
        let aspect = imageAspect.isFinite && imageAspect > 0 ? imageAspect : 4.0 / 3.0
        imageSize = CGSize(width: width, height: width / aspect)
        magnifierHeight = magnifierBelow ? max(60 * settings.scale, min(imageSize.height * 0.6, 240 * settings.scale)) + 8 : 0
        captionHeight = settings.showCaptions ? PresentationSettings.captionHeight : 0
    }

    func cellRect(at index: Int) -> CGRect {
        CGRect(x: CGFloat(index % columns) * (cellSize.width + horizontalGap),
               y: CGFloat(index / columns) * (cellSize.height + verticalGap),
               width: cellSize.width, height: cellSize.height)
    }

    func range(page: Int, paneCount: Int) -> Range<Int> {
        let page = min(max(page, 0), pageCount - 1)
        let start = min(page * capacity, paneCount)
        return start..<min(start + capacity, paneCount)
    }
}

/// Image placement is independent of NSScrollView document size and Retina backing scale.
struct ImageViewportGeometry {
    let imageSize: CGSize
    let containerSize: CGSize
    let viewport: ViewportState
    let sizing: ImageSizing

    func sourcePoint(at point: CGPoint, clamped: Bool = false) -> CGPoint? {
        let rect = imageRect
        let angle = -CGFloat(viewport.rotationQuarterTurns) * .pi / 2
        let x = point.x - rect.midX, y = point.y - rect.midY
        let u = (x * cos(angle) - y * sin(angle)) / max(imageSize.width * scale, 0.0001) + 0.5
        let v = (x * sin(angle) + y * cos(angle)) / max(imageSize.height * scale, 0.0001) + 0.5
        guard clamped || ((0...1).contains(u) && (0...1).contains(v)) else { return nil }
        return CGPoint(x: min(max(u, 0), 1), y: min(max(v, 0), 1))
    }

    func sourceRectInView(_ region: CGRect) -> CGRect {
        let angle = CGFloat(viewport.rotationQuarterTurns) * .pi / 2
        let points = [CGPoint(x: region.minX, y: region.minY), CGPoint(x: region.maxX, y: region.minY),
                      CGPoint(x: region.minX, y: region.maxY), CGPoint(x: region.maxX, y: region.maxY)].map { p in
            let x = (p.x - 0.5) * imageSize.width * scale, y = (p.y - 0.5) * imageSize.height * scale
            return CGPoint(x: x * cos(angle) - y * sin(angle) + imageRect.midX, y: x * sin(angle) + y * cos(angle) + imageRect.midY)
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    var wholeImageScale: CGFloat {
        max(0.0001, min(containerSize.width / max(rotatedSize.width, 1), containerSize.height / max(rotatedSize.height, 1)))
    }

    func zoomed(by factor: CGFloat) -> ViewportState {
        guard factor.isFinite, factor > 0 else { return viewport }
        let desired = max(wholeImageScale, scale * factor)
        if desired <= wholeImageScale * 1.000001 { return viewport.fittingWholeImage() }
        var result = viewport
        result.zoomMode = .manual
        result.zoomScale = min(desired, max(20, wholeImageScale * 20))
        return result.clamped()
    }

    var rotatedSize: CGSize {
        viewport.rotationQuarterTurns.isMultiple(of: 2) ? imageSize : CGSize(width: imageSize.height, height: imageSize.width)
    }
    var fittedScale: CGFloat {
        let x = containerSize.width / max(rotatedSize.width, 1)
        let y = containerSize.height / max(rotatedSize.height, 1)
        return max(0.0001, sizing == .fill ? max(x, y) : min(x, y))
    }
    var scale: CGFloat {
        switch viewport.zoomMode {
        case .fit: fittedScale
        case .actual: 1
        case .manual: viewport.zoomScale
        }
    }
    var imageRect: CGRect {
        let width = rotatedSize.width * scale
        let height = rotatedSize.height * scale
        func origin(_ length: CGFloat, _ available: CGFloat, _ center: CGFloat) -> CGFloat {
            length <= available ? (available - length) / 2 : min(0, max(available - length, available / 2 - center * length))
        }
        return CGRect(x: origin(width, containerSize.width, viewport.normalizedCenter.x),
                      y: origin(height, containerSize.height, viewport.normalizedCenter.y), width: width, height: height)
    }
    var visibleRect: CGRect {
        let rect = imageRect
        let visible = rect.intersection(CGRect(origin: .zero, size: containerSize))
        guard !visible.isNull, rect.width > 0, rect.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: (visible.minX - rect.minX) / rect.width, y: (visible.minY - rect.minY) / rect.height,
                      width: visible.width / rect.width, height: visible.height / rect.height).clampedUnit()
    }
}


extension CaptionColor {
    var hex: String {
        func channel(_ value: Double) -> Int { Int(((value.isFinite ? min(max(value, 0), 1) : 0) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(red), channel(green), channel(blue))
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

extension PresentationSettings {
    @MainActor var captionFont: NSFont {
        if fontFamily == "System" { return .systemFont(ofSize: fontSize) }
        return NSFontManager.shared.font(withFamily: fontFamily, traits: [], weight: 5, size: fontSize)
            ?? NSFont(name: fontFamily, size: fontSize) ?? .systemFont(ofSize: fontSize)
    }
}

extension PresentationSettings {
    mutating func setCaptionColor(_ color: CaptionColor) {
        textColor = color
        usesAdaptiveCaptionColor = false
    }

    func captionColor(dark: Bool) -> CaptionColor {
        let adaptive = usesAdaptiveCaptionColor ?? (textColor == CaptionColor())
        return adaptive && dark ? CaptionColor(red: 0.92, green: 0.92, blue: 0.92) : textColor
    }
}
