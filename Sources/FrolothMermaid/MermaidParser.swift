import Foundation

public enum MermaidParser {
    static let maximumNesting = 40

    /// Parses the contents of a Mermaid code block. The source limit is 20,000 Unicode scalars.
    /// At most 40 subgraphs or sequence blocks can nest, and at most 10,000 flowchart edges can be emitted.
    public static func parse(_ source: String) -> MermaidParseResult {
        guard source.unicodeScalars.prefix(20_001).count <= 20_000 else {
            return .fallback(source: source, reason: .tooLong)
        }
        do {
            return .parsed(try diagram(from: source))
        } catch {
            return .fallback(source: source, reason: error)
        }
    }

    private static func diagram(from source: String) throws(MermaidParseFailure) -> MermaidDiagram {
        var input = MermaidCursor(source[...])
        try input.skipPreamble()
        var header = MermaidCursor(input.read { !$0.isNewline && $0 != ";" })
        let kind = header.word()
        switch kind {
        case "graph", "flowchart":
            guard let direction = Flowchart.Direction(mermaid: header.word()), header.isEmpty else {
                throw .malformed
            }
            var parser = FlowchartParser()
            return .flowchart(try parser.parse(input.statements(flowchart: true), direction: direction))
        case "sequenceDiagram":
            guard header.isEmpty else { throw .malformed }
            var parser = SequenceParser()
            return .sequence(try parser.parse(input.statements(flowchart: false)))
        case "":
            throw .empty
        default:
            throw .unsupportedDiagram(String(kind))
        }
    }
}

extension Flowchart.Direction {
    init?(mermaid: Substring) {
        self.init(rawValue: mermaid == "TD" ? "TB" : String(mermaid))
    }
}

private extension MermaidCursor {
    mutating func skipPreamble() throws(MermaidParseFailure) {
        _ = take("\u{FEFF}")
        while let first = rest.first {
            if first.isWhitespace {
                rest.removeFirst()
            } else if rest.hasPrefix("%%{") {
                try skipInit()
            } else if rest.hasPrefix("%%") {
                _ = read { !$0.isNewline }
            } else if rest.hasPrefix("---") {
                try skipFrontMatter()
            } else {
                break
            }
        }
    }

    mutating func skipFrontMatter() throws(MermaidParseFailure) {
        guard read(while: { !$0.isNewline }).mermaidTrimmed == "---" else { throw .malformed }
        while !rest.isEmpty {
            rest.removeFirst() // The preceding read stopped at a newline.
            if read(while: { !$0.isNewline }).mermaidTrimmed == "---" { return }
        }
        throw .malformed
    }

    mutating func skipInit() throws(MermaidParseFailure) {
        _ = take("%%{")
        spaces()
        guard take("initialize") || take("init") else { throw .unsupportedSyntax }
        spaces()
        try require(":")
        while let first = rest.first {
            if take("}%%") { return }
            if first == "\"" || first == "'" {
                _ = try quote(String(first), markdown: false)
            } else {
                rest.removeFirst()
            }
        }
        throw .malformed
    }

    mutating func statements(flowchart: Bool) throws(MermaidParseFailure) -> [Substring] {
        var output: [Substring] = []
        while let first = rest.first {
            if first.isWhitespace || first == ";" {
                rest.removeFirst()
                continue
            }
            if rest.hasPrefix("%%{") { throw .unsupportedSyntax }
            if rest.hasPrefix("%%") {
                _ = read { !$0.isNewline }
                continue
            }
            var lookahead = self
            let keyword = lookahead.word()
            let quoted = flowchart || keyword == "participant" || keyword == "actor"
            let styling = flowchart && FlowchartParser.ignoredStatements.contains(keyword)
            output.append(try statement(quoted: quoted, decodeEntities: !styling))
        }
        return output
    }

    mutating func statement(quoted: Bool, decodeEntities: Bool) throws(MermaidParseFailure) -> Substring {
        let start = rest
        while let character = rest.first, !character.isNewline, character != ";" {
            if quoted, character == "\"" {
                _ = try quote()
            } else if decodeEntities, character == "#", entity() != nil {
                continue
            } else {
                rest.removeFirst()
            }
        }
        return start[..<rest.startIndex].mermaidTrimmed
    }
}
