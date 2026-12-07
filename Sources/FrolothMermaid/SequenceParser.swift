struct SequenceParser {
    private var statements: ArraySlice<Substring> = []
    private var participants: [SequenceDiagram.Participant] = []
    private var participantIndices: [String: Int] = [:]

    mutating func parse(_ statements: [Substring]) throws(MermaidParseFailure) -> SequenceDiagram {
        self.statements = statements[...]
        let events = try events(depth: 0)
        guard self.statements.isEmpty else { throw .malformed }
        guard !participants.isEmpty else { throw .empty }
        return SequenceDiagram(participants: participants, events: events)
    }

    private mutating func events(depth: Int) throws(MermaidParseFailure) -> [SequenceDiagram.Event] {
        var events: [SequenceDiagram.Event] = []
        while let statement = statements.first {
            var cursor = MermaidCursor(statement)
            let keyword = cursor.word()
            cursor.spaces()
            if Self.blockStops.contains(keyword) { break }
            statements.removeFirst()
            switch keyword {
            case "participant", "actor":
                try declaration(&cursor, actor: keyword == "actor")
            case "activate", "deactivate":
                let id = try participant(&cursor)
                guard cursor.isEmpty else { throw .malformed }
                events.append(.activation(participant: id, active: keyword == "activate"))
            case "Note", "note":
                events.append(try note(&cursor))
            case "autonumber":
                events.append(try cursor.numbering())
            case "box", "create", "destroy", "link", "links":
                throw .unsupportedSyntax
            default:
                if let kind = try cursor.blockKind(keyword) {
                    events.append(try block(kind, label: cursor.rest.mermaidText, depth: depth + 1))
                } else {
                    try message(in: statement, to: &events)
                }
            }
        }
        return events
    }

    private static let blockStops: Set<Substring> = ["end", "else", "and", "option"]

    private mutating func block(
        _ kind: SequenceDiagram.BlockKind, label: String, depth: Int
    ) throws(MermaidParseFailure) -> SequenceDiagram.Event {
        guard depth <= MermaidParser.maximumNesting else { throw .tooDeep }

        var label = label
        var branches: [SequenceDiagram.Branch] = []
        while true {
            branches.append(.init(label: label, events: try events(depth: depth)))
            guard let statement = statements.popFirst() else { throw .malformed }
            var tail = MermaidCursor(statement)
            let keyword = tail.word()
            if keyword == "end", tail.isEmpty { return .block(kind: kind, branches: branches) }
            guard (kind == .alt && keyword == "else") || (kind == .par && keyword == "and")
                    || (kind == .critical && keyword == "option") else { throw .malformed }
            label = tail.rest.mermaidText
        }
    }

    private mutating func declaration(_ cursor: inout MermaidCursor, actor: Bool) throws(MermaidParseFailure) {
        let id = try cursor.identifier()
        cursor.spaces()
        let fields = cursor.rest.hasPrefix("@{") ? try cursor.fields() : [:]
        guard fields.keys.allSatisfy({ $0 == "type" || $0 == "alias" }) else { throw .unsupportedSyntax }
        let kind: SequenceDiagram.ParticipantKind
        if let name = fields["type"] {
            guard let value = SequenceDiagram.ParticipantKind(rawValue: name) else { throw .unsupportedSyntax }
            kind = value
        } else {
            kind = actor ? .actor : .participant
        }
        let label = try cursor.alias() ?? fields["alias"] ?? id
        let value = SequenceDiagram.Participant(id: id, label: label, kind: kind)
        if let index = participantIndices[id] {
            participants[index] = value
        } else {
            participantIndices[id] = participants.count
            participants.append(value)
        }
    }

    private mutating func participant(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) -> String {
        let id = try cursor.identifier()
        register(id)
        return id
    }

    private mutating func register(_ id: String) {
        guard participantIndices[id] == nil else { return }
        participantIndices[id] = participants.count
        participants.append(.init(id: id, label: id, kind: .participant))
    }

    private mutating func note(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) -> SequenceDiagram.Event {
        let position: SequenceDiagram.NotePosition
        switch cursor.word() {
        case "over": position = .over
        case "left":
            guard cursor.word() == "of" else { throw .malformed }
            position = .leftOf
        case "right":
            guard cursor.word() == "of" else { throw .malformed }
            position = .rightOf
        default: throw .malformed
        }
        var ids = [try participant(&cursor)]
        cursor.spaces()
        if position == .over, cursor.take(",") {
            ids.append(try participant(&cursor))
            cursor.spaces()
        }
        try cursor.require(":")
        return .note(position: position, participants: ids, text: cursor.rest.mermaidText)
    }

    private mutating func message(
        in statement: Substring, to events: inout [SequenceDiagram.Event]
    ) throws(MermaidParseFailure) {
        var cursor = MermaidCursor(statement)
        let sender = try cursor.identifier(stoppingAtCross: true)
        cursor.spaces()
        let startsAtCenter = cursor.take("()")
        cursor.spaces()
        let arrow = try SequenceArrow(&cursor)
        let centerBeforeActivation = cursor.take("()")
        let activate = cursor.take("+")
        let deactivate = cursor.take("-")
        let endsAtCenter = centerBeforeActivation || cursor.take("()")
        let recipient = try cursor.identifier()
        cursor.spaces()
        try cursor.require(":")
        register(sender)
        register(recipient)
        let message = SequenceDiagram.Message(
            sourceID: sender, destinationID: recipient, text: cursor.rest.mermaidText, dotted: arrow.dotted,
            startHead: arrow.start, endHead: arrow.end, startsAtCenter: startsAtCenter, endsAtCenter: endsAtCenter
        )
        events.append(.message(message))
        if activate { events.append(.activation(participant: recipient, active: true)) }
        if deactivate { events.append(.activation(participant: sender, active: false)) }
    }
}

