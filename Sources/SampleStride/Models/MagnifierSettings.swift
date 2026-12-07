import Foundation

struct MagnifierSettings: Codable, Equatable, Sendable {
    enum Placement: String, Codable, CaseIterable, Identifiable, Sendable {
        case below, topLeft, topRight, bottomLeft, bottomRight
        var id: String { rawValue }
        var title: String { L10n.string("magnifier." + rawValue) }
    }
    var multipleRegions = false
    var isEnabled = false
    var placement: Placement = .bottomRight
    var factor = 4.0
    var sourceColor = CaptionColor(red: 1, green: 0.55, blue: 0)
    var borderColor = CaptionColor(red: 1, green: 0.55, blue: 0)
    var showsBorder = true
    var showsFactor = true

    private enum CodingKeys: String, CodingKey {
        case isEnabled, placement, factor, sourceColor, borderColor, showsBorder, showsFactor, multipleRegions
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
    var rect: CGRect // Normalized source-image coordinates, origin at top-left.
    var settings: MagnifierSettings
    var id = UUID()
    var number = 1
    var hasCustomStyle = false
    var previewOrigin: CGPoint? = nil // Position within the available corner-placement range.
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
        let margin: CGFloat = 0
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

    /// All live and exported previews share this layout. Insets pack in rows
    /// from the chosen corner; one uniform reduction prevents overlap/cropping.
    static func frames(regions: [MagnifierRegion], viewport: ImageViewportGeometry) -> [CGRect] {
        guard !regions.isEmpty else { return [] }
        let available = viewport.imageRect.intersection(CGRect(origin: .zero, size: viewport.containerSize))
        guard !available.isNull, available.width > 0, available.height > 0 else { return regions.map { _ in .zero } }
        let sizes = regions.map {
            rotatedCropSize(imageSize: viewport.imageSize, region: $0.rect, rotation: viewport.viewport.rotationQuarterTurns) ?? CGSize(width: 1, height: 1)
        }
        if regions[0].settings.placement == .below {
            var y = viewport.containerSize.height + 8
            return sizes.map { size in
                let height = available.width * size.height / max(size.width, 1)
                defer { y += height + 8 }
                return CGRect(x: available.minX, y: y, width: available.width, height: height)
            }
        }
        let natural = zip(regions, sizes).map { region, size in
            CGSize(width: size.width * viewport.scale * region.settings.factor,
                   height: size.height * viewport.scale * region.settings.factor)
        }
        func pack(_ scale: CGFloat) -> [CGRect]? {
            // The gap scales too, so even many previews can fit without overlap.
            let gap = min(4, 4 * scale)
            var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
            var frames: [CGRect] = []
            for size in natural {
                let w = size.width * scale, h = size.height * scale
                if w > available.width || h > available.height { return nil }
                if x > 0 && x + w > available.width { x = 0; y += rowHeight + gap; rowHeight = 0 }
                if y + h > available.height { return nil }
                frames.append(CGRect(x: x, y: y, width: w, height: h))
                x += w + gap; rowHeight = max(rowHeight, h)
            }
            return frames
        }
        var packed = pack(1)
        if packed == nil {
            var low: CGFloat = 0, high: CGFloat = 1
            for _ in 0..<50 {
                let middle = (low + high) / 2
                if pack(middle) != nil { low = middle } else { high = middle }
            }
            packed = pack(low)
        }
        let placement = regions[0].settings.placement
        let right = placement == .topRight || placement == .bottomRight
        let bottom = placement == .bottomLeft || placement == .bottomRight
        return zip(regions, packed ?? regions.map { _ in .zero }).map { region, frame in
            if let origin = region.previewOrigin {
                return CGRect(x: available.minX + origin.x * max(0, available.width - frame.width),
                              y: available.minY + origin.y * max(0, available.height - frame.height), width: frame.width, height: frame.height)
            }
            return CGRect(x: right ? available.maxX - frame.maxX : available.minX + frame.minX,
                          y: bottom ? available.maxY - frame.maxY : available.minY + frame.minY, width: frame.width, height: frame.height)
        }
    }

    static func automaticColor(number: Int) -> CaptionColor {
        // Golden-angle hues retain their identity when earlier regions are deleted.
        let hue = (0.085 + Double(max(0, number - 1)) * 0.38196601125).truncatingRemainder(dividingBy: 1) * 6
        let c = 0.9, x = 0.9 * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1)), m = 0.08
        let rgb: (Double, Double, Double)
        switch Int(hue) { case 0: rgb = (c,x,0); case 1: rgb = (x,c,0); case 2: rgb = (0,c,x)
        case 3: rgb = (0,x,c); case 4: rgb = (x,0,c); default: rgb = (c,0,x) }
        return CaptionColor(red: rgb.0 + m, green: rgb.1 + m, blue: rgb.2 + m)
    }

    static func labelFontSize(frame: CGRect) -> CGFloat { min(11, max(1, min(frame.height * 0.3, frame.width * 0.2))) }
    static func labelInset(frame: CGRect) -> CGFloat { min(4, min(frame.width, frame.height) * 0.1) }
}

extension MagnifierSettings {
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        multipleRegions = try values.decodeIfPresent(Bool.self, forKey: .multipleRegions) ?? false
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
