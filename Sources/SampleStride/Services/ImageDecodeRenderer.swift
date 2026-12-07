import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import QuickLookThumbnailing

struct DecodedRaster: Sendable {
    let cgImage: CGImage
    let isPreview: Bool
}

/// Stateless decoding; full image caching and file validation belong to ImageLoader.
struct ImageDecodeRenderer: Sendable {
    static let shared = ImageDecodeRenderer()

    func decode(url: URL, isRAW: Bool, source: CGImageSource? = nil) async throws -> DecodedRaster {
        try Task.checkCancellation()
        let source = source ?? CGImageSourceCreateWithURL(url as CFURL, nil)
        if isRAW {
            if let preview = try await decodePreview(url: url, source: source) { return DecodedRaster(cgImage: preview, isPreview: true) }
            if let full = decodeFull(source: source) { return DecodedRaster(cgImage: full, isPreview: false) }
        } else {
            if let full = decodeFull(source: source) { return DecodedRaster(cgImage: full, isPreview: false) }
            if let preview = try await decodePreview(url: url, source: source) { return DecodedRaster(cgImage: preview, isPreview: true) }
        }
        throw ImageLoadError.noDecoder(url)
    }

    /// A render must use its immutable loaded snapshot, without stat-ing NFS or
    /// accidentally stamping an old bitmap with a newer file modification time.
    func baseCGImage(for loadedImage: LoadedImage, maxPreviewDimension: Int?) -> CGImage {
        guard let maxPreviewDimension else { return loadedImage.cgImage }
        return ImagePreviewScaler.downscale(loadedImage.cgImage, maxDimension: maxPreviewDimension) ?? loadedImage.cgImage
    }

    private func decodeFull(source: CGImageSource?) -> CGImage? {
        guard let source else {
            return nil
        }

        let options: CFDictionary = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: true
        ] as CFDictionary

        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            return nil
        }

        return WorkingColorSpace.sRGBCGImage(from: image)
    }

    private func decodePreview(url: URL, source: CGImageSource?) async throws -> CGImage? {
        if let source {
            let options: CFDictionary = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary

            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                return WorkingColorSpace.sRGBCGImage(from: thumbnail)
            }
        }

        return try await quickLookPreview(url: url)
    }

    private func quickLookPreview(url: URL) async throws -> CGImage {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 4096, height: 4096),
            scale: 1,
            representationTypes: .thumbnail
        )

        return try await withCheckedThrowingContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, error in
                if let cgImage = representation?.cgImage {
                    continuation.resume(returning: WorkingColorSpace.sRGBCGImage(from: cgImage))
                    return
                }

                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                continuation.resume(throwing: ImageLoadError.quickLookFailed(url))
            }
        }
    }

}
