import AppKit
import SwiftUI
import Testing
@testable import SampleStride

private struct ColumnFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

@MainActor private final class MeasuredColumns {
    var frames: [String: CGRect] = [:]
}

private struct MeasuredColumn: View {
    let name: String
    var body: some View {
        // A deliberately short ideal height reproduces the original failure mode.
        Text(name).frame(height: 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ColumnFrames.self, value: [name: proxy.frame(in: .named("workspace"))])
            })
    }
}

@Test @MainActor func workspaceColumnsUseEntireHeightAtLaunchAndAfterResize() async throws {
    let measurements = MeasuredColumns()
    let content = WorkspaceColumns(showSidebar: true, showInspector: true) {
        MeasuredColumn(name: "sidebar")
    } canvas: {
        MeasuredColumn(name: "canvas")
    } inspector: {
        MeasuredColumn(name: "inspector")
    }
    .coordinateSpace(name: "workspace")
    .onPreferenceChange(ColumnFrames.self) { frames in
        Task { @MainActor in measurements.frames = frames }
    }
    let host = NSHostingView(rootView: content)
    for size in [CGSize(width: 1200, height: 660), CGSize(width: 1800, height: 1000), CGSize(width: 1200, height: 660)] {
        measurements.frames = [:]
        host.setFrameSize(size)
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if measurements.frames.count == 3, measurements.frames.values.allSatisfy({ abs($0.height - size.height) < 1 }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(measurements.frames.count == 3)
        for name in ["sidebar", "canvas", "inspector"] {
            let frame = try #require(measurements.frames[name])
            #expect(abs(frame.minY) < 1, "\(name) must begin immediately below the toolbar")
            #expect(abs(frame.height - size.height) < 1, "\(name) must reach the status bar")
        }
        #expect(abs(try #require(measurements.frames["sidebar"]).minX) < 1)
        #expect(abs(try #require(measurements.frames["inspector"]).maxX - size.width) < 1)
    }
}

@Test @MainActor func workspaceCanvasFillsWidthAndHeightWhenSidebarsAreHidden() async throws {
    let measurements = MeasuredColumns()
    let content = WorkspaceColumns(showSidebar: false, showInspector: false) {
        MeasuredColumn(name: "sidebar")
    } canvas: {
        MeasuredColumn(name: "canvas")
    } inspector: {
        MeasuredColumn(name: "inspector")
    }
    .coordinateSpace(name: "workspace")
    .onPreferenceChange(ColumnFrames.self) { frames in
        Task { @MainActor in measurements.frames = frames }
    }
    let host = NSHostingView(rootView: content)
    host.setFrameSize(CGSize(width: 1500, height: 900))
    for _ in 0..<100 {
        host.layoutSubtreeIfNeeded()
        if measurements.frames["canvas"] != nil { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(measurements.frames.count == 1)
    let canvas = try #require(measurements.frames["canvas"])
    #expect(canvas == CGRect(x: 0, y: 0, width: 1500, height: 900))
}
