import AppKit
import SwiftUI

/// Explicit viewport heights avoid content-sized split views leaving unused window space.
struct DatasetSidebarSections<Tree: View, Sources: View, Settings: View, Samples: View>: View {
    let showsTree: Bool
    var sourcesTitle = ""
    @AppStorage("dataset.sidebar.treeExpanded") private var treeExpanded = true
    @AppStorage("dataset.sidebar.sourcesExpanded") private var sourcesExpanded = true
    @AppStorage("dataset.sidebar.settingsExpanded") private var settingsExpanded = true
    @AppStorage("dataset.sidebar.samplesExpanded") private var samplesExpanded = true
    @ViewBuilder var tree: () -> Tree
    @ViewBuilder var sources: () -> Sources
    @ViewBuilder var settings: () -> Settings
    @ViewBuilder var samples: () -> Samples
    @AppStorage(DatasetSidebarSizing.key) private var savedSizing = Data()
    @State private var drag: DatasetSidebarResizeSession?
    @State private var liveSizing: DatasetSidebarSizing?

    private var storedSizing: DatasetSidebarSizing {
        (try? JSONDecoder().decode(DatasetSidebarSizing.self, from: savedSizing)) ?? DatasetSidebarSizing()
    }
    private var showTreeBody: Bool { showsTree && treeExpanded }
    private var showSourcesBody: Bool { sourcesExpanded }
    private var showSettingsBody: Bool { settingsExpanded }
    private var showSamplesBody: Bool { samplesExpanded }

    var body: some View {
        GeometryReader { proxy in
            let headerHeight = SidebarSectionHeader.height * (showsTree ? 4 : 3)
            let height = max(0, proxy.size.height - headerHeight)
            let fit = (liveSizing ?? storedSizing).fitted(height: height, showsTree: showTreeBody,
                showsSources: showSourcesBody, showsSettings: showSettingsBody, showsSamples: showSamplesBody)
            VStack(spacing: 0) {
                if showsTree {
                    SidebarSectionHeader(title: L10n.string("dataset.tree.title"), isExpanded: $treeExpanded)
                    if showTreeBody {
                        tree().frame(height: fit.tree).clipped()
                        divider(section: .tree, fit: fit, height: height)
                    }
                }
                SidebarSectionHeader(title: sourcesTitle, isExpanded: $sourcesExpanded)
                if showSourcesBody {
                    sources().frame(height: fit.sources).clipped()
                    divider(section: .sources, fit: fit, height: height)
                }
                SidebarSectionHeader(title: L10n.string("dataset.tree.matching"), isExpanded: $settingsExpanded)
                if showSettingsBody {
                    ScrollView { settings().frame(maxWidth: .infinity, alignment: .topLeading) }
                        .frame(height: fit.settings)
                    divider(section: .settings, fit: fit, height: height)
                }
                SidebarSectionHeader(title: L10n.string("dataset.sidebar.samples"), isExpanded: $samplesExpanded)
                if showSamplesBody {
                    samples().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .coordinateSpace(name: "dataset-sidebar-resize")
        .transaction { if liveSizing != nil { $0.animation = nil; $0.disablesAnimations = true } }
        .onDisappear { commitSizing() }
    }

    private func commitSizing() {
        if let liveSizing { saveSizing(liveSizing) }
        liveSizing = nil; drag = nil
    }

    private func saveSizing(_ fitted: DatasetSidebarSizing) {
        var next = storedSizing
        if showTreeBody { next.tree = fitted.tree }
        if showSourcesBody { next.sources = fitted.sources }
        if showSettingsBody { next.settings = fitted.settings }
        if let data = try? JSONEncoder().encode(next) { savedSizing = data }
    }

    private func divider(section: DatasetSidebarResizeSession.Section, fit: DatasetSidebarSizing, height: Double) -> some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
            .frame(height: 7).frame(maxWidth: .infinity).contentShape(Rectangle())
            .onHover { hovering in
                if hovering || drag != nil { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("dataset-sidebar-resize"))
                .onChanged { value in
                    if drag == nil { drag = DatasetSidebarResizeSession(baseline: fit, originY: value.startLocation.y, section: section) }
                    liveSizing = drag?.sizing(at: value.location.y, height: height, showsTree: showTreeBody,
                        showsSources: showSourcesBody, showsSettings: showSettingsBody, showsSamples: showSamplesBody)
                }
                .onEnded { _ in commitSizing() })
            .accessibilityLabel(L10n.string("dataset.sidebar.resize"))
            .accessibilityAdjustableAction { direction in
                let session = DatasetSidebarResizeSession(baseline: fit, originY: 0, section: section)
                let next = session.sizing(at: direction == .increment ? 20 : -20, height: height, showsTree: showTreeBody,
                        showsSources: showSourcesBody, showsSettings: showSettingsBody, showsSamples: showSamplesBody)
                saveSizing(next)
            }
    }
}


struct SidebarSectionHeader: View {
    static let height: CGFloat = 26
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2).frame(width: 12)
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Divider().allowsHitTesting(false) }
        .accessibilityValue(L10n.string(isExpanded ? "dataset.sidebar.expanded" : "dataset.sidebar.collapsed"))
    }
}
