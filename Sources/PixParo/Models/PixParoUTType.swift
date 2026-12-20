import UniformTypeIdentifiers

extension UTType {
    /// JSON comparison session document (`.pixparo`).
    static let pixParoSession = UTType(exportedAs: "com.pixparo.session", conformingTo: .json)
}

enum PixParoSessionFile {
    static let preferredExtension = "pixparo"
    static let defaultFilename = "Comparison.pixparo"

    static func defaultFilenameWithTimestamp(date: Date = Date()) -> String {
        TimestampedFilename.make(
            baseName: (defaultFilename as NSString).deletingPathExtension,
            pathExtension: preferredExtension,
            date: date
        )
    }
}
