import CoreGraphics
import SwiftUI

/// Squarified treemap layout (Bruls, Huizing, van Wijk). Input sizes must be
/// sorted descending; output rects are in the same order as the input.
enum TreemapLayout {
    static func layout(sizes: [Double], in rect: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.zero, count: sizes.count)
        let total = sizes.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }

        let scale = (rect.width * rect.height) / total
        let areas = sizes.map { $0 * scale }
        var rest = rect
        var start = 0

        while start < areas.count {
            guard areas[start] > 0, rest.width > 0, rest.height > 0 else { break }
            let side = min(rest.width, rest.height)

            // Grow the row while adding the next item improves the worst
            // aspect ratio. Items are sorted descending, so areas[start] is
            // always the row maximum.
            var end = start + 1
            var rowSum = areas[start]
            var rowMin = areas[start]
            let rowMax = areas[start]
            var ratio = worstAspect(sum: rowSum, min: rowMin, max: rowMax, side: side)
            while end < areas.count, areas[end] > 0 {
                let sum = rowSum + areas[end]
                let newMin = areas[end]
                let newRatio = worstAspect(sum: sum, min: newMin, max: rowMax, side: side)
                if newRatio <= ratio {
                    rowSum = sum
                    rowMin = newMin
                    ratio = newRatio
                    end += 1
                } else {
                    break
                }
            }

            if rest.width >= rest.height {
                let stripWidth = rowSum / rest.height
                var y = rest.minY
                for index in start..<end {
                    let height = areas[index] / stripWidth
                    result[index] = CGRect(x: rest.minX, y: y, width: stripWidth, height: height)
                    y += height
                }
                rest = CGRect(x: rest.minX + stripWidth, y: rest.minY,
                              width: rest.width - stripWidth, height: rest.height)
            } else {
                let stripHeight = rowSum / rest.width
                var x = rest.minX
                for index in start..<end {
                    let width = areas[index] / stripHeight
                    result[index] = CGRect(x: x, y: rest.minY, width: width, height: stripHeight)
                    x += width
                }
                rest = CGRect(x: rest.minX, y: rest.minY + stripHeight,
                              width: rest.width, height: rest.height - stripHeight)
            }
            start = end
        }
        return result
    }

    private static func worstAspect(sum: Double, min: Double, max: Double, side: Double) -> Double {
        let sum2 = sum * sum
        let side2 = side * side
        return Swift.max((side2 * max) / sum2, sum2 / (side2 * min))
    }
}

struct TreemapCell {
    let node: FileNode
    let rect: CGRect
    let color: Color
}

enum TreemapBuilder {
    private static let maxCells = 24000

    static func cells(for root: FileNode, in rect: CGRect) -> [TreemapCell] {
        var cells: [TreemapCell] = []
        build(root, rect, 0, &cells)
        return cells
    }

    private static func build(_ node: FileNode, _ rect: CGRect, _ depth: Int, _ cells: inout [TreemapCell]) {
        guard cells.count < maxCells, rect.width >= 1, rect.height >= 1 else { return }

        if node.isDirectory, !node.children.isEmpty, rect.width > 10, rect.height > 10, depth < 14 {
            // The directory's own cell renders first so it shows through the
            // gaps left by children too small to draw.
            cells.append(TreemapCell(node: node, rect: rect, color: Palette.directoryColor(depth)))
            let inner = rect.insetBy(dx: 1, dy: 1)
            let rects = TreemapLayout.layout(sizes: node.children.map { Double($0.size) }, in: inner)
            for (child, childRect) in zip(node.children, rects)
            where childRect.width > 0.5 && childRect.height > 0.5 {
                build(child, childRect, depth + 1, &cells)
            }
        } else {
            let color = node.isDirectory
                ? Palette.directoryColor(depth)
                : Palette.fileColor(node.ext, depth: depth)
            cells.append(TreemapCell(node: node, rect: rect, color: color))
        }
    }
}

enum Palette {
    /// Stable per-extension hue (djb2 hash), unlike Hasher which is seeded
    /// per launch.
    static func hue(for ext: String) -> Double {
        var hash: UInt64 = 5381
        for byte in ext.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        return Double(hash % 360) / 360.0
    }

    static func fileColor(_ ext: String, depth: Int) -> Color {
        Color(hue: hue(for: ext),
              saturation: 0.62,
              brightness: 0.88 - Double(depth % 3) * 0.06)
    }

    static func directoryColor(_ depth: Int) -> Color {
        Color(white: 0.15 + Double(depth % 4) * 0.03)
    }

    static func legendColor(_ ext: String) -> Color {
        Color(hue: hue(for: ext), saturation: 0.62, brightness: 0.88)
    }
}
