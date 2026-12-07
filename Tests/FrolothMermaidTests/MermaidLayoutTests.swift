import FrolothMermaid
import Testing

@Test func ac1_20_layoutSizeLimits() throws {
    let nodes = (0..<65).map { "n\($0)" }.joined(separator: "&")
    let charts = [
        "flowchart LR\n\(nodes)-->\(nodes)",
        "flowchart LR\nA" + String(repeating: "-", count: 2_000) + ">B",
        "flowchart LR\nA-->|Long|B\n" + String(repeating: "A----->B\n", count: 450)
            + "B" + String(repeating: "-", count: 490) + ">C" + String(repeating: "\nA-->C", count: 50),
        "sequenceDiagram\n" + (0..<65).map { "participant p\($0)\n" }.joined(),
        "sequenceDiagram\n" + String(repeating: "A->B: hi\n", count: 1_025)
    ]
    for source in charts {
        let diagram = try parsedDiagram(source)
        #expect(MermaidLayouter.layout(diagram, measure: fakeMeasure) == .failure(.tooLarge))
    }
}

@Test func ac1_20_badMetricsOrMeasurement() throws {
    let diagram = try parsedDiagram("flowchart LR; A --> B")
    #expect(MermaidLayouter.layout(diagram, metrics: .init(nodeSpacing: -.infinity), measure: fakeMeasure)
            == .failure(.invalidMetrics))
    let invalid = MermaidLayouter.layout(diagram) { _, _ in .init(width: .nan, height: 10) }
    #expect(invalid == .failure(.invalidMeasurement))
    let huge = MermaidLayouter.layout(diagram) { _, _ in .init(width: 2_000_000, height: 10) }
    #expect(huge == .failure(.tooLarge))
}

@Test func ac1_20_fixedSeedLayoutsStayBounded() throws {
    let clock = ContinuousClock()
    let start = clock.now
    var random = LayoutRandom()
    for index in 0..<60 {
        let direction = ["TB", "BT", "LR", "RL"][random.next(4)]
        let count = 2 + random.next(10)
        var flow = generatedFlow(direction: direction, count: count, clustered: index.isMultiple(of: 3))
        var sequence = "sequenceDiagram; autonumber; loop sample;"
        for _ in 0..<(1 + random.next(26)) {
            let sender = random.next(count)
            let recipient = random.next(count)
            let arrow = String(repeating: "-", count: 2 + random.next(4))
            flow += "; N\(sender) \(arrow)>|label \(sender)| N\(recipient)"
            sequence += "N\(sender)->>N\(recipient): Message \(recipient);"
            if random.next(4) == 0 { sequence += "Note over N\(sender),N\(recipient): sample note;" }
        }
        try checkFlow(flow)
        try checkSequence(sequence + "end")
    }
    let elapsed = start.duration(to: clock.now)
    print("U22 fixed-seed layout corpus (120 diagrams, two layouts per diagram): \(elapsed)")
    #expect(elapsed < .seconds(10))
}

func fakeMeasure(_ text: String, _ role: MermaidTextRole) -> MermaidSize {
    .init(width: Double(text.count) * 7, height: role == .participant ? 16 : 14)
}

func parsedDiagram(_ source: String) throws -> MermaidDiagram {
    let parsed = MermaidParser.parse(source)
    guard case .parsed(let diagram) = parsed else {
        Issue.record("Expected parsed diagram, received \(parsed)")
        throw MermaidLayoutFailure.invalidDiagram
    }
    return diagram
}

func checkedLayout(_ diagram: MermaidDiagram, metrics: MermaidLayoutMetrics = .init()) throws -> MermaidLayout {
    let first = MermaidLayouter.layout(diagram, metrics: metrics, measure: fakeMeasure)
    guard case .success(let layout) = first else {
        Issue.record("Expected layout geometry, received \(first)")
        return try first.get()
    }
    #expect(first == MermaidLayouter.layout(diagram, metrics: metrics, measure: fakeMeasure))
    #expect(layout.size.width > 0 && layout.size.height > 0)
    return layout
}

extension MermaidRect {
    func contains(_ point: MermaidPoint) -> Bool {
        let epsilon = 1e-8
        return point.x >= minX - epsilon && point.x <= maxX + epsilon
            && point.y >= minY - epsilon && point.y <= maxY + epsilon
    }

    func contains(_ rect: MermaidRect) -> Bool {
        contains(rect.origin) && contains(.init(x: rect.maxX, y: rect.maxY))
    }

    func overlaps(_ rect: MermaidRect) -> Bool {
        min(maxX, rect.maxX) - max(minX, rect.minX) > 1e-8
            && min(maxY, rect.maxY) - max(minY, rect.minY) > 1e-8
    }

    func hasOnBorder(_ point: MermaidPoint) -> Bool {
        contains(point) && [point.x - minX, point.x - maxX, point.y - minY, point.y - maxY]
            .contains { abs($0) < 1e-8 }
    }
}

private struct LayoutRandom {
    private var state: UInt64 = 0xB388_E120

    mutating func next(_ upperBound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return Int((state >> 32) % UInt64(upperBound))
    }
}

private func generatedFlow(direction: String, count: Int, clustered: Bool) -> String {
    let ids = (0..<count).map { "N\($0)" }
    let middle = count / 2
    if clustered {
        let first = ids.prefix(middle).joined(separator: "; ")
        let second = ids.dropFirst(middle).joined(separator: "; ")
        return "flowchart \(direction); subgraph Outer; subgraph Inner; \(first); end; end; subgraph S; \(second); end"
    }
    return "flowchart \(direction); " + ids.joined(separator: "; ")
}
