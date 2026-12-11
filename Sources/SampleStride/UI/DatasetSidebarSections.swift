import AppKit
import SwiftUI

/// Explicit viewport heights avoid content-sized split views leaving unused window space.
struct DatasetSidebarSections<Tree: View, Sources: View, Settings: View, Samples: View>: View {
    let showsTree: Bool
    @ViewBuilder var tree: () -> Tree
    @ViewBuilder var sources: () -> Sources
    @ViewBuilder var settings: () -> Settings
    @ViewBuilder var samples: () -> Samples
    @AppStorage(DatasetSidebarSizing.key) private var savedSizing = Data()
    @State private var drag: DatasetSidebarResizeSession?
    @State private var liveSizing: DatasetSidebarSizing?

    private var sizing: DatasetSidebarSizing {
        liveSizing ?? ((try? JSONDecoder().decode(DatasetSidebarSizing.self, from: savedSizing)) ?? DatasetSidebarSizing())
    }

    var body: some View {
        GeometryReader { proxy in
            let fit = sizing.fitted(height: proxy.size.height, showsTree: showsTree)
            VStack(spacing: 0) {
                if showsTree {
                    tree().frame(height: fit.tree)
                    divider(section: .tree, fit: fit, height: proxy.size.height)
                }
                sources().frame(height: fit.sources)
                divider(section: .sources, fit: fit, height: proxy.size.height)
                ScrollView { settings().frame(maxWidth: .infinity, alignment: .topLeading) }
                    .frame(height: fit.settings)
                divider(section: .settings, fit: fit, height: proxy.size.height)
                samples().frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .coordinateSpace(name: "dataset-sidebar-resize")
        .transaction { if liveSizing != nil { $0.animation = nil; $0.disablesAnimations = true } }
        .onDisappear { commitSizing() }
    }

    private func commitSizing() {
        if let liveSizing, let data = try? JSONEncoder().encode(liveSizing) { savedSizing = data }
        liveSizing = nil; drag = nil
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
                    liveSizing = drag?.sizing(at: value.location.y, height: height, showsTree: showsTree)
                }
                .onEnded { _ in commitSizing() })
            .accessibilityLabel(L10n.string("dataset.sidebar.resize"))
            .accessibilityAdjustableAction { direction in
                let session = DatasetSidebarResizeSession(baseline: fit, originY: 0, section: section)
                let next = session.sizing(at: direction == .increment ? 20 : -20, height: height, showsTree: showsTree)
                if let data = try? JSONEncoder().encode(next) { savedSizing = data }
            }
    }
}
