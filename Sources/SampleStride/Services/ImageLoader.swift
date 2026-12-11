import AppKit
import Foundation
import ImageIO

enum ExifMetadataFormatter {
    enum OutputStyle {
        case localized
        case english
    }

    static func formatValue(_ value: Any?, id: String? = nil, style: OutputStyle = .localized) -> String? {
        switch value {
        case let value as String:
            formatString(value, id: id)
        case let value as NSNumber:
            formatNumber(value, id: id, style: style)
        case let values as [Any]:
            values.compactMap { formatValue($0, id: id, style: style) }.joined(separator: ", ")
        default:
            nil
        }
    }

    private static func formatString(_ value: String, id: String?) -> String {
        switch id {
        case "date_original":
            formatDateOriginal(value)
        default:
            value
        }
    }

    private static func formatNumber(_ number: NSNumber, id: String?, style: OutputStyle) -> String {
        let value = number.doubleValue
        switch id {
        case "camera_mode":
            return formatExposureProgram(number.intValue)
        case "exposure_time":
            return formatExposureTime(value, style: style)
        case "f_number":
            return formatAperture(value, style: style)
        case "focal_length":
            return formatFocalLength(value, style: style)
        case "exposure_bias":
            return formatExposureBias(value, style: style)
        case "metering_mode":
            return "Metering:\(formatMeteringMode(number.intValue))"
        case "white_balance":
            return "WB:\(formatWhiteBalance(number.intValue))"
        case "flash":
            return "Flash:\(formatFlash(number.intValue))"
        case "gps_latitude", "gps_longitude":
            return formatDegrees(value, style: style)
        default:
            break
        }

        if value.rounded() == value {
            return String(Int64(value))
        }

        return formatDecimal(value, maxFractionDigits: 3)
    }

    private static func formatDateOriginal(_ value: String) -> String {
        let parts = value.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard let rawDate = parts.first else {
            return value
        }

        let dateParts = rawDate.split(separator: ":")
        guard dateParts.count == 3 else {
            return value
        }

        let formattedDate = dateParts.joined(separator: "/")
        guard parts.count == 2 else {
            return formattedDate
        }

        return formattedDate + " " + parts[1]
    }

    private static func formatExposureTime(_ seconds: Double, style: OutputStyle) -> String {
        guard seconds > 0 else {
            return style == .english ? "0 s" : L10n.string("format.zero_seconds")
        }

        if seconds < 1 {
            let denominator = Int((1 / seconds).rounded())
            return style == .english ? "1/\(denominator) s" : L10n.string("format.fraction_seconds", denominator)
        }

        let formatted = formatDecimal(seconds, maxFractionDigits: 1)
        return style == .english ? "\(formatted) s" : L10n.string("format.seconds", formatted)
    }

    private static func formatAperture(_ value: Double, style: OutputStyle) -> String {
        let formatted = formatDecimal(value, maxFractionDigits: 1)
        return style == .english ? "f/\(formatted)" : L10n.string("format.aperture", formatted)
    }

    private static func formatFocalLength(_ value: Double, style: OutputStyle) -> String {
        let formatted = formatDecimal(value, maxFractionDigits: 1)
        return style == .english ? "\(formatted) mm" : L10n.string("format.focal_length", formatted)
    }

    private static func formatExposureBias(_ value: Double, style: OutputStyle) -> String {
        let formatted = formatSignedDecimal(value, maxFractionDigits: 2)
        return style == .english ? "\(formatted) EV" : L10n.string("format.bias_ev", formatted)
    }

    private static func formatDegrees(_ value: Double, style: OutputStyle) -> String {
        let formatted = formatDecimal(value, maxFractionDigits: 6)
        return style == .english ? "\(formatted) deg" : L10n.string("format.deg", formatted)
    }

    private static func formatDecimal(_ value: Double, maxFractionDigits: Int) -> String {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maxFractionDigits
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(maxFractionDigits)f", value)
    }

    private static func formatSignedDecimal(_ value: Double, maxFractionDigits: Int) -> String {
        let formatted = formatDecimal(abs(value), maxFractionDigits: maxFractionDigits)
        if value > 0 {
            return "+\(formatted)"
        }
        if value < 0 {
            return "-\(formatted)"
        }
        return formatted
    }

