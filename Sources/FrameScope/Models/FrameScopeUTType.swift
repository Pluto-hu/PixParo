import UniformTypeIdentifiers

extension UTType {
    /// JSON comparison session document (`.framescope`).
    static let frameScopeSession = UTType(exportedAs: "com.framescope.session", conformingTo: .json)
}

enum FrameScopeSessionFile {
    static let preferredExtension = "framescope"
    static let defaultFilename = "Comparison.framescope"

    static func defaultFilenameWithTimestamp(date: Date = Date()) -> String {
        TimestampedFilename.make(
            baseName: (defaultFilename as NSString).deletingPathExtension,
            pathExtension: preferredExtension,
            date: date
        )
    }
}
