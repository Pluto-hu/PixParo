import SwiftUI

struct DatasetOpenMenu: View {
    var browser: DatasetBrowser
    var body: some View {
        Menu {
            Button(L10n.string("dataset.open_sequential"), action: browser.openSequential)
            Button(L10n.string("dataset.open_auto"), action: browser.openAutomatic)
            Button(L10n.string("dataset.tree.open"), action: browser.showFolderBrowser)
            Button(L10n.string("dataset.open_manual"), action: browser.openManual)
            Button(L10n.string("dataset.open_list"), action: browser.openFileList)
        } label: {
            Label(L10n.string("dataset.open"), systemImage: "folder.badge.plus")
        }
    }
}

struct DatasetSidebar: View {
    var store: WorkspaceStore
    @Bindable var browser: DatasetBrowser
    @AppStorage("dataset.sidebar.treeExpanded") private var treeExpanded = true
    @State private var selection: String?
    @State private var sourceFrames: [UUID: CGRect] = [:]
    @State private var draggedSourceID: UUID?
    @State private var dragLocation: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.string("dataset.title")).font(.headline)
                Spacer()
                Button {
                    if browser.showsFolderTree { browser.showsFolderTree = false }
                    else { browser.showFolderBrowser() }
                } label: {
                    Image(systemName: "list.bullet.indent")
                        .foregroundStyle(browser.showsFolderTree ? Color.accentColor : Color.secondary)
                }.buttonStyle(.borderless).help(L10n.string("dataset.tree.open"))
                    .accessibilityLabel(L10n.string("dataset.tree.open"))
                DatasetOpenMenu(browser: browser).menuStyle(.borderlessButton).fixedSize()
            }
            .padding(12)
            Divider()
            WorkspacePresetsSection(store: store)
            Divider()
            if !browser.isActive && browser.showsFolderTree {
                SidebarSectionHeader(title: L10n.string("dataset.tree.title"), isExpanded: $treeExpanded)
                if treeExpanded {
                    FolderTreeView(browser: browser).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if !browser.isActive {
                ContentUnavailableView {
                    Label(L10n.string("dataset.empty_title"), systemImage: "folder")
                } description: {
                    Text(L10n.string("dataset.empty_description"))
                } actions: {
                    Button(L10n.string("dataset.open_auto"), action: browser.openAutomatic)
                    Button(L10n.string("dataset.tree.open"), action: browser.showFolderBrowser)
                }
            } else {
                DatasetSidebarSections(showsTree: browser.showsFolderTree,
                    sourcesTitle: L10n.string(browser.usesFolderBrowser ? "dataset.tree.comparisons" : "dataset.sources")) {
                    FolderTreeView(browser: browser)
                } sources: {
                    sourceSection
                } settings: {
                    settingsSection
                } samples: {
                    sampleSection
                }
            }
        }
        .onChange(of: browser.showsFolderTree) { _, visible in
            if visible { treeExpanded = true }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .frame(minWidth: 230, idealWidth: 250, maxWidth: 300, maxHeight: .infinity, alignment: .topLeading)
    }

    private var sampleSection: some View {
        VStack(spacing: 0) {
            TextField(L10n.string("dataset.search"), text: $browser.search)
                .textFieldStyle(.roundedBorder).padding(10)
            if browser.isScanning && browser.samples.isEmpty {
                ProgressView(L10n.string("dataset.scanning"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if browser.samples.isEmpty {
                Text(L10n.string(browser.activeSources.isEmpty ? "dataset.source.all_hidden" : "dataset.no_samples"))
                    .foregroundStyle(.secondary).padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(browser.filteredSamples) { sample in
                        HStack(spacing: 6) {
                            Text(sample.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            if !browser.isScanning, !browser.configuration.serial, sample.paths.count < browser.activeSources.count {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                    .help(L10n.string("dataset.incomplete"))
                            }
                        }
                        .tag(sample.id)
                        .help(sample.name)
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: selection) { _, value in
                    if let value, value != browser.current?.id { browser.select(value) }
                }
                .onChange(of: browser.current?.id, initial: true) { _, value in selection = value }
            }
            if browser.isScanning && !browser.samples.isEmpty {
                ProgressView(L10n.string("dataset.index_progress", browser.indexedSourceIDs.count, browser.activeSources.count))
                    .controlSize(.small).padding(8)
            }
            if !browser.issues.isEmpty {
                DisclosureGroup(L10n.string("dataset.issues", browser.issues.count)) {
                    ScrollView {
                        Text(browser.issues.joined(separator: "\n"))
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 100)
                }.padding(10)
            }
            Divider()
            HStack {
                Text(L10n.string("dataset.sample_count", browser.samples.count))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(action: browser.rescan) { Image(systemName: "arrow.clockwise") }
                    .help(L10n.string("dataset.refresh"))
                Button(action: browser.close) { Image(systemName: "xmark") }
                    .help(L10n.string("dataset.close"))
            }.buttonStyle(.borderless).padding(10)
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                if browser.usesFolderBrowser {
                    Text("\(browser.activeSources.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Button(action: browser.addSources) { Image(systemName: "plus") }
                        .help(L10n.string("dataset.add_sources"))
                }
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(browser.configuration.sources) { source in
                        HStack(spacing: 6) {
                            Toggle(L10n.string("dataset.source.visible"), isOn: Binding(
                                get: { browser.configuration.sources.first(where: { $0.id == source.id })?.isVisible ?? false },
                                set: { browser.setVisible(source, $0) }
                            )).toggleStyle(.checkbox).labelsHidden()
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.secondary).frame(width: 16, height: 28)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                                    .onChanged { value in
                                        draggedSourceID = source.id
                                        dragLocation = value.location
                                    }
                                    .onEnded { value in
                                        if let target = SourceReorderTarget.resolve(
                                            point: value.location, sourceID: source.id, frames: sourceFrames
                                        ) {
                                            browser.reorderSource(source.id, relativeTo: target.id, after: target.after)
                                        }
                                        draggedSourceID = nil
                                        dragLocation = nil
                                    })
                                .help(L10n.string("dataset.source.drag"))
                                .accessibilityLabel(L10n.string("dataset.source.drag"))
                            TextField(source.name, text: Binding(
                                get: { browser.configuration.sources.first(where: { $0.id == source.id })?.alias ?? "" },
                                set: { browser.setAlias(source, $0) }
                            ))
                            .textFieldStyle(.plain)
                            .help(L10n.string("dataset.source.alias"))
                            Spacer(minLength: 0)
                            Text(source.isVisible ? "\(browser.counts[source.id] ?? 0)" : "—")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button { browser.remove(source) } label: { Image(systemName: "minus.circle") }
                                .help(L10n.string("dataset.tree.remove"))
                            Menu {
                                Button(L10n.string("dataset.move_up")) { browser.move(source, offset: -1) }
                                Button(L10n.string("dataset.move_down")) { browser.move(source, offset: 1) }
                                if source.files == nil {
                                    Button(L10n.string("dataset.relocate")) { browser.relocate(source) }
                                }
                                Button(L10n.string("dataset.remove"), role: .destructive) { browser.remove(source) }
                            } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                        .frame(height: 28)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: SourceRowFramesKey.self,
                                value: [source.id: proxy.frame(in: .global)])
                        })
                        .overlay(alignment: .top) {
                            if insertionTarget?.id == source.id && insertionTarget?.after == false {
                                Rectangle().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if insertionTarget?.id == source.id && insertionTarget?.after == true {
                                Rectangle().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false)
                            }
                        }
                        .opacity(draggedSourceID == source.id ? 0.55 : 1)
                        .help(source.path)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .onPreferenceChange(SourceRowFramesKey.self) { sourceFrames = $0 }
        }.buttonStyle(.borderless).padding(12)
    }

    private var insertionTarget: SourceReorderTarget? {
        guard let id = draggedSourceID, let location = dragLocation else { return nil }
        return SourceReorderTarget.resolve(point: location, sourceID: id, frames: sourceFrames)
    }

    private func option<Value: Equatable>(_ keyPath: WritableKeyPath<DatasetConfiguration, Value>, rebuild: Bool = true) -> Binding<Value> {
        Binding(get: { browser.configuration[keyPath: keyPath] },
                set: { browser.updateOption(keyPath, to: $0, rebuild: rebuild) })
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L10n.string("dataset.matching"), selection: option(\.matching)) {
                ForEach(DatasetMatchMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .disabled(browser.configuration.serial)
            Toggle(L10n.string("dataset.recursive"), isOn: option(\.recursive))
            Toggle(L10n.string("dataset.ignore_extension"), isOn: option(\.ignoreExtension))
            Toggle(L10n.string("dataset.serial"), isOn: option(\.serial))
            Toggle(L10n.string("dataset.preserve_viewport"), isOn: option(\.preserveViewport, rebuild: false))
        }.font(.caption).toggleStyle(.checkbox).padding(12)
    }
}

struct DatasetNavigationBar: View {
    @Bindable var browser: DatasetBrowser
    var isLoading = false
    var displayedSampleName: String?
    @State private var page = "1"
    var body: some View {
        HStack(spacing: 12) {
            Button { browser.step(-1) } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(browser.position == 0)
                .help(L10n.string("dataset.previous"))
            Button(action: browser.togglePlayback) {
                Image(systemName: browser.isPlaying ? "pause.fill" : "play.fill")
            }.help(L10n.string("dataset.play")).disabled(browser.isScanning)
            Button { browser.step(1) } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(browser.position + 1 >= browser.samples.count)
                .help(L10n.string("dataset.next"))
            TextField("", text: $page)
                .frame(width: 48).multilineTextAlignment(.trailing)
                .onSubmit {
                    if let number = Int(page) { browser.go(to: number - 1) }
                    page = "\(browser.position + 1)"
                }
                .accessibilityLabel(L10n.string("dataset.page"))
            Text("/ \(browser.samples.count)").monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(browser.position) }, set: { browser.go(to: Int($0.rounded())) }), in: 0...Double(max(1, browser.samples.count - 1)), step: 1)
                .frame(minWidth: 80, maxWidth: 220)
                .disabled(browser.samples.count < 2)
                .accessibilityLabel(L10n.string("dataset.page"))
            Text((isLoading ? displayedSampleName : browser.current?.name) ?? L10n.string("dataset.no_samples"))
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength: 0)
            Text(L10n.string("dataset.interval")).foregroundStyle(.secondary)
            TextField("", value: $browser.configuration.interval, format: .number.precision(.fractionLength(1)))
                .frame(width: 45).accessibilityLabel(L10n.string("dataset.interval"))
                .onSubmit { browser.configuration.interval = min(max(browser.configuration.interval, 0.1), 60) }
            Text("s").foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .disabled(browser.samples.isEmpty)
        .onChange(of: browser.position, initial: true) { _, value in page = "\(value + 1)" }
    }
}

private struct SourceRowFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

/// Resolve against fixed screen coordinates so scrolling and nested controls cannot intercept a drop.
struct SourceReorderTarget: Equatable {
    let id: UUID
    let after: Bool

    static func resolve(point: CGPoint, sourceID: UUID, frames: [UUID: CGRect]) -> Self? {
        let candidates = frames.filter { $0.key != sourceID && !$0.value.isEmpty }
        guard !candidates.isEmpty else { return nil }
        let minX = candidates.values.map(\.minX).min() ?? 0
        let maxX = candidates.values.map(\.maxX).max() ?? 0
        // Cancel if released outside the sidebar horizontally.
        guard point.x >= minX - 12, point.x <= maxX + 12 else { return nil }
        guard let closest = candidates.min(by: {
            abs($0.value.midY - point.y) < abs($1.value.midY - point.y)
        }) else { return nil }
        return Self(id: closest.key, after: point.y >= closest.value.midY)
    }
}
