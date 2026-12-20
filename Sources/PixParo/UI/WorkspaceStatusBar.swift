import SwiftUI

struct WorkspaceStatusBar: View {
    var store: WorkspaceStore

    private var scale: Binding<Double> {
        Binding(get: { store.presentation.scale }, set: { store.setPresentationScale($0) })
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(store.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button { store.setPresentationScale(store.presentation.scale - 0.01) } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel(L10n.string("toolbar.zoom_out"))
                .disabled(store.presentation.scale <= 0.25)

                Slider(value: scale, in: 0.25...3, step: 0.01)
                    .frame(width: 150)
                    .accessibilityLabel(L10n.string("dataset.layout.scale"))

                Button { store.setPresentationScale(store.presentation.scale + 0.01) } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(L10n.string("toolbar.zoom_in"))
                .disabled(store.presentation.scale >= 3)

                Text(store.presentation.scale, format: .percent.precision(.fractionLength(0...1)))
                    .monospacedDigit()
                    .frame(width: 60, alignment: .trailing)

                Button("100%", action: store.resetPresentationScale)
                    .help(L10n.string("dataset.layout.reset_scale"))
                    .accessibilityLabel(L10n.string("dataset.layout.reset_scale"))
            }
            .font(.caption)
            .controlSize(.small)
            .buttonStyle(.borderless)
            .help(L10n.string("dataset.layout.scale"))
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}
