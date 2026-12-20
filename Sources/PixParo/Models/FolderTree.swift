import Foundation
import Observation

/// Directory enumeration only: never reads image bytes or writes source files.
enum FolderTreeScanner {
    static func children(of root: URL) throws -> [URL] {
        try Task.checkCancellation()
        return try FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [.skipsHiddenFiles])
            .filter { url in
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
                return values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true
            }.sorted { DatasetScanner.naturalOrder($0.lastPathComponent, $1.lastPathComponent) }
            .map { root.appendingPathComponent($0.lastPathComponent, isDirectory: true).standardizedFileURL }
    }
}

@Observable @MainActor
final class FolderTreeNode: Identifiable {
    let url: URL
    nonisolated let id: String
    var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }
    private(set) var children: [FolderTreeNode]?
    private(set) var isExpanded = false
    private(set) var isLoading = false
    private(set) var error: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var loadedAt: Date?

    init(url: URL) {
        self.url = url.standardizedFileURL
        self.id = url.standardizedFileURL.path
    }
    func toggle() {
        isExpanded.toggle()
        if isExpanded { loadIfNeeded() }
    }
    func loadIfNeeded() {
        if isLoading { return }
        if children != nil, let loadedAt, Date().timeIntervalSince(loadedAt) < 30 { return }
        reload()
    }
    func reload() {
        loadTask?.cancel(); revision = UUID()
        let token = revision, directory = url
        isLoading = true; error = nil
        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try FolderTreeScanner.children(of: directory) }
            do {
                let urls = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard let self, !Task.isCancelled, self.revision == token else { return }
                let previous = Dictionary(uniqueKeysWithValues: (self.children ?? []).map { ($0.id, $0) })
                let ids = Set(urls.map { $0.standardizedFileURL.path })
                for child in self.children ?? [] where !ids.contains(child.id) { child.cancel() }
                self.children = urls.map { previous[$0.standardizedFileURL.path] ?? FolderTreeNode(url: $0) }
                self.isLoading = false; self.loadedAt = Date()
            } catch {
                guard let self, !Task.isCancelled, self.revision == token else { return }
                self.isLoading = false; self.error = error.localizedDescription
            }
        }
    }
    func cancel() {
        loadTask?.cancel(); revision = UUID(); isLoading = false
        for child in children ?? [] { child.cancel() }
    }
}

struct FolderTreeRow: Identifiable {
    let node: FolderTreeNode
    let depth: Int
    var id: String { node.id }
}

@Observable @MainActor
final class FolderTreeBrowser {
    private(set) var root: FolderTreeNode?
    var rows: [FolderTreeRow] {
        guard let root else { return [] }
        var result: [FolderTreeRow] = []
        func append(_ node: FolderTreeNode, depth: Int) {
            result.append(FolderTreeRow(node: node, depth: depth))
            if node.isExpanded { for child in node.children ?? [] { append(child, depth: depth + 1) } }
        }
        append(root, depth: 0)
        return result
    }
    func open(_ url: URL) {
        root?.cancel()
        let node = FolderTreeNode(url: url); root = node; node.toggle()
    }
    func restore(_ path: String?) {
        guard let path else { root?.cancel(); root = nil; return }
        if root?.id != URL(fileURLWithPath: path).standardizedFileURL.path { open(URL(fileURLWithPath: path, isDirectory: true)) }
    }
    func refresh() {
        for row in rows where row.node.isExpanded { row.node.reload() }
    }
}