    private static func formatExposureProgram(_ value: Int) -> String {
        switch value {
        case 1:
            return "Manual"
        case 2:
            return "Program"
        case 3:
            return "Aperture Priority"
        case 4:
            return "Shutter Priority"
        case 5:
            return "Creative Program"
        case 6:
            return "Action Program"
        case 7:
            return "Portrait"
        case 8:
            return "Landscape"
        default:
            return String(value)
        }
    }

    private static func formatMeteringMode(_ value: Int) -> String {
        switch value {
        case 1:
            return "Average"
        case 2:
            return "Center Weighted"
        case 3:
            return "Spot"
        case 4:
            return "Multi-Spot"
        case 5:
            return "Pattern"
        case 6:
            return "Partial"
        case 255:
            return "Other"
        default:
            return String(value)
        }
    }

    private static func formatWhiteBalance(_ value: Int) -> String {
        switch value {
        case 0:
            return "Auto"
        case 1:
            return "Manual"
        default:
            return String(value)
        }
    }

    private static func formatFlash(_ value: Int) -> String {
        (value & 0x1) == 0x1 ? "On" : "Off"
    }
}

enum ImageLoadError: LocalizedError {
    case unreadable(URL)
    case noDecoder(URL)
    case quickLookFailed(URL)

    var errorDescription: String? {
        switch self {
        case let .unreadable(url):
            L10n.string("error.unreadable_file", url.lastPathComponent)
        case let .noDecoder(url):
            L10n.string("error.no_decoder", url.lastPathComponent)
        case let .quickLookFailed(url):
            L10n.string("error.quicklook_failed", url.lastPathComponent)
        }
    }
}

