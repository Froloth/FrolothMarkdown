import Foundation

struct SequenceRows {
    enum Event {
        case message(Message)
        case activation(participant: Int, active: Bool)
        case note(Note)
        case block(Block)
    }

    struct Message {
        let model: SequenceDiagram.Message
        let sender: Int
        let recipient: Int
        let label: MermaidLabel.Text
        let number: MermaidLabel.Text?

        var badgeSize: MermaidSize {
            guard let number else { return .zero }
            let height = number.size.height + 6
            return .init(width: max(height, number.size.width + 10), height: height)
        }

        var textWidth: Double { label.size.width + (number == nil ? 0 : badgeSize.width + 6) }
        var loopWidth: Double { max(36, textWidth + 16) }
    }

    struct Note {
        let position: SequenceDiagram.NotePosition
        let first: Int
        let last: Int
        let label: MermaidLabel.Text
    }

    struct Section {
        let label: MermaidLabel.Text?
        let events: [Event]
    }

    struct Block {
        let kind: SequenceDiagram.BlockKind
        let keyword: MermaidLabel.Text?
        let sections: [Section]
    }

    let events: [Event]
    let headerLabels: [MermaidLabel.Text]
    let maxDepth: Int

    init(_ diagram: SequenceDiagram, text: LayoutTextMeasurer) throws(MermaidLayoutFailure) {
        let count = diagram.participants.count
        guard count <= MermaidLayoutLimits.sequenceParticipants else { throw .tooLarge }
        let ids = diagram.participants.map(\.id)
        let indices = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        guard count > 0, indices.count == count else { throw .invalidDiagram }
        var reader = SequenceRowReader(indices: indices, text: text)
        events = try reader.read(diagram.events, depth: 0)
        maxDepth = reader.maxDepth
        headerLabels = try diagram.participants.map { participant throws(MermaidLayoutFailure) in
            try text.text(participant.label, role: .participant)
        }
    }

    struct Numbering {
        let start: Double
        let increment: Double
        var offset = 0

        mutating func next() throws(MermaidLayoutFailure) -> String {
            let value = start.addingProduct(Double(offset), increment)
            guard value.isFinite else { throw .tooLarge }
            offset += 1
            var label = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
            while label.last == "0" { label.removeLast() }
            if label.last == "." { label.removeLast() }
            return label == "-0" ? "0" : label
        }
    }
}

private struct SequenceRowReader {
    private typealias Numbering = SequenceRows.Numbering

    let indices: [String: Int]
    let text: LayoutTextMeasurer
    private var remaining = MermaidLayoutLimits.sequenceEvents
    private var numbering: Numbering?
    private(set) var maxDepth = 0

    init(indices: [String: Int], text: LayoutTextMeasurer) {
        self.indices = indices
        self.text = text
    }

    mutating func read(
        _ events: [SequenceDiagram.Event], depth: Int
    ) throws(MermaidLayoutFailure) -> [SequenceRows.Event] {
        guard events.count <= remaining, depth <= MermaidParser.maximumNesting else { throw .tooLarge }
        remaining -= events.count
        maxDepth = max(maxDepth, depth)
        var rows: [SequenceRows.Event] = []
        for event in events {
            switch event {
            case .message(let message):
                rows.append(.message(try readMessage(message)))
            case .note(let position, let ids, let content):
                let people = try ids.map { id throws(MermaidLayoutFailure) in try index(id) }
                guard let first = people.min(), let last = people.max() else { throw .invalidDiagram }
                let label = try text.text(content, role: .note)
                rows.append(.note(.init(position: position, first: first, last: last, label: label)))
            case .activation(let id, let active):
                rows.append(.activation(participant: try index(id), active: active))
            case .block(let kind, let branches):
                rows.append(.block(try readBlock(kind, branches: branches, depth: depth)))
            case .autonumber(let start, let increment):
                numbering = Numbering(start: start, increment: increment)
            }
        }
        return rows
    }

    private mutating func readMessage(
        _ message: SequenceDiagram.Message
    ) throws(MermaidLayoutFailure) -> SequenceRows.Message {
        let sender = try index(message.sourceID)
        let recipient = try index(message.destinationID)
        let label = try text.text(message.text, role: .message)
        var number: MermaidLabel.Text?
        if let next = try numbering?.next() { number = try text.text(next, role: .sequenceNumber) }
        return .init(model: message, sender: sender, recipient: recipient, label: label, number: number)
    }

    private mutating func readBlock(
        _ kind: SequenceDiagram.BlockKind, branches: [SequenceDiagram.Branch], depth: Int
    ) throws(MermaidLayoutFailure) -> SequenceRows.Block {
        guard !branches.isEmpty else { throw .invalidDiagram }
        guard branches.count - 1 <= remaining else { throw .tooLarge }
        remaining -= branches.count - 1
        let title = kind.keyword
        let keyword = try title.map { word throws(MermaidLayoutFailure) in try text.text(word, role: .blockLabel) }
        var sections: [SequenceRows.Section] = []
        for branch in branches {
            let content = title == nil ? "" : branch.label
            let label = content.isEmpty ? nil : try text.text(content, role: .blockLabel)
            sections.append(.init(label: label, events: try read(branch.events, depth: depth + 1)))
        }
        return .init(kind: kind, keyword: keyword, sections: sections)
    }

    private func index(_ id: String) throws(MermaidLayoutFailure) -> Int {
        guard let index = indices[id] else { throw .invalidDiagram }
        return index
    }
}

private extension SequenceDiagram.BlockKind {
    var keyword: String? {
        switch self {
        case .loop: "loop"
        case .alt: "alt"
        case .opt: "opt"
        case .par: "par"
        case .critical: "critical"
        case .break: "break"
        case .rect: nil
        }
    }
}