private extension MermaidCursor {
    mutating func blockKind(_ keyword: Substring) throws(MermaidParseFailure) -> SequenceDiagram.BlockKind? {
        switch keyword {
        case "loop": .loop
        case "alt": .alt
        case "opt": .opt
        case "par": .par
        case "critical": .critical
        case "break": .break
        case "rect": try .rect(background())
        default: nil
        }
    }

    mutating func background() throws(MermaidParseFailure) -> SequenceDiagram.Background {
        let hasAlpha = take("rgba(")
        if !hasAlpha { try require("rgb(") }
        let red = try channel()
        try require(",")
        let green = try channel()
        try require(",")
        let blue = try channel()
        var alpha = 1.0
        if hasAlpha {
            try require(",")
            spaces()
            let digits = read { ($0.isASCII && $0.isNumber) || $0 == "." }
            guard let value = Double(digits), (0...1).contains(value) else { throw .malformed }
            alpha = value
            spaces()
        }
        try require(")")
        guard isEmpty else { throw .malformed }
        return .init(red: red, green: green, blue: blue, alpha: alpha)
    }

    mutating func channel() throws(MermaidParseFailure) -> UInt8 {
        spaces()
        let digits = read { $0.isASCII && $0.isNumber }
        guard let value = UInt8(digits) else { throw .malformed }
        spaces()
        return value
    }

    mutating func alias() throws(MermaidParseFailure) -> String? {
        spaces()
        guard !isEmpty else { return nil }
        guard word() == "as" else { throw .malformed }
        let value = try label { _ in false }
        guard !value.isEmpty, isEmpty else { throw .malformed }
        return value
    }

    mutating func numbering() throws(MermaidParseFailure) -> SequenceDiagram.Event {
        guard !isEmpty else { return .autonumber(start: 1, increment: 1) }
        let start = try number()
        spaces()
        let increment = isEmpty ? 1 : try number()
        guard isEmpty else { throw .malformed }
        return .autonumber(start: start, increment: increment)
    }

    mutating func number() throws(MermaidParseFailure) -> Double {
        let text = word()
        guard text.wholeMatch(of: #/[+-]?(?:[0-9]+(?:\.[0-9]{1,2})?|\.[0-9]{1,2})/#) != nil,
              let value = Double(text), value.isFinite else { throw .malformed }
        return value
    }
}

private struct SequenceArrow {
    let dotted: Bool
    let start: SequenceDiagram.Head
    let end: SequenceDiagram.Head

    init(_ cursor: inout MermaidCursor) throws(MermaidParseFailure) {
        start = Self.head(in: &cursor, patterns: Self.startHeads) ?? .none
        try cursor.require("-")
        dotted = cursor.take("-")
        switch start {
        case .arrow:
            try cursor.require(">>")
            end = .arrow
        case .none:
            guard let head = Self.head(in: &cursor, patterns: Self.endHeads) else { throw .malformed }
            end = head
        default:
            end = .none
        }
    }

    private static func head(
        in cursor: inout MermaidCursor, patterns: [(String, SequenceDiagram.Head)]
    ) -> SequenceDiagram.Head? {
        for (token, head) in patterns where cursor.take(token) { return head }
        return nil
    }

    // The syntax table lists the reverse bottom token twice. A bar distinguishes the half arrow.
    private static let startHeads: [(String, SequenceDiagram.Head)] = [
        ("<<", .arrow), ("/|", .halfTop), ("\\|", .halfBottom), ("//", .stickTop), ("\\\\", .stickBottom)
    ]

    private static let endHeads: [(String, SequenceDiagram.Head)] = [
        (">>", .arrow), (">", .none), ("x", .cross), (")", .open),
        ("|\\", .halfTop), ("|/", .halfBottom), ("\\\\", .stickTop), ("//", .stickBottom)
    ]
}