actor ImageLoader {
    static let shared = ImageLoader()

    static let rawExtensions: Set<String> = [
        "3fr", "arw", "bay", "cap", "cr2", "cr3", "crw", "dcr", "dng", "erf",
        "fff", "iiq", "k25", "kdc", "mef", "mos", "nef", "nrw", "orf", "ori",
        "pef", "ptx", "raf", "rw1", "rw2", "sr2", "srf", "srw", "x3f"
    ]

    static let standardExtensions: Set<String> = [
        "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp"
    ]

    static let supportedExtensions: Set<String> = rawExtensions.union(standardExtensions)

    private struct Pending: Sendable {
        let id: UUID
        let task: Task<ImageReadResult, any Error>
        let cachedSignature: ImageFileSignature?
        var consumers: Set<UUID>
    }
    private var cache: LoadedImageCache
    private nonisolated let freshSnapshot = FreshImageSnapshot()
    private let validationInterval: TimeInterval
    private let gate: ImageLoadGate
    private let prefetchGate = ImageLoadGate(limit: 1)
    private let reader: @Sendable (URL) async throws -> ImageReadResult
    private let signatureReader: @Sendable (URL) throws -> ImageFileSignature
    private var inFlight: [String: Pending] = [:]
    private var generation = UUID()
    private var pathRevisions: [String: Int] = [:]
    private var counters = ImageLoaderStatistics()

    init(byteLimit: Int = min(256 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 32)),
         validationInterval: TimeInterval = 30, concurrentLoads: Int = 3,
         reader: @escaping @Sendable (URL) async throws -> ImageReadResult = { try await ImageLoader.readFile($0) },
         signatureReader: @escaping @Sendable (URL) throws -> ImageFileSignature = { try ImageFileSignature.read($0) }) {
        cache = LoadedImageCache(byteLimit: byteLimit)
        self.validationInterval = max(0, validationInterval)
        gate = ImageLoadGate(limit: concurrentLoads)
        self.reader = reader
        self.signatureReader = signatureReader
    }

    var statistics: ImageLoaderStatistics {
        var result = counters
        result.residentBytes = cache.residentBytes
        result.entryCount = cache.entries.count
        result.evictions = cache.evictions
        return result
    }

    nonisolated func cachedImage(from url: URL) -> LoadedImage? {
        freshSnapshot.image(at: url.standardizedFileURL.path, now: ProcessInfo.processInfo.systemUptime,
                            validationInterval: validationInterval)
    }

    func setWorkingSet(_ urls: [URL]) {
        cache.protectedPaths = Set(urls.map { $0.standardizedFileURL.path })
        for path in cache.protectedPaths { _ = cache.get(path) }
    }

    func clear() {
        generation = UUID()
        inFlight.values.forEach { $0.task.cancel() }
        inFlight.removeAll(); pathRevisions.removeAll(); cache.clear()
        freshSnapshot.replace(with: cache.entries)
    }

    func invalidate(_ url: URL) {
        let path = url.standardizedFileURL.path
        pathRevisions[path, default: 0] += 1
        inFlight.removeValue(forKey: path)?.task.cancel()
        cache.remove(path)
        freshSnapshot.replace(with: cache.entries)
    }

    func loadImage(from url: URL, policy: ImageLoadPolicy = .cached, priority: ImageLoadPriority = .foreground) async throws -> LoadedImage {
        try Task.checkCancellation()
        let path = url.standardizedFileURL.path
        if policy == .reload { invalidate(url) }
        let epoch = generation
        let revision = pathRevisions[path, default: 0]
        let now = ProcessInfo.processInfo.systemUptime
        let entry = cache.get(path)
        if let entry, now - entry.validatedAt < validationInterval {
            counters.cacheHits += 1
            return entry.result.image
        }
        let consumer = UUID()
        let pending: Pending
        if var existing = inFlight[path] {
            counters.coalesced += 1
            existing.consumers.insert(consumer)
            inFlight[path] = existing
            pending = existing
        } else {
            if entry != nil { counters.validations += 1 } else { counters.reads += 1 }
            let gate = self.gate, prefetchGate = self.prefetchGate, reader = self.reader, signatureReader = self.signatureReader
            let task = Task.detached(priority: priority == .prefetch ? .utility : .userInitiated) {
                let operation: @Sendable () async throws -> ImageReadResult = {
                    try await gate.run(priority: priority) {
                        if let entry, try signatureReader(url) == entry.result.signature { return entry.result }
                        try Task.checkCancellation()
                        return try await reader(url)
                    }
                }
                if priority == .prefetch { return try await prefetchGate.run(priority: priority, operation: operation) }
                return try await operation()
            }
            pending = Pending(id: UUID(), task: task, cachedSignature: entry?.result.signature, consumers: [consumer])
            inFlight[path] = pending
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await pending.task.value
            } onCancel: {
                Task { await self.cancelConsumer(consumer, path: path, pendingID: pending.id) }
            }
            guard generation == epoch, pathRevisions[path, default: 0] == revision else { throw CancellationError() }
            if inFlight[path]?.id == pending.id {
                inFlight.removeValue(forKey: path)
                if let old = pending.cachedSignature, old != result.signature { counters.reads += 1 }
                cache.insert(result, path: path, validatedAt: ProcessInfo.processInfo.systemUptime)
                freshSnapshot.replace(with: cache.entries)
            }
            // Keep shared reads alive while another foreground/prefetch consumer needs them.
            try Task.checkCancellation()
            return result.image
        } catch {
            if inFlight[path]?.id == pending.id { inFlight.removeValue(forKey: path) }
            throw error
        }
    }

    private func cancelConsumer(_ consumer: UUID, path: String, pendingID: UUID) {
        guard var pending = inFlight[path], pending.id == pendingID else { return }
        pending.consumers.remove(consumer)
        if pending.consumers.isEmpty {
            pending.task.cancel()
            inFlight.removeValue(forKey: path)
        } else { inFlight[path] = pending }
    }

    func prefetch(_ urls: [URL], estimatedImageBytes: Int) async {
        // Only one speculative read at a time; foreground loads retain two slots.
        var reservedBytes = 0
        for url in urls {
            guard !Task.isCancelled, cache.canPrefetch(estimatedCost: reservedBytes + estimatedImageBytes) else { return }
            do {
                let image = try await loadImage(from: url, priority: .prefetch)
                reservedBytes += image.cgImage.bytesPerRow * image.cgImage.height
            }
            catch is CancellationError { return }
            catch { continue } // Speculation never changes visible error state.
        }
    }

    private static func readFile(_ url: URL) async throws -> ImageReadResult {
        try Task.checkCancellation()
        let signature = try ImageFileSignature.read(url)
        // One file read and one ImageIO source supply both EXIF and full pixels.
        let data = try Data(contentsOf: url)
        try Task.checkCancellation()
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let isRAW = rawExtensions.contains(url.pathExtension.lowercased())
        let metadata = makeMetadata(url: url, source: source, rawHint: isRAW, fileSizeBytes: signature.byteCount)
        let raster = try await ImageDecodeRenderer.shared.decode(url: url, isRAW: isRAW, source: source)
        try Task.checkCancellation()
        return ImageReadResult(image: LoadedImage(url: url, cgImage: raster.cgImage, metadata: metadata, isPreview: raster.isPreview), signature: signature)
    }

    private static func makeMetadata(url: URL, source: CGImageSource?, rawHint: Bool, fileSizeBytes: Int64) -> ImageMetadata {
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let colorModel = properties[kCGImagePropertyColorModel] as? String
        let profileName = properties[kCGImagePropertyProfileName] as? String
        let fileType = source
            .flatMap(CGImageSourceGetType)
            .map { $0 as String }
            ?? url.pathExtension.uppercased()

        return ImageMetadata(
            fileName: url.lastPathComponent,
            fileType: fileType,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            fileSizeBytes: fileSizeBytes,
            colorModel: colorModel,
            profileName: profileName,
            usesRawPipeline: rawHint,
            exifFields: makeExifFields(from: properties)
        )
    }

    private static func makeExifFields(from properties: [CFString: Any]) -> [ImageMetadataField] {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        let candidates: [(String, String, Any?)] = [
            ("camera_make", "exif.camera_make", tiff[kCGImagePropertyTIFFMake]),
            ("camera_model", "exif.camera_model", tiff[kCGImagePropertyTIFFModel]),
            ("lens_model", "exif.lens", exif[kCGImagePropertyExifLensModel]),
            ("date_original", "exif.date_original", exif[kCGImagePropertyExifDateTimeOriginal] ?? tiff[kCGImagePropertyTIFFDateTime]),
            ("camera_mode", "exif.camera_mode", exif[kCGImagePropertyExifExposureProgram]),
            ("exposure_time", "exif.exposure", exif[kCGImagePropertyExifExposureTime]),
            ("f_number", "exif.aperture", exif[kCGImagePropertyExifFNumber]),
            ("iso", "exif.iso", exif[kCGImagePropertyExifISOSpeedRatings]),
            ("focal_length", "exif.focal_length", exif[kCGImagePropertyExifFocalLength]),
            ("exposure_bias", "exif.exposure_bias", exif[kCGImagePropertyExifExposureBiasValue]),
            ("metering_mode", "exif.metering", exif[kCGImagePropertyExifMeteringMode]),
            ("white_balance", "exif.white_balance", exif[kCGImagePropertyExifWhiteBalance]),
            ("flash", "exif.flash", exif[kCGImagePropertyExifFlash]),
            ("software", "exif.software", tiff[kCGImagePropertyTIFFSoftware]),
            ("artist", "exif.artist", tiff[kCGImagePropertyTIFFArtist]),
            ("gps_latitude", "exif.gps_latitude", gps[kCGImagePropertyGPSLatitude]),
            ("gps_longitude", "exif.gps_longitude", gps[kCGImagePropertyGPSLongitude])
        ]

        return candidates.compactMap { id, labelKey, value in
            guard
                let text = formatMetadataValue(value, id: id, style: .localized),
                !text.isEmpty
            else {
                return nil
            }

            let overlayText = formatMetadataValue(value, id: id, style: .english) ?? text
            return ImageMetadataField(id: id, labelKey: labelKey, value: text, overlayValue: overlayText)
        }
    }

    private static func formatMetadataValue(
        _ value: Any?,
        id: String? = nil,
        style: ExifMetadataFormatter.OutputStyle = .localized
    ) -> String? {
        ExifMetadataFormatter.formatValue(value, id: id, style: style)
    }
}
