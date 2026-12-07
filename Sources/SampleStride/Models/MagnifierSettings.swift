import Foundation

struct MagnifierSettings: Codable, Equatable, Sendable {
    enum Placement: String, Codable, CaseIterable, Identifiable, Sendable {
        case below, topLeft, topRight, bottomLeft, bottomRight
        var id: String { rawValue }
        var title: String { L10n.string("magnifier." + rawValue) }
    }
    var isEnabled = false
    var placement: Placement = .bottomRight
    var factor = 4.0
    var sourceColor = CaptionColor(red: 1, green: 0.55, blue: 0)
    var borderColor = CaptionColor(red: 1, green: 0.55, blue: 0)
    var showsBorder = true
    var showsFactor = true

    private enum CodingKeys: String, CodingKey {
        case isEnabled, placement, factor, sourceColor, borderColor, showsBorder, showsFactor
    }

    func sanitized() -> Self {
        var copy = self
        copy.factor = factor.isFinite ? min(max(factor, 1.25), 16) : 4
        copy.sourceColor = sourceColor.clamped()
        copy.borderColor = borderColor.clamped()
        return copy
    }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "magnifier.settings"),
              var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.isEnabled = false // Selection mode is always opt-in on launch.
        return value.sanitized()
    }
    func save() {
        if let data = try? JSONEncoder().encode(sanitized()) { UserDefaults.standard.set(data, forKey: "magnifier.settings") }
    }
}

struct MagnifierRegion: Equatable, Sendable {
    let rect: CGRect // Normalized source-image coordinates, origin at top-left.
    let settings: MagnifierSettings
}

enum MagnifierGeometry {
    static func region(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)).clampedUnit()
    }
    static func pixelRect(region: CGRect, imageSize: CGSize) -> CGRect? {
        let normalized = region.clampedUnit()
        guard normalized.width > 0, normalized.height > 0 else { return nil }
        let left = floor(normalized.minX * imageSize.width + 0.0000001)
        let top = floor(normalized.minY * imageSize.height + 0.0000001)
        let right = ceil(normalized.maxX * imageSize.width - 0.0000001)
        let bottom = ceil(normalized.maxY * imageSize.height - 0.0000001)
        let rect = CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
            .intersection(CGRect(origin: .zero, size: imageSize))
        return rect.isNull || rect.width < 1 || rect.height < 1 ? nil : rect
    }
    static func previewFrame(imageSize: CGSize, cropSize: CGSize, mainScale: CGFloat, settings: MagnifierSettings, visibleImageRect: CGRect? = nil) -> CGRect {
        if settings.placement == .below {
            let visible = visibleImageRect ?? CGRect(origin: .zero, size: imageSize)
            return CGRect(x: visible.minX, y: imageSize.height + 8, width: visible.width,
                          height: visible.width * cropSize.height / max(cropSize.width, 1))
        }
        let available = visibleImageRect ?? CGRect(origin: .zero, size: imageSize)
        let margin = min(8, min(available.width, available.height) / 10)
        let natural = CGSize(width: cropSize.width * mainScale * settings.factor, height: cropSize.height * mainScale * settings.factor)
        // Apply one scale to both axes. Independent width/height limits changed
        // the crop's aspect ratio and clipped away the edges of the selection.
        let fit = min(1,
                      max(0, available.width - 2 * margin) / max(natural.width, 0.0001),
                      max(0, available.height - 2 * margin) / max(natural.height, 0.0001))
        let size = CGSize(width: natural.width * fit, height: natural.height * fit)
        let right = settings.placement == .topRight || settings.placement == .bottomRight
        let bottom = settings.placement == .bottomLeft || settings.placement == .bottomRight
        return CGRect(x: right ? available.maxX - size.width - margin : available.minX + margin,
                      y: bottom ? available.maxY - size.height - margin : available.minY + margin, width: size.width, height: size.height)
    }
    static func drawingRect(cropSize: CGSize, mainScale: CGFloat, factor: Double, frame: CGRect, placement: MagnifierSettings.Placement = .bottomRight) -> CGRect {
        if placement == .below { return frame }
        let scale = min(mainScale * CGFloat(factor),
                        frame.width / max(cropSize.width, 0.0001),
                        frame.height / max(cropSize.height, 0.0001))
        let size = CGSize(width: cropSize.width * scale, height: cropSize.height * scale)
        return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }
    static func effectiveFactor(cropSize: CGSize, mainScale: CGFloat, frame: CGRect, settings: MagnifierSettings) -> Double {
        let draw = drawingRect(cropSize: cropSize, mainScale: mainScale, factor: settings.factor,
                               frame: frame, placement: settings.placement)
        return draw.width / max(cropSize.width * mainScale, 0.0001)
    }
    static func rotatedCropSize(imageSize: CGSize, region: CGRect, rotation: Int) -> CGSize? {
        guard let pixels = pixelRect(region: region, imageSize: imageSize) else { return nil }
        return rotation.isMultiple(of: 2) ? pixels.size : CGSize(width: pixels.height, height: pixels.width)
    }
    static func labelFontSize(frame: CGRect) -> CGFloat { min(11, max(1, min(frame.height * 0.3, frame.width * 0.2))) }
    static func labelInset(frame: CGRect) -> CGFloat { min(4, min(frame.width, frame.height) * 0.1) }
}

extension MagnifierSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        placement = try values.decodeIfPresent(Placement.self, forKey: .placement) ?? .bottomRight
        factor = try values.decodeIfPresent(Double.self, forKey: .factor) ?? 4
        sourceColor = try values.decodeIfPresent(CaptionColor.self, forKey: .sourceColor) ?? sourceColor
        borderColor = try values.decodeIfPresent(CaptionColor.self, forKey: .borderColor) ?? borderColor
        showsBorder = try values.decodeIfPresent(Bool.self, forKey: .showsBorder) ?? true
        showsFactor = try values.decodeIfPresent(Bool.self, forKey: .showsFactor) ?? true
    }
}

extension CaptionColor {
    func clamped() -> CaptionColor {
        func channel(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        return CaptionColor(red: channel(red), green: channel(green), blue: channel(blue))
    }
}
