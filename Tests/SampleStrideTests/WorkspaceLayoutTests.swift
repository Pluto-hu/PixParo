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

@Test func sidebarSectionSizesFitTheViewportAndReserveSamples() {
    for height in [0.0, 100, 400, 660, 1000] {
        for tree in [false, true] {
            let requested = DatasetSidebarSizing(tree: .infinity, sources: 10000, settings: .nan)
            let fit = requested.fitted(height: height, showsTree: tree)
            let available = max(0, height - (tree ? 3 : 2) * 7)
            #expect(fit.tree.isFinite && fit.sources.isFinite && fit.settings.isFinite)
            #expect(fit.tree >= 0 && fit.sources >= 0 && fit.settings >= 0)
            #expect(fit.tree + fit.sources + fit.settings <= available + 0.001)
            if height >= 400 { #expect(available - fit.tree - fit.sources - fit.settings >= 90 - 0.001) }
        }
    }
    let original = DatasetSidebarSizing(tree: 130, sources: 200, settings: 150)
    let adjusted = DatasetSidebarSizing(tree: 130, sources: 250, settings: 180)
    #expect(original.fitted(height: 900, showsTree: true) != adjusted.fitted(height: 900, showsTree: true))
}

@Test @MainActor func resizableSidebarSectionsFillHeightAfterWindowResize() async throws {
    for tree in [false, true] {
        let measurements = MeasuredColumns()
        let suite = "SampleStride.SidebarLayout.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let content = DatasetSidebarSections(showsTree: tree, sourcesTitle: "Sources") {
            MeasuredColumn(name: "tree")
        } sources: {
            MeasuredColumn(name: "sources")
        } settings: {
            Text("Settings").frame(height: 40)
        } samples: {
            MeasuredColumn(name: "samples")
        }
        .defaultAppStorage(defaults)
        .coordinateSpace(name: "workspace")
        .onPreferenceChange(ColumnFrames.self) { frames in
            Task { @MainActor in measurements.frames = frames }
        }
        let host = NSHostingView(rootView: content)
        for height in [560.0, 1000, 560] {
            measurements.frames = [:]
            host.setFrameSize(CGSize(width: 250, height: height))
            for _ in 0..<100 {
                host.layoutSubtreeIfNeeded()
                if let frame = measurements.frames["samples"], abs(frame.maxY - height) < 1 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let samples = try #require(measurements.frames["samples"])
            let sources = try #require(measurements.frames["sources"])
            #expect(abs(samples.maxY - height) < 1 && samples.height >= 89)
            #expect(sources.height >= 89 && sources.minY >= 0)
            #expect(abs(try #require(measurements.frames[tree ? "tree" : "sources"]).minY - SidebarSectionHeader.height) < 1)
        }
    }
}

@Test func sidebarDragFollowsPointerOneToOneWithoutAccumulatedLayoutFeedback() {
    let initial = DatasetSidebarSizing(tree: 140, sources: 200, settings: 160).fitted(height: 1000, showsTree: true)
    for section in [DatasetSidebarResizeSession.Section.tree, .sources, .settings] {
        let drag = DatasetSidebarResizeSession(baseline: initial, originY: 400, section: section)
        for movement in [1.0, 5, 20, 60, 15, -20, 0] {
            let result = drag.sizing(at: 400 + movement, height: 1000, showsTree: true)
            switch section {
            case .tree: #expect(result.tree == initial.tree + movement)
            case .sources: #expect(result.sources == initial.sources + movement)
            case .settings: #expect(result.settings == initial.settings + movement)
            }
            // Repeated layout passes at the same global pointer location cannot drift.
            for _ in 0..<20 { #expect(drag.sizing(at: 400 + movement, height: 1000, showsTree: true) == result) }
        }
        #expect(drag.sizing(at: 400, height: 1000, showsTree: true) == initial)
        let clamped = drag.sizing(at: 100000, height: 560, showsTree: true)
        #expect(clamped.tree + clamped.sources + clamped.settings <= 560 - 21 - 90 + 0.001)
    }
}


@Test func collapsedSidebarSectionsGiveTheirSpaceBackWithoutLosingPreferredSizes() {
    let preferred = DatasetSidebarSizing(tree: 240, sources: 240, settings: 160)
    let collapsed = preferred.fitted(height: 440, showsTree: false, showsSources: false)
    #expect(collapsed.tree == 0 && collapsed.sources == 0)
    #expect(collapsed.settings == preferred.settings)
    let reopened = preferred.fitted(height: 1000, showsTree: true)
    #expect(reopened == preferred)
}

@Test func sourceDragResolvesRowsAndGapsUsingScreenCoordinates() {
    let first = UUID(), middle = UUID(), last = UUID()
    let frames = [first: CGRect(x: 20, y: 100, width: 230, height: 28),
                  middle: CGRect(x: 20, y: 136, width: 230, height: 28),
                  last: CGRect(x: 20, y: 172, width: 230, height: 28)]
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 80, y: 138), sourceID: first, frames: frames) == .init(id: middle, after: false))
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 80, y: 160), sourceID: first, frames: frames) == .init(id: middle, after: true))
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 80, y: 210), sourceID: first, frames: frames) == .init(id: last, after: true))
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 80, y: 90), sourceID: last, frames: frames) == .init(id: first, after: false))
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 400, y: 140), sourceID: first, frames: frames) == nil)
    #expect(SourceReorderTarget.resolve(point: CGPoint(x: 80, y: 140), sourceID: first, frames: [first: frames[first]!]) == nil)
}
