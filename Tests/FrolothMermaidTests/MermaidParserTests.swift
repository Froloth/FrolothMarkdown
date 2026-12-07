import Foundation
import FrolothMermaid
import Testing

struct MermaidParserTests {
    @Test func preambleIsIgnored() {
        let source = "flowchart LR\nA --> B"
        let preamble = """
            %% A comment before the config
            ---
            config:
                layout: elk
                flowchart: { htmlLabels: false }
            ---
            %%{init: {
                "securityLevel": "loose",
                "themeCSS": "The quoted }%% marker is part of the config."
            }}%%
            """
        let result = MermaidParser.parse(preamble + "\r\n" + source)
        #expect(result == MermaidParser.parse(source))
        guard case .parsed = result else {
            Issue.record("Expected the header after front matter and init")
            return
        }
    }

    @Test func unsupportedDiagramPreservesSource() {
        for name in ["classDiagram", "gantt", "pie"] {
            expectFallback("  \(name)\r\n\tA  \n", .unsupportedDiagram(name))
        }
    }

    @Test func unsupportedSyntaxPreservesSource() {
        expectFallback("flowchart LR\nsubgraph one\nA --> B\nend\none@{ view: collapsed }", .unsupportedSyntax)
        expectFallback("flowchart LR\nA e1@--> B", .unsupportedSyntax)
        expectFallback("sequenceDiagram\ncreate actor Carl\nAlice->>Carl: Hi", .unsupportedSyntax)
    }

    @Test func syntaxErrorsPreserveSource() {
        for source in [
            "flowchart LR\nA --> ", "flowchart NS\n  A", "graph LR\nA[unclosed",
            "graph LR\nsubgraph Test\nA --> B", "flowchart TB\nA & --> B",
            "flowchart TB\nA-->B\nclick A href", "flowchart TB\nA-->B\nstyle A",
            "sequenceDiagram\nAlice->>Bob", "sequenceDiagram\nopt Test\nelse Bad\nend",
            "sequenceDiagram\nend", "sequenceDiagram\nloop Test\nA->B: text",
            "sequenceDiagram\nNote left of A,B: Bad", "sequenceDiagram\nautonumber 1 1.234",
            "---\nconfig: value\nflowchart LR", "%%{init: {\nsequenceDiagram"
        ] {
            expectFallback(source, .malformed)
        }
    }

    @Test func emptyScriptsPreserveSource() {
        for source in ["", "  \r\n\t", "%% comment\n", "graph TD\n%% comment", "sequenceDiagram\n"] {
            expectFallback(source, .empty)
        }
    }

    @Test func scalarLengthLimitPreservesSource() {
        let prefix = "flowchart LR\nA[\""
        let suffix = "\"]"
        let length = 20_000 - prefix.unicodeScalars.count - suffix.unicodeScalars.count
        let source = prefix + String(repeating: "❤", count: length) + suffix
        guard case .parsed = MermaidParser.parse(source) else {
            Issue.record("Expected the script at exactly 20,000 Unicode scalars to parse")
            return
        }
        expectFallback(source + "\n", .tooLong)
        expectFallback(String(repeating: "\u{301}", count: 20_001), .tooLong)
    }

    @Test func excessiveNestingPreservesSource() {
        let flow = "flowchart LR\n" + (0..<41).map { "subgraph g\($0)\n" }.joined() + "A\n"
        let sequence = "sequenceDiagram\n" + String(repeating: "loop deep\n", count: 41)
        expectFallback(flow, .tooDeep)
        expectFallback(sequence, .tooDeep)
    }

    @Test func excessiveEdgeExpansionPreservesSource() {
        let nodes = (0..<101).map { "n\($0)" }.joined(separator: "&")
        expectFallback("flowchart LR\n\(nodes)-->\(nodes)", .tooManyEdges)
    }

    @Test func repeatedOperatorsAndLongLines() {
        let broken = "flowchart LR\nA" + String(repeating: "-", count: 19_000) + ">"
        expectFallback(broken, .malformed)
        let source = "flowchart LR\nA" + String(repeating: "-->B", count: 4_000)
        guard case let .parsed(.flowchart(graph)) = MermaidParser.parse(source) else {
            Issue.record("Expected the long valid chain to parse")
            return
        }
        #expect(graph.edges.count == 4_000)
        #expect(graph.nodes.map(\.id) == ["A", "B"])
    }

    private func expectFallback(
        _ source: String, _ reason: MermaidParseFailure, at location: SourceLocation = #_sourceLocation
    ) {
        guard case let .fallback(retained, actualReason) = MermaidParser.parse(source) else {
            Issue.record("Expected source fallback", sourceLocation: location)
            return
        }
        #expect(retained.utf8.elementsEqual(source.utf8), sourceLocation: location)
        #expect(actualReason == reason, sourceLocation: location)
    }
}

@Test func ac1_17_mermaid() throws {
    let package = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let sources = package.appending(path: "Sources/FrolothMermaid")
    let files = try #require(FileManager.default.enumerator(
        at: sources, includingPropertiesForKeys: [.isRegularFileKey]
    ))
    let forbiddenImport = #/
        \bimport\s+(?:\w+[ \t]+)?
        (?:UIKit|AppKit|WebKit|JavaScriptCore|CoreGraphics|RibbonpageCore)\b
        /#
    var scanned = 0
    for case let file as URL in files where file.pathExtension == "swift" {
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.firstMatch(of: forbiddenImport) == nil, "Forbidden import in \(file.lastPathComponent)")
        scanned += 1
    }
    #expect(scanned > 0)
}
