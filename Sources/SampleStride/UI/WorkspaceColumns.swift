import AppKit
import SwiftUI

/// Give all three columns an explicit viewport height. Native HSplitView can
/// retain its content's ideal height and center that smaller split inside a
/// flexible SwiftUI frame, even when the outer frame fills the window.
struct WorkspaceColumns<Sidebar: View, Canvas: View, Inspector: View>: View {
    let showSidebar: Bool
    let showInspector: Bool
    @ViewBuilder var sidebar: () -> Sidebar
    @ViewBuilder var canvas: () -> Canvas
    @ViewBuilder var inspector: () -> Inspector

    @AppStorage("workspace.sidebarWidth") private var sidebarWidth = 250.0
    @AppStorage("workspace.inspectorWidth") private var inspectorWidth = 300.0
    @State private var sidebarDragStart: Double?
    @State private var inspectorDragStart: Double?
    private let dividerWidth: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            let leftWidth = showSidebar ? min(max(sidebarWidth, 230), 300) : 0
            let rightWidth = showInspector ? min(max(inspectorWidth, 260), 340) : 0
            let dividerCount = (showSidebar ? 1 : 0) + (showInspector ? 1 : 0)
            let centerWidth = max(1, proxy.size.width - leftWidth - rightWidth - CGFloat(dividerCount) * dividerWidth)
            let height = max(0, proxy.size.height)

            HStack(alignment: .top, spacing: 0) {
                if showSidebar {
                    sidebar()
                        .frame(width: leftWidth, height: height, alignment: .topLeading)
                        .background(Color(nsColor: .controlBackgroundColor))
                    columnDivider
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            if sidebarDragStart == nil { sidebarDragStart = sidebarWidth }
                            sidebarWidth = min(max((sidebarDragStart ?? 250) + value.translation.width, 230), 300)
                        }.onEnded { _ in sidebarDragStart = nil })
                }
                canvas()
                    .frame(width: centerWidth, height: height, alignment: .topLeading)
                if showInspector {
                    columnDivider
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            if inspectorDragStart == nil { inspectorDragStart = inspectorWidth }
                            inspectorWidth = min(max((inspectorDragStart ?? 300) - value.translation.width, 260), 340)
                        }.onEnded { _ in inspectorDragStart = nil })
                    inspector()
                        .frame(width: rightWidth, height: height, alignment: .topLeading)
                        .background(Color(nsColor: .underPageBackgroundColor))
                }
            }
            .frame(width: proxy.size.width, height: height, alignment: .topLeading)
        }
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: dividerWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
            }
    }
}
