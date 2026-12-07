import FrolothMermaid
import Testing

struct FlowchartLayoutTests {
    @Test(arguments: ["TB", "BT", "LR", "RL"])
    func ac1_19_chainDirections(_ direction: String) throws {
        let layout = try checkFlow("flowchart \(direction); A --> B --> C")
        for (first, second) in zip(layout.nodes, layout.nodes.dropFirst()) {
            switch direction {
            case "TB": #expect(first.frame.maxY < second.frame.minY)
            case "BT": #expect(second.frame.maxY < first.frame.minY)
            case "LR": #expect(first.frame.maxX < second.frame.minX)
            default: #expect(second.frame.maxX < first.frame.minX)
            }
        }
    }

    @Test func ac1_19_cycleAndLongLinks() throws {
        let layout = try checkFlow("""
            flowchart TD
            A[Start] --> B{Is it?}
            A --> C[Check]
            B --> D[OK]
            C --> D
            D --x A
            B ---->|No| E[End]
            """)
        let frames = Dictionary(uniqueKeysWithValues: layout.nodes.map { ($0.id, $0.frame) })
        let start = try #require(frames["A"])
        let decision = try #require(frames["B"])
        let finish = try #require(frames["D"])
        let end = try #require(frames["E"])
        #expect(start.maxY < decision.minY)
        #expect(decision.maxY < finish.minY)
        #expect(end.minY - decision.maxY >= 3 * 40)
        let back = layout.edges[4]
        #expect(back.endHead.kind == .cross)
        #expect(back.endHead.tip.y == start.maxY)
        #expect(back.startHead.tip.y == finish.minY)
        #expect(layout.edges[5].path.points.count >= 4)
    }

    @Test func ac1_19_loopParallelAndMultiline() throws {
        let layout = try checkFlow("""
            flowchart LR
            A["One<br/>Two"] o--o B
            A -. alternate .-> B
            A -->|retry| A
            A -->|again| A
            """)
        #expect(layout.nodes.first?.label.lines.map(\.text) == ["One", "Two"])
        #expect(layout.edges[0].startHead.kind == .circle)
        #expect(layout.edges[0].endHead.kind == .circle)
        #expect(layout.edges[1].stroke == .dotted)
        #expect(layout.edges[0].path != layout.edges[1].path)
        #expect(layout.edges[2].path != layout.edges[3].path)
        #expect(layout.edges[2].startHead.tip != layout.edges[2].endHead.tip)
        #expect(layout.edges[2].startHead.tip != layout.edges[3].startHead.tip)
    }

    @Test func ac1_19_nestedClusters() throws {
        let layout = try checkFlow("""
            flowchart LR
            Start --> TOP
            subgraph TOP [Outer group]
                direction TB
                subgraph B1
                    direction RL
                    i1 --> f1
                end
                subgraph B2 [Other group]
                    direction BT
                    i2 --> f2
                end
                subgraph Empty
                end
            end
            TOP --> Stop
            B1 --> B2
            i1 --> f2
            """)
        #expect(layout.subgraphs.map(\.id) == ["TOP", "B1", "B2", "Empty"])
        #expect(layout.subgraphs[0].title.lines.map(\.text) == ["Outer group"])
        #expect(layout.subgraphs[1].frame.midY < layout.subgraphs[2].frame.midY)
        let second = try #require(layout.nodes.first { $0.id == "i2" })
        let fourth = try #require(layout.nodes.first { $0.id == "f2" })
        #expect(second.frame.maxY < fourth.frame.minY)
    }

