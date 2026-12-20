import AppKit
import SwiftUI

struct PresentationControls: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.colorScheme) private var colorScheme
    var section: Section
    @State private var hexColor = "#000000"
    enum Section { case layout, spacing, caption }

    private var color: Binding<Color> {
        Binding(get: {
            let value = store.presentation.captionColor(dark: colorScheme == .dark)
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
            store.presentation.setCaptionColor(CaptionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch section {
            case .layout: layoutControls
            case .spacing: spacingControls
            case .caption: captionControls
            }
        }.padding(18).frame(width: 310)
    }

    private var layoutControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("dataset.layout.title")).font(.headline)
            Toggle(L10n.string("dataset.layout.custom"), isOn: $store.presentation.customGrid)
            Stepper(L10n.string("dataset.layout.rows", store.presentation.rows), value: $store.presentation.rows, in: 1...6)
                .disabled(!store.presentation.customGrid)
            Stepper(L10n.string("dataset.layout.columns", store.presentation.columns), value: $store.presentation.columns, in: 1...6)
                .disabled(!store.presentation.customGrid)
            Text(L10n.string("dataset.layout.paging_hint")).font(.caption).foregroundStyle(.secondary)
            Picker(L10n.string("dataset.layout.sizing"), selection: $store.presentation.sizing) {
                ForEach(ImageSizing.allCases) { sizing in Text(sizing.title).tag(sizing) }
            }
        }
    }

    private var spacingControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("dataset.layout.spacing")).font(.headline)
            valueSlider("dataset.layout.horizontal", value: $store.presentation.horizontalGap, range: 0...100)
            valueSlider("dataset.layout.vertical", value: $store.presentation.verticalGap, range: 0...100)
            Button(L10n.string("dataset.layout.no_gaps")) {
                store.presentation.horizontalGap = 0; store.presentation.verticalGap = 0
            }
        }
    }

    private var captionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("dataset.layout.captions")).font(.headline)
            Toggle(L10n.string("dataset.layout.show_captions"), isOn: $store.presentation.showCaptions)
            Picker(L10n.string("dataset.layout.font"), selection: $store.presentation.fontFamily) {
                Text(L10n.string("dataset.layout.system_font")).tag("System")
                ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { Text($0).tag($0) }
            }
            valueSlider("dataset.layout.font_size", value: $store.presentation.fontSize, range: 8...36)
            ColorPicker(L10n.string("dataset.layout.font_color"), selection: color, supportsOpacity: false)
            HStack {
                Text("HEX")
                TextField("#000000", text: $hexColor)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let value = CaptionColor(hex: hexColor) { store.presentation.setCaptionColor(value) }
                        hexColor = store.presentation.textColor.hex
                    }
                    .accessibilityLabel(L10n.string("dataset.layout.hex_color"))
            }
            .onAppear { hexColor = store.presentation.captionColor(dark: colorScheme == .dark).hex }
            .onChange(of: store.presentation.textColor) { _, value in hexColor = value.hex }
            Text(L10n.string("dataset.layout.caption_hint")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func valueSlider(_ key: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(L10n.string(key)); Spacer(); Text("\(Int(value.wrappedValue))").monospacedDigit() }
            Slider(value: value, in: range, step: 1).accessibilityLabel(L10n.string(key))
        }
    }
}
