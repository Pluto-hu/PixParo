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
                ComparisonScrollContainer(
                    documentSize: CGSize(width: max(geometry.canvasSize.width, proxy.size.width),
                                         height: max(geometry.canvasSize.height, proxy.size.height - (geometry.pageCount > 1 ? 32 : 0))),
                    onLayoutZoom: store.scalePresentation,
                    onCanvasClick: { store.handleCanvasClick(at: $0, toggling: $1) },
                    onMarqueeSelection: store.selectPanes
                ) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(geometry.cellSize.width), spacing: geometry.horizontalGap, alignment: .top), count: geometry.columns), alignment: .leading, spacing: geometry.verticalGap) {
                        ForEach(Array(store.visiblePanes[geometry.range(page: page, paneCount: store.visiblePanes.count)])) { pane in
                            ImagePaneView(store: store, pane: pane, imageHeight: geometry.imageSize.height, magnifierHeight: geometry.magnifierHeight)
                                .frame(width: geometry.cellSize.width, height: geometry.cellSize.height)
                        }
                    }
                    .frame(width: geometry.canvasSize.width, height: geometry.canvasSize.height, alignment: .topLeading)
                    .overlay {
                        if store.isWipeCompareActive, geometry.pageCount == 1 {
                            WipeDividerOverlay(store: store)
                                .padding(.bottom, geometry.captionHeight + geometry.magnifierHeight)
                        }
                    }
                    .frame(minWidth: proxy.size.width, minHeight: max(0, proxy.size.height - (geometry.pageCount > 1 ? 32 : 0)), alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .overlay(alignment: .top) {
                if store.isDatasetLoading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L10n.string("dataset.loading_sample", store.dataset.current?.name ?? "…"))
                        if store.dataset.current != nil {
                            Text(L10n.string("dataset.page_progress", store.datasetPageCompleted, store.datasetPageTotal)).foregroundStyle(.secondary)
                        } else { Text(L10n.string("dataset.scanning")).foregroundStyle(.secondary) }
                    }
                    .font(.callout).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(8)
                }
            }
            .overlay {
                if store.dataset.isActive && store.dataset.activeSources.isEmpty {
                    Text(L10n.string("dataset.source.all_hidden"))
                        .foregroundStyle(.secondary).padding()
                }
            }
            .onAppear { store.updateComparisonCanvasSize(proxy.size) }
            .onChange(of: proxy.size) { _, size in store.updateComparisonCanvasSize(size) }
        }
    }
}
