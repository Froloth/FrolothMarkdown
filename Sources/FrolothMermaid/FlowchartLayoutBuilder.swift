struct FlowchartLayoutBuilder {
    private let graph: Flowchart
    private let hierarchy: FlowchartHierarchy
    private let metrics: MermaidLayoutMetrics
    private let nodeGeometry: [FlowchartNodeGeometry]
    private let titles: [MermaidLabel.Text]
    private let labels: [MermaidLabel.Text?]
    private var remainingDummies = MermaidLayoutLimits.flowDummies
    private var frames: [MermaidRect]
    private var drafts: [EdgeDraft?]

    private struct EdgeDraft {
        let owner: Int
        let link: FlowchartHierarchy.Link
        let route: FlowchartRoute
    }

    init(
        _ graph: Flowchart, metrics: MermaidLayoutMetrics, text: LayoutTextMeasurer
    ) throws(MermaidLayoutFailure) {
        let count = graph.nodes.count + graph.subgraphs.count
        guard count <= MermaidLayoutLimits.flowVertices, graph.edges.count <= MermaidLayoutLimits.flowEdges
        else { throw .tooLarge }
        guard count > 0 else { throw .invalidDiagram }
        self.graph = graph
        self.metrics = metrics
        hierarchy = try FlowchartHierarchy(graph)
        nodeGeometry = try graph.nodes.map { node throws(MermaidLayoutFailure) in
            try FlowchartNodeGeometry(node, text: text, padding: metrics.padding)
        }
        titles = try graph.subgraphs.map { group throws(MermaidLayoutFailure) in
            try text.text(group.title, role: .subgraphTitle)
        }
        labels = try graph.edges.map { edge throws(MermaidLayoutFailure) in
            guard let label = edge.label else { return nil }
            return try text.text(label, role: .edgeLabel)
        }
        frames = Array(repeating: .init(size: .zero), count: count + 1)
        drafts = Array(repeating: nil, count: graph.edges.count)
    }

    mutating func layout() throws(MermaidLayoutFailure) -> FlowchartLayout {
        let size = try place(hierarchy.root, direction: graph.direction)
        makeAbsolute(hierarchy.root, origin: .zero)
        let nodes = graph.nodes.enumerated().map { index, node in
            nodeGeometry[index].layout(node, frame: frames[index], metrics: metrics)
        }
        let subgraphs = graph.subgraphs.enumerated().map { index, group in
            let frame = frames[graph.nodes.count + index]
            let title = titles[index].placed(at: .init(x: frame.midX - titles[index].size.width / 2,
                                                       y: frame.minY + metrics.padding))
            return FlowchartLayout.Subgraph(id: group.id, parent: group.parent, frame: frame,
                                            cornerRadius: frame.radius(metrics.cornerRadius), title: title)
        }
        let edges = try drafts.map { draft throws(MermaidLayoutFailure) in
            guard let draft else { throw .invalidDiagram }
            return edge(draft)
        }
        return .init(size: size, nodes: nodes, subgraphs: subgraphs, edges: edges)
    }

    private mutating func place(_ owner: Int, direction: Flowchart.Direction) throws(MermaidLayoutFailure)
        -> MermaidSize {
        let children = hierarchy.children[owner]
        var sizes: [MermaidSize] = []
        for vertex in children {
            if vertex < graph.nodes.count {
                sizes.append(nodeGeometry[vertex].size)
            } else {
                let preferred = graph.subgraphs[vertex - graph.nodes.count].direction
                let childDirection = hierarchy.inheritsDirection[vertex] ? direction : preferred ?? direction
                sizes.append(try place(vertex, direction: childDirection))
            }
        }
        let index = Dictionary(uniqueKeysWithValues: children.enumerated().map { ($1, $0) })
        let links = hierarchy.links[owner]
        let edges = try links.map { link throws(MermaidLayoutFailure) in
            guard let source = index[link.sourceVertex], let destination = index[link.destinationVertex]
            else { throw .invalidDiagram }
            return FlowScopeLink(source: source, destination: destination,
                                 minimumLength: graph.edges[link.index].minimumLength, label: labels[link.index])
        }
        let body = try FlowchartScope(sizes, edges: edges, direction: direction,
                                      metrics: metrics, remainingDummies: &remainingDummies)
        return try store(body, in: owner)
    }

    private mutating func store(_ body: FlowchartScope, in owner: Int) throws(MermaidLayoutFailure) -> MermaidSize {
        let padding = metrics.padding
        let title = owner == hierarchy.root ? nil : titles[owner - graph.nodes.count]
        let width = max(32, body.size.width, title?.size.width ?? 0)
        let header = title.map { $0.size.height + max(8, padding) } ?? 0
        let origin = MermaidPoint(x: (width - body.size.width) / 2 + padding, y: header + padding)
        let size = MermaidSize(width: width + 2 * padding, height: max(20, body.size.height) + header + 2 * padding)
        try MermaidLayoutLimits.checkSize(size)
        for (vertex, frame) in zip(hierarchy.children[owner], body.frames) {
            frames[vertex] = frame.offset(by: origin)
        }
        for (link, route) in zip(hierarchy.links[owner], body.routes) {
            drafts[link.index] = EdgeDraft(owner: owner, link: link, route: route.offset(by: origin))
        }
        return size
    }

    private mutating func makeAbsolute(_ owner: Int, origin: MermaidPoint) {
        for vertex in hierarchy.children[owner] {
            frames[vertex] = frames[vertex].offset(by: origin)
            if vertex >= graph.nodes.count {
                makeAbsolute(vertex, origin: frames[vertex].origin)
            }
        }
    }

    private func edge(_ draft: EdgeDraft) -> FlowchartLayout.Edge {
        let link = draft.link
        let model = graph.edges[link.index]
        let route = draft.route.offset(by: frames[draft.owner].origin)
        var points = route.points
        if link.source != link.sourceVertex, let outside = points.first {
            points.insert(frames[link.source].border(toward: outside), at: 0)
        }
        if link.destination != link.destinationVertex, let outside = points.last {
            points.append(frames[link.destination].border(toward: outside))
        }
        let path = MermaidPath(removingRepeated: points)
        let label = route.labelOrigin.flatMap { labels[link.index]?.placed(at: $0) }
        return .init(sourceID: model.sourceID, destinationID: model.destinationID, stroke: model.stroke,
                     path: path, startHead: path.head(model.startHead, atStart: true),
                     endHead: path.head(model.endHead, atStart: false), label: label)
    }
}
