/// Each scope lays out its immediate children, with each nested group occupying one vertex.
struct FlowchartHierarchy {
    struct Link {
        let index: Int
        let source: Int
        let destination: Int
        let sourceVertex: Int
        let destinationVertex: Int
    }

    let children: [[Int]]
    let links: [[Link]]
    let inheritsDirection: [Bool]

    var root: Int { children.count - 1 }

    init(_ graph: Flowchart) throws(MermaidLayoutFailure) {
        let ids = graph.nodes.map(\.id) + graph.subgraphs.map(\.id)
        let root = ids.count
        let indices = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        guard indices.count == root else { throw .invalidDiagram }
        let parentIDs = graph.nodes.map(\.subgraph) + graph.subgraphs.map(\.parent)
        var parents: [Int] = []
        var children = Array(repeating: [Int](), count: root + 1)
        for (vertex, parentID) in parentIDs.enumerated() {
            let parent = try Self.parent(of: parentID, in: indices, root: root, nodeCount: graph.nodes.count)
            parents.append(parent)
            children[parent].append(vertex)
        }

        let paths = try ids.indices.map { vertex throws(MermaidLayoutFailure) in
            try Self.path(to: vertex, parents: parents, root: root)
        }
        var links = Array(repeating: [Link](), count: root + 1)
        var inheritsDirection = Array(repeating: false, count: root)
        for (index, edge) in graph.edges.enumerated() {
            guard let source = indices[edge.sourceID], let destination = indices[edge.destinationID],
                  edge.minimumLength > 0 else { throw .invalidDiagram }
            let start = paths[source]
            let end = paths[destination]
            let branch = Self.branchIndex(start, end)
            let owner = start[branch - 1]
            links[owner].append(Link(index: index, source: source, destination: destination,
                                     sourceVertex: start[branch], destinationVertex: end[branch]))
            // Mermaid inherits the enclosing direction when an edge touches a member from outside.
            if source != destination {
                for group in start.dropFirst(branch).dropLast() { inheritsDirection[group] = true }
                for group in end.dropFirst(branch).dropLast() { inheritsDirection[group] = true }
            }
        }
        self.children = children
        self.links = links
        self.inheritsDirection = inheritsDirection
    }

    private static func parent(
        of id: String?, in indices: [String: Int], root: Int, nodeCount: Int
    ) throws(MermaidLayoutFailure) -> Int {
        guard let id else { return root }
        guard let parent = indices[id], parent >= nodeCount else { throw .invalidDiagram }
        return parent
    }

    private static func path(to vertex: Int, parents: [Int], root: Int) throws(MermaidLayoutFailure) -> [Int] {
        var path = [vertex]
        var parent = parents[vertex]
        while parent != root {
            guard path.count <= MermaidParser.maximumNesting else { throw .invalidDiagram }
            path.append(parent)
            parent = parents[parent]
        }
        return [root] + path.reversed()
    }

    private static func branchIndex(_ start: [Int], _ end: [Int]) -> Int {
        let commonCount = zip(start, end).prefix { first, second in first == second }.count
        return min(commonCount, min(start.count, end.count) - 1)
    }
}
