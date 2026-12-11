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
    @State private var dragStart: Double?

    private var sizing: DatasetSidebarSizing {
        (try? JSONDecoder().decode(DatasetSidebarSizing.self, from: savedSizing)) ?? DatasetSidebarSizing()
    }

    var body: some View {
        GeometryReader { proxy in
            let fit = sizing.fitted(height: proxy.size.height, showsTree: showsTree)
            VStack(spacing: 0) {
                if showsTree {
                    tree().frame(height: fit.tree)
                    divider(keyPath: \.tree, current: fit.tree)
                }
                sources().frame(height: fit.sources)
                divider(keyPath: \.sources, current: fit.sources)
                ScrollView { settings().frame(maxWidth: .infinity, alignment: .topLeading) }
                    .frame(height: fit.settings)
                divider(keyPath: \.settings, current: fit.settings)
                samples().frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }

    private func divider(keyPath: WritableKeyPath<DatasetSidebarSizing, Double>, current: Double) -> some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
            .frame(height: 7).frame(maxWidth: .infinity).contentShape(Rectangle())
            .onHover { hovering in
                if hovering { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStart == nil { dragStart = current }
                    var next = sizing
                    next[keyPath: keyPath] = max(0, (dragStart ?? current) + value.translation.height)
                    if let data = try? JSONEncoder().encode(next) { savedSizing = data }
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityLabel(L10n.string("dataset.sidebar.resize"))
            .accessibilityAdjustableAction { direction in
                var next = sizing
                next[keyPath: keyPath] = max(0, current + (direction == .increment ? 20 : -20))
                if let data = try? JSONEncoder().encode(next) { savedSizing = data }
            }
    }
}
