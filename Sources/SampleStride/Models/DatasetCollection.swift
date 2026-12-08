import Foundation

enum DatasetOrganization: String, Codable, CaseIterable, Identifiable, Sendable {
    case flat, datasetFirst, methodFirst
    var id: String { rawValue }
    var title: String { L10n.string("dataset.organization." + rawValue) }
    var example: String { L10n.string("dataset.organization.example." + rawValue) }
}

enum DatasetSourceAvailability: String, Codable, Sendable, Hashable {
    case ready, missingDataset, offline
    var title: String { L10n.string("dataset.availability." + rawValue) }
}

struct DatasetMethod: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var enabled = true
}

struct DatasetGroup: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var paths: [UUID: String] = [:]
    var overrides: [UUID: String] = [:]
    var included = true
    func path(for method: UUID) -> String? { overrides[method] ?? paths[method] }
}

struct DatasetCollection: Codable, Equatable, Sendable {
    var rootPath: String
    var organization: DatasetOrganization
    var methods: [DatasetMethod] = []
    var datasets: [DatasetGroup] = []
    var unavailableMethods: Set<UUID> = []
    var unavailableDatasets: Set<String> = []
    var rootUnavailable = false
    var issues: [String] = []

    var selectedMethods: [DatasetMethod] { methods.filter(\.enabled) }
    func coverage(of dataset: DatasetGroup) -> Int { selectedMethods.filter { dataset.path(for: $0.id) != nil }.count }
    func visibleDatasets(commonOnly: Bool) -> [DatasetGroup] {
        datasets.filter { group in
            group.included && coverage(of: group) > 0 && (!commonOnly || coverage(of: group) == selectedMethods.count)
        }
    }
    func availability(of dataset: DatasetGroup?, method: DatasetMethod) -> DatasetSourceAvailability {
        // Explicit mappings may point outside an offline/missing discovered root.
        if dataset?.overrides[method.id] != nil { return .ready }
        if rootUnavailable || unavailableMethods.contains(method.id) || dataset.map({ unavailableDatasets.contains($0.id) }) == true { return .offline }
        return dataset?.path(for: method.id) == nil ? .missingDataset : .ready
    }
    func sources(for datasetID: String?) -> [DatasetSource] {
        let dataset = datasets.first { $0.id == datasetID }
        return selectedMethods.map { method in
            DatasetSource(id: method.id, name: method.name, path: dataset?.path(for: method.id) ?? method.path,
                          availability: availability(of: dataset, method: method))
        }
    }
}

/// Reads two levels of directory names only. Image indexing remains lazy and
/// never writes inside the dataset or decodes files during discovery.
enum DatasetCollectionScanner {
    static func directories(_ root: URL) throws -> [URL] {
        try Task.checkCancellation()
        return try FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [.skipsHiddenFiles])
            .filter { url in
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
                return values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true
            }.sorted { DatasetScanner.naturalOrder($0.lastPathComponent, $1.lastPathComponent) }
    }

    static func discover(rootPath: String, organization: DatasetOrganization, previous: DatasetCollection? = nil) throws -> DatasetCollection {
        let root = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL
        let compatible = previous?.organization == organization ? previous : nil
        var result = DatasetCollection(rootPath: root.path, organization: organization)
        let outer: [URL]
        do { outer = try directories(root) }
        catch is CancellationError { throw CancellationError() }
        catch {
            if var old = compatible, old.rootPath == root.path {
                old.rootUnavailable = true; old.issues = [error.localizedDescription]
                return old
            }
            throw error
        }
        var paths: [String: [String: String]] = [:]
        var methodPaths: [String: String] = [:]
        var offlineNames: Set<String> = []
        if organization == .flat {
            paths["."] = [:]
            for method in outer {
                let name = method.lastPathComponent
                methodPaths[name] = method.path; paths["."]![name] = method.path
            }
        } else if organization == .methodFirst {
            for method in outer {
                let name = method.lastPathComponent
                methodPaths[name] = method.path
                do {
                    for group in try directories(method) {
                        paths[group.lastPathComponent, default: [:]][name] = group.path
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { offlineNames.insert(name); result.issues.append("\(name): \(error.localizedDescription)") }
            }
            if let compatible, compatible.rootPath == root.path {
                for method in compatible.methods where methodPaths[method.name] == nil {
                    methodPaths[method.name] = method.path; offlineNames.insert(method.name)
                }
            }
        } else {
            for group in outer {
                let name = group.lastPathComponent
                paths[name] = [:]
                do {
                    for method in try directories(group) {
                        methodPaths[method.lastPathComponent] = root.path
                        paths[name]![method.lastPathComponent] = method.path
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { result.unavailableDatasets.insert(name); result.issues.append("\(name): \(error.localizedDescription)") }
            }
            if let compatible, compatible.rootPath == root.path {
                for method in compatible.methods where methodPaths[method.name] == nil {
                    methodPaths[method.name] = method.path
                }
            }
        }
        // Keep method identity, comparison order, and selections across refreshes.
        let known = compatible?.methods ?? []
        let ordered = known.map(\.name).filter { methodPaths[$0] != nil }
            + methodPaths.keys.filter { name in !known.contains(where: { $0.name == name }) }.sorted(by: DatasetScanner.naturalOrder)
        result.methods = ordered.map { name in
            var method = known.first { $0.name == name } ?? DatasetMethod(name: name, path: methodPaths[name]!, enabled: methodPaths.count <= 6)
            method.path = methodPaths[name]!
            return method
        }
        let ids = Dictionary(uniqueKeysWithValues: result.methods.map { ($0.name, $0.id) })
        result.unavailableMethods = Set(offlineNames.compactMap { ids[$0] })
        if let compatible {
            for group in compatible.datasets {
                for method in compatible.methods where offlineNames.contains(method.name) || result.unavailableDatasets.contains(group.id) {
                    if let path = group.paths[method.id] { paths[group.id, default: [:]][method.name] = path }
                }
                if !group.overrides.isEmpty && paths[group.id] == nil { paths[group.id] = [:] }
            }
        }
        result.datasets = paths.keys.sorted(by: DatasetScanner.naturalOrder).map { name in
            var group = compatible?.datasets.first { $0.id == name } ?? DatasetGroup(id: name, name: name == "." ? root.lastPathComponent : name)
            group.paths = Dictionary(uniqueKeysWithValues: paths[name]!.compactMap { method, path in ids[method].map { ($0, path) } })
            // Relocate mappings that were inside the old collection root.
            if let oldRoot = compatible?.rootPath, oldRoot != root.path {
                let canonicalOldRoot = URL(fileURLWithPath: oldRoot).resolvingSymlinksInPath().path
                for (id, path) in group.overrides {
                    let canonicalPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                    if canonicalPath.hasPrefix(canonicalOldRoot + "/") {
                        group.overrides[id] = root.path + canonicalPath.dropFirst(canonicalOldRoot.count)
                    }
                }
            }
            return group
        }
        return result
    }
}
