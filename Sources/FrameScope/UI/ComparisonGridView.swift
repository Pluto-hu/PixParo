import SwiftUI

struct ComparisonGridView: View {
    var store: WorkspaceStore

    private let paneSpacing: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ScrollView {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(minimum: 80), spacing: paneSpacing, alignment: .top),
                            count: min(store.layout.columnCount, max(1, store.visiblePanes.count))
                        ),
                        alignment: .center,
                        spacing: paneSpacing
                    ) {
                        ForEach(store.visiblePanes) { pane in
                            ImagePaneView(store: store, pane: pane)
                                .frame(
                                    height: idealPaneHeight(in: proxy.size, layout: store.layout)
                                )
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))

                if store.isWipeCompareActive {
                    WipeDividerOverlay(store: store)
                }
            }
            .onAppear {
                store.updateComparisonCanvasSize(proxy.size)
            }
            .onChange(of: proxy.size) { _, newSize in
                store.updateComparisonCanvasSize(newSize)
            }
        }
    }

    private func idealPaneHeight(in size: CGSize, layout: ComparisonLayout) -> CGFloat {
        let rowCount = CGFloat((store.visiblePanes.count + min(layout.columnCount, max(1, store.visiblePanes.count)) - 1) / min(layout.columnCount, max(1, store.visiblePanes.count)))
        let totalSpacing = max(0, rowCount - 1) * paneSpacing
        return max(260, (size.height - totalSpacing) / rowCount)
    }
}
