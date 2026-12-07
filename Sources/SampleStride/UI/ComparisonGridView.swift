import SwiftUI

struct ComparisonGridView: View {
    var store: WorkspaceStore

    var body: some View {
        GeometryReader { proxy in
            let geometry = store.presentationGeometry(viewportWidth: proxy.size.width)
            let page = min(store.layoutPage, geometry.pageCount - 1)
            VStack(spacing: 0) {
                if geometry.pageCount > 1 {
                    HStack {
                        Text(L10n.string("dataset.layout.source_page", page + 1, geometry.pageCount))
                        Spacer()
                        Button { store.layoutPage = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                            .disabled(page == 0)
                        Button { store.layoutPage = min(geometry.pageCount - 1, page + 1) } label: { Image(systemName: "chevron.right") }
                            .disabled(page + 1 >= geometry.pageCount)
                    }.font(.caption).padding(8)
                }
                ScrollView([.horizontal, .vertical]) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(geometry.cellSize.width), spacing: geometry.horizontalGap, alignment: .top), count: geometry.columns), alignment: .leading, spacing: geometry.verticalGap) {
                        ForEach(Array(store.visiblePanes[geometry.range(page: page, paneCount: store.visiblePanes.count)])) { pane in
                            ImagePaneView(store: store, pane: pane)
                                .frame(width: geometry.cellSize.width, height: geometry.cellSize.height)
                        }
                    }
                    .frame(width: geometry.canvasSize.width, height: geometry.canvasSize.height, alignment: .topLeading)
                    .overlay {
                        if store.isWipeCompareActive, geometry.pageCount == 1 {
                            WipeDividerOverlay(store: store)
                                .padding(.bottom, geometry.captionHeight)
                        }
                    }
                    .frame(minWidth: proxy.size.width, minHeight: max(0, proxy.size.height - (geometry.pageCount > 1 ? 32 : 0)), alignment: .topLeading)
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .background(ComparisonScrollRegion(onLayoutZoom: store.scalePresentation))
            }
            .overlay(alignment: .top) {
                if store.isDatasetLoading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L10n.string("dataset.loading_sample", store.dataset.current?.name ?? "…"))
                        if let name = store.displayedSampleName {
                            Text(L10n.string("dataset.still_displaying", name)).foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(8)
                }
            }
            .onAppear { store.updateComparisonCanvasSize(proxy.size) }
            .onChange(of: proxy.size) { _, size in store.updateComparisonCanvasSize(size) }
        }
    }
}
