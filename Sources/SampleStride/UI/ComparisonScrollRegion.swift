import AppKit
import SwiftUI

/// Observes only this comparison viewport; it never covers or intercepts clicks.
/// Command-scroll is consumed before SwiftUI's enclosing ScrollView can scroll.
struct ComparisonScrollRegion: NSViewRepresentable {
    var onLayoutZoom: (CGFloat) -> Void

    func makeNSView(context: Context) -> CommandScrollRegion { CommandScrollRegion() }
    func updateNSView(_ view: CommandScrollRegion, context: Context) { view.onLayoutZoom = onLayoutZoom }
    static func dismantleNSView(_ view: CommandScrollRegion, coordinator: ()) {
        view.stopMonitoring()
        view.onLayoutZoom = { _ in }
    }
}

final class CommandScrollRegion: NSView {
    var onLayoutZoom: (CGFloat) -> Void = { _ in }
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) == nil }
            return consumed ? nil : event
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window,
              event.modifierFlags.contains(.command),
              visibleRect.contains(convert(event.locationInWindow, from: nil)),
              let root = window.contentView else { return event }
        // Momentum belongs to the preceding scroll, not a new zoom gesture.
        guard event.momentumPhase.isEmpty else { return nil }
        let point = root.convert(event.locationInWindow, from: nil)
        if let canvas = Self.imageCanvas(at: point, in: root) {
            let local = canvas.convert(point, from: root)
            canvas.commandScroll(at: local, deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
        } else {
            onLayoutZoom(WheelZoom.factor(deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, target: .layout))
        }
        return nil
    }

    /// Check actual image pixels, not the rectangular pane: letterbox space,
    /// captions, gaps and unused cells belong to the layout zoom gesture.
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
