import AppKit
import SwiftUI

/// A real scroll view owns both the image document and its unused viewport.
/// Blank-space wheel events follow the responder chain into this container.
struct ComparisonScrollContainer<Content: View>: NSViewRepresentable {
    let documentSize: CGSize
    let onLayoutZoom: (CGFloat) -> Void
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> ComparisonScrollView {
        let scroll = ComparisonScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = true
        scroll.backgroundColor = .windowBackgroundColor
        let host = ComparisonDocumentView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        scroll.documentView = host
        return scroll
    }

    func updateNSView(_ scroll: ComparisonScrollView, context: Context) {
        guard let host = scroll.documentView as? ComparisonDocumentView else { return }
        scroll.onLayoutZoom = onLayoutZoom
        scroll.documentSize = documentSize
        host.rootView = AnyView(content()
            .frame(width: documentSize.width, height: documentSize.height, alignment: .topLeading)
            .environment(\.locale, context.environment.locale)
            .environment(\.colorScheme, context.environment.colorScheme))
        scroll.resizeDocument()
    }

    static func dismantleNSView(_ scroll: ComparisonScrollView, coordinator: ()) {
        scroll.onLayoutZoom = { _ in }
        scroll.documentView = nil
    }
}

typealias ComparisonDocumentView = NSHostingView<AnyView>

final class ComparisonScrollView: NSScrollView {
    var onLayoutZoom: (CGFloat) -> Void = { _ in }
    var documentSize: CGSize = .zero

    override func layout() {
        super.layout()
        resizeDocument()
    }

    func resizeDocument() {
        guard let documentView else { return }
        let size = CGSize(width: max(documentSize.width, contentSize.width),
                          height: max(documentSize.height, contentSize.height))
        if documentView.frame.size != size { documentView.setFrameSize(size) }
        let constrained = contentView.constrainBoundsRect(contentView.bounds)
        if contentView.bounds.origin != constrained.origin { contentView.setBoundsOrigin(constrained.origin) }
        reflectScrolledClipView(contentView)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command), let documentView else {
            super.scrollWheel(with: event)
            return
        }
        guard event.momentumPhase.isEmpty else { return }
        commandScroll(at: documentView.convert(event.locationInWindow, from: nil),
                      deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
    }

    func commandScroll(at documentPoint: CGPoint, deltaY: CGFloat, precise: Bool) {
        guard let documentView else { return }
        if let canvas = Self.imageCanvas(at: documentPoint, in: documentView) {
            canvas.commandScroll(at: canvas.convert(documentPoint, from: documentView), deltaY: deltaY, precise: precise)
        } else {
            onLayoutZoom(WheelZoom.factor(deltaY: deltaY, precise: precise, target: .layout))
        }
    }

    static func imageCanvas(at point: CGPoint, in root: NSView) -> ComparisonCanvasSurface? {
        for child in root.subviews.reversed() where !child.isHiddenOrHasHiddenAncestor {
            let local = child.convert(point, from: root)
            if let canvas = child as? ComparisonCanvasSurface,
               canvas.visibleRect.contains(local), canvas.containsImage(at: local) { return canvas }
            if let canvas = imageCanvas(at: local, in: child) { return canvas }
        }
        return nil
    }
}
