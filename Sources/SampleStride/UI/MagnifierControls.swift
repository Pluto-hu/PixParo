import SwiftUI
import AppKit

struct MagnifierControls: View {
    @Bindable var store: WorkspaceStore
    private func color(_ path: WritableKeyPath<MagnifierSettings, CaptionColor>) -> Binding<Color> {
        Binding(get: {
            let value = store.editingMagnifierSettings[keyPath: path]
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: {
            guard let rgb = NSColor($0).usingColorSpace(.sRGB) else { return }
            var settings = store.editingMagnifierSettings
            settings[keyPath: path] = CaptionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            store.setEditingMagnifierSettings(settings)
        })
    }

    private func setting<Value>(_ path: WritableKeyPath<MagnifierSettings, Value>) -> Binding<Value> {
        Binding(get: { store.editingMagnifierSettings[keyPath: path] }, set: {
            var settings = store.editingMagnifierSettings
            settings[keyPath: path] = $0
            store.setEditingMagnifierSettings(settings)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("magnifier.title")).font(.headline)
            Toggle(L10n.string("magnifier.enabled"), isOn: $store.magnifier.isEnabled)
            Picker(L10n.string("magnifier.mode"), selection: $store.magnifier.multipleRegions) {
                Text(L10n.string("magnifier.single")).tag(false)
                Text(L10n.string("magnifier.multiple")).tag(true)
            }.pickerStyle(.segmented)
            Picker(L10n.string("magnifier.placement"), selection: $store.magnifier.placement) {
                ForEach(MagnifierSettings.Placement.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            HStack {
                Text(store.selectedMagnifierRegion.map { L10n.string("magnifier.current", $0.number) } ?? L10n.string("magnifier.defaults"))
                Spacer()
                if store.selectedMagnifierRegion != nil {
                    Button(L10n.string("magnifier.defaults")) { store.selectMagnifierRegion(nil) }
                }
            }.font(.caption)
            HStack {
                Text(L10n.string("magnifier.factor"))
                Spacer()
                if store.magnifier.placement == .below { Text(L10n.string("magnifier.auto")) }
                else { Text(String(format: "%g×", store.editingMagnifierSettings.factor)).monospacedDigit() }
            }
            Slider(value: setting(\.factor), in: 1.25...16, step: 0.25)
                .accessibilityLabel(L10n.string("magnifier.factor"))
                .disabled(store.magnifier.placement == .below)
            ColorPicker(L10n.string("magnifier.sourceColor"), selection: color(\.sourceColor), supportsOpacity: false)
            Toggle(L10n.string("magnifier.showBorder"), isOn: setting(\.showsBorder))
            ColorPicker(L10n.string("magnifier.borderColor"), selection: color(\.borderColor), supportsOpacity: false)
            Toggle(L10n.string("magnifier.showFactor"), isOn: setting(\.showsFactor))
            Text(L10n.string(store.magnifier.multipleRegions ? "magnifier.multiHint" : "magnifier.singleHint")).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 330)
    }
}

struct MagnifiedRegionView: NSViewRepresentable {
    let image: CGImage
    let viewport: ViewportState
    let specs: [MagnifierRegion]
    let mainHeight: CGFloat
    let sizing: ImageSizing
    var onSelect: (UUID) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var onEscape: () -> Void = {}

    func makeNSView(context: Context) -> MagnifiedRegionSurface { MagnifiedRegionSurface() }
    func updateNSView(_ view: MagnifiedRegionSurface, context: Context) {
        view.configure(image: image, viewport: viewport, specs: specs, mainHeight: mainHeight, sizing: sizing)
        view.onSelect = onSelect; view.onDelete = onDelete; view.onEscape = onEscape
    }
}

final class MagnifiedRegionSurface: NSView {
    private var source: CGImage?
    private let cache = MagnifierCropCache()
    private var specs: [MagnifierRegion] = []
    private var viewport = ViewportState()
    private var mainHeight: CGFloat = 1
    private var sizing: ImageSizing = .fit
    var onSelect: (UUID) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var onEscape: () -> Void = {}
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func configure(image: CGImage, viewport: ViewportState, specs: [MagnifierRegion], mainHeight: CGFloat, sizing: ImageSizing) {
        source = image; self.specs = specs; self.viewport = viewport; self.mainHeight = mainHeight; self.sizing = sizing
        cache.retainRegions(specs)
        needsDisplay = true
    }
    private var main: ImageViewportGeometry {
        ImageViewportGeometry(imageSize: CGSize(width: source?.width ?? 1, height: source?.height ?? 1), containerSize: CGSize(width: bounds.width, height: mainHeight), viewport: viewport, sizing: sizing)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        guard let source else { return }
        let geometry = main
        for (spec, frame) in zip(specs, MagnifierGeometry.frames(regions: specs, viewport: geometry)) {
            guard let crop = cache.crop(source, spec: spec, rotation: viewport.rotationQuarterTurns) else { continue }
            MagnifierRenderer.drawPreview(crop, frame: frame.offsetBy(dx: 0, dy: -mainHeight - 8), mainScale: geometry.scale, settings: spec.settings, number: spec.settings.multipleRegions ? spec.number : nil)
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for (spec, frame) in zip(specs, MagnifierGeometry.frames(regions: specs, viewport: main)) {
            if frame.offsetBy(dx: 0, dy: -mainHeight - 8).contains(point) {
                window?.makeFirstResponder(self); onSelect(spec.id); return
            }
        }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete() }
        else if event.keyCode == 53 { onEscape() }
        else { super.keyDown(with: event) }
    }
}