    @Test func ac1_19_supportedNodeShapes() throws {
        let layout = try checkFlow("""
            flowchart TD
            A[Box]; B(Rounded); C([Stadium]); D[[Subroutine]]; E[(Database)]
            F((Circle)); G>Asymmetric]; H{Diamond}; I{{Hexagon}}
            J[/Input/]; K[\\Output\\]; L[/Christmas\\]; M[\\Shopping/]; N(((Stop)))
            P@{ icon: "fa:user", form: "square", label: "User Icon", pos: "t", h: 60 }
            Q@{ img: "https://example.com/image.png", label: "Image", w: 60, h: 70, constraint: "on" }
            P --> Q
            """)
        #expect(layout.nodes.count == 16)
        let circle = try #require(layout.nodes.first { $0.id == "F" })
        #expect(circle.frame.size.width == circle.frame.size.height)
        let icon = try #require(layout.nodes.first { $0.id == "P" })
        let media = try #require(icon.mediaFrame)
        #expect(media.size == .init(width: 60, height: 60))
        #expect(icon.label.frame.maxY < media.minY)
    }
}

@discardableResult
func checkFlow(_ source: String) throws -> FlowchartLayout {
    let diagram = try parsedDiagram(source)
    guard case .flowchart(let graph) = diagram,
          case .flowchart(let layout) = try checkedLayout(diagram) else {
        throw MermaidLayoutFailure.invalidDiagram
    }
    try checkFlowGeometry(layout, graph)
    return layout
}

private func checkFlowGeometry(_ layout: FlowchartLayout, _ graph: Flowchart) throws {
    #expect(layout.nodes.map(\.id) == graph.nodes.map(\.id))
    #expect(layout.edges.count == graph.edges.count)
    let canvas = MermaidRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
    let parents = Dictionary(uniqueKeysWithValues: graph.subgraphs.map { ($0.id, $0.parent) })
    let membership = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.subgraph) })
    var frames: [String: MermaidRect] = [:]
    for (index, node) in layout.nodes.enumerated() {
        frames[node.id] = node.frame
        #expect(canvas.contains(node.frame))
        #expect(node.frame.contains(node.label.frame))
        for other in layout.nodes.dropFirst(index + 1) {
            #expect(!node.frame.overlaps(other.frame))
        }
    }
    for (index, group) in layout.subgraphs.enumerated() {
        frames[group.id] = group.frame
        #expect(canvas.contains(group.frame))
        #expect(group.frame.contains(group.title.frame))
        for node in layout.nodes {
            #expect(group.frame.contains(node.frame) == isInside(membership[node.id] ?? nil, group.id, parents))
            if !group.frame.contains(node.frame) { #expect(!group.frame.overlaps(node.frame)) }
        }
        for other in layout.subgraphs.dropFirst(index + 1) {
            if isInside(other.parent, group.id, parents) {
                #expect(group.frame.contains(other.frame))
            } else {
                #expect(!group.frame.overlaps(other.frame))
            }
        }
    }
    for (edge, model) in zip(layout.edges, graph.edges) {
        try checkEdge(edge, model, frames, canvas, layout.nodes)
    }
}

private func checkEdge(
    _ edge: FlowchartLayout.Edge, _ model: Flowchart.Edge, _ frames: [String: MermaidRect],
    _ canvas: MermaidRect, _ nodes: [FlowchartLayout.Node]
) throws {
    let start = try #require(edge.path.points.first)
    let end = try #require(edge.path.points.last)
    let source = try #require(frames[model.sourceID])
    let destination = try #require(frames[model.destinationID])
    #expect(source.hasOnBorder(start))
    #expect(destination.hasOnBorder(end))
    #expect(edge.startHead.tip == start)
    #expect(edge.endHead.tip == end)
    #expect(edge.startHead.kind == model.startHead)
    #expect(edge.endHead.kind == model.endHead)
    for point in edge.path.points { #expect(canvas.contains(point)) }
    if let label = edge.label {
        #expect(canvas.contains(label.frame))
        for node in nodes { #expect(!node.frame.overlaps(label.frame)) }
    }
}

private func isInside(_ parent: String?, _ group: String, _ parents: [String: String?]) -> Bool {
    var parent = parent
    while let id = parent {
        if id == group { return true }
        parent = parents[id] ?? nil
    }
    return false
}
