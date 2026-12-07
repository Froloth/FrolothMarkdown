struct FlowchartScope {
    let frames: [MermaidRect]
    let routes: [FlowchartRoute]
    let size: MermaidSize

    init(
        _ sizes: [MermaidSize], edges: [FlowScopeLink], direction: Flowchart.Direction,
        metrics: MermaidLayoutMetrics, remainingDummies: inout Int
    ) throws(MermaidLayoutFailure) {
        let axes = FlowchartAxes(direction)
        let ranks = try FlowchartRanks(vertexCount: sizes.count, edges: edges, remainingDummies: &remainingDummies)
        let tracks = FlowchartTracks(sizes: sizes.map(axes.size), rankings: ranks, edges: edges,
                                     axes: axes, metrics: metrics)
        let frames = tracks.frames.prefix(sizes.count).map { axes.frame($0, depth: tracks.depth) }
        let routes = FlowchartRoutes(rankings: ranks, tracks: tracks).routes()
        var bounds = MermaidRect(size: .zero)
        for frame in frames { bounds = bounds.union(frame) }
        var physicalRoutes: [FlowchartRoute] = []
        for (index, route) in routes.enumerated() {
            let points = route.points.map { axes.point($0, depth: tracks.depth) }
            for point in points { bounds = bounds.union(.init(origin: point, size: .zero)) }
            var labelOrigin: MermaidPoint?
            if let center = route.labelOrigin, let label = edges[index].label {
                let frame = MermaidRect(center: axes.point(center, depth: tracks.depth), size: label.size)
                bounds = bounds.union(frame)
                labelOrigin = frame.origin
            }
            physicalRoutes.append(.init(points: points, labelOrigin: labelOrigin))
        }
        let origin = MermaidPoint(x: -bounds.minX, y: -bounds.minY)
        self.frames = frames.map { $0.offset(by: origin) }
        self.routes = physicalRoutes.map { $0.offset(by: origin) }
        size = bounds.size
    }
}
