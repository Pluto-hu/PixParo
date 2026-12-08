import SwiftUI
import UniformTypeIdentifiers

struct ImagePaneView: View {
    var store: WorkspaceStore
    var pane: ImagePaneState
    var imageHeight: CGFloat
    var magnifierHeight: CGFloat
    @Environment(\.colorScheme) private var colorScheme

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
                        },
                        allowsMagnifierSelection: store.magnifier.isEnabled,
                        magnifierSettings: store.magnifier.sanitized(),
                        magnifierRegions: store.magnifierRegions(for: pane),
                        onMagnifierRegionChange: { store.setMagnifierRegion($0, from: pane.id) },
                        selectedMagnifierID: store.selectedMagnifierRegionID,
                        onSelectMagnifier: { store.selectMagnifierRegion($0, from: pane.id) },
                        onEditMagnifier: { store.updateMagnifierRect($0, from: pane.id, rect: $1) },
                        onMoveMagnifier: { store.moveMagnifierPreview($0, from: pane.id, origin: $1) },
                        onDeleteMagnifier: store.deleteSelectedMagnifierRegion,
                        onExitMagnifier: { store.magnifier.isEnabled = false },
                        onGeometryChange: { previous, resolved in
                            guard pane.loadedImage?.url == loadedImage.url else { return }
                            store.updateViewportGeometry(from: pane.id, previous: previous, resolved: resolved)
                        }
                    )
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: imageHeight)
            .background(Color(nsColor: .black))

            if magnifierHeight > 0 {
                Group {
                    if let image = store.displayCGImage(for: pane) {
                        MagnifiedRegionView(image: image, viewport: pane.viewport, specs: store.magnifierRegions(for: pane), mainHeight: imageHeight, sizing: store.presentation.sizing,
                            onSelect: { store.selectMagnifierRegion($0, from: pane.id) }, onDelete: store.deleteSelectedMagnifierRegion,
                            onEscape: { store.magnifier.isEnabled = false })
                    } else { Color.clear }
                }
                .frame(height: magnifierHeight - 8)
                .padding(.top, 8)
            }

            if store.presentation.showCaptions {
                Text(pane.title)
                    .font(Font(store.presentation.captionFont))
                    .foregroundStyle(captionColor)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                    .frame(height: PresentationSettings.captionHeight)
                    .background(Color(nsColor: .textBackgroundColor))
                    .help(pane.title)
                    .onTapGesture { store.selectPane(pane.id) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(Rectangle())
        .overlay {
            if store.isSelected(pane) {
                Rectangle().strokeBorder(Color.blue, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
            store.loadDroppedItemProviders(providers, into: pane.id)
        }
    }

    private var captionColor: Color {
        let color = store.presentation.captionColor(dark: colorScheme == .dark)
        return Color(red: color.red, green: color.green, blue: color.blue)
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
                if store.dataset.isActive {
                    Button(L10n.string("dataset.refresh"), action: store.dataset.rescan)
                }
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
