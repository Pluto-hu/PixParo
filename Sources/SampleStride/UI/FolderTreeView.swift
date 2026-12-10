import SwiftUI

/// Embedded in the main sidebar. Only root selection uses the system picker.
struct FolderTreeView: View {
    var browser: DatasetBrowser
    @State private var rootPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.string("dataset.tree.title")).font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: browser.chooseFolderBrowserRoot) { Image(systemName: "folder") }
                    .help(L10n.string("dataset.tree.choose_root"))
                Button(action: browser.folderTree.refresh) { Image(systemName: "arrow.clockwise") }
                    .disabled(browser.folderTree.root == nil).help(L10n.string("dataset.tree.refresh"))
                Button { browser.showsFolderTree = false } label: { Image(systemName: "xmark") }
                    .help(L10n.string("dataset.tree.hide"))
            }.buttonStyle(.borderless)
            HStack(spacing: 5) {
                TextField(L10n.string("dataset.tree.path"), text: $rootPath)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { browser.setFolderBrowserRoot(rootPath) }
                Button { browser.setFolderBrowserRoot(rootPath) } label: { Image(systemName: "arrow.right.circle") }
                    .buttonStyle(.borderless).disabled(rootPath.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help(L10n.string("dataset.tree.open_root"))
            }
            if browser.folderTree.root != nil {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(browser.folderTree.rows) { row in
                            FolderTreeNodeView(browser: browser, node: row.node, depth: row.depth)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(L10n.string("dataset.tree.start_hint")).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(12)
        .onAppear { rootPath = browser.configuration.folderBrowserRoot ?? "" }
        .onChange(of: browser.configuration.folderBrowserRoot) { _, path in rootPath = path ?? "" }
    }
}

private struct FolderTreeNodeView: View {
    var browser: DatasetBrowser
    var node: FolderTreeNode
    let depth: Int
    private var isAdded: Bool { browser.source(forFolder: node.url) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Button(action: node.toggle) {
                    Image(systemName: node.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2).frame(width: 12, height: 22)
                }.buttonStyle(.plain)
                    .accessibilityLabel(L10n.string(node.isExpanded ? "dataset.tree.collapse" : "dataset.tree.expand", node.name))
                Image(systemName: node.isExpanded ? "folder.fill" : "folder").foregroundStyle(.secondary)
                Text(node.name).lineLimit(1).truncationMode(.middle).contentShape(Rectangle()).onTapGesture { node.toggle() }
                Spacer(minLength: 2)
                Button { browser.toggleComparisonFolder(node.url) } label: {
                    Image(systemName: isAdded ? "minus.circle.fill" : "plus.circle")
                        .foregroundStyle(isAdded ? Color.accentColor : Color.secondary)
                }.buttonStyle(.borderless)
                    .disabled(!isAdded && browser.activeSources.count >= 6)
                    .help(L10n.string(isAdded ? "dataset.tree.remove" : "dataset.tree.add"))
                    .accessibilityLabel(L10n.string(isAdded ? "dataset.tree.remove" : "dataset.tree.add") + " " + node.name)
            }
            .padding(.vertical, 2)
            .background(isAdded ? Color.accentColor.opacity(0.08) : Color.clear)
            .help(node.url.path)
            .contextMenu {
                Button(L10n.string(isAdded ? "dataset.tree.remove" : "dataset.tree.add")) { browser.toggleComparisonFolder(node.url) }
                    .disabled(!isAdded && browser.activeSources.count >= 6)
                Button(L10n.string("dataset.tree.refresh"), action: node.reload)
            }
            if node.isExpanded {
                if node.isLoading {
                    ProgressView().controlSize(.small).padding(.leading, 20)
                } else if let error = node.error {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(error).font(.caption).foregroundStyle(.orange).lineLimit(3).help(error)
                        Button(L10n.string("dataset.tree.retry"), action: node.reload).buttonStyle(.borderless)
                    }.padding(.leading, 20)
                } else if node.children?.isEmpty == true {
                    Text(L10n.string("dataset.tree.no_children")).font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                }
            }
        }.padding(.leading, CGFloat(min(depth, 10)) * 12)
    }
}
