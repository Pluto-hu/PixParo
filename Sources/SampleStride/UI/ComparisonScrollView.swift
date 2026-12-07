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

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installMagnificationGesture()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installMagnificationGesture()
    }

    private func installMagnificationGesture() {
        // Mouse utilities may translate Command-wheel into a native pinch.
        // A recognizer receives those gesture events before NSHostingView does.
        // Disable the scroll view's built-in magnifier; it otherwise competes
        // with this recognizer even though we zoom the grid rather than a document.
        gestureRecognizers.compactMap { $0 as? NSMagnificationGestureRecognizer }.forEach { $0.isEnabled = false }
        let gesture = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnification(_:)))
        gesture.delaysMagnificationEvents = true
        addGestureRecognizer(gesture)
    }

    @objc private func handleMagnification(_ gesture: NSMagnificationGestureRecognizer) {
        guard let documentView, gesture.state == .began || gesture.state == .changed || gesture.state == .ended else { return }
        let delta = gesture.magnification
        gesture.magnification = 0
        magnify(at: gesture.location(in: documentView), magnification: delta)
    }

    override func magnify(with event: NSEvent) {
        guard let documentView else { return }
        magnify(at: documentView.convert(event.locationInWindow, from: nil), magnification: event.magnification)
    }

    func magnify(at documentPoint: CGPoint, magnification: CGFloat) {
        guard let documentView else { return }
        if let canvas = Self.imageCanvas(at: documentPoint, in: documentView) {
            canvas.magnifyImage(at: canvas.convert(documentPoint, from: documentView), magnification: magnification)
        } else {
            onLayoutZoom(WheelZoom.magnificationFactor(magnification, target: .layout))
        }
    }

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
