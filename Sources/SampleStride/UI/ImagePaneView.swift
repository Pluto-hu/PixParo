import SwiftUI
import UniformTypeIdentifiers

struct ImagePaneView: View {
    var store: WorkspaceStore
    var pane: ImagePaneState

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let loadedImage = pane.loadedImage {
                    ImageCanvasView(
                        loadedImage: loadedImage,
                        displayCGImage: store.displayCGImage(for: pane) ?? loadedImage.cgImage,
                        viewport: pane.viewport,
                        highlightRect: store.highlightRect,
                        showCropOverlay: store.showsCropOverlay(for: pane),
                        cropRectNormalized: store.cropRectNormalized,
                        allowsCropEditing: store.allowsCropEditing(for: pane),
                        locksCropAspect: store.adjustments.geometry.aspectLock,
                        onViewportChange: { viewport in
                            guard pane.loadedImage?.url == loadedImage.url else { return }
                            store.updateViewport(from: pane.id, viewport: viewport)
                        },
                        onSelect: { store.selectPane(pane.id) },
                        onCropRectChange: { rect in
                            store.setCropRectNormalized(rect)
                        },
                        sizing: store.presentation.sizing,
                        onImageCursorMove: { point in
                            Task { @MainActor in
                                guard pane.loadedImage?.url == loadedImage.url else { return }
                                store.updatePixelReadout(normalizedPoint: point, from: pane.id)
                            }
                        }
                    )
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .black))

            if store.presentation.showCaptions {
                Text(pane.title)
                    .font(Font(store.presentation.captionFont))
                    .foregroundStyle(Color(red: store.presentation.textColor.red, green: store.presentation.textColor.green, blue: store.presentation.textColor.blue))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                    .frame(height: PresentationSettings.captionHeight)
                    .background(Color.white)
                    .help(pane.title)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(Rectangle())
        .overlay(
            Rectangle()
                .stroke(
                    store.isSelected(pane) ? Color.accentColor : Color.secondary.opacity(0.25),
                    lineWidth: store.isSelected(pane) ? 2 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectPane(pane.id)
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
            store.loadDroppedItemProviders(providers, into: pane.id)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)

            Text(pane.title)
                .font(.title3.weight(.semibold))

            if pane.loadState == .loading {
                ProgressView()
            } else {
                Text(pane.loadState == .empty ? L10n.string("pane.empty_description") : pane.loadState.label)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 260)
                if !store.dataset.isActive {
                    Button(L10n.string("pane.load_image"), systemImage: "plus") {
                        store.openImages(replacing: pane.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
        .background(Color(nsColor: .black))
        .environment(\.colorScheme, .dark)
    }

}
