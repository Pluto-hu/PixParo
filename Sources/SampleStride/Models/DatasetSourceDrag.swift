import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A private transfer type prevents dropping a row's UUID into the alias text field.
struct DatasetSourceDrag: Codable, Transferable, Sendable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .sampleStrideSourceOrder)
    }
}

private extension UTType {
    static let sampleStrideSourceOrder = UTType(exportedAs: "org.samplestride.source-order")
}
