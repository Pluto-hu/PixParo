import Sparkle
import SwiftUI
import os.log

@main
struct SampleStrideApp: App {
    @State private var workspaceStore = WorkspaceStore()
    @State private var settingsController: AppSettingsController
    private let updaterController: SPUStandardUpdaterController?

    init() {
        let settingsController = AppSettingsController(updater: nil)
        _settingsController = State(initialValue: settingsController)

        // SampleStride has no update feed yet. Never use the upstream application's updater.
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty else {
            self.updaterController = nil
            return
        }
        let updaterController = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.updaterController = updaterController

        let updater: SPUUpdater?
        do {
            try updaterController.updater.start()
            updater = updaterController.updater
        } catch {
            Logger.updater.warning("Sparkle updater failed to start: \(error.localizedDescription, privacy: .public)")
            updater = nil
        }

        settingsController.attachUpdater(updater)
    }

    var body: some Scene {
        WindowGroup("SampleStride") {
            ContentView(store: workspaceStore, settingsController: settingsController)
                .frame(minWidth: 1200, maxWidth: .infinity, minHeight: 760, maxHeight: .infinity, alignment: .topLeading)
                .preferredColorScheme(settingsController.colorScheme)
                .environment(\.locale, settingsController.locale)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Language / 语言") {
                Picker(L10n.string("settings.language"), selection: $settingsController.language) {
                    ForEach(AppLanguage.quickChoices) { language in
                        Text(language.selectionTitle).tag(language)
                    }
                }
            }
            CommandMenu(L10n.string("dataset.title")) {
                Button(L10n.string("dataset.open_sequential"), action: workspaceStore.dataset.openSequential)
                Button(L10n.string("dataset.open_auto"), action: workspaceStore.dataset.openAutomatic)
                    .keyboardShortcut("o", modifiers: [.command, .option])
                Button(L10n.string("dataset.open_manual"), action: workspaceStore.dataset.openManual)
                Button(L10n.string("dataset.open_list"), action: workspaceStore.dataset.openFileList)
                Divider()
                Menu(L10n.string("workspace.presets")) {
                    ForEach(workspaceStore.workspacePresets) { preset in
                        Button(preset.name) { workspaceStore.openWorkspacePreset(preset) }
                    }
                }.disabled(workspaceStore.workspacePresets.isEmpty)
                Divider()
                Button(L10n.string("dataset.previous")) { workspaceStore.dataset.step(-1) }
                    .disabled(!workspaceStore.dataset.isActive || workspaceStore.dataset.position == 0)
                Button(L10n.string("dataset.next")) { workspaceStore.dataset.step(1) }
                    .disabled(!workspaceStore.dataset.isActive || workspaceStore.dataset.position + 1 >= workspaceStore.dataset.samples.count)
                Button(L10n.string("dataset.play"), action: workspaceStore.dataset.togglePlayback)
                    .disabled(!workspaceStore.dataset.isActive || workspaceStore.dataset.samples.isEmpty)
                Button(L10n.string("dataset.pause"), action: workspaceStore.dataset.stop)
                    .keyboardShortcut(.escape, modifiers: [])
                    .disabled(!workspaceStore.dataset.isPlaying)
                Button(L10n.string("dataset.refresh"), action: workspaceStore.dataset.rescan)
                    .disabled(!workspaceStore.dataset.isActive)
                Button(L10n.string("dataset.close"), action: workspaceStore.dataset.close)
                    .disabled(!workspaceStore.dataset.isActive)
            }
            CommandGroup(after: .saveItem) {
                Button(L10n.string("toolbar.save_session"), action: workspaceStore.saveSessionToFile)
                    .keyboardShortcut("s", modifiers: [.command, .shift])

                Button(L10n.string("toolbar.open_session"), action: workspaceStore.openSessionFromFile)
                    .keyboardShortcut("o", modifiers: [.command, .shift])

                Button(L10n.string("toolbar.export_comparison"), action: workspaceStore.exportComparisonToFile)
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }

            CommandGroup(after: .sidebar) {
                Button(
                    workspaceStore.showInspector
                        ? L10n.string("toolbar.hide_inspector")
                        : L10n.string("toolbar.show_inspector"),
                    action: workspaceStore.toggleInspector
                )
                .keyboardShortcut("i", modifiers: [.command, .option])
            }

            CommandGroup(after: .appInfo) {
                if settingsController.canManageAutoUpdate {
                    Button(L10n.string("settings.check_updates"), action: settingsController.checkForUpdates)
                        .disabled(!settingsController.canCheckForUpdates)
                }
            }
        }
    }
}

private extension Logger {
    static let updater = Logger(subsystem: "com.samplestride.app", category: "updater")
}
