import SwiftUI

struct DatasetOpenMenu: View {
    var browser: DatasetBrowser
    var body: some View {
        Menu {
            Button(L10n.string("dataset.open_sequential"), action: browser.openSequential)
            Button(L10n.string("dataset.open_auto"), action: browser.openAutomatic)
            Button(L10n.string("dataset.open_manual"), action: browser.openManual)
            Button(L10n.string("dataset.open_list"), action: browser.openFileList)
        } label: {
            Label(L10n.string("dataset.open"), systemImage: "folder.badge.plus")
        }
    }
}

struct DatasetSidebar: View {
    @Bindable var browser: DatasetBrowser
    @State private var selection: String?
    @State private var settingsExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.string("dataset.title")).font(.headline)
                Spacer()
                DatasetOpenMenu(browser: browser).menuStyle(.borderlessButton).fixedSize()
            }
            .padding(12)
            Divider()
            if !browser.isActive {
                ContentUnavailableView {
                    Label(L10n.string("dataset.empty_title"), systemImage: "folder")
                } description: {
                    Text(L10n.string("dataset.empty_description"))
                } actions: {
                    Button(L10n.string("dataset.open_auto"), action: browser.openAutomatic)
                }
            } else {
                if browser.configuration.collection != nil {
                    datasetSection
                    Divider()
                }
                sourceSection
                Divider()
                DisclosureGroup(L10n.string("dataset.collection.browse_settings"), isExpanded: $settingsExpanded) {
                    settingsSection
                }.padding(.horizontal, 12).padding(.vertical, 8)
                if browser.referenceUnavailable {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L10n.string("dataset.collection.reference_unavailable"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Button(L10n.string("dataset.collection.reference")) { settingsExpanded = true }.buttonStyle(.borderless)
                    }.font(.caption).padding(.horizontal, 12)
                }
                Divider()
                TextField(L10n.string("dataset.search"), text: $browser.search)
                    .textFieldStyle(.roundedBorder).padding(10)
                if browser.isScanning {
                    ProgressView(L10n.string("dataset.scanning"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if browser.samples.isEmpty {
                    Text(browser.configuration.collection != nil && browser.configuration.selectedDatasetID == nil
                        ? L10n.string("dataset.collection.no_matching_datasets") : L10n.string("dataset.no_samples"))
                        .foregroundStyle(.secondary).padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $selection) {
                        ForEach(browser.filteredSamples) { sample in
                            HStack(spacing: 6) {
                                Text(sample.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 2)
                                if !browser.configuration.serial, sample.paths.count < browser.configuration.sources.count {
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
        .background(Color(nsColor: .controlBackgroundColor))
        .frame(minWidth: 230, idealWidth: 250, maxWidth: 300, maxHeight: .infinity, alignment: .topLeading)
    }

    private var datasetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.string("dataset.collection.datasets")).font(.subheadline.weight(.semibold))
                Spacer()
                Button(L10n.string("dataset.collection.manage"), action: browser.manageCollection).buttonStyle(.borderless)
            }
            TextField(L10n.string("dataset.collection.search_datasets"), text: $browser.datasetSearch).textFieldStyle(.roundedBorder)
            Toggle(L10n.string("dataset.collection.common_only"), isOn: Binding(
                get: { browser.configuration.commonDatasetsOnly ?? false }, set: { browser.setCommonDatasetsOnly($0) }))
                .toggleStyle(.checkbox).font(.caption)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(browser.visibleDatasets) { group in
                        Button { browser.selectDataset(group.id) } label: {
                            HStack {
                                Text(group.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text("\(browser.configuration.collection?.coverage(of: group) ?? 0)/\(browser.configuration.sources.count)")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }.padding(.horizontal, 8).padding(.vertical, 5)
                                .background(browser.configuration.selectedDatasetID == group.id ? Color.accentColor.opacity(0.16) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain).help(group.name).disabled(browser.isDiscoveringCollection)
                    }
                }
            }.frame(minHeight: 36, maxHeight: 120)
            if let notice = browser.transitionNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12)
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.string(browser.configuration.collection == nil ? "dataset.sources" : "dataset.collection.methods"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: browser.addSources) { Image(systemName: "plus") }
                    .help(L10n.string("dataset.add_sources"))
                    .disabled(browser.configuration.collection == nil && browser.configuration.sources.count >= 6)
            }
            if let collection = browser.configuration.collection {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(collection.methods) { method in
                            HStack(spacing: 6) {
                                Toggle(method.name, isOn: Binding(get: {
                                    browser.configuration.collection?.methods.first { $0.id == method.id }?.enabled ?? false
                                }, set: { browser.setMethodEnabled(method.id, enabled: $0) }))
                                    .toggleStyle(.checkbox).lineLimit(1)
                                    .disabled(method.enabled ? collection.selectedMethods.count <= 1 : collection.selectedMethods.count >= 6)
                                Spacer(minLength: 0)
                                if method.enabled {
                                    let state = browser.sourceAvailability[method.id]
                                    if state == .missingDataset || state == .offline {
                                        Image(systemName: state == .offline ? "exclamationmark.triangle" : "minus.circle")
                                            .foregroundStyle(.orange).help(state?.title ?? "")
                                    } else {
                                        Text(browser.isScanning ? "…" : "\(browser.counts[method.id] ?? 0)")
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }
                                Menu {
                                    Button(L10n.string("dataset.move_up")) { browser.move(DatasetSource(id: method.id, name: method.name, path: method.path), offset: -1) }
                                    Button(L10n.string("dataset.move_down")) { browser.move(DatasetSource(id: method.id, name: method.name, path: method.path), offset: 1) }
                                    Button(L10n.string("dataset.collection.map_folder")) { browser.mapCurrentFolder(method.id) }
                                } label: { Image(systemName: "ellipsis") }
                                    .menuStyle(.borderlessButton).fixedSize()
                            }.help(method.path)
                        }
                    }.padding(.vertical, 2)
                }.frame(height: CGFloat(min(collection.methods.count, 6)) * 27)
            } else {
                ForEach(browser.configuration.sources) { source in
                    HStack(spacing: 6) {
                        Image(systemName: source.files == nil ? "folder" : "list.bullet").foregroundStyle(.secondary)
                        Text(source.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text("\(browser.counts[source.id] ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Menu {
                            Button(L10n.string("dataset.move_up")) { browser.move(source, offset: -1) }
                            Button(L10n.string("dataset.move_down")) { browser.move(source, offset: 1) }
                            if source.files == nil { Button(L10n.string("dataset.relocate")) { browser.relocate(source) } }
                            Button(L10n.string("dataset.remove"), role: .destructive) { browser.remove(source) }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).fixedSize()
                    }.help(source.path)
                }
            }
        }.buttonStyle(.borderless).padding(12)
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L10n.string("dataset.matching"), selection: $browser.configuration.matching) {
                ForEach(DatasetMatchMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .disabled(browser.configuration.serial)
            .onChange(of: browser.configuration.matching) { browser.reindexCurrent() }
            if browser.configuration.matching == .reference, !browser.configuration.sources.isEmpty {
                Picker(L10n.string("dataset.collection.reference"), selection: Binding(
                    get: { browser.configuration.referenceSourceID ?? browser.configuration.sources[0].id },
                    set: { browser.configuration.referenceSourceID = $0; browser.reindexCurrent() })) {
                    ForEach(browser.configuration.sources) { Text($0.name).tag($0.id) }
                }
            }
            if browser.configuration.collection != nil && browser.configuration.matching == .intersection {
                Text(L10n.string("dataset.collection.intersection_hint")).foregroundStyle(.secondary)
            }
            Toggle(L10n.string("dataset.recursive"), isOn: $browser.configuration.recursive)
                .onChange(of: browser.configuration.recursive) { browser.reindexCurrent() }
            Toggle(L10n.string("dataset.ignore_extension"), isOn: $browser.configuration.ignoreExtension)
                .onChange(of: browser.configuration.ignoreExtension) { browser.reindexCurrent() }
            if browser.configuration.collection == nil {
                Toggle(L10n.string("dataset.serial"), isOn: $browser.configuration.serial)
                    .onChange(of: browser.configuration.serial) { browser.rescan() }
            }
            Toggle(L10n.string("dataset.preserve_viewport"), isOn: $browser.configuration.preserveViewport)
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
            if let name = browser.selectedDatasetName {
                Text(name).fontWeight(.semibold).lineLimit(1).frame(maxWidth: 140).help(name)
                Divider().frame(height: 18)
            }
            Button { browser.step(-1) } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(browser.position == 0)
                .help(L10n.string("dataset.previous"))
            Button(action: browser.togglePlayback) {
                Image(systemName: browser.isPlaying ? "pause.fill" : "play.fill")
            }.help(L10n.string("dataset.play"))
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
        .disabled(browser.isScanning || browser.samples.isEmpty)
        .onChange(of: browser.position, initial: true) { _, value in page = "\(value + 1)" }
    }
}
