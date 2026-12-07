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

    func sanitized() -> Self {
        var copy = self
        copy.factor = factor.isFinite ? min(max(factor, 1.25), 16) : 4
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
        let rect = CGRect(x: normalized.minX * imageSize.width, y: normalized.minY * imageSize.height,
                          width: normalized.width * imageSize.width, height: normalized.height * imageSize.height)
            .integral.intersection(CGRect(origin: .zero, size: imageSize))
        return rect.isNull || rect.width < 1 || rect.height < 1 ? nil : rect
    }
    static func previewFrame(imageSize: CGSize, belowHeight: CGFloat, settings: MagnifierSettings) -> CGRect {
        if settings.placement == .below {
            let gap = min(8, belowHeight / 4)
            return CGRect(x: 0, y: imageSize.height + gap, width: imageSize.width, height: max(0, belowHeight - gap))
        }
        let margin = min(8, min(imageSize.width, imageSize.height) / 10)
        let size = CGSize(width: max(1, min(imageSize.width * 0.46, imageSize.width - 2 * margin)),
                          height: max(1, min(imageSize.height * 0.46, imageSize.height - 2 * margin)))
        let right = settings.placement == .topRight || settings.placement == .bottomRight
        let bottom = settings.placement == .bottomLeft || settings.placement == .bottomRight
        return CGRect(x: right ? imageSize.width - size.width - margin : margin,
                      y: bottom ? imageSize.height - size.height - margin : margin, width: size.width, height: size.height)
    }
    static func drawingRect(cropSize: CGSize, mainScale: CGFloat, factor: Double, frame: CGRect) -> CGRect {
        let scale = mainScale * CGFloat(factor)
        let size = CGSize(width: cropSize.width * scale, height: cropSize.height * scale)
        return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }
}
