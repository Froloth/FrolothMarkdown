/// Pack nonoverlapping rows in canonical coordinates: cross axis x, rank axis y.
struct FlowchartTracks {
    struct Row {
        let top: Double
        let bottom: Double
    }

    struct Loop {
        let reach: Double
        let labelOffset: Double
    }

    private struct Slot {
        let size: MermaidSize
        var height: Double
        var right = 0.0
    }

    let rows: [Row]
    let frames: [MermaidRect]
    let loops: [Int: Loop]
    let labelRow: [Int: Double]
    let depth: Double

    init(
        sizes: [MermaidSize], rankings: FlowchartRanks, edges: [FlowScopeLink],
        axes: FlowchartAxes, metrics: MermaidLayoutMetrics
    ) {
        let virtual = MermaidSize(width: 8, height: 1)
        let allSizes = sizes + Array(repeating: virtual, count: rankings.rank.count - sizes.count)
        var slots = allSizes.map { Slot(size: $0, height: $0.height) }
        var loops: [Int: Loop] = [:]
        var gapLabels = Array(repeating: [Int](), count: rankings.rows.count)
        for (index, link) in rankings.links.enumerated() {
            let vertices = link.vertices
            let labelSize = axes.size(edges[index].label?.size ?? .zero)
            if vertices.count == 1 {
                let vertex = vertices[0]
                let reach = slots[vertex].right + 16
                let labelOffset = reach + (edges[index].label == nil ? 0 : 4 + labelSize.width / 2)
                slots[vertex].right = labelOffset + labelSize.width / 2
                slots[vertex].height = max(slots[vertex].height, labelSize.height)
                loops[index] = Loop(reach: reach, labelOffset: labelOffset)
            } else if edges[index].label != nil {
                gapLabels[rankings.rank[vertices[(vertices.count - 1) / 2]]].append(index)
            }
        }

        var rows: [Row] = []
        var frames = Array(repeating: MermaidRect(size: .zero), count: slots.count)
        var labelRow: [Int: Double] = [:]
        var top = 0.0
        let spacing = max(8, metrics.nodeSpacing)
        for (index, vertices) in rankings.rows.enumerated() {
            let height = vertices.map { slots[$0].height }.max() ?? 1
            let bottom = top + height
            Self.pack(vertices, midY: (top + bottom) / 2, slots: slots, spacing: spacing, into: &frames)
            rows.append(Row(top: top, bottom: bottom))
            top = bottom + max(12, metrics.rankSpacing) / 2
            for edge in gapLabels[index] {
                let labelHeight = axes.size(edges[edge].label?.size ?? .zero).height
                labelRow[edge] = top + 4 + labelHeight / 2
                top += labelHeight + 8
            }
            top += max(12, metrics.rankSpacing) / 2
        }
        self.rows = rows
        self.frames = frames
        self.loops = loops
        self.labelRow = labelRow
        self.depth = rows.last?.bottom ?? 0
    }

    private static func pack(
        _ vertices: [Int], midY: Double, slots: [Slot],
        spacing: Double, into frames: inout [MermaidRect]
    ) {
        let width = vertices.reduce(0.0) { $0 + slots[$1].size.width + slots[$1].right + spacing } - spacing
        var left = -width / 2
        for vertex in vertices {
            let size = slots[vertex].size
            frames[vertex] = .init(x: left, y: midY - size.height / 2, width: size.width, height: size.height)
            left += size.width + slots[vertex].right + spacing
        }
    }
}

struct FlowchartAxes {
    let horizontal: Bool
    let reversed: Bool

    init(_ direction: Flowchart.Direction) {
        horizontal = direction == .leftToRight || direction == .rightToLeft
        reversed = direction == .bottomToTop || direction == .rightToLeft
    }

    func size(_ size: MermaidSize) -> MermaidSize {
        horizontal ? .init(width: size.height, height: size.width) : size
    }

    func point(_ point: MermaidPoint, depth: Double) -> MermaidPoint {
        let rank = reversed ? depth - point.y : point.y
        return horizontal ? .init(x: rank, y: point.x) : .init(x: point.x, y: rank)
    }

    func frame(_ frame: MermaidRect, depth: Double) -> MermaidRect {
        let origin = point(.init(x: frame.minX, y: reversed ? frame.maxY : frame.minY), depth: depth)
        return .init(origin: origin, size: size(frame.size))
    }
}
