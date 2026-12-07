import UniformTypeIdentifiers

extension UTType {
    /// JSON comparison session document (`.samplestride`).
    static let sampleStrideSession = UTType(exportedAs: "com.samplestride.session", conformingTo: .json)
}

enum SampleStrideSessionFile {
    static let preferredExtension = "samplestride"
    static let defaultFilename = "Comparison.samplestride"

    static func defaultFilenameWithTimestamp(date: Date = Date()) -> String {
        TimestampedFilename.make(
            baseName: (defaultFilename as NSString).deletingPathExtension,
            pathExtension: preferredExtension,
            date: date
        )
    }
}
