import SwiftUI
import AppKit

struct MagnifierControls: View {
    @Bindable var store: WorkspaceStore
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("magnifier.title")).font(.headline)
            Toggle(L10n.string("magnifier.enabled"), isOn: $store.magnifier.isEnabled)
            Picker(L10n.string("magnifier.placement"), selection: $store.magnifier.placement) {
                ForEach(MagnifierSettings.Placement.allCases) { Text($0.title).tag($0) }
            }
            HStack {
                Text(L10n.string("magnifier.factor"))
                Spacer()
                Text(String(format: "%g×", store.magnifier.factor)).monospacedDigit()
            }
            Slider(value: $store.magnifier.factor, in: 1.25...16, step: 0.25)
                .accessibilityLabel(L10n.string("magnifier.factor"))
            Button(L10n.string("magnifier.clear"), action: store.clearMagnifierRegions)
            Text(L10n.string("magnifier.hint")).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 300)
    }
}

struct MagnifiedRegionView: NSViewRepresentable {
    let image: CGImage
    let viewport: ViewportState
    let spec: MagnifierRegion
    let mainHeight: CGFloat
    let sizing: ImageSizing

    func makeNSView(context: Context) -> MagnifiedRegionSurface { MagnifiedRegionSurface() }
    func updateNSView(_ view: MagnifiedRegionSurface, context: Context) {
        view.configure(image: image, viewport: viewport, spec: spec, mainHeight: mainHeight, sizing: sizing)
    }
}

final class MagnifiedRegionSurface: NSView {
    private var source: CGImage?
    private var crop: CGImage?
    private var spec: MagnifierRegion?
    private var viewport = ViewportState()
    private var mainHeight: CGFloat = 1
    private var sizing: ImageSizing = .fit
    override var isFlipped: Bool { true }

    func configure(image: CGImage, viewport: ViewportState, spec: MagnifierRegion, mainHeight: CGFloat, sizing: ImageSizing) {
        if source !== image || self.spec?.rect != spec.rect || self.viewport.rotationQuarterTurns != viewport.rotationQuarterTurns {
            crop = MagnifierRenderer.crop(image, region: spec.rect, rotation: viewport.rotationQuarterTurns)
        }
        source = image; self.spec = spec; self.viewport = viewport; self.mainHeight = mainHeight; self.sizing = sizing
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let source, let crop, let spec else { return }
        let main = ImageViewportGeometry(imageSize: CGSize(width: source.width, height: source.height), containerSize: CGSize(width: bounds.width, height: mainHeight), viewport: viewport, sizing: sizing)
        MagnifierRenderer.drawPreview(crop, frame: bounds, mainScale: main.scale, settings: spec.settings)
    }
}
