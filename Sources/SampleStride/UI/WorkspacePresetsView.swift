import SwiftUI

/// Both preset entry points share this list: one load row and one trailing actions button per preset.
struct WorkspacePresetsButton: View {
    var store: WorkspaceStore
    var showsTitle = false
    var allowsSaving = true
    @State private var isPresented = false
    @State private var name = ""
    @State private var renamingID: UUID?
    @State private var renameName = ""
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        Button { isPresented.toggle() } label: {
            if showsTitle {
                HStack(spacing: 6) {
                    Text(L10n.string("presets.load_label"))
                    Image(systemName: "chevron.down").font(.caption2)
                }
            } else { Image(systemName: "square.stack") }
        }
        .buttonStyle(.borderless)
        .help(L10n.string("workspace.presets"))
        .accessibilityLabel(L10n.string("workspace.presets"))
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.string("workspace.presets")).font(.headline)
                if allowsSaving {
                    HStack {
                        TextField(L10n.string("workspace.preset.name"), text: $name)
                            .textFieldStyle(.roundedBorder).onSubmit(save)
                        Button(L10n.string("workspace.preset.save"), action: save)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Divider()
                }
                if store.workspacePresets.isEmpty {
                    Text(L10n.string("workspace.preset.empty")).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(store.workspacePresets) { preset in
                                presetRow(preset)
                            }
                        }
                    }.frame(maxHeight: 280)
                }
            }.padding(16).frame(width: 330)
        }
    }

    @ViewBuilder private func presetRow(_ preset: SavedWorkspacePreset) -> some View {
        HStack(spacing: 8) {
            if renamingID == preset.id {
                TextField(L10n.string("workspace.preset.name"), text: $renameName)
                    .textFieldStyle(.roundedBorder)
                    .focused($isRenameFocused)
                    .onAppear { isRenameFocused = true }
                    .onSubmit { commitRename(preset) }
                    .onExitCommand { renamingID = nil }
                Button { commitRename(preset) } label: { Image(systemName: "checkmark") }
                    .disabled(renameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(L10n.string("workspace.preset.rename_save"))
                    .accessibilityLabel(L10n.string("workspace.preset.rename_save"))
                Button { renamingID = nil } label: { Image(systemName: "xmark") }
                    .help(L10n.string("workspace.preset.rename_cancel"))
                    .accessibilityLabel(L10n.string("workspace.preset.rename_cancel"))
            } else {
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
                    Button(L10n.string("workspace.preset.rename")) {
                        renameName = preset.name; renamingID = preset.id
                    }
                    Button(L10n.string("workspace.preset.update")) { store.updateWorkspacePreset(preset) }
                    Divider()
                    Button(L10n.string("workspace.preset.delete"), role: .destructive) { store.deleteWorkspacePreset(preset) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.string("workspace.preset.manage", preset.name))
                .accessibilityLabel(L10n.string("workspace.preset.manage", preset.name))
            }
        }.buttonStyle(.borderless).padding(.vertical, 4)
    }

    private func commitRename(_ preset: SavedWorkspacePreset) {
        let trimmed = renameName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.renameWorkspacePreset(preset, name: trimmed)
        renamingID = nil
    }

    private func save() {
        store.saveWorkspacePreset(name: name); name = ""
    }
}
