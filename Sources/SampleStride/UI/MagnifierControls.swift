import SwiftUI
import AppKit

struct MagnifierControls: View {
    @Bindable var store: WorkspaceStore
    private func color(_ path: WritableKeyPath<MagnifierSettings, CaptionColor>) -> Binding<Color> {
        Binding(get: {
            let value = store.magnifier[keyPath: path]
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: {
            guard let rgb = NSColor($0).usingColorSpace(.sRGB) else { return }
            store.magnifier[keyPath: path] = CaptionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        })
    }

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
                if store.magnifier.placement == .below { Text(L10n.string("magnifier.auto")) }
                else { Text(String(format: "%g×", store.magnifier.factor)).monospacedDigit() }
            }
            Slider(value: $store.magnifier.factor, in: 1.25...16, step: 0.25)
                .accessibilityLabel(L10n.string("magnifier.factor"))
                .disabled(store.magnifier.placement == .below)
            ColorPicker(L10n.string("magnifier.sourceColor"), selection: color(\.sourceColor), supportsOpacity: false)
            Toggle(L10n.string("magnifier.showBorder"), isOn: $store.magnifier.showsBorder)
            ColorPicker(L10n.string("magnifier.borderColor"), selection: color(\.borderColor), supportsOpacity: false)
            Toggle(L10n.string("magnifier.showFactor"), isOn: $store.magnifier.showsFactor)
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
        NSGraphicsContext.current?.cgContext.clear(bounds)
        let visible = main.imageRect.intersection(CGRect(x: 0, y: 0, width: bounds.width, height: mainHeight))
        let frame = MagnifierGeometry.previewFrame(imageSize: CGSize(width: bounds.width, height: mainHeight), cropSize: CGSize(width: crop.width, height: crop.height), mainScale: main.scale, settings: spec.settings, visibleImageRect: visible)
            .offsetBy(dx: 0, dy: -mainHeight - 8)
        MagnifierRenderer.drawPreview(crop, frame: frame, mainScale: main.scale, settings: spec.settings)
    }
}
