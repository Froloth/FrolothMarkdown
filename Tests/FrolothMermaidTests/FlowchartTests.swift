import FrolothMermaid
import Testing

// Examples adapted from https://mermaid.js.org/syntax/flowchart.html.
struct FlowchartTests {
    @Test(arguments: ["TB", "TD", "BT", "LR", "RL"])
    func headersAndDirections(direction: String) throws {
        let graph = try flow("graph \(direction); Start --> Stop")
        #expect(graph.direction.rawValue == (direction == "TD" ? "TB" : direction))
        #expect(graph.nodes.map(\.id) == ["Start", "Stop"])
        #expect(graph.nodes.map(\.label) == ["Start", "Stop"])
        #expect(graph.nodes.map(\.shape) == [.rectangle, .rectangle])
    }

    @Test func labelsAndRedefinition() throws {
        let graph = try flow("""
            flowchart LR
            A[First] --> C
            A["이것은 ❤ (유니코드)"]
            A --> B["A double quote:#quot; #9829;"]
            """)
        #expect(graph.nodes.map(\.id) == ["A", "C", "B"])
        #expect(graph.nodes.map(\.label) == ["이것은 ❤ (유니코드)", "C", "A double quote:\" ♥"])
    }

    @Test func legacyShapes() throws {
        let graph = try flow(#"""
            flowchart TD
            A[Box]; B(Rounded); C([Stadium]); D[[Subroutine]]; E[(Database)]
            F((Circle)); G>Asymmetric]; H{Diamond}; I{{Hexagon}}
            J[/Input/]; K[\Output\]; L[/Christmas\]; M[\Shopping/]; N(((Stop)))
            """#)
        #expect(graph.nodes.map(\.shape) == [
            .rectangle, .rounded, .stadium, .subroutine, .cylinder, .circle, .asymmetric,
            .diamond, .hexagon, .parallelogram, .reverseParallelogram, .trapezoid, .reverseTrapezoid, .doubleCircle
        ])
        #expect(graph.nodes.map(\.label) == [
            "Box", "Rounded", "Stadium", "Subroutine", "Database", "Circle", "Asymmetric",
            "Diamond", "Hexagon", "Input", "Output", "Christmas", "Shopping", "Stop"
        ])
    }

    @Test func expandedShapes() throws {
        let graph = try flow("""
            flowchart RL
            A@{ shape: manual-file, label: "File Handling" }
            B@{ shape: manual-input, label: "User Input" }
            C@{ shape: docs, label: "Documents, plural" }
            D@{ shape: procs }
            E@{ label: "Paper Records", shape: paper-tape }
            """)
        #expect(graph.nodes.map(\.shape) == [.flippedTriangle, .slopedRectangle, .stackedDocuments,
                                             .stackedRectangles, .flag])
        #expect(graph.nodes.map(\.label) == ["File Handling", "User Input", "Documents, plural", "D", "Paper Records"])
    }

    @Test func iconAndImageShapes() throws {
        let graph = try flow("""
            flowchart TD
            A@{ icon: "fa:user", form: "square", label: "User Icon", pos: "t", h: 60 }
            B@{ img: "https://example.com/image.png", label: "Image Label", w: 60, h: 70, constraint: "on" }
            C@{ icon: "fa:bell" }
            A --> B
            """)
        #expect(graph.nodes.map(\.shape) == [.icon, .image, .icon])
        #expect(graph.nodes.map(\.label) == ["User Icon", "Image Label", ""])
        #expect(graph.nodes.first?.media == .icon(name: "fa:user", form: .square, labelPosition: .top, height: 60))
        #expect(graph.nodes.dropFirst().first?.media == .image(
            source: "https://example.com/image.png", labelPosition: .bottom, width: 60, height: 70, constrained: true
        ))
        #expect(graph.nodes.last?.media == .icon(name: "fa:bell", form: nil, labelPosition: .bottom, height: 48))
    }

    @Test func linkStylesAndLabels() throws {
        let graph = try flow("""
            flowchart LR
            A-->B
            A --- B
            A---|open| B
            A-->|arrow| B
            A-- open --- B
            A-- arrow --> B
            A-. dotted ..-> B
            A== thick ===> B
            A -.- B
            A === B
            A ~~~ B
            """)
        #expect(graph.edges.map(\.stroke) == [
            .solid, .solid, .solid, .solid, .solid, .solid, .dotted, .thick, .dotted, .thick, .invisible
        ])
        #expect(graph.edges.map(\.endHead) == [
            .arrow, .none, .none, .arrow, .none, .arrow, .arrow, .arrow, .none, .none, .none
        ])
        #expect(graph.edges.map(\.label) == [nil, nil, "open", "arrow", "open", "arrow", "dotted", "thick",
                                             nil, nil, nil])
        #expect(graph.edges.map(\.minimumLength) == [1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1])
    }

    @Test func flowArrowheadsAndRanks() throws {
        let graph = try flow("""
            flowchart LR
            A---oB
            B --x C
            A o--o B
            B <--> C
            C x--x D
            B ---->|No| E
            """)
        #expect(graph.nodes.map(\.id) == ["A", "B", "C", "D", "E"])
        #expect(graph.edges.map(\.startHead) == [.none, .none, .circle, .arrow, .cross, .none])
        #expect(graph.edges.map(\.endHead) == [.circle, .cross, .circle, .arrow, .cross, .arrow])
        #expect(graph.edges.map(\.minimumLength) == [2, 1, 1, 1, 1, 3])
    }

    @Test func chainAndMultiNodeLinks() throws {
        let graph = try flow("""
            flowchart TB
            A & B--> C & D --> E
            A -- first --> B -- second --> C
            """)
        #expect(graph.nodes.map(\.id) == ["A", "B", "C", "D", "E"])
        let endpoints = graph.edges.map { "\($0.sourceID)\($0.destinationID)" }
        #expect(endpoints == ["AC", "AD", "BC", "BD", "CE", "DE", "AB", "BC"])
        #expect(graph.edges.suffix(2).map(\.label) == ["first", "second"])
    }

    @Test func nestedSubgraphsAndGroupLinks() throws {
        let graph = try flow("""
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
            end
            TOP --> Stop
            B1 --> B2
            """)
        #expect(graph.subgraphs.map(\.id) == ["TOP", "B1", "B2"])
        #expect(graph.subgraphs.map(\.title) == ["Outer group", "B1", "Other group"])
        #expect(graph.subgraphs.map(\.parent) == [nil, "TOP", "TOP"])
        #expect(graph.subgraphs.map(\.direction) == [.topToBottom, .rightToLeft, .bottomToTop])
        #expect(graph.nodes.map(\.id) == ["Start", "i1", "f1", "i2", "f2", "Stop"])
        #expect(graph.nodes.map(\.subgraph) == [nil, "B1", "B1", "B2", "B2", nil])
        #expect(graph.edges.map(\.sourceID) == ["Start", "i1", "i2", "TOP", "B1"])
        #expect(graph.edges.map(\.destinationID) == ["TOP", "f1", "f2", "Stop", "B2"])
    }

    @Test func markdownAndHTMLLineBreaks() throws {
        let graph = try flow("""
            flowchart LR
            subgraph "`A<br/>title`"
              A("`The **cat**
              in the hat`") -->|"`first<br />second`"| B["One<BR>Two"]
            end
            """)
        #expect(graph.nodes.map(\.label) == ["The **cat**\nin the hat", "One\nTwo"])
        #expect(graph.edges.map(\.label) == ["first\nsecond"])
        #expect(graph.subgraphs.map(\.title) == ["A\ntitle"])
    }

    @Test func flowCommentsStylingAndClickAreInert() throws {
        let source = """
            flowchart LR
            A --> B
            B --> C
            C --> D
            """
        let ignored = """
            flowchart LR
            %% A -- not a link --> Bad{node}
            A:::accent --> B
            B --> C
            C --> D
            style A fill:#f9f,stroke:#333,stroke-width:4px;
            classDef accent fill:#f96;
            class A,B accent;
            linkStyle 1,2 color:blue;
            click A callback "A tooltip"
            click B "https://example.com" "A link"
            click C call callback() "A tooltip"
            click D href "https://example.com" _blank
            """
        #expect(try flow(ignored) == flow(source))
    }
}

private func flow(_ source: String, at location: SourceLocation = #_sourceLocation) throws -> Flowchart {
    let result = MermaidParser.parse(source)
    guard case let .parsed(.flowchart(graph)) = result else {
        Issue.record("Expected a flowchart, got \(result)", sourceLocation: location)
        throw MermaidParseFailure.malformed
    }
    return graph
}
