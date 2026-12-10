import Foundation

struct DatasetSource: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    /// An explicit ordered file list, relative to path; nil means scan the directory.
    var files: [String]?
    var isEnabled: Bool?
    var alias: String?
    var isVisible: Bool { isEnabled ?? true }
    var displayName: String {
        let label = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return label.isEmpty ? name : label
    }
}

enum DatasetMatchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case reference, intersection, union
    var id: String { rawValue }
    var title: String { L10n.string("dataset.match.\(rawValue)") }
}

struct DatasetConfiguration: Codable, Equatable, Sendable {
    var sources: [DatasetSource] = []
    var matching: DatasetMatchMode = .reference
    var recursive = true
    var ignoreExtension = false
    var serial = false
    var preserveViewport = true
    var currentKey: String?
    var interval = 1.0
    var viewports: [ViewportState]?
    var folderBrowserRoot: String?
    var activeSources: [DatasetSource] { sources.filter(\.isVisible) }
}

struct DatasetSample: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var paths: [UUID: String]
}

struct DatasetScanResult: Sendable {
    var samples: [DatasetSample]
    var counts: [UUID: Int]
    var issues: [String]
}

enum DatasetError: LocalizedError {
    case invalidList(String)
    var errorDescription: String? {
        switch self { case .invalidList(let message): message }
    }
}

/// Filesystem-only indexing. Never decodes images and never writes source files.
enum DatasetScanner {
    static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "tif", "tiff", "webp", "heic", "heif", "gif", "bmp",
        "dng", "arw", "srf", "sr2", "cr2", "cr3", "crw", "nef", "nrw", "raf", "rw2", "rw1",
        "orf", "ori", "pef", "ptx", "kdc", "dcr", "k25", "erf", "mef", "mos", "iiq", "3fr", "fff", "x3f", "srw", "bay", "cap"
    ]

    static func naturalOrder(_ a: String, _ b: String) -> Bool {
        let result = a.compare(b, options: [.numeric, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return result == .orderedSame ? a < b : result == .orderedAscending
    }

    static func scan(_ config: DatasetConfiguration) throws -> DatasetScanResult {
        let sources = config.activeSources
        let manager = FileManager.default
        var indices: [UUID: [String: String]] = [:]
        var orders: [UUID: [String]] = [:]
        var issues: [String] = []
        for source in sources {
            try Task.checkCancellation()
            let root = URL(fileURLWithPath: source.path, isDirectory: true).resolvingSymlinksInPath()
            var names: [String] = []
            if let files = source.files {
                names = files
            } else {
                let options: FileManager.DirectoryEnumerationOptions = config.recursive
                    ? [.skipsHiddenFiles, .skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                    issues.append("\(source.name): \(L10n.string("dataset.offline"))")
                    indices[source.id] = [:]
                    orders[source.id] = []
                    continue
                }
                guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: options, errorHandler: { url, error in
                    issues.append("\(url.lastPathComponent): \(error.localizedDescription)")
                    return true
                }) else { continue }
                for case let file as URL in enumerator {
                    try Task.checkCancellation()
                    guard extensions.contains(file.pathExtension.lowercased()) else { continue }
                    let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                    let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
                    let path = file.resolvingSymlinksInPath().path
                    guard path.hasPrefix(prefix) else { continue }
                    names.append(String(path.dropFirst(prefix.count)))
                }
                names.sort(by: naturalOrder)
            }
            var index: [String: String] = [:]
            var keys: [String] = []
            var ambiguous: Set<String> = []
            for name in names {
                try Task.checkCancellation()
                let key = config.ignoreExtension ? (name as NSString).deletingPathExtension : name
                guard !ambiguous.contains(key) else { continue }
                if index[key] != nil {
                    index.removeValue(forKey: key)
                    keys.removeAll { $0 == key }
                    ambiguous.insert(key)
                    issues.append("\(source.name): \(L10n.string("dataset.ambiguous")) \(key)")
                    continue
                }
                index[key] = root.appendingPathComponent(name).path
                keys.append(key)
            }
            indices[source.id] = index
            orders[source.id] = keys
        }
        let counts = indices.mapValues(\.count)
        if config.serial {
            let samples = sources.flatMap { source in
                (orders[source.id] ?? []).map { key in
                    DatasetSample(id: "\(source.id.uuidString)/\(key)", name: "\(source.name)/\(key)", paths: [source.id: indices[source.id]![key]!])
                }
            }
            return DatasetScanResult(samples: samples, counts: counts, issues: issues)
        }
        guard let reference = sources.first else { return DatasetScanResult(samples: [], counts: counts, issues: issues) }
        var keys = Set(orders[reference.id] ?? [])
        switch config.matching {
        case .reference: break
        case .intersection:
            for source in sources.dropFirst() { keys.formIntersection(indices[source.id]?.keys.map { $0 } ?? []) }
        case .union:
            for source in sources.dropFirst() { keys.formUnion(indices[source.id]?.keys.map { $0 } ?? []) }
        }
        let ordered: [String]
        if reference.files != nil, config.matching != .union {
            ordered = (orders[reference.id] ?? []).filter { keys.contains($0) }
        } else { ordered = keys.sorted(by: naturalOrder) }
        let samples = ordered.map { key in
            DatasetSample(id: key, name: key, paths: Dictionary(uniqueKeysWithValues: sources.compactMap { source in
                indices[source.id]?[key].map { (source.id, $0) }
            }))
        }
        return DatasetScanResult(samples: samples, counts: counts, issues: issues)
    }

    /// UTF-8 TXT (one path per line) or CSV (one path column, optional path/file/filename header).
    static func readFileList(_ url: URL) throws -> DatasetSource {
        let content = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\u{FEFF}", with: "")
        var entries: [String] = []
        for raw in content.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if url.pathExtension.lowercased() == "csv" {
                if line.hasPrefix("\"") {
                    var value = ""
                    var cursor = line.index(after: line.startIndex)
                    var closed = false
                    while cursor < line.endIndex {
                        let character = line[cursor]
                        cursor = line.index(after: cursor)
                        if character == "\"" {
                            if cursor < line.endIndex, line[cursor] == "\"" {
                                value.append("\""); cursor = line.index(after: cursor)
                            } else { closed = true; break }
                        } else { value.append(character) }
                    }
                    guard closed, line[cursor...].trimmingCharacters(in: .whitespaces).isEmpty else {
                        throw DatasetError.invalidList(L10n.string("dataset.list_one_column"))
                    }
                    line = value
                } else if line.contains(",") {
                    throw DatasetError.invalidList(L10n.string("dataset.list_one_column"))
                }
                if entries.isEmpty, ["path", "file", "filename"].contains(line.lowercased()) { continue }
            }
            let path = NSString(string: line).expandingTildeInPath
            let resolved = path.hasPrefix("/") ? URL(fileURLWithPath: path) : url.deletingLastPathComponent().appendingPathComponent(path)
            guard extensions.contains(resolved.pathExtension.lowercased()) else {
                throw DatasetError.invalidList("\(L10n.string("dataset.unsupported")): \(line)")
            }
            entries.append(resolved.standardizedFileURL.path)
        }
        guard !entries.isEmpty else { throw DatasetError.invalidList(L10n.string("dataset.empty_list")) }
        guard Set(entries).count == entries.count else { throw DatasetError.invalidList(L10n.string("dataset.duplicate_list")) }
        return DatasetSource(name: url.deletingPathExtension().lastPathComponent, path: "/", files: entries.map { String($0.dropFirst()) })
    }
}
