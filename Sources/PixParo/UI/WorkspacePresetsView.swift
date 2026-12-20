import SwiftUI

struct WorkspacePresetsSection: View {
    var store: WorkspaceStore
    @AppStorage("workspace.presetsExpanded") private var isExpanded = true
    @State private var isNaming = false
    @State private var name = ""
    @State private var renamingID: UUID?
    @State private var renameName = ""
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                SidebarSectionHeader(title: L10n.string("workspace.presets"), isExpanded: $isExpanded)
                actionIcon("plus", label: L10n.string("workspace.preset.save")) {
                    name = ""
                    isExpanded = true
                    isNaming = true
                }
                .padding(.trailing, 8)
            }
            if isExpanded {
                if isNaming {
                    HStack(spacing: 4) {
                        TextField(L10n.string("workspace.preset.name"), text: $name)
                            .onSubmit(save)
                        actionIcon("checkmark", label: L10n.string("workspace.preset.save"), action: save)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        actionIcon("xmark", label: L10n.string("workspace.preset.rename_cancel")) { isNaming = false }
                    }.padding(.horizontal, 8).padding(.vertical, 4)
                }
                if store.workspacePresets.isEmpty && store.savedPresets.isEmpty {
                    Text(L10n.string("workspace.preset.empty"))
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(store.workspacePresets) { preset in presetRow(preset) }
                            if !store.savedPresets.isEmpty {
                                Text(L10n.string("workspace.preset.parameters_only"))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 26)
                                ForEach(store.savedPresets) { preset in
                                    HStack(spacing: 4) {
                                        Button { store.loadPreset(preset) } label: {
                                            Text(preset.name).lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                        actionIcon("trash", label: L10n.string("workspace.preset.delete")) { store.deletePreset(preset) }
                                    }.frame(height: 28)
                                }
                            }
                        }.padding(.horizontal, 10)
                    }.frame(height: min(140, CGFloat(store.workspacePresets.count + store.savedPresets.count) * 28
                        + (store.savedPresets.isEmpty ? 0 : 26)))
                }
            }
        }
        .onChange(of: isExpanded) { _, expanded in
            if !expanded { renamingID = nil; isNaming = false }
        }
    }

    @ViewBuilder private func presetRow(_ preset: SavedWorkspacePreset) -> some View {
        HStack(spacing: 4) {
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
                Button { store.openWorkspacePreset(preset) } label: {
                    Text(preset.name).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(preset.name)
                actionIcon("pencil", label: L10n.string("workspace.preset.rename")) {
                    renameName = preset.name
                    renamingID = preset.id
                }
                actionIcon("arrow.clockwise", label: L10n.string("workspace.preset.update")) {
                    store.updateWorkspacePreset(preset)
                }
                actionIcon("trash", label: L10n.string("workspace.preset.delete")) {
                    store.deleteWorkspacePreset(preset)
                }
            }
        }.buttonStyle(.borderless).frame(height: 28)
    }

    private func commitRename(_ preset: SavedWorkspacePreset) {
        let trimmed = renameName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.renameWorkspacePreset(preset, name: trimmed)
        renamingID = nil
    }

    private func actionIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.saveWorkspacePreset(name: name)
        isNaming = false
    }
}
