import SwiftUI

/// Treemap of the scanned tree. Click selects, double-click zooms into a
/// directory, hover shows the item in the status bar.
struct TreemapView: View {
    @ObservedObject var model: ScanModel
    let root: FileNode

    @State private var cells: [TreemapCell] = []

    var body: some View {
        GeometryReader { geometry in
            Canvas(rendersAsynchronously: true) { context, _ in
                for cell in cells {
                    context.fill(Path(cell.rect), with: .color(cell.color))
                    if cell.rect.width > 3, cell.rect.height > 3 {
                        context.stroke(Path(cell.rect), with: .color(.black.opacity(0.3)), lineWidth: 0.5)
                    }
                }
                if let hovered = model.hoveredNode,
                   let cell = cells.last(where: { $0.node === hovered }) {
                    context.stroke(Path(cell.rect), with: .color(.white.opacity(0.7)), lineWidth: 1)
                }
                if let selected = model.selection,
                   let cell = cells.last(where: { $0.node === selected }) {
                    context.stroke(Path(cell.rect), with: .color(.white), lineWidth: 2)
                }
            }
            .gesture(
                ExclusiveGesture(
                    SpatialTapGesture(count: 2).onEnded { value in
                        if let node = hitTest(value.location) {
                            model.zoomIn(to: node)
                        }
                    },
                    SpatialTapGesture().onEnded { value in
                        model.selection = hitTest(value.location)
                    }
                )
            )
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let node = hitTest(point)
                    if model.hoveredNode !== node {
                        model.hoveredNode = node
                    }
                case .ended:
                    model.hoveredNode = nil
                }
            }
            .onAppear { rebuild(size: geometry.size) }
            .onChange(of: geometry.size) { rebuild(size: $0) }
            .onChange(of: root.id) { _ in rebuild(size: geometry.size) }
            .onChange(of: model.refreshTick) { _ in rebuild(size: geometry.size) }
        }
        .background(Color.black)
    }

    private func rebuild(size: CGSize) {
        guard size.width > 0, size.height > 0 else {
            cells = []
            return
        }
        cells = TreemapBuilder.cells(for: root, in: CGRect(origin: .zero, size: size))
    }

    private func hitTest(_ point: CGPoint) -> FileNode? {
        // Cells render parents before children, so the last hit is the
        // deepest node under the cursor.
        cells.last { $0.rect.contains(point) }?.node
    }
}
