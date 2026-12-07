struct FlowchartRoute {
    let points: [MermaidPoint]
    let labelOrigin: MermaidPoint?

    func offset(by origin: MermaidPoint) -> Self {
        .init(points: points.map { $0.offset(by: origin) }, labelOrigin: labelOrigin?.offset(by: origin))
    }
}

struct FlowchartRoutes {
    let rankings: FlowchartRanks
    let tracks: FlowchartTracks

    func routes() -> [FlowchartRoute] {
        // Parallel links use different ports even when they do not pass through virtual vertices.
        let pairs = rankings.links.map { link in
            Endpoints(start: link.vertices[0], end: link.vertices[link.vertices.count - 1])
        }
        var counts: [Endpoints: Int] = [:]
        var next: [Endpoints: Int] = [:]
        for pair in pairs { counts[pair, default: 0] += 1 }
        return rankings.links.enumerated().map { index, link in
            let pair = pairs[index]
            let slot = next[pair, default: 0]
            next[pair] = slot + 1
            let count = counts[pair, default: 1]
            let port = Port(slot: slot, count: count)
            if let loop = tracks.loops[index] { return selfLoop(pair.start, loop: loop, port: port) }
            let points = vertices(for: link, port: port)
            let label = tracks.labelRow[index].map { labelPoint(at: $0, on: points) }
            return FlowchartRoute(points: link.reversed ? points.reversed() : points, labelOrigin: label)
        }
    }

    private func vertices(for link: FlowchartRanks.Link, port: Port) -> [MermaidPoint] {
        let vertices = link.vertices
        let start = tracks.frames[vertices[0]]
        let end = tracks.frames[vertices[vertices.count - 1]]
        let startX = port.position(in: start)
        let endX = port.position(in: end)
        var points: [MermaidPoint] = [
            .init(x: startX, y: start.maxY),
            .init(x: startX, y: tracks.rows[rankings.rank[vertices[0]]].bottom)
        ]
        for vertex in vertices.dropFirst().dropLast() {
            let row = tracks.rows[rankings.rank[vertex]]
            let center = tracks.frames[vertex].midX
            points.append(.init(x: center, y: row.top))
            points.append(.init(x: center, y: row.bottom))
        }
        points.append(.init(x: endX, y: tracks.rows[rankings.rank[vertices[vertices.count - 1]]].top))
        points.append(.init(x: endX, y: end.minY))
        return points
    }

    private func selfLoop(_ vertex: Int, loop: FlowchartTracks.Loop, port: Port) -> FlowchartRoute {
        let frame = tracks.frames[vertex]
        let inset = frame.size.height * (0.25 - 0.18 * port.phase)
        let top = frame.minY + inset
        let bottom = frame.maxY - inset
        let outside = frame.maxX + loop.reach
        return .init(points: [.init(x: frame.maxX, y: top), .init(x: outside, y: top),
                              .init(x: outside, y: bottom), .init(x: frame.maxX, y: bottom)],
                     labelOrigin: .init(x: frame.maxX + loop.labelOffset, y: frame.midY))
    }

    private func labelPoint(at row: Double, on points: [MermaidPoint]) -> MermaidPoint {
        for (start, end) in zip(points, points.dropFirst()) where start.y < row && row <= end.y {
            let fraction = (row - start.y) / (end.y - start.y)
            return .init(x: start.x + fraction * (end.x - start.x), y: row)
        }
        return .init(x: points[0].x, y: row)
    }

    private struct Endpoints: Hashable {
        let start: Int
        let end: Int
    }

    private struct Port {
        let slot: Int
        let count: Int

        var phase: Double { count > 1 ? Double(slot) / Double(count - 1) - 0.5 : 0 }

        func position(in frame: MermaidRect) -> Double {
            let span = min(frame.size.width * 0.7, Double(count - 1) * 9)
            return frame.midX + span * phase
        }
    }
}
