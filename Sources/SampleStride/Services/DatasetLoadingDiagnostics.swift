import os.log

enum DatasetLoadingDiagnostics {
    private static let logger = Logger(subsystem: "com.samplestride.app", category: "dataset-loading")
    static func image(slot: Int, elapsed: Double) {
        logger.info("Image slot \(slot) ready in \(elapsed) seconds (including cache lookup/read/decode)")
    }
}
