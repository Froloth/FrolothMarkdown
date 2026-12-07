struct FlowScopeLink {
    let source: Int
    let destination: Int
    let minimumLength: Int
    let label: MermaidLabel.Text?
}

struct FlowchartRanks {
    struct Link {
        /// Local vertex indices in increasing rank order, including any virtual vertices.
        let vertices: [Int]
        let reversed: Bool
    }

    let links: [Link]
    let rank: [Int]
    let rows: [[Int]]

    init(
        vertexCount: Int, edges: [FlowScopeLink], remainingDummies: inout Int
    ) throws(MermaidLayoutFailure) {
        let order = Self.topologicalOrder(vertexCount: vertexCount, edges: edges)
        var orderIndex = Array(repeating: 0, count: vertexCount)
        for (index, vertex) in order.enumerated() { orderIndex[vertex] = index }

        var outgoing = Array(repeating: [Int](), count: vertexCount)
        let directions = edges.enumerated().map { index, edge in
            let reversed = orderIndex[edge.source] > orderIndex[edge.destination]
            let start = reversed ? edge.destination : edge.source
            let end = reversed ? edge.source : edge.destination
            if start != end { outgoing[start].append(index) }
            return (start: start, end: end, reversed: reversed)
        }

        var rank = Array(repeating: 0, count: vertexCount)
        for start in order {
            for index in outgoing[start] {
                let length = edges[index].minimumLength
                guard length < MermaidLayoutLimits.flowRanks - rank[start] else { throw .tooLarge }
                let end = directions[index].end
                rank[end] = max(rank[end], rank[start] + length)
            }
        }
        let realRanks = rank
        var links: [Link] = []
        for direction in directions {
            if direction.start == direction.end {
                links.append(.init(vertices: [direction.start], reversed: false))
                continue
            }
            let startRank = realRanks[direction.start]
            let endRank = realRanks[direction.end]
            let count = endRank - startRank - 1
            guard count <= remainingDummies else { throw .tooLarge }
            remainingDummies -= count
            let dummies = rank.count..<(rank.count + count)
            rank.append(contentsOf: (startRank + 1)..<endRank)
            let vertices = [direction.start] + Array(dummies) + [direction.end]
            links.append(.init(vertices: vertices, reversed: direction.reversed))
        }
        self.links = links
        self.rank = rank
        rows = Self.sweptRows(rank: rank, count: (realRanks.max() ?? 0) + 1, links: links)
    }

    /// Edges that run backward in DFS reverse postorder are the cycle-breaking edges.
    private static func topologicalOrder(vertexCount: Int, edges: [FlowScopeLink]) -> [Int] {
        var adjacency = Array(repeating: [Int](), count: vertexCount)
        for edge in edges where edge.source != edge.destination { adjacency[edge.source].append(edge.destination) }
        var seen = Array(repeating: false, count: vertexCount)
        var finished: [Int] = []
        func visit(_ vertex: Int) {
            guard !seen[vertex] else { return }
            seen[vertex] = true
            for next in adjacency[vertex] { visit(next) }
            finished.append(vertex)
        }
        for vertex in 0..<vertexCount { visit(vertex) }
        return finished.reversed()
    }

    private static func sweptRows(rank: [Int], count: Int, links: [Link]) -> [[Int]] {
        var rows = Array(repeating: [Int](), count: count)
        var position = Array(repeating: 0, count: rank.count)
        for (vertex, level) in rank.enumerated() {
            position[vertex] = rows[level].count
            rows[level].append(vertex)
        }
        var predecessors = Array(repeating: [Int](), count: rank.count)
        var successors = predecessors
        for link in links {
            for (start, end) in zip(link.vertices, link.vertices.dropFirst()) {
                predecessors[end].append(start)
                successors[start].append(end)
            }
        }
        for row in rows.indices.dropFirst() {
            sweep(&rows[row], neighbors: predecessors, position: &position)
        }
        for row in rows.indices.dropLast().reversed() {
            sweep(&rows[row], neighbors: successors, position: &position)
        }
        return rows
    }

    private static func sweep(_ row: inout [Int], neighbors: [[Int]], position: inout [Int]) {
        let order = row.map { vertex in
            let adjacent = neighbors[vertex]
            let center = adjacent.isEmpty ? Double(position[vertex])
                : Double(adjacent.reduce(0) { $0 + position[$1] }) / Double(adjacent.count)
            return (vertex: vertex, center: center, oldPosition: position[vertex])
        }
        row = order.sorted {
            $0.center == $1.center ? $0.oldPosition < $1.oldPosition : $0.center < $1.center
        }.map(\.vertex)
        for (index, vertex) in row.enumerated() { position[vertex] = index }
    }
}
