import SwiftUI

struct ContentView: View {
    var store: WorkspaceStore
    var settingsController: AppSettingsController
    @State private var showingAdvancedSettings = false

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceToolbar(
                store: store,
                settingsController: settingsController,
                onOpenAdvancedSettings: { showingAdvancedSettings = true }
            )
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            WorkspaceColumns(showSidebar: store.dataset.showSidebar, showInspector: store.showInspector) {
                DatasetSidebar(store: store, browser: store.dataset)
            } canvas: {
                ComparisonGridView(store: store)
            } inspector: {
                InspectorView(store: store)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            Divider()
            if store.dataset.isActive {
                DatasetNavigationBar(browser: store.dataset, isLoading: store.isDatasetLoading, displayedSampleName: store.displayedSampleName)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            WorkspaceStatusBar(store: store)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(settingsController.language.rawValue)
        .onChange(of: settingsController.language) { _, _ in store.refreshLocalizedStatus() }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            store.flushWorkspaceState()
        }
        .onDisappear { store.flushWorkspaceState() }
        .task {
            store.tryOpenLastSessionOnLaunch()
        }
        .alert(L10n.string("dataset.error"), isPresented: Binding(
            get: { store.dataset.errorMessage != nil },
            set: { if !$0 { store.dataset.errorMessage = nil } }
        )) {
            Button("OK") { store.dataset.errorMessage = nil }
        } message: {
            Text(store.dataset.errorMessage ?? "")
        }
        .sheet(isPresented: $showingAdvancedSettings) {
            AdvancedSettingsView(settingsController: settingsController)
        }
    }
}

private struct AdvancedSettingsView: View {
    @Bindable var settingsController: AppSettingsController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            L10n.text("settings.title")
                .font(.title2.weight(.semibold))

            Form {
                Picker(L10n.string("settings.appearance"), selection: $settingsController.theme) {
                    ForEach(AppTheme.allCases) { theme in
                        L10n.text(theme.titleKey).tag(theme)
                    }
                }

                Picker(L10n.string("settings.language"), selection: $settingsController.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.selectionTitle).tag(language)
                    }
                }

                Toggle(
                    L10n.string("settings.autoupdate"),
                    isOn: Binding(
                        get: { settingsController.autoUpdateEnabled },
                        set: { settingsController.setAutoUpdateEnabled($0) }
                    )
                )
                .disabled(!settingsController.canManageAutoUpdate)

                Toggle(
                    L10n.string("workspace.restore_fallback"),
                    isOn: Binding(
                        get: { LaunchWorkspacePreferences.openLastSessionOnLaunch },
                        set: { LaunchWorkspacePreferences.openLastSessionOnLaunch = $0 }
                    )
                )

                HStack {
                    L10n.text("settings.manual_update")
                    Spacer()
                    Button(L10n.string("settings.check_updates"), action: settingsController.checkForUpdates)
                        .disabled(!settingsController.canCheckForUpdates)
                }

                HStack {
                    L10n.text("settings.software_version")
                    Spacer()
                    Text(L10n.string("settings.version", AppVersion.marketingVersion, AppVersion.buildNumber))
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 6) {
                Text(settingsController.canManageAutoUpdate
                    ? L10n.string("settings.footer.available")
                    : L10n.string("settings.footer.unavailable"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer()
                Button(L10n.string("common.done")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
