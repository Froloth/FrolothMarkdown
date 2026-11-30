struct FlowchartParser {
    static let ignoredStatements: Set<Substring> = ["style", "classDef", "class", "linkStyle", "click"]

    private var nodes: [Flowchart.Node] = []
    private var nodeIndices: [String: Int] = [:]
    private var definedNodes: Set<String> = []
    private var edges: [Flowchart.Edge] = []
    private var subgraphs: [Flowchart.Subgraph] = []
    private var subgraphIDs: Set<String> = []
    private var stack: [Int] = []

    mutating func parse(
        _ statements: [Substring], direction: Flowchart.Direction
    ) throws(MermaidParseFailure) -> Flowchart {
        for statement in statements {
            try parseStatement(statement)
        }
        guard stack.isEmpty, definedNodes.isDisjoint(with: subgraphIDs) else { throw .malformed }
        let visibleNodes = nodes.filter { !subgraphIDs.contains($0.id) }
        guard !visibleNodes.isEmpty || !subgraphs.isEmpty else { throw .empty }
        return Flowchart(direction: direction, nodes: visibleNodes, edges: edges, subgraphs: subgraphs)
    }

    private mutating func parseStatement(_ statement: Substring) throws(MermaidParseFailure) {
        var cursor = MermaidCursor(statement)
        let keyword = cursor.word()
        cursor.spaces()
        switch keyword {
        case "subgraph":
            try openSubgraph(&cursor)
        case "end":
            guard cursor.isEmpty, stack.popLast() != nil else { throw .malformed }
        case "direction":
            guard let index = stack.last,
                  let direction = Flowchart.Direction(mermaid: cursor.word()), cursor.isEmpty else { throw .malformed }
            let group = subgraphs[index]
            subgraphs[index] = .init(id: group.id, title: group.title, parent: group.parent, direction: direction)
        default:
            if Self.ignoredStatements.contains(keyword) {
                try cursor.discardStyle(keyword)
            } else {
                try links(in: statement)
            }
        }
    }

    private mutating func openSubgraph(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) {
        guard stack.count < MermaidParser.maximumNesting else { throw .tooDeep }
        var probe = cursor
        let candidate = try? probe.identifier()
        probe.spaces()
        let id: String
        let title: String
        if let candidate, probe.take("[") {
            id = candidate
            title = try probe.label { $0.first == "]" }
            probe.spaces()
            try probe.require("]")
            guard probe.isEmpty else { throw .malformed }
        } else {
            title = try cursor.label { _ in false }
            guard cursor.isEmpty else { throw .malformed }
            var titleCursor = MermaidCursor(title[...])
            if let titleID = try? titleCursor.identifier(), titleCursor.isEmpty, !subgraphIDs.contains(titleID) {
                id = titleID
            } else {
                id = "$subgraph\(subgraphs.count)"
            }
        }
        guard !title.isEmpty, subgraphIDs.insert(id).inserted else { throw .malformed }
        let parent = stack.last.map { subgraphs[$0].id }
        stack.append(subgraphs.count)
        subgraphs.append(.init(id: id, title: title, parent: parent, direction: nil))
    }

    private mutating func links(in statement: Substring) throws(MermaidParseFailure) {
        var cursor = MermaidCursor(statement)
        var sources = try nodeList(&cursor)
        guard !cursor.isEmpty || sources.count == 1 else { throw .malformed }
        while !cursor.isEmpty {
            let link = try FlowchartLink(&cursor)
            let destinations = try nodeList(&cursor)
            guard sources.count <= (10_000 - edges.count) / destinations.count else { throw .tooManyEdges }
            for source in sources {
                for destination in destinations {
                    edges.append(link.edge(from: source, to: destination))
                }
            }
            sources = destinations
        }
    }

    private mutating func nodeList(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) -> [String] {
        var ids: [String] = []
        repeat {
            let id = try cursor.identifier()
            cursor.spaces()
            let description = try cursor.nodeDescription()
            cursor.spaces()
            if cursor.take(":::") {
                _ = try cursor.identifier()
                cursor.spaces()
            }
            recordNode(id, description: description)
            ids.append(id)
        } while cursor.take("&")
        return ids
    }

    private mutating func recordNode(_ id: String, description: FlowchartNodeDescription?) {
        let group = stack.last.map { subgraphs[$0].id }
        if description != nil { definedNodes.insert(id) }
        if let index = nodeIndices[id] {
            let node = nodes[index]
            let media = description?.shape == nil ? node.media : description?.media
            nodes[index] = .init(id: id, label: description?.label ?? node.label,
                                 shape: description?.shape ?? node.shape, media: media,
                                 subgraph: node.subgraph ?? group)
        } else {
            nodeIndices[id] = nodes.count
            nodes.append(.init(id: id, label: description?.label ?? id,
                               shape: description?.shape ?? .rectangle, media: description?.media, subgraph: group))
        }
    }
}
