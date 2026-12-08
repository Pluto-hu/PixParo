import SwiftUI

struct DatasetImportView: View {
    @Bindable var draft: DatasetImportDraft
    var onApply: (DatasetCollection) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.string("dataset.collection.import_title")).font(.title2.weight(.semibold))
            HStack {
                Text(draft.rootPath).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(draft.rootPath)
                Spacer()
                Button(L10n.string("dataset.collection.change_root"), action: draft.chooseRoot)
            }
            Picker(L10n.string("dataset.collection.organization"), selection: $draft.organization) {
                ForEach(DatasetOrganization.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Text(draft.organization.example).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            Text(L10n.string("dataset.collection.confirm_structure")).font(.caption).foregroundStyle(.secondary)
            Divider()
            if draft.isScanning {
                ProgressView(L10n.string("dataset.collection.discovering"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = draft.error {
                VStack(alignment: .leading, spacing: 12) {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button(L10n.string("dataset.refresh"), action: draft.reload)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let collection = draft.collection {
                HStack {
                    Text(L10n.string("dataset.collection.selected_methods", draft.selectedCount)).font(.headline)
                    Spacer()
                    Text(L10n.string("dataset.collection.directory_preview")).font(.caption).foregroundStyle(.secondary)
                }
                if collection.methods.isEmpty || collection.datasets.isEmpty {
                    Text(L10n.string("dataset.collection.no_directories")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                            GridRow {
                                Text(L10n.string("dataset.collection.datasets")).fontWeight(.semibold).frame(width: 180, alignment: .leading)
                                ForEach(collection.methods) { method in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Toggle(method.name, isOn: Binding(get: {
                                            draft.collection?.methods.first { $0.id == method.id }?.enabled ?? false
                                        }, set: { draft.setMethod(method.id, enabled: $0) }))
                                        .toggleStyle(.checkbox)
                                        .disabled(!method.enabled && draft.selectedCount >= 6)
                                        HStack(spacing: 8) {
                                            Button { draft.moveMethod(method.id, offset: -1) } label: { Image(systemName: "arrow.left") }
                                            Button { draft.moveMethod(method.id, offset: 1) } label: { Image(systemName: "arrow.right") }
                                        }.buttonStyle(.borderless).font(.caption)
                                    }.frame(width: 140, alignment: .leading).help(method.path)
                                }
                            }
                            ForEach(collection.datasets) { dataset in
                                GridRow {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Toggle(dataset.name, isOn: Binding(get: {
                                            draft.collection?.datasets.first { $0.id == dataset.id }?.included ?? false
                                        }, set: { draft.includeDataset(dataset.id, included: $0) }))
                                        .toggleStyle(.checkbox)
                                        Text(L10n.string("dataset.collection.coverage", collection.coverage(of: dataset), draft.selectedCount))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.frame(width: 180, alignment: .leading)
                                    ForEach(collection.methods) { method in
                                        let state = collection.availability(of: dataset, method: method)
                                        Menu {
                                            Button(L10n.string("dataset.collection.map_folder")) { draft.mapFolder(datasetID: dataset.id, methodID: method.id) }
                                            if dataset.overrides[method.id] != nil {
                                                Button(L10n.string("dataset.collection.reset_mapping")) { draft.resetMapping(datasetID: dataset.id, methodID: method.id) }
                                            }
                                        } label: {
                                            Label(state.title, systemImage: state == .ready ? "checkmark.circle" : state == .offline ? "exclamationmark.triangle" : "minus.circle")
                                                .foregroundStyle(state == .ready ? .green : state == .offline ? .orange : .secondary)
                                        }.menuStyle(.borderlessButton).frame(width: 140)
                                            .help(dataset.path(for: method.id) ?? state.title)
                                    }
                                }
                            }
                        }.padding(4)
                    }
                }
                Text(L10n.string("dataset.collection.mapping_hint")).font(.caption).foregroundStyle(.secondary)
                if !collection.issues.isEmpty {
                    Text(collection.issues.joined(separator: "\n")).font(.caption).foregroundStyle(.orange).lineLimit(3)
                }
            }
            Divider()
            HStack {
                Text(L10n.string("dataset.collection.select_methods")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.string("dataset.collection.cancel")) { draft.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.string("dataset.collection.start")) {
                    guard let collection = draft.collection else { return }
                    onApply(collection); dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!draft.canApply)
            }
        }.padding(22).frame(minWidth: 720, idealWidth: 860, minHeight: 450, idealHeight: 560)
            .onDisappear { draft.cancel() }
    }
}
