struct FlowchartLink {
    let stroke: Flowchart.Stroke
    let startHead: Flowchart.Head
    let endHead: Flowchart.Head
    let label: String?
    let minimumLength: Int

    init(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) {
        let opening = cursor.linkStart()
        guard let opening else {
            var probe = cursor
            if (try? probe.identifier()) != nil, probe.take("@") { throw .unsupportedSyntax }
            throw .malformed
        }
        switch opening.stroke {
        case .invisible:
            let count = 3 + cursor.read { $0 == "~" }.count
            self.init(stroke: .invisible, startHead: .none, endHead: .none, label: nil, minimumLength: count - 2)
        case .solid, .thick, .dotted:
            try self.init(opening, cursor: &cursor)
        }
    }

    private init(
        _ opening: (stroke: Flowchart.Stroke, head: Flowchart.Head), cursor: inout MermaidCursor
    ) throws(MermaidParseFailure) {
        let symbol: Character = switch opening.stroke {
        case .solid, .invisible: "-"
        case .thick: "="
        case .dotted: "."
        }
        let base = opening.stroke == .dotted ? 1 : 2
        var count = base + cursor.read { $0 == symbol }.count
        let dotted = opening.stroke == .dotted
        let closed = !dotted || cursor.take("-")
        var end = closed ? cursor.linkEnd() : Flowchart.Head.none
        let hasHead = opening.head != .none || end != .none
        var text: String?
        if !closed || (!dotted && count == 2 && !hasHead) {
            guard opening.head == .none, count == base else { throw .malformed }
            text = try cursor.inlineLinkLabel(symbol: symbol, dotted: dotted)
            count = cursor.read { $0 == symbol }.count
            if dotted { try cursor.require("-") }
            end = cursor.linkEnd()
        } else {
            cursor.spaces()
            if cursor.take("|") {
                text = try cursor.label { $0.first == "|" }
                cursor.spaces()
                try cursor.require("|")
            }
        }
        let minimum = dotted ? 1 : (opening.head == .none && end == .none ? 3 : 2)
        guard count >= minimum else { throw .malformed }
        self.init(stroke: opening.stroke, startHead: opening.head, endHead: end,
                  label: text, minimumLength: count - minimum + 1)
    }

    private init(
        stroke: Flowchart.Stroke, startHead: Flowchart.Head,
        endHead: Flowchart.Head, label: String?, minimumLength: Int
    ) {
        self.stroke = stroke
        self.startHead = startHead
        self.endHead = endHead
        self.label = label
        self.minimumLength = minimumLength
    }

    func edge(from sourceID: String, to destinationID: String) -> Flowchart.Edge {
        .init(sourceID: sourceID, destinationID: destinationID, stroke: stroke, startHead: startHead, endHead: endHead,
              label: label, minimumLength: minimumLength)
    }
}

private extension MermaidCursor {
    mutating func linkStart() -> (stroke: Flowchart.Stroke, head: Flowchart.Head)? {
        if take("~~~") { return (.invisible, .none) }
        var probe = self
        let head: Flowchart.Head
        if probe.take("<") {
            head = .arrow
        } else if probe.take("o") {
            head = .circle
        } else if probe.take("x") {
            head = .cross
        } else {
            head = .none
        }
        let stroke: Flowchart.Stroke
        if probe.take("-.") {
            stroke = .dotted
        } else if probe.take("--") {
            stroke = .solid
        } else if probe.take("==") {
            stroke = .thick
        } else {
            return nil
        }
        self = probe
        return (stroke, head)
    }

    mutating func linkEnd() -> Flowchart.Head {
        if take(">") { return .arrow }
        if take("o") { return .circle }
        if take("x") { return .cross }
        return .none
    }

    mutating func inlineLinkLabel(symbol: Character, dotted: Bool) throws(MermaidParseFailure) -> String {
        spaces()
        if rest.first == "\"" {
            let text = try quote().mermaidText
            spaces()
            return text
        }
        let start = rest
        while let first = rest.first {
            guard first != "\"", !first.isNewline else { throw .malformed }
            let end = rest.startIndex
            if first == symbol {
                let marks = read { $0 == symbol }
                if dotted ? rest.first == "-" : marks.count >= 2 {
                    let text = start[..<end].mermaidText
                    guard !text.isEmpty else { throw .malformed }
                    rest = start[end...]
                    return text
                }
            } else {
                rest.removeFirst()
            }
        }
        throw .malformed
    }
}
