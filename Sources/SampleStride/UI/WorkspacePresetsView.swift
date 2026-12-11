import SwiftUI

struct WorkspacePresetsButton: View {
    var store: WorkspaceStore
    @State private var isPresented = false
    @State private var name = ""

    var body: some View {
        Button { isPresented.toggle() } label: { Image(systemName: "square.stack") }
            .buttonStyle(.borderless)
            .help(L10n.string("workspace.presets"))
            .accessibilityLabel(L10n.string("workspace.presets"))
            .popover(isPresented: $isPresented, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.string("workspace.presets")).font(.headline)
                    Text(L10n.string("workspace.preset.description")).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField(L10n.string("workspace.preset.name"), text: $name)
                            .textFieldStyle(.roundedBorder).onSubmit(save)
                        Button(L10n.string("workspace.preset.save"), action: save)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Divider()
                    if store.workspacePresets.isEmpty {
                        Text(L10n.string("workspace.preset.empty")).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(store.workspacePresets) { preset in
                                    HStack {
                                        Button {
                                            store.openWorkspacePreset(preset); isPresented = false
                                        } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Label(preset.name, systemImage: "folder").lineLimit(1)
                                                Text(L10n.string("workspace.preset.sources", preset.document.dataset?.sources.count ?? 0))
                                                    .font(.caption).foregroundStyle(.secondary)
                                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                        }.buttonStyle(.plain).help(L10n.string("workspace.preset.open"))
                                        Menu {
                                            Button(L10n.string("workspace.preset.update")) { store.updateWorkspacePreset(preset) }
                                            Button(L10n.string("workspace.preset.delete"), role: .destructive) { store.deleteWorkspacePreset(preset) }
                                        } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                                    }.padding(.vertical, 4)
                                }
                            }
                        }.frame(maxHeight: 280)
                    }
                }.padding(16).frame(width: 330)
            }
    }
    private func save() {
        store.saveWorkspacePreset(name: name); name = ""
    }
}
